module Senec
  module Local
    # For a full list of available vars, see https://[IP-of-your-SENEC]//Vars.html
    # Comments taken from https://gist.github.com/smashnet/82ad0b9d7f0ba2e5098e6649ba08f88a
    BASIC_REQUEST = {
      ENERGY: {
        STAT_STATE: '',                   # Current state of the system (int, see SYSTEM_STATE_NAME)
        GUI_BAT_DATA_CURRENT: '',         # Battery charge current: negative if discharging, positiv if charging (A)
        GUI_BAT_DATA_FUEL_CHARGE: '',     # Remaining battery (percent)
        GUI_BAT_DATA_POWER: '',           # Battery charge power: negative if discharging, positiv if charging (W)
        GUI_BAT_DATA_VOLTAGE: '',         # Battery voltage (V)
        GUI_GRID_POW: '',                 # Grid power: negative if exporting, positiv if importing (W)
        GUI_HOUSE_POW: '',                # House power consumption (W)
        GUI_INVERTER_POWER: '',           # PV production (W)
        STAT_HOURS_OF_OPERATION: ''       # Appliance hours of operation
      },
      WIZARD: {
        APPLICATION_VERSION: ''
      },
      RTC: {
        UTC_OFFSET: '',
        WEB_TIME: ''
      },
      PV1: {
        MPP_POWER: '',                    # List: MPP power (W)
        POWER_RATIO: ''                   # Grid export limit (percent)
      },
      TEMPMEASURE: {
        CASE_TEMP: ''
      },
      WALLBOX: {
        APPARENT_CHARGING_POWER: '',
        EV_CONNECTED: ''
      }
    }.freeze

    # Basic request plus the grid meter. Opt-in, to keep the load on the
    # SENEC device unchanged for everyone who does not need these values.
    GRID_METER_REQUEST = BASIC_REQUEST.merge(
      PM1OBJ1: {                          # Grid meter at the house connection
        FREQ: '',                         # Grid frequency (Hz)
        U_AC: '',                         # List: Voltage per phase (V)
        I_AC: ''                          # List: Current per phase (A)
      },
    ).freeze

    SAFETY_CHARGE = {
      ENERGY: {
        SAFE_CHARGE_FORCE: 'u8_01',
        SAFE_CHARGE_PROHIBIT: '',
        SAFE_CHARGE_RUNNING: '',
        LI_STORAGE_MODE_START: '',
        LI_STORAGE_MODE_STOP: '',
        LI_STORAGE_MODE_RUNNING: ''
      }
    }.freeze

    ALLOW_DISCHARGE = {
      ENERGY: {
        SAFE_CHARGE_FORCE: '',
        SAFE_CHARGE_PROHIBIT: 'u8_01',
        SAFE_CHARGE_RUNNING: '',
        LI_STORAGE_MODE_START: '',
        LI_STORAGE_MODE_STOP: '',
        LI_STORAGE_MODE_RUNNING: ''
      }
    }.freeze
  end
end
