{
    description = "A container per project for a coding agent and its user";

    inputs = {
        nixpkgs.url = "github:nixos/nixpkgs/nixos-26.05";
        home-manager = {
            url = "github:nix-community/home-manager/release-26.05";
            inputs.nixpkgs.follows = "nixpkgs";
        };
    };

    outputs =
        {
            self,
            nixpkgs,
            home-manager,
        }:
        let
            system = "x86_64-linux";
        in
        {
            homeModules.devjail = ./home-module.nix;
            # The host's side: the launcher and its settings.
            homeModules.host = ./host-module.nix;

            packages.${system}.devjail = nixpkgs.legacyPackages.${system}.callPackage ./launcher.nix { };

            lib.mkNixImage = import ./nix-image.nix;

            checks.${system} = import ./tests/checks.nix {
                pkgs = nixpkgs.legacyPackages.${system};
                inherit home-manager;
                devjail = self;
            };
        };
}
