{
  pkgs,
  config,
  lib,
  ...
}:
let
  monitors = config.myhome.display.monitors;

  controls = lib.unique (map (m: m.control) monitors);

  controlPackages = {
    inherit (pkgs) brightnessctl ddcutil;
  };

  monitorRows = map (
    m:
    lib.concatStringsSep "\t" [
      m.output
      m.model
      m.control
      (toString m.exponent)
      (toString m.step)
    ]
  ) monitors;

  displayBrightness = pkgs.writeShellApplication {
    name = "displayBrightness";

    runtimeInputs = [
      pkgs.coreutils
      pkgs.gawk
      pkgs.jq
      pkgs.hyprland
      pkgs.util-linux
    ]
    ++ map (c: controlPackages.${c}) controls;

    text = ''
      set -euo pipefail

      MAX_TIME_STRING=${lib.escapeShellArg config.myhome.display.brightness.maxTime}
      MIN_TIME_STRING=${lib.escapeShellArg config.myhome.display.brightness.minTime}

      COOLDOWN_SECONDS=10
      STATE_FILE="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/displayBrightness.state"
      LOCK_FILE="''${XDG_RUNTIME_DIR:-/run/user/$(id -u)}/displayBrightness.lock"

      # ----------------------------
      # Monitor data from Nix
      # ----------------------------
      MONITORS=(
      ${lib.concatMapStringsSep "\n" (row: lib.escapeShellArg row) monitorRows}
      )

      # ----------------------------
      # Logging
      # ----------------------------
      log() {
        printf '[displayBrightness] %s\n' "$*" >&2
      }

      die() {
        log "ERROR: $*"
        exit 1
      }

      # ----------------------------
      # Time helpers
      # ----------------------------
      to_minutes() {
        local h=''${1%%:*}
        local m=''${1#*:}

        echo $((10#$h * 60 + 10#$m))
      }

      MAX_START=$(to_minutes "$MAX_TIME_STRING")
      MIN_START=$(to_minutes "$MIN_TIME_STRING")

      time_now_minutes() {
        local now

        printf -v now '%(%H:%M)T' -1
        to_minutes "$now"
      }

      is_daytime() {
        local now="$1"

        if (( MAX_START <= MIN_START )); then
          (( now >= MAX_START && now < MIN_START ))
        else
          (( now >= MAX_START || now < MIN_START ))
        fi
      }

      # ----------------------------
      # Auto mode logic
      # ----------------------------
      resolve_auto_action() {
        local now
        now=$(time_now_minutes)

        if is_daytime "$now"; then
          echo max
        else
          echo min
        fi
      }

      # ----------------------------
      # Cooldown
      # ----------------------------
      cooldown_check() {
        local now_ts last_ts last_mode delta

        now_ts=$(date +%s)

        [[ -f "$STATE_FILE" ]] || return 0

        read -r last_ts last_mode < "$STATE_FILE" || return 0
        [[ -n "$last_ts" ]] || return 0

        # Clock moved backwards (e.g. after resume); treat as not in cooldown.
        delta=$((now_ts - last_ts))
        (( delta < 0 )) && return 0

        # Cooldown expired; proceed.
        (( delta >= COOLDOWN_SECONDS )) && return 0

        # Within cooldown: skip only if a *different* transition is pending.
        # The same transition still runs so we re-read current brightness,
        # in case the user adjusted it manually in the meantime.
        [[ "$last_mode" == "$1" ]]
      }

      save_state() {
        local mode="$1"

        printf "%s %s\n" "$(date +%s)" "$mode" > "$STATE_FILE" 2>/dev/null || true
      }

      # ----------------------------
      # Focused monitor
      # ----------------------------
      get_focused_output() {
        hyprctl monitors -j 2>/dev/null \
          | jq -r '.[] | select(.focused) | .name' 2>/dev/null \
          | head -n1
      }

      monitor_index_for_output() {
        local wanted="$1"
        local output i

        for ((i = 0; i < ''${#MONITORS[@]}; i++)); do
          IFS=$'\t' read -r output _ <<< "''${MONITORS[$i]}"

          if [[ "$output" == "$wanted" ]]; then
            echo "$i"
            return 0
          fi
        done

        return 1
      }

      # ----------------------------
      # Curves
      # ----------------------------
      logical_to_physical() {
        local logical="$1"
        local exponent="$2"
        local physical

        (( logical <= 0 )) && {
          echo 0
          return
        }

        (( logical >= 100 )) && {
          echo 100
          return
        }

        physical=$(awk \
          -v v="$logical" \
          -v e="$exponent" \
          'BEGIN {
            printf "%.0f\n", ((v / 100) ^ e) * 100
          }'
        )

        # Avoid the 1% backlight trap
        if (( physical == 1 )); then
          physical=2
        fi

        echo "$physical"
      }

      physical_to_logical() {
        local physical="$1"
        local exponent="$2"

        (( physical <= 0 )) && {
          echo 0
          return
        }

        (( physical >= 100 )) && {
          echo 100
          return
        }

        awk \
          -v v="$physical" \
          -v e="$exponent" \
          'BEGIN {
            printf "%.0f\n", (v / 100) ^ (1 / e) * 100
          }'
      }

      # ----------------------------
      # Brightness backends
      # ----------------------------
      get_brightness() {
        local model="$1"
        local control="$2"
        local exponent="$3"
        local current max line physical

        case "$control" in
          brightnessctl)
            current=$(brightnessctl get 2>/dev/null) || return 1
            max=$(brightnessctl max 2>/dev/null) || return 1

            [[ "$max" -gt 0 ]] || return 1

            physical=$((current * 100 / max))
            ;;

          ddcutil)
            line=$(ddcutil --skip-ddc-checks --sleep-multiplier 0.5 getvcp 10 --model "$model" 2>/dev/null) || return 1

            [[ "$line" =~ current\ value[[:space:]]*=[[:space:]]*([0-9]+) ]] || return 1

            physical="''${BASH_REMATCH[1]}"
            ;;

          *)
            return 1
            ;;
        esac

        physical_to_logical "$physical" "$exponent"
      }

      set_brightness() {
        local model="$1"
        local control="$2"
        local exponent="$3"
        local value="$4"
        local physical

        physical=$(logical_to_physical "$value" "$exponent")

        case "$control" in
          brightnessctl)
            brightnessctl set "$physical%"
            ;;

          ddcutil)
            ddcutil --skip-ddc-checks --sleep-multiplier 0.5 setvcp 10 "$physical" \
              --model "$model" \
              >/dev/null 2>&1
            ;;

          *)
            return 1
            ;;
        esac
      }

      # ----------------------------
      # Per-monitor helpers
      # ----------------------------
      apply_to_monitor() {
        local i="$1"
        local action="$2"
        local output model control exponent step current target

        IFS=$'\t' read -r output model control exponent step <<< "''${MONITORS[$i]}"

        case "$action" in
          min)
            set_brightness "$model" "$control" "$exponent" 0
            return
            ;;

          max)
            set_brightness "$model" "$control" "$exponent" 100
            return
            ;;

          toggle)
            if ! current=$(get_brightness "$model" "$control" "$exponent"); then
              log "Skipping unavailable monitor: $output"
              return 1
            fi

            if (( current > 0 )); then
              target=0
            else
              target=100
            fi

            set_brightness "$model" "$control" "$exponent" "$target"
            return
            ;;
        esac

        if ! current=$(get_brightness "$model" "$control" "$exponent"); then
          log "Skipping unavailable monitor: $output"
          return 1
        fi

        case "$action" in
          increase)
            target=$((current + step))
            ;;
          decrease)
            target=$((current - step))
            ;;
          *)
            return 1
            ;;
        esac

        (( target > 100 )) && target=100
        (( target < 0 )) && target=0

        [[ "$target" != "$current" ]] || return 0

        set_brightness "$model" "$control" "$exponent" "$target"
      }

      apply_to_all() {
        local action="$1"
        local successes=0
        local i

        for ((i = 0; i < ''${#MONITORS[@]}; i++)); do
          if apply_to_monitor "$i" "$action"; then
            successes=$((successes + 1))
          fi
        done

        (( successes > 0 ))
      }

      report_brightness() {
        local i="$1"
        local model control exponent value

        IFS=$'\t' read -r _ model control exponent _ <<< "''${MONITORS[$i]}"

        if ! value=$(get_brightness "$model" "$control" "$exponent"); then
          if (( JSON )); then
            # Waybar expects JSON; report an empty label instead of failing.
            echo '{"text":""}'
            return 0
          fi

          return 1
        fi

        if (( JSON )); then
          printf '{"percentage":%s}\n' "$value"
        else
          echo "$value"
        fi
      }

      run_for_index() {
        local i="$1"
        local output

        if [[ "$ACTION" == "get" ]]; then
          report_brightness "$i"
          exit $?
        fi

        IFS=$'\t' read -r output _ <<< "''${MONITORS[$i]}"

        apply_to_monitor "$i" "$ACTION" || die "Failed to update $output"
      }

      # ----------------------------
      # Entry point
      # ----------------------------
      OUTPUT=""
      JSON=0
      ACTION=""

      while (( $# > 0 )); do
        case "$1" in
          --output | -o)
            [[ $# -ge 2 ]] || die "Missing value for $1"
            OUTPUT="$2"
            shift 2
            ;;

          --output=*)
            OUTPUT="''${1#*=}"
            shift
            ;;

          --json)
            JSON=1
            shift
            ;;

          -*)
            die "Unknown option: $1"
            ;;

          *)
            [[ -z "$ACTION" ]] || die "Unexpected argument: $1"
            ACTION="$1"
            shift
            ;;
        esac
      done

      [[ -n "$ACTION" ]] || die "Usage: displayBrightness [--output NAME] [--json] {auto|min|max|increase|decrease|toggle|get}"

      case "$ACTION" in
        auto | min | max | increase | decrease | toggle | get) ;;
        *) die "Unknown action: $ACTION" ;;
      esac

      # Serialize brightness mutations. Drop repeats that arrive while a
      # slow (DDC) update is still in flight instead of queueing them up.
      if [[ "$ACTION" != "get" ]]; then
        exec {lock_fd}>"$LOCK_FILE"

        if [[ "$ACTION" == "increase" || "$ACTION" == "decrease" ]]; then
          flock -n "$lock_fd" || exit 0
        else
          flock "$lock_fd"
        fi
      fi

      if [[ "$ACTION" == "auto" ]]; then
        ACTION=$(resolve_auto_action)
        cooldown_check "$ACTION" || exit 0

        if ! apply_to_all "$ACTION"; then
          die "Failed to update any monitor"
        fi

        save_state "$ACTION"
        exit 0
      fi

      if [[ -n "$OUTPUT" ]]; then
        index=$(monitor_index_for_output "$OUTPUT") || die "Unknown monitor output: $OUTPUT"
        run_for_index "$index"
      else
        focused=$(get_focused_output || true)
        index=""

        if [[ -n "$focused" ]]; then
          index=$(monitor_index_for_output "$focused" || true)
        fi

        if [[ -n "$index" ]]; then
          run_for_index "$index"
        elif [[ "$ACTION" == "get" ]]; then
          die "No focused monitor found"
        else
          log "Could not determine focused monitor; applying to all monitors"
          apply_to_all "$ACTION" || die "Failed to update any monitor"
        fi
      fi
    '';
  };
