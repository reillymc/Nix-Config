# TODO: The REPLACE_* UUIDs are filled in from the disko-created OS disk after the
# first installation (see INSTALL.md). The install-only output uses disko.nix
# instead and intentionally does not include this module.
{
  config,
  lib,
  ...
}:
{
  assertions = [
    {
      assertion = !(lib.hasInfix "REPLACE_" config.boot.initrd.luks.devices."persist".device);
      message = "bedrock: replace REPLACE_PERSIST_LUKS_UUID in storage.nix before deploying.";
    }
    {
      assertion = !(lib.hasInfix "REPLACE_" config.fileSystems."/boot".device);
      message = "bedrock: replace REPLACE_BOOT_UUID in storage.nix before deploying.";
    }
  ];

  boot.initrd.luks.devices."persist" = {
    device = "/dev/disk/by-uuid/REPLACE_PERSIST_LUKS_UUID";
    allowDiscards = true;
  };

  fileSystems."/" = {
    device = "none";
    fsType = "tmpfs";
    options = [
      "defaults"
      "size=4G"
      "mode=755"
    ];
  };

  fileSystems."/persist" = {
    device = "/dev/mapper/persist";
    fsType = "ext4";
    neededForBoot = true;
  };

  fileSystems."/nix" = {
    device = "/persist/nix";
    fsType = "none";
    options = [ "bind" ];
    depends = [ "/persist" ];
  };

  fileSystems."/boot" = {
    device = "/dev/disk/by-uuid/REPLACE_BOOT_UUID";
    fsType = "vfat";
    options = [
      "fmask=0077"
      "dmask=0077"
    ];
  };
}
