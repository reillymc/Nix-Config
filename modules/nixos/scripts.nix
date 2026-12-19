{
  config,
  lib,
  pkgs,
  hostname,
  ...
}:
let
  schedule = config.mynixos.theme.schedule;
  isScheduled = schedule.active;

  coord =
    value: positive: negative:
    "${toString (if value < 0 then -value else value)}${if value >= 0 then positive else negative}";

  stateFile = "/run/${hostname}-theme-solar";

  determineTheme = ''
    determine_solar_theme() {
      ${
        if isScheduled then
          ''
            local status=0
            sunwait poll "${schedule.twilight}" "${coord config.location.latitude "N" "S"}" "${
              coord config.location.longitude "E" "W"
            }" >/dev/null || status=$?

            case "$status" in
              2) echo light ;;
              3) echo dark ;;
              *) echo "sunwait poll failed (exit $status)" >&2; return 1 ;;
            esac
          ''
        else
          ''
            # No theme schedule on this host; dark is the only theme.
            echo dark
          ''
      }
    }

    determine_theme() {
      local requested_theme="''${1:-}"

      if [[ "$requested_theme" == light || "$requested_theme" == dark ]]; then
        echo "$requested_theme"
        return
      fi

      determine_solar_theme
    }

    record_solar_theme() {
      printf '%s\n' "$1" > ${stateFile}
    }
  '';

  switchCommand =
    if isScheduled then
      ''
        theme=$(determine_theme "''${2:-}")
        solar_theme=$(determine_solar_theme)

        if [[ "$theme" == light ]]; then
          nixos-rebuild "$action" \
            --flake ${config.mynixos.configDir}#${hostname} \
            --override-input secrets "path:$secrets_dir" \
            --no-update-lock-file \
            --specialisation light
        else
          nixos-rebuild "$action" \
            --flake ${config.mynixos.configDir}#${hostname} \
            --override-input secrets "path:$secrets_dir" \
            --no-update-lock-file
        fi

        record_solar_theme "$solar_theme"
      ''
    else
      ''
        if [[ -n "''${2:-}" ]]; then
          echo "This host has no theme schedule; omit the theme argument." >&2
          exit 1
        fi

        nixos-rebuild "$action" \
          --flake ${config.mynixos.configDir}#${hostname} \
          --override-input secrets "path:$secrets_dir" \
          --no-update-lock-file
      '';

  system-build = pkgs.writeShellApplication {
    name = "${hostname}-build";

    runtimeInputs = [
      pkgs.coreutils
      pkgs.glibc.bin
      pkgs.nixos-rebuild
    ]
    ++ lib.optionals isScheduled [ pkgs.sunwait ];

    text = ''
      set -euo pipefail

      if [[ "$EUID" -ne 0 ]]; then
        exec sudo "$0" "$@"
      fi

      ${determineTheme}

      secrets_user="''${SUDO_USER:-root}"
      secrets_home="$(getent passwd "$secrets_user" | cut -d: -f6 || true)"
      secrets_dir="$secrets_home/Projects/Nix-Secrets"

      if [[ -z "$secrets_home" || ! -d "$secrets_dir" ]]; then
        echo "error: no secrets clone for user '$secrets_user' (expected $secrets_dir)" >&2
        echo "clone it with: git clone git@github.com:reillymc/Nix-Secrets.git \"\$HOME/Projects/Nix-Secrets\"" >&2
        exit 1
      fi

      action="''${1:-test}"

      case "$action" in
        switch|test)
          ${switchCommand}
          ;;
        boot)
          if [[ -n "''${2:-}" ]]; then
            echo "boot does not support theme specialisations." >&2
            exit 1
          fi

          nixos-rebuild boot \
            --flake ${config.mynixos.configDir}#${hostname} \
            --override-input secrets "path:$secrets_dir" \
            --no-update-lock-file
          ;;
        *)
          echo "Usage: $0 [switch|test|boot] [light|dark]" >&2
          exit 1
          ;;
      esac
    '';
  };

  system-update = pkgs.writeShellApplication {
    name = "${hostname}-update";

    runtimeInputs = [
      pkgs.coreutils
      pkgs.nix
      pkgs.nvd
    ]
    ++ lib.optionals isScheduled [ pkgs.sunwait ];

    text = ''
      set -euo pipefail

      flake=${config.mynixos.configDir}
      host=${hostname}
      secrets_dir="$HOME/Projects/Nix-Secrets"

      ${determineTheme}

      if [[ ! -d "$secrets_dir" ]]; then
        echo "error: secrets clone not found at $secrets_dir" >&2
        echo "clone it with: git clone git@github.com:reillymc/Nix-Secrets.git \"\$HOME/Projects/Nix-Secrets\"" >&2
        exit 1
      fi

      nix flake update --flake "$flake" "$@"

      theme=$(determine_theme)

      rm -f "$flake/result"
      nix build "$flake#nixosConfigurations.$host.config.system.build.toplevel" \
        --out-link "$flake/result" \
        --override-input secrets "path:$secrets_dir" \
        --no-update-lock-file

      system="$flake/result"
      if [[ "$theme" == light ]]; then
        system="$flake/result/specialisation/light"
      fi

      current=$(readlink -f /run/current-system)
      new=$(readlink -f "$system")

      if [[ "$current" == "$new" ]]; then
        echo "System closure is already up to date"
        exit 0
      fi

      nvd diff "$current" "$new"

      echo
      echo "Run '${hostname}-build' to apply the update."
    '';
  };

  system-theme = pkgs.writeShellApplication {
    name = "${hostname}-theme";

    runtimeInputs = [
      pkgs.coreutils
    ]
    ++ lib.optionals isScheduled [ pkgs.sunwait ];

    text = ''
      set -euo pipefail

      if [[ "$EUID" -ne 0 ]]; then
        exec sudo "$0" "$@"
      fi

      ${determineTheme}

      requested_theme="''${1:-}"
      solar_theme=$(determine_solar_theme)

      if [[ -z "$requested_theme" ]]; then
        if [[ -r ${stateFile} && "$(<${stateFile})" == "$solar_theme" ]]; then
          exit 0
        fi
        theme="$solar_theme"
      else
        theme=$(determine_theme "$requested_theme")
      fi

      case "$theme" in
        light)
          system="/nix/var/nix/profiles/system/specialisation/light"
          ;;
        dark)
          system="/nix/var/nix/profiles/system"
          ;;
        *)
          echo "Invalid theme: $theme" >&2
          exit 1
          ;;
      esac

      if [[ "$(readlink -f /run/current-system)" == "$(readlink -f "$system")" ]]; then
        record_solar_theme "$solar_theme"
        exit 0
      fi

      "$system/bin/switch-to-configuration" switch
      record_solar_theme "$solar_theme"
    '';
  };

  system-clean = pkgs.writeShellApplication {
    name = "${hostname}-clean";

    runtimeInputs = [
      pkgs.nix
    ];

    text = ''
      set -euo pipefail

      sudo nix-collect-garbage --delete-older-than 30d
      nix-collect-garbage --delete-older-than 30d
      nix store optimise
    '';
  };

in
{
  environment.systemPackages = [
    system-clean
    system-build
    system-update
  ]
  ++ lib.optionals isScheduled [ system-theme ];
}
