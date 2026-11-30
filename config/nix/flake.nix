{
  description = "awea home-manager configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Add extra flake inputs here, e.g.:
    # claude-tmux.url = "github:nielsgroen/claude-tmux";
  };

  outputs = { nixpkgs, home-manager, ... }@inputs:
    let
      mkHome = system: home-manager.lib.homeManagerConfiguration {
        pkgs = nixpkgs.legacyPackages.${system};

        # Makes every flake input above available inside ./home.nix as `inputs`
        extraSpecialArgs = { inherit inputs; };

        modules = [ ./home.nix ];
      };
    in {
      # scripts/programs/nix-home-manager picks one from `uname`.
      homeConfigurations."awea" = mkHome "x86_64-linux";
      homeConfigurations."awea@mac" = mkHome "aarch64-darwin";
    };
}
