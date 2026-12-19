{
    homeConfiguration,
}:
let
    inherit (homeConfiguration) pkgs activationPackage;
    inherit (homeConfiguration.config) home;

    nix = pkgs.nix.out;
in
pkgs.dockerTools.streamLayeredImage {
    name = "devjail-nix";
    contents = [
        activationPackage
        nix
    ];
    includeNixDB = true;
    config.Labels = {
        "devjail.user" = home.username;
        "devjail.home" = home.homeDirectory;
        "devjail.activation-package" = "${activationPackage}";
        "devjail.nix" = "${nix}";
    };
}
