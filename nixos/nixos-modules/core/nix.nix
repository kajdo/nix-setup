{ config, pkgs, ... }:

{
  # Nix settings for development
  nix.settings.experimental-features = [ "nix-command" "flakes" ];
  nix.settings.download-buffer-size = 1048576000;

  # Numtide binary cache for inputs.llm-agents.nix (pi, hermes-agent, ...).
  # Needed because a flake input's own nixConfig is ignored, so without this the
  # agents would be compiled from source (hermes-agent = uv2nix + Python 3.14 env
  # + nodejs for the TUI -> hours of build time and many GB on disk).
  nix.settings.extra-substituters = [ "https://cache.numtide.com" ];
  nix.settings.extra-trusted-public-keys = [
    "niks3.numtide.com-1:DTx8wZduET09hRmMtKdQDxNNthLQETkc/yaX7M4qK0g="
  ];

  # Allow unfree packages
  nixpkgs.config.allowUnfree = true;

  # NixOS release version for stateful data
  # Before changing, read: man configuration.nix or https://nixos.org/nixos/options.html
  system.stateVersion = "24.11";
}
