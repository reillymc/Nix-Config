# Install-only disk layout for nixos-anywhere.
#
# Only the OS disk is declared here. The separate media/data disk is
# intentionally absent: disko must never format it.
{ config, ... }:
{
  fileSystems."/persist".neededForBoot = true;
  fileSystems."/nix".neededForBoot = true;
  fileSystems."/nix".depends = [ "/persist" ];

  disko.devices = {
    disk.os = {
      type = "disk";
      device = "/dev/disk/by-id/ata-LITEON_CV3-CE128-11_SATA_128GB_TW09K30XLOH0078V00TY";
      content = {
        type = "gpt";
        partitions = {
          ESP = {
            size = "1G";
            type = "EF00";
            content = {
              type = "filesystem";
              format = "vfat";
              mountpoint = "/boot";
              mountOptions = [
                "fmask=0077"
                "dmask=0077"
              ];
            };
          };
          persist = {
            size = "100%";
            content = {
              type = "luks";
              name = "persist";
              settings.allowDiscards = true;
              content = {
                type = "filesystem";
                format = "ext4";
                mountpoint = "/persist";
                # /nix is a bind mount from /persist/nix (the runtime tmpfs
                # root keeps the store on the encrypted volume).
                postMountHook = "mkdir -p ${config.disko.rootMountPoint}/persist/nix";
              };
            };
          };
        };
      };
    };

    nodev."/" = {
      fsType = "tmpfs";
      mountOptions = [
        "size=4G"
        "mode=755"
      ];
    };

    nodev."/nix" = {
      fsType = "none";
      device = "/persist/nix";
      mountOptions = [ "bind" ];
    };
  };
}
