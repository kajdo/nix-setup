# /etc/nixos/flake.nix
 {
    inputs = {
      nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
      home-manager = {
        # url = "github:nix-community/home-manager/release-25.05";
        url = "github:nix-community/home-manager/master";
        inputs.nixpkgs.follows = "nixpkgs";
      };
      llm-agents.url = "github:numtide/llm-agents.nix";
      # NOTE: windsurf.nvim / codeium-lsp disabled (server broken) - re-enable together with the overlay below
      # windsurf.url = "github:Exafunction/windsurf.nvim";
      # windsurf.inputs.nixpkgs.follows = "nixpkgs";
    };

   outputs = { self, nixpkgs, home-manager, ... } @inputs :
   let
     system = "x86_64-linux";
   in {

     nixosConfigurations = {
        nixos = nixpkgs.lib.nixosSystem {
          inherit system;

           modules = [
             # NOTE: disabled together with the windsurf flake input above
             # { nixpkgs.overlays = [
             #     (final: prev: {
             #       codeium-lsp = inputs.windsurf.packages.${prev.stdenv.hostPlatform.system}.codeium-lsp;
             #     })
             #   ];
             # }
            ./configuration.nix
            home-manager.nixosModules.home-manager
            {
              home-manager = {
                useGlobalPkgs = true;
                useUserPackages = true;
                users.kajdo = {
                  imports = [ (import ./home.nix) ];
                  _module.args.inputs = inputs;
                };
                backupFileExtension = "backup";
              };
            }
         ];

           specialArgs = { inherit inputs; };
        };
     };
   };
 }
