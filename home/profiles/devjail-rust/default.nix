{ config, link, ... }:
let
    # Cargo and rustup in the home volume, not in the image's /usr/local.
    # Named once, as they go both into the session vars and into the snippet
    # every shell re-sources below.
    rustHomes = {
        CARGO_HOME = "${config.home.homeDirectory}/.cargo";
        RUSTUP_HOME = "${config.home.homeDirectory}/.rustup";
    };
in
{
    imports = [
        ../container
        ../../modules/claude.nix
    ];

    claude.settingsFile = link "config/claude/devjail/settings.json";
    claude.instructionsFile = link "config/claude/devjail/CLAUDE.md";

    home.sessionVariables = rustHomes;
    # The MCR Rust image's /etc/bash.bashrc sets both back to /usr/local in
    # every interactive shell, and the session vars load only in the first, so
    # a second shell (`bash`, nvim's :terminal) re-fetched the toolchain into
    # the container. config/bashrc sources bashrc.d after it, in every shell.
    xdg.configFile."bashrc.d/rust-homes.sh".text = ''
        # From the devjail-rust profile: cargo and rustup in the home volume.
        export CARGO_HOME="${rustHomes.CARGO_HOME}"
        export RUSTUP_HOME="${rustHomes.RUSTUP_HOME}"
    '';
    # After the rest of PATH: where cargo install puts its programs.
    home.sessionPath = [ "${config.home.homeDirectory}/.cargo/bin" ];
}
