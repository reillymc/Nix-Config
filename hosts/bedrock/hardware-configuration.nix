# Hardware and kernel settings for Bedrock (Dell OptiPlex 3050, UEFI).
# Runtime disk layout and UUID placeholders live in storage.nix.
{
  config,
  lib,
  ...
}:
{
  boot.initrd.availableKernelModules = [
    "ahci"
    "xhci_pci"
    "usb_storage"
    "usbhid"
    "sd_mod"
    # Realtek RTL8111/8168 NIC, required for stage-1 SSH LUKS unlock.
    "r8169"
  ];

  nixpkgs.hostPlatform = lib.mkDefault "x86_64-linux";
  hardware.cpu.intel.updateMicrocode = lib.mkDefault config.hardware.enableRedistributableFirmware;
}
