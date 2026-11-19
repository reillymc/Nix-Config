{
  inputs,
  pkgs,
  config,
  secrets,
  ...
}:
let
  metrics = import ../../lib/metrics.nix {
    lib = pkgs.lib;
    inherit pkgs;
  };

  mynixos = {
    steam.enable = true;
    hyprland.enable = true;
    online-accounts.enable = true;
    kdeconnect.enable = true;
    nautilus.enable = true;
    spotify = {
      enable = true;
      adblock.enable = true;
    };
    hardware.logitech = {
      enable = true;
      device.mx4.enable = true;
    };
    via.enable = true;
    utilities.iosSideloaderEnv.enable = true;
    microvm = {
      host.externalInterface = "wlp11s0";
      vms.mist = {
        hostConfig = ../mist/configuration.nix;
        mem = 14336;
        vcpu = 4;
        vsockCid = 5;
        identity.file = secrets.guests.mist.age-identity;
        shares = [
          {
            tag = "workspace";
            source = "/home/reilly/Projects";
            mountPoint = "/home/dev/Projects";
          }
        ];
        volumes = [
          {
            mountPoint = "/var";
            image = "var.img";
            size = 73728; # 72 GiB
          }
        ];
        limits = {
          memoryMax = "18G";
          ioWeight = 25;
          cpuWeight = 30;
          nice = 10;
        };
      };
    };
    ly.enable = true;
    theme.schedule.enable = true;
    healthchecks = {
      enable = true;
      baseUrl = "https://healthchecks.homelab.reillymc.com/ping";
      pingKeyFile = "/run/agenix/healthchecks/ping-key";
      checks = [
        "nix-gc"
        "fwupd-refresh"
        "fstrim"
        {
          slug = "disk";
          command = metrics.disk { };
          timer = "*-*-* 09:00:00";
        }
        {
          slug = "failed-units";
          command = metrics.failedUnits;
        }
        {
          slug = "temp";
          command = metrics.temperature {
            sensors = [
              {
                name = "k10temp";
                max = 95;
              }
              {
                name = "amdgpu";
                max = 95;
              }
              {
                name = "nvme";
                max = 85;
              }
            ];
          };
        }
      ];
    };
    configDir = "/home/reilly/Projects/Nix-Config";

    # Unfree packages that need to be allowed
    unfreePackages = [
      "obsidian"
    ];
  };