in
{
  options.myhome.display.brightness = lib.mkOption {
    type = lib.types.submodule {
      options = {
        maxTime = lib.mkOption {
          type = lib.types.strMatching "([01][0-9]|2[0-3]):[0-5][0-9]";
          description = "Time of day (HH:MM) when 'day' (max brightness) window starts.";
        };

        minTime = lib.mkOption {
          type = lib.types.strMatching "([01][0-9]|2[0-3]):[0-5][0-9]";
          description = "Time of day (HH:MM) when 'night' (min brightness) window starts.";
        };
      };
    };
    default = { };
    description = "Configuration for automatically adjusting monitor brightness on schedule.";
  };

  config = {
    systemd.user.services.displayBrightness = {
      Unit = {
        Description = "Display brightness helper";
        StartLimitIntervalSec = "30s";
        StartLimitBurst = 3;
      };
      Service = {
        ExecStart = "${displayBrightness}/bin/displayBrightness auto";
        Type = "oneshot";
        Restart = "on-failure";
        RestartSec = "10s";
        TimeoutStartSec = "60s";
      };
    };

    systemd.user.timers.displayBrightness = {
      Unit.Description = "timer for displayBrightness service";
      Timer = {
        Unit = "displayBrightness.service";
        OnCalendar = [
          "*-*-* ${config.myhome.display.brightness.maxTime}:00"
          "*-*-* ${config.myhome.display.brightness.minTime}:00"
        ];
        Persistent = true;
      };
      Install.WantedBy = [ "timers.target" ];
    };

    home.packages = [
      displayBrightness
    ];
  };
}
