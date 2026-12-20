{
  config,
  lib,
  pkgs,
  ...
}:
{
  options = {
    mynixos.ios.enable = lib.mkEnableOption "iOS device support";
  };

  config = lib.mkIf config.mynixos.ios.enable {
    services.usbmuxd.enable = true;

    environment.systemPackages = with pkgs; [
      libimobiledevice
    ];
  };
}