in
{
  imports = [
    # Include the results of the hardware scan.
    ./hardware-configuration.nix
    ../../modules/nixos/default.nix
    ../../modules/nixos/common.nix
    ../../modules/nixos/microvm/vms.nix
    ./secrets.nix
  ];

  location = {
    latitude = 56;
    longitude = -3;
  };

  # Bootloader.
  boot.loader.systemd-boot.enable = true;
  boot.loader.efi.canTouchEfiVariables = true;
  boot.loader.systemd-boot.configurationLimit = 20;
  boot.kernelPackages = pkgs.linuxPackages_latest;
  boot.initrd.kernelModules = [ "amdgpu" ];
  boot.kernelParams = [
    "amd_pstate=guided"
    "amdgpu.gpu_recovery=1"
  ];
  boot.initrd.systemd.enable = true;
  boot.loader.timeout = 1;

  boot.initrd.luks.devices."luks-42d04de4-1b56-431b-b6e8-21277e8b3e94".device =
    "/dev/disk/by-uuid/42d04de4-1b56-431b-b6e8-21277e8b3e94";
  boot.initrd.luks.devices."luks-17f2f07a-3098-4667-9654-a27da215a484".allowDiscards = true;

  networking.networkmanager.enable = true;

  nix.settings = {
    max-jobs = 2;
    cores = 2;
  };

  boot.kernel.sysctl = {
    "vm.dirty_background_bytes" = 134217728;
    "vm.dirty_bytes" = 536870912;
    "vm.swappiness" = 100;
    "vm.page-cluster" = 0;
  };

  zramSwap = {
    enable = true;
    memoryPercent = 33;
    priority = 100;
    algorithm = "zstd";
  };

  systemd.services.iocost-enable = {
    description = "Enable iocost proportional IO control on NVMe devices";
    wantedBy = [ "multi-user.target" ];
    after = [ "systemd-udev-trigger.service" ];
    serviceConfig = {
      Type = "oneshot";
      RemainAfterExit = true;
    };
    script = ''
      if [ ! -w /sys/fs/cgroup/io.cost.qos ]; then
        echo "iocost: io.cost.qos unavailable, skipping" >&2
        exit 0
      fi

      for dev in /sys/block/nvme*n*; do
        [ -f "$dev/dev" ] || continue
        read -r majmin < "$dev/dev"
        echo "$majmin enable=1" > /sys/fs/cgroup/io.cost.qos
        echo "iocost: enabled $majmin"
      done
    '';
  };

  networking.nameservers = [
    "1.1.1.1"
    "1.0.0.1"
    "2606:4700:4700::1111"
    "2606:4700:4700::1001"
  ];
  # Use the servers above for all public lookups; modem/ISP DNS is only
  # consulted for the local search domains it advertises.
  services.resolved.settings.Resolve.Domains = [ "~." ];

  hardware.bluetooth.enable = true;
  hardware.i2c.enable = true;

  environment.sessionVariables.NIXOS_OZONE_WL = "1";

  environment.persistence.main = {
    persistentStoragePath = "/persist";
    hideMounts = true;
    directories = [
      "/etc/NetworkManager/system-connections"
      "/etc/ssh" # Retain keys used for agenix
      "/var/lib/bluetooth"
      "/var/lib/microvms"
      "/var/lib/flatpak"
      "/var/lib/lxc"
      "/var/lib/NetworkManager"
      "/var/lib/nixos"
      "/var/lib/systemd/rfkill"
      "/var/lib/systemd/timers"
      "/var/lib/tailscale"
      "/var/log"
    ];

    files = [
      "/etc/ly/save.txt" # Ly last uses session / user
      "/etc/machine-id"
      "/var/lib/systemd/random-seed"
    ];
  };

  security.polkit.enable = true;
  security.polkit.extraConfig = ''
    polkit.addRule(function(action, subject) {
      if (
        action.id == "org.freedesktop.login1.suspend" &&
        subject.user == "reilly"
      ) {
        return polkit.Result.YES;
      }
    });
  '';

  # Enable sound with pipewire.
  security.rtkit.enable = true;
  services.pipewire = {
    enable = true;
    alsa.enable = true;
    alsa.support32Bit = true;
    pulse.enable = true;
  };

  services.fwupd.enable = true;
  services.tailscale.enable = true;
  services.flatpak.enable = true;

  # Define a user account. Don't forget to set a password with ‘passwd’.
  users = {
    users = {
      reilly = {
        isNormalUser = true;
        createHome = true;
        hashedPasswordFile = config.age.secrets."reilly/password".path;
        description = "Reilly MacKenzie-Cree";
        extraGroups = [
          "networkmanager"
          "wheel"
        ];
      };
      guest = {
        isNormalUser = true;
        createHome = true;
        hashedPasswordFile = config.age.secrets."guest/password".path;
      };
    };
  };

  home-manager = {
    useGlobalPkgs = true;
    useUserPackages = true;
    extraSpecialArgs = {
      inherit inputs mynixos;
      theme = "dark"; # Base system theme; light is a specialisation
    };
    users = {
      "reilly" = {
        _module.args.secrets = secrets.users.reilly;
        imports = [ ./home/reilly.nix ];
      };
      "guest" = {
        _module.args.secrets = secrets.users.guest;
        imports = [ ./home/guest.nix ];
      };
    };
  };
  inherit mynixos;

  environment.systemPackages = with pkgs; [
    inputs.agenix.packages.${pkgs.stdenv.hostPlatform.system}.default
    bluez
    papers
    vlc
    pwvucontrol
    libnotify
    sshfs
    comma
    hunspellDicts.en_GB-large
    hunspellDicts.en_US-large
    hunspellDicts.en_AU-large
    nil
  ];

  services.logind.settings.Login.HandlePowerKey = "lock";

  services.udev.extraRules = ''
    # Disable wakeup for all USB devices
    ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", TEST=="power/wakeup", ATTR{power/wakeup}="disabled"

    # Re-enable NuPhy receiver
    ACTION=="add", SUBSYSTEM=="usb", ENV{DEVTYPE}=="usb_device", ATTR{idVendor}=="19f5", ATTR{idProduct}=="3247", TEST=="power/wakeup", ATTR{power/wakeup}="enabled"

    # Create stable symlinks for GPU cards so AQ_DRM_DEVICES can reference them
    # Integrated GPU (Granite Ridge) -> /dev/dri/amd-igpu
    KERNEL=="card*", KERNELS=="0000:0e:00.0", SUBSYSTEM=="drm", SUBSYSTEMS=="pci", SYMLINK+="dri/amd-igpu"
    # Discrete GPU (Navi 48) -> /dev/dri/amd-dgpu
    KERNEL=="card*", KERNELS=="0000:03:00.0", SUBSYSTEM=="drm", SUBSYSTEMS=="pci", SYMLINK+="dri/amd-dgpu"
  '';

  services.openssh = {
    enable = true;
    ports = [ 22 ];
    openFirewall = false;
    settings = {
      UseDns = true;
      X11Forwarding = false;
      PermitRootLogin = "no";
      PasswordAuthentication = false;
      KbdInteractiveAuthentication = false;
      AllowUsers = [ "reilly" ];
      MaxAuthTries = 3;
      PerSourcePenalties = "crash:3600s authfail:3600s max:86400s";
    };
  };

  programs.localsend.enable = true;
  programs.nix-index.enable = true;

  networking.firewall.checkReversePath = false; # Currently required for proton vpn to work

  # Allow ssh from the tailnet only
  networking.firewall.interfaces."tailscale0".allowedTCPPorts = [ 22 ];

  # Allow the dev-server ports forwarded by VS Code directly to host
  # to be reachable over the tailnet
  networking.firewall.interfaces."tailscale0".allowedTCPPortRanges = [
    {
      from = 3000;
      to = 3002;
    }
    {
      from = 8080;
      to = 8082;
    }
  ];

  # services.llama-cpp = {
  #   enable = true;
  #   package = pkgs.llama-cpp.override {
  #     cudaSupport = false;
  #     rocmSupport = true;
  #     metalSupport = false;
  #     blasSupport = true;
  #   };
  # };

  # This value determines the NixOS release from which the default
  # settings for stateful data, like file locations and database versions
  # on your system were taken. It‘s perfectly fine and recommended to leave
  # this value at the release version of the first install of this system.
  # Before changing this value read the documentation for this option
  # (e.g. man configuration.nix or on https://nixos.org/nixos/options.html).
  system.stateVersion = "25.05"; # Did you read the comment?
}
