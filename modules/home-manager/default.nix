{
  imports = [
    ./audio
    ./development
    ./display
    ./healthchecks.nix
    ./hyprland
    ./notify.nix
    ./online-accounts
    ./steam.nix
    ./unfree-packages.nix
    ./firefox
    ./state
    ./utilities
  ];

  config = {
    # Let Home Manager install and manage itself.
    programs.home-manager.enable = true;

    xdg.userDirs = {
      setSessionVariables = true;
      enable = true;
      createDirectories = true;
    };

    myhome.state.directories = [
      {
        directory = ".local/state/nix";
        backup.enable = false;
      }
    ];
  };
}
