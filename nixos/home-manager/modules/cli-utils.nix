{ config, pkgs, ... }:

{
  # CLI Utilities
  home.packages = with pkgs; [
    unzip
    appimage-run

    # Terminal tools
    cmatrix
    ncdu
    rsync # File sync/copy (NixOS ships it via environment.defaultPackages; declared here so it survives upstream default changes)
    stow
    tldr
    tree
    tty-clock

    # GNU coreutils (system uses toybox; this provides the full GNU set)
    coreutils

    # GNU procps (system uses toybox's limited ps; Gear Lever's AppImage updater needs full ps/pkill)
    procps
  ];

  # bat - cat replacement with syntax highlighting
  programs.bat = {
    enable = true;
    config = {
      theme = "TwoDark";
    };
  };

  # btop - resource monitor
  programs.btop = {
    enable = true;
    settings = {
      color_theme = "Default";
      theme_background = false;
      truecolor = true;
      graph_symbol = "braille";
    };
  };

  # cava - audio visualizer
  programs.cava = {
    enable = true;
  };

  # fastfetch - system info tool
  programs.fastfetch = {
    enable = true;
  };

  # fzf - command-line fuzzy finder
  programs.fzf = {
    enable = true;
  };

  # lsd - ls replacement with icons
  programs.lsd = {
    enable = true;
    enableBashIntegration = true;
    settings = {
      sorting = {
        dir-grouping = "first";
      };
    };
  };

  # zoxide - smarter cd command
  programs.zoxide = {
    enable = true;
    enableBashIntegration = true;
  };

  # starship - shell prompt
  programs.starship = {
    enable = true;
    settings = builtins.fromTOML (builtins.readFile ./../config/starship/starship.toml);
  };

  # tldr - simplified man pages
  services.tldr-update = {
    enable = true;
    period = "weekly";
  };
}
