{ config, pkgs, ... }:

{
  # XDG Portal for Wayland apps
  xdg.portal = {
    enable = true;
    extraPortals = [ pkgs.xdg-desktop-portal-wlr ];
    config.common.default = "*";
  };

  # Flatpak support
  # First run: flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
  services.flatpak.enable = true;

  environment.sessionVariables = {
    XDG_DATA_DIRS = [
      "/var/lib/flatpak/exports/share"
      "/home/$USER/.local/share/flatpak/exports/share"
    ];
  };

  # AppImage support
  programs.appimage = {
    enable = true;
    binfmt = true;
  };

  # Local file sharing
  programs.localsend.enable = true;
  programs.localsend.openFirewall = true;

  # GNOME Keyring (secret storage for apps)
  services.gnome.gnome-keyring.enable = true;

  # Thunar file manager
  programs.thunar.enable = true;
  programs.thunar.plugins = with pkgs; [
    thunar-volman
    thunar-archive-plugin
  ];

  # Archive manager backing Thunar's "Extract here" / "Create archive" actions
  # (thunar-archive-plugin only ships wrappers for file-roller, engrampa or ark;
  # file-roller handles zip/tar/7z/rar via libarchive without extra CLI tools)
  environment.systemPackages = with pkgs; [
    file-roller
  ];
}
