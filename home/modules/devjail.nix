# The devjail launcher on the host (devjail/README.md, "The launcher"). Every
# box gets the devjail-rust profile's /nix image for now, evaluated from the
# checkout at each start, like a host switch: so a change to that profile
# reaches the next box without a switch here.
{
    devjail,
    dotfilesDir,
    ...
}:
{
    imports = [ devjail.homeModules.host ];

    devjail = {
        enable = true;
        nixImage = "${dotfilesDir}#nix-image-devjail-rust";
    };
}
