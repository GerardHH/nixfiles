# The host's side of devjail as a Home Manager module: the launcher on PATH,
# its settings in ~/.config/devjail/settings.json, and the guard for git in
# host shells (`devjail init bash`) in Home Manager's bashrc. Separate from
# home-module.nix, which goes into a box's profile.
{
    config,
    lib,
    pkgs,
    ...
}:
let
    cfg = config.devjail;
    # One package for PATH and the bashrc line, so both run the same launcher.
    launcher = pkgs.callPackage ./launcher.nix { };
in
{
    options.devjail = {
        enable = lib.mkEnableOption "the devjail launcher on the host";
        enableBashIntegration = lib.mkOption {
            type = lib.types.bool;
            default = true;
            description = ''
                Loads devjail's guard for git into the bashrc Home Manager
                writes (programs.bash), after the prompt's own setup. It keeps
                the host's git in a checkout that has had a box from running
                what the box planted there. Without programs.bash, put
                `eval "$(devjail init bash)"` in ~/.bashrc by hand instead,
                after anything that sets PROMPT_COMMAND.
            '';
        };
        nixImage = lib.mkOption {
            type = lib.types.str;
            example = "/home/user/dotfiles#nix-image-rust";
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
        memoryLimit = lib.mkOption {
            type = lib.types.nullOr lib.types.str;
            default = null;
            example = "16g";
            description = ''
                Memory for each box, in podman's format, with no swap on top.
                Null: the host's memory, read at each start, but
                hostMemoryReserveGiB.
            '';
        };
        hostMemoryReserveGiB = lib.mkOption {
            type = lib.types.ints.unsigned;
            default = 6;
            description = ''
                What a box leaves the host when memoryLimit is null: room for
                the desktop, a browser and the terminals. Not kept free: what
                the host takes beyond it while a box is at its limit goes to
                swap.
            '';
        };
    };

    config = lib.mkIf cfg.enable {
        home.packages = [ launcher ];
        # Written by a switch only, never mounted into a box, so an agent in
        # one can't widen what it may reach ("Project settings" in README.md).
        xdg.configFile."devjail/settings.json".text = builtins.toJSON {
            inherit (cfg)
                nixImage
                defaultImage
                refusePaths
                memoryLimit
                hostMemoryReserveGiB
                ;
        };
        # mkAfter: after the prompt themes' own lines (oh-my-posh, starship),
        # as the guard must be the last entry of PROMPT_COMMAND. Without
        # effect where programs.bash is off, as nothing reads it then.
        programs.bash.initExtra = lib.mkIf cfg.enableBashIntegration (
            lib.mkAfter ''eval "$(${lib.getExe launcher} init bash)"''
        );
    };
}
