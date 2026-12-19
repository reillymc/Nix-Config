{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  mynixos = {
    configDir = "/home/admin/Projects/Nix-Config";

    state = {
      persist = {
        hideMounts = true;
      };
      directories = [
        "/home/admin"
        "/etc/ssh"
        "/var/lib/nixos"
        "/var/lib/systemd/timers"
        "/var/log"
        "/var/lib/tailscale"
        "/var/lib/fail2ban"
      ];
      files = [
        "/etc/machine-id"
        "/var/lib/systemd/random-seed"
      ];
    };
  };

  adminPubKey = "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPkPblEeCr5DCIv5jsE0bziuiV0z7V8Srr0Qs5H13K60 bedrock admin";

  # Single source for the static LAN configuration (initrd and stage 2).
  lan = {
    interface = "enp1s0";
    address = "192.168.1.100/24";
    gateway = "192.168.1.1";
  };
in
{
  imports = [
    ./hardware-configuration.nix
    ../../modules/nixos/default.nix
    ../../modules/nixos/common.nix
    ./secrets.nix
  ];

  # Bootloader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.systemd-boot.configurationLimit = 8;
  boot.loader.timeout = 1;
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # Headless LUKS unlock over SSH (systemd stage 1 is the only stage 1 since
  # NixOS 26.11). Port 2222 is LAN-only and must never be port-forwarded from
  # the router.
  boot.initrd.network.enable = true;
  boot.initrd.network.ssh = {
    enable = true;
    port = 2222;
    # Dedicated, intentionally non-secret initrd host key (see initrd-ssh/README.md).
    hostKeys = [ ./initrd-ssh/ssh_host_ed25519_key ];
    authorizedKeys = [ adminPubKey ];
  };
  boot.initrd.systemd.network.networks."10-lan" = {
    matchConfig.Name = lan.interface;
    address = [ lan.address ];
    routes = [ { Gateway = lan.gateway; } ];
  };

  # Networking
  networking.useNetworkd = true;
  networking.useDHCP = false;
  networking.tempAddresses = "disabled";
  # The default disables wait-online for boot speed. A server
  # needs the WAN up before tailscaled enrolls.
  systemd.network.wait-online.enable = lib.mkForce true;
  systemd.network.networks."10-lan" = {
    matchConfig.Name = lan.interface;
    address = [ lan.address ];
    routes = [ { Gateway = lan.gateway; } ];
  };
  networking.nameservers = [
    "127.0.0.1"
    "1.1.1.1"
  ];
  services.tailscale = {
    enable = true;
    authKeyFile = config.age.secrets."bedrock/tailscale-auth-key".path;
  };

  services.resolved.enable = false;
  services.unbound = {
    enable = true;
    settings.forward-zone = [
      {
        name = ".";
        forward-tls-upstream = true;
        forward-addr = [
          "1.1.1.1@853#cloudflare-dns.com"
          "1.0.0.1@853#cloudflare-dns.com"
        ];
      }
    ];
  };

  services.chrony = {
    enable = true;
    enableNTS = true;
    servers = [ "time.cloudflare.com" ];
  };

  # Hardening extras.
  nix.settings.allowed-users = [
    "root"
    "@wheel"
  ];
  security.auditd.enable = true;
  security.audit.rules = [
    "-w /etc/shadow -p wa -k identity"
    "-w /etc/sudoers -p wa -k scope"
    "-w /etc/ssh/sshd_config -p wa -k sshd"
    "-w /run/agenix -p wa -k secrets"
  ];

  services.smartd.enable = true;

  system.autoUpgrade = {
    enable = true;
    flake = "${config.mynixos.configDir}#${config.networking.hostName}";
    flags = [
      "--refresh"
      "--override-input"
      "secrets"
      "path:${config.users.users.admin.home}/Projects/Nix-Secrets"
      "--no-update-lock-file"
    ];
    dates = "Sun 04:00";
    allowReboot = false;
    randomizedDelaySec = "30min";
  };

  # LAN and tailnet only: no ports are open on the WAN interface, so any router
  # port-forward is refused by the host.
  networking.firewall = {
    enable = true;
    interfaces = {
      "${lan.interface}" = {
        allowedTCPPorts = [ 22 ];
      };
      "tailscale0" = {
        allowedTCPPorts = [ 22 ];
      };
    };
  };

  # Compressed RAM swap; no swap partition and no hibernation.
  zramSwap.enable = true;
  zramSwap.memoryPercent = 50;

  # Host hardening.
  security.protectKernelImage = true;
  boot.kernelParams = [
    "slab_nomerge"
    "init_on_alloc=1"
    "page_alloc.shuffle=1"
    "pti=on"
    "vsyscall=none"
    "debugfs=off"
    "oops=panic"
    "console=tty0"
  ];
  boot.blacklistedKernelModules = [
    "dccp"
    "sctp"
    "rds"
    "tipc"
    "cramfs"
    "freevxfs"
    "jffs2"
    "hfs"
    "hfsplus"
    "udf"
    "firewire-core"
    "thunderbolt"
    "bluetooth"
  ];
  boot.kernel.sysctl = {
    "vm.swappiness" = 10;
    "kernel.yama.ptrace_scope" = 2;
    "kernel.unprivileged_bpf_disabled" = 1;
    "kernel.kexec_load_disabled" = 1;
    "kernel.core_pattern" = "|/bin/false";
    "kernel.unprivileged_userfaultfd" = 0;
    "net.ipv4.conf.all.log_martians" = 1;
    "dev.tty.ldisc_autoload" = 0;
  };

  users = {
    groups.admin.gid = 1000;

    users.admin = {
      isNormalUser = true;
      uid = 1000;
      group = "admin";
      createHome = true;
      description = "Bedrock admin";
      hashedPasswordFile = config.age.secrets."bedrock/admin-password".path;
      extraGroups = [ "wheel" ];
      openssh.authorizedKeys.keys = [ adminPubKey ];
    };
  };

  services.openssh = {
    enable = true;
    settings.AllowUsers = [ "admin" ];
  };

  # The identity is the host key in /persist/etc/ssh, and the agenix module only
  # warns when it finds none, so a first boot with an empty /persist would
  # silently produce no secrets. Fail activation instead. (With
  # sysusers/userborn the module installs secrets from a systemd unit instead.)
  system.activationScripts.bedrock-agenix-guard =
    lib.mkIf (!(config.systemd.sysusers.enable || config.services.userborn.enable))
      {
        deps = [ "agenixInstall" ];
        text = ''
          if [ ! -s /run/agenix/bedrock/admin-password ]; then
            echo "bedrock: agenix decrypted no secrets; is /persist/etc/ssh/ssh_host_ed25519_key present?" >&2
            exit 1
          fi
        '';
      };

  environment.systemPackages = with pkgs; [
    inputs.agenix.packages.${pkgs.stdenv.hostPlatform.system}.default
    git
  ];

  inherit mynixos;

  system.stateVersion = "26.11";
}
