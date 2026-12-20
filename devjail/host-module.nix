# The host's side of devjail as a Home Manager module: the launcher on PATH
# and its settings in ~/.config/devjail/settings.json. Separate from
# home-module.nix, which goes into a box's profile.
{
    config,
    lib,
    pkgs,
    ...
}:
let
    cfg = config.devjail;
in
{
    options.devjail = {
        enable = lib.mkEnableOption "the devjail launcher on the host";
        nixImage = lib.mkOption {
            type = lib.types.str;
            example = "/home/me/dotfiles#nix-image-rust";
            description = ''
                Flake installable of the /nix image every box gets, made with
                lib.mkNixImage. A string, not a store path: the launcher
                evaluates it at each start, so a change to the profile reaches
                the next box without a switch on the host.
            '';
        };
        defaultImage = lib.mkOption {
            type = lib.types.str;
            default = "docker.io/library/ubuntu:24.04";
            description = "Image for a project without .devcontainer/devcontainer.json.";
        };
        refusePaths = lib.mkOption {
            type = lib.types.listOf lib.types.str;
            default = [ ];
            example = [ "~/work" ];
            description = ''
                Checkouts at or below these paths never get a box, e.g. those
                whose code may not go to the box's agent. A leading ~ is the
                home directory.
            '';
        };
    };

    config = lib.mkIf cfg.enable {
        home.packages = [ (pkgs.callPackage ./launcher.nix { }) ];
        # Written by a switch only, never mounted into a box, so an agent in
        # one can't widen what it may reach ("Project settings" in README.md).
        xdg.configFile."devjail/settings.json".text = builtins.toJSON {
            inherit (cfg) nixImage defaultImage refusePaths;
        };
    };
}
