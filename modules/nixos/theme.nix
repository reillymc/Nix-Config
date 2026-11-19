{
  lib,
  config,
  options,
  hostname,
  ...
}:
let
  schedule = config.mynixos.theme.schedule;
  latDefined = options.location.latitude.isDefined or false;
  lonDefined = options.location.longitude.isDefined or false;
  isScheduled = schedule.enable && latDefined && lonDefined;
in
{
  options.mynixos.theme.schedule = lib.mkOption {
    type = lib.types.submodule {
      options = {
        enable = lib.mkOption {
          type = lib.types.bool;
          default = false;
          description = "Enable the solar theme schedule. Requires both `location.latitude` and `location.longitude`.";
        };

        twilight = lib.mkOption {
          type = lib.types.enum [
            "daylight"
            "civil"
            "nautical"
            "astronomical"
          ];
          default = "civil";
          description = "Twilight type used to determine the light/dark boundary.";
        };

        active = lib.mkOption {
          type = lib.types.bool;
          default = isScheduled;
          readOnly = true;
          internal = true;
          description = "Whether the solar theme schedule is active (read-only).";
        };
      };
    };
    default = { };
    description = "Configuration for automatically switching the system theme based on the sun's position. Set `enable = true` and configure `location.latitude`/`location.longitude`; leave disabled on hosts without a desktop theme.";
  };

  config = {
    assertions = [
      {
        assertion = !schedule.enable || (latDefined && lonDefined);
        message = "mynixos.theme.schedule.enable requires both location.latitude and location.longitude.";
      }
      {
        assertion = latDefined == lonDefined;
        message = "location.latitude and location.longitude must be set together.";
      }
      {
        assertion = !latDefined || (config.location.latitude >= -90.0 && config.location.latitude <= 90.0);
        message = "location.latitude must be between -90 and 90.";
      }
      {
        assertion =
          !lonDefined || (config.location.longitude >= -180.0 && config.location.longitude <= 180.0);
        message = "location.longitude must be between -180 and 180.";
      }
    ];

    specialisation = lib.mkIf isScheduled {
      light.configuration.home-manager.extraSpecialArgs.theme = "light";
    };

    systemd.services.activateDesiredSystemTheme = lib.mkIf isScheduled {
      description = "Activate the desired system theme based on the sun's position";
      serviceConfig = {
        ExecStart = "/run/current-system/sw/bin/${hostname}-theme";
        Type = "oneshot";
      };
    };

    systemd.timers.activateDesiredSystemThemeOnSchedule = lib.mkIf isScheduled {
      description = "Timer to trigger the automatic system theme script";
      wantedBy = [ "timers.target" ];
      timerConfig = {
        Unit = "activateDesiredSystemTheme.service";
        OnBootSec = "0";
        OnCalendar = "*:0/15";
        AccuracySec = "30s";
      };
    };
  };
}
