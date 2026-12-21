{ config, link, ... }:
{
    imports = [
        ../container
        ../../modules/claude.nix
    ];

    claude.settingsFile = link "config/claude/devjail/settings.json";
    claude.instructionsFile = link "config/claude/devjail/CLAUDE.md";

    # Cargo and rustup in the home volume, not in the image's /usr/local.
    home.sessionVariables = {
        CARGO_HOME = "${config.home.homeDirectory}/.cargo";
        RUSTUP_HOME = "${config.home.homeDirectory}/.rustup";
    };
    # After the rest of PATH: where cargo install puts its programs.
    home.sessionPath = [ "${config.home.homeDirectory}/.cargo/bin" ];
}
