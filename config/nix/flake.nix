{
  description = "awea home-manager configuration";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    home-manager = {
      url = "github:nix-community/home-manager";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Renux, the Rex client of both hosts (renux.nix), and the Ghostty that its build needs.
    # To follow Rex: set the renux rev, set renux-ghostty to the Ghostty URL in the
    # flake.nix of that rev, run `nix flake lock`, then fix the patches of renux/patches
    # that `bats renux/test/` shows. The api_revision of the new rev must be at most the top
    # revision of each Rex server (`rex server status` on both hosts).
    renux = {
      url = "github:zenodea/renux/4295bfc6e38ec12861c907bd63ac80559207bf92";
      flake = false;
    };
    renux-ghostty = {
      url = "github:ghostty-org/ghostty/e95bed63330cc921f3cf2fe3d14e024396b09d43";
      flake = false;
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
      # Renux with our patches: `nix build ./config/nix#renux`. home.nix installs it.
      renux = system: nixpkgs.legacyPackages.${system}.callPackage ./renux.nix {
        src = inputs.renux;
        ghostty = inputs.renux-ghostty;
        patchesDir = ../../renux/patches;
      };
    in {
      packages = nixpkgs.lib.genAttrs [ "x86_64-linux" "aarch64-darwin" ] (system: {
        renux = renux system;
      });

      # scripts/programs/nix-home-manager picks one from `uname`.
      homeConfigurations."awea" = mkHome "x86_64-linux";
      homeConfigurations."awea@mac" = mkHome "aarch64-darwin";
    };
}
