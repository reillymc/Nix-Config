{
  hostname,
  inputs,
  lib,
  pkgs,
  ...
}:
{
  networking.hostName = hostname;

  networking.nameservers = [
    "1.1.1.1"
    "1.0.0.1"
    "2606:4700:4700::1111"
    "2606:4700:4700::1001"
  ];
  # Use the servers above for all public lookups; modem/ISP DNS is only
  # consulted for the local search domains it advertises.
  services.resolved.settings.Resolve.Domains = [ "~." ];

  age.identityPaths = lib.mkAfter [
    "/persist/etc/ssh/ssh_host_ed25519_key"
    "/persist/etc/ssh/ssh_host_rsa_key"
  ];

  hardware.enableRedistributableFirmware = true;
  systemd.network.wait-online.enable = false;
  time.timeZone = "Europe/London";
  users.mutableUsers = false;
  users.allowNoPasswordLogin = lib.mkDefault false;

  # Shared OpenSSH hardening; hosts set AllowUsers/ports/UseDns as needed.
  services.openssh = {
    openFirewall = lib.mkDefault false;
    settings = {
      X11Forwarding = lib.mkDefault false;
      PermitRootLogin = lib.mkDefault "no";
      PasswordAuthentication = lib.mkDefault false;
      KbdInteractiveAuthentication = lib.mkDefault false;
      MaxAuthTries = lib.mkDefault 3;
      PerSourcePenalties = lib.mkDefault "crash:3600s authfail:3600s max:86400s";
    };
  };

  # Conservative host hardening defaults.
  security.sudo.execWheelOnly = lib.mkDefault true;
  services.fail2ban = {
    enable = lib.mkDefault true;
    maxretry = 5;
    bantime = "1h";
  };
  boot.kernel.sysctl = {
    "kernel.kptr_restrict" = lib.mkOverride 500 2;
    "kernel.dmesg_restrict" = lib.mkOverride 500 1;
    "net.core.bpf_jit_harden" = lib.mkOverride 500 2;
    "net.ipv4.tcp_syncookies" = lib.mkOverride 500 1;
    "net.ipv4.conf.all.accept_redirects" = lib.mkOverride 500 0;
    "net.ipv4.conf.all.send_redirects" = lib.mkOverride 500 0;
  };

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  nix.settings.allowed-users = [
    "root"
    "@wheel"
  ];
  nix.settings.auto-optimise-store = true;
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };
  nix.nixPath = [ "nixpkgs=${inputs.nixpkgs}" ];

  systemd.services.nix-store-verify = {
    description = "Verify the integrity of the Nix store";
    path = [ pkgs.nix ];
    unitConfig.ConditionACPower = true;
    serviceConfig = {
      Type = "oneshot";
      Nice = 19;
      IOSchedulingClass = "idle";
    };
    script = "nix store verify --all";
  };
  systemd.timers.nix-store-verify = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "monthly";
      Persistent = true;
      RandomizedDelaySec = "1h";
    };
  };

  systemd.services.vulnix-scan = {
    description = "Scan the system closure for known vulnerabilities";
    path = [
      pkgs.nix
      pkgs.vulnix
    ];
    unitConfig.ConditionACPower = true;
    serviceConfig = {
      Type = "oneshot";
      Nice = 19;
      IOSchedulingClass = "idle";
    };
    script = "vulnix --system";
  };
  systemd.timers.vulnix-scan = {
    wantedBy = [ "timers.target" ];
    timerConfig = {
      OnCalendar = "weekly";
      Persistent = true;
      RandomizedDelaySec = "1h";
    };
  };

  # Select internationalisation properties.
  i18n.defaultLocale = "en_GB.UTF-8";
  i18n.extraLocaleSettings = {
    LC_ADDRESS = "en_GB.UTF-8";
    LC_IDENTIFICATION = "en_GB.UTF-8";
    LC_MEASUREMENT = "en_GB.UTF-8";
    LC_MONETARY = "en_GB.UTF-8";
    LC_NAME = "en_GB.UTF-8";
    LC_NUMERIC = "en_GB.UTF-8";
    LC_PAPER = "en_GB.UTF-8";
    LC_TELEPHONE = "en_GB.UTF-8";
    LC_TIME = "en_GB.UTF-8";
  };
  i18n.inputMethod.enable = false;

  security.sudo.extraConfig = ''
    Defaults lecture = never
  '';

  security.polkit.enable = true;
  # Allow non-interactive suspend over SSH (e.g. quick command from phone)
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (
        (
          action.id == "org.freedesktop.login1.suspend" ||
          action.id == "org.freedesktop.login1.suspend-multiple-sessions"
        ) &&
        subject.isInGroup("wheel")
      ) {
        return polkit.Result.YES;
      }
    });
  '';

  # Prevent heavy nix builds starving desktop/user resources,
  # keeping the system usable.
  systemd.services.nix-daemon.serviceConfig = {
    Nice = 10;
    IOWeight = 20;
  };
}
