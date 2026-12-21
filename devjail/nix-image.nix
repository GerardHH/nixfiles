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
    # Dated when the stream script runs, instead of 1970 used as default.
    created = "now";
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
