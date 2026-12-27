require 'securerandom'
require 'oauth2'
require 'rotp'

module Senec
  module Cloud
    CONFIG_URL =
      'https://sso.senec.com/realms/senec/.well-known/openid-configuration'.freeze

    CLIENT_ID = 'endcustomer-app-frontend'.freeze
    REDIRECT_URI = 'senec-app-auth://keycloak.prod'.freeze
    SCOPE = 'roles profile meinsenec'.freeze

    SYSTEMS_HOST = 'https://senec-app-systems-proxy.prod.senec.dev'.freeze
    MEASUREMENTS_HOST = 'https://senec-app-measurements-proxy.prod.senec.dev'.freeze
    WALLBOX_HOST = 'https://senec-app-wallbox-proxy.prod.senec.dev'.freeze

    class Connection
      DEFAULT_USER_AGENT = "ruby-senec/#{Senec::VERSION} (+https://github.com/solectrus/senec)".freeze

      # Since 2026-12-14 the App API responds with "401 Unauthorized" if the
      # User-Agent does not look like the one of the SENEC app.
      API_USER_AGENT_PREFIX = 'SENEC.App (com.senecapp)'.freeze

      def initialize(username:, password:, user_agent: DEFAULT_USER_AGENT, totp_uri: nil)
        @username = username
        @password = password
        @user_agent = user_agent
        @totp_uri = totp_uri
      end

      attr_reader :username, :password, :user_agent, :totp_uri

      def authenticate!
        code_verifier = SecureRandom.alphanumeric(43)
        digest = Digest::SHA256.digest(code_verifier)
        code_challenge = Base64.urlsafe_encode64(digest).delete('=')

        auth_url =
          oauth_client.auth_code.authorize_url(
            redirect_uri: REDIRECT_URI,
            scope: SCOPE,
            code_challenge:,
            code_challenge_method: 'S256',
          )

        # Manual HTTP needed for Keycloak cross-domain form handling
        form_type, form_url = fetch_login_form(auth_url)
        redirect_url = submit_credentials(form_type, form_url)
        authorization_code = extract_authorization_code(redirect_url)

        self.oauth_token =
          oauth_client.auth_code.get_token(
            authorization_code,
            redirect_uri: REDIRECT_URI,
            code_verifier:,
          )
      end

      def authenticated?
        !!oauth_token
      end

      def systems
        get "#{SYSTEMS_HOST}/systems/api/v1"
      end

      def system_details(system_id)
        get "#{SYSTEMS_HOST}/systems/api/v1/#{system_id}/details"
      end

      def dashboard(system_id)
        get "#{MEASUREMENTS_HOST}/measurements/api/v1/systems/#{system_id}/dashboard"
      end

      def wallbox(system_id, wallbox_id)
        get "#{WALLBOX_HOST}/wallbox/api/v1/systems/#{system_id}/wallboxes/#{wallbox_id}"
      end

      def wallbox_search(system_id)
        post "#{WALLBOX_HOST}/wallbox/api/v1/systems/wallboxes/search", { systemIds: [system_id] }
      end

      def measurements(system_id, resolution:, from:, to:)
        params = URI.encode_www_form(
          resolution:,
          from: from.strftime('%Y-%m-%dT%H:%M:%SZ'),
          to: to.strftime('%Y-%m-%dT%H:%M:%SZ'),
        )

        get "#{MEASUREMENTS_HOST}/measurements/api/v1/systems/#{system_id}/measurements?#{params}"
      end

      def data_availability(system_id, timezone:)
        params = URI.encode_www_form(timezone:)

        get "#{MEASUREMENTS_HOST}/measurements/api/v1/systems/#{system_id}/data-availability/timespan?#{params}"
      end

      private

      attr_accessor :oauth_token

      def fetch_login_form(auth_url)
        response = http_request(:get, auth_url)
        store_cookies(response) # Required for Keycloak CSRF protection
        detect_login_form(response.body) || raise('Login form not found')
      end

      def submit_credentials(form_type, form_url)
        case form_type
        when :username_and_password
          response = http_request(:post, form_url, data: { username:, password: })
        when :username_only
          response = submit_username_then_password(form_url)
        end

        if response.status == 200
          # Check if MFA is required
          if (totp_form_url = extract_totp_form_action_url(response.body))
            unless totp_uri
              raise 'MFA required but no TOTP URI provided'
            end

            response = submit_totp_form(totp_form_url)
          else
            # No OTP form found, assume login failed
            raise 'Login failed - invalid credentials or unexpected response'
          end
        end

        # Handle final redirect (same for both MFA and non-MFA flows)
        handle_redirect_response(response)
      end

      def submit_username_then_password(form_url)
        response = http_request(:post, form_url, data: { username: })
        store_cookies(response)

        raise 'Password form not found' unless response.status == 200

        password_form_url = find_form_action_url(response.body) do |f|
          f.match(/name=["']?password["']?/i)
        end
        raise 'Password form not found' unless password_form_url

        http_request(:post, password_form_url, data: { username:, password: })
      end

      def submit_totp_form(form_url)
        totp = build_totp_from_uri(totp_uri)

        totp_data = { otp: totp.now }
        http_request(:post, form_url, data: totp_data)
      end

      def extract_authorization_code(redirect_url)
        raise 'Invalid redirect URL' unless redirect_url&.start_with?(REDIRECT_URI)

        uri = URI(redirect_url)
        params = URI.decode_www_form(uri.query).to_h

        params['code'] || raise('No authorization code found')
      end

      def detect_login_form(html)
        # Check for combined form first (backward compatible with old SENEC flow)
        url = find_form_action_url(html) do |form|
          form.match(/name=["']?username["']?/i) &&
            form.match(/name=["']?password["']?/i)
        end
        return [:username_and_password, url] if url

        # Check for username-only form (new two-step SENEC flow)
        url = find_form_action_url(html) do |form|
          form.match(/name=["']?username["']?/i)
        end
        return [:username_only, url] if url

        nil
      end

      def extract_totp_form_action_url(html)
        find_form_action_url(html) do |form|
          # Look for a form with an OTP field
          form.match(/name=["']?otp["']?/i)
        end
      end

      def find_form_action_url(html)
        forms = html.scan(%r{<form[^>]*action="([^"]+)"[^>]*>(.*?)</form>}mi)

        forms.each do |action_url, form_content|
          return CGI.unescapeHTML(action_url) if yield(form_content)
        end

        nil
      end

      def build_totp_from_uri(uri_string)
        params = URI.decode_www_form(URI.parse(uri_string).query).to_h
        secret = params['secret'] || raise('Missing secret in TOTP URI')

        ROTP::TOTP.new(
          secret,
          digits: params['digits']&.to_i,
          period: params['period']&.to_i,
          algorithm: params['algorithm'],
        )
      end

      def handle_redirect_response(response)
        unless response.status == 302
          raise "Authentication failed, got unexpected response: #{response.status} #{response.body}"
        end

        response.headers['location'] || raise('No redirect location')
      end

      def ensure_token_valid!
        authenticate! unless authenticated?
        return unless oauth_token.expired?

        self.oauth_token = oauth_token.refresh!
      rescue StandardError => e
        warn "Token refresh failed: #{e.message}, trying to re-authenticate..."

        authenticate!
      end

      def get(url)
        ensure_token_valid!

        response = oauth_token.get(url, headers: api_headers)
        JSON.parse(response.body)
      rescue StandardError => e
        # simplecov:disable
        warn "API error: #{e.message}"
        nil
        # simplecov:enable
      end

      def post(url, data)
        ensure_token_valid!

        response = oauth_token.post(
          url,
          body: data.to_json,
          headers: api_headers.merge('Content-Type' => 'application/json'),
        )

        JSON.parse(response.body)
      rescue StandardError => e
        # simplecov:disable
        warn "API error: #{e.message}"
        nil
        # simplecov:enable
      end

      def api_headers
        { 'User-Agent' => "#{API_USER_AGENT_PREFIX} #{user_agent}" }
      end

      def http_request(method, url, data: nil)
        Faraday
          .new
          .send(method, url) do |req|
            req.headers['user-agent'] = user_agent
            req.headers['connection'] = 'keep-alive'
            req.headers['cookie'] = cookie_string if cookies.any?
            req.body = URI.encode_www_form(data) if data
          end
      end

      def oauth_client
        @oauth_client ||=
          OAuth2::Client.new(
            CLIENT_ID,
            nil,
            site: openid_config['issuer'],
            authorize_url: openid_config['authorization_endpoint'],
            token_url: openid_config['token_endpoint'],
          )
      end

      def openid_config
        @openid_config ||= JSON.parse(http_request(:get, CONFIG_URL).body)
      rescue StandardError => e
        # simplecov:disable
        raise "Failed to load OpenID configuration: #{e.message}"
        # simplecov:enable
      end

      def cookies
        @cookies ||= {}
      end

      def cookie_string
        cookies.map { |k, v| "#{k}=#{v}" }.join('; ')
      end

      def store_cookies(response)
        set_cookie = response.headers['set-cookie']
        return unless set_cookie

        set_cookie
          .split(', ')
          .each do |cookie_header|
            name, value = cookie_header.split(';').first.split('=', 2)
            cookies[name] = value if name && value
          end
      end
    end
  end
end
