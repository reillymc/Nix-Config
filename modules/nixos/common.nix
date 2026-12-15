{
  hostname,
  inputs,
  lib,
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

  nix.settings.experimental-features = [
    "nix-command"
    "flakes"
  ];
  nix.settings.auto-optimise-store = true;
  nix.gc = {
    automatic = true;
    dates = "weekly";
    options = "--delete-older-than 30d";
  };
  nix.nixPath = [ "nixpkgs=${inputs.nixpkgs}" ];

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
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (
        action.id == "org.freedesktop.login1.suspend" &&
        subject.local &&
        subject.active &&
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
