{
    config,
    lib,
    pkgs,
    ...
}:
{
    home.packages = [ pkgs.nix ];

    # A login shell reads .bash_profile, .bash_login or .profile, never
    # .bashrc. An image's home skeleton brings a .profile that reads it, but
    # the box's home is a fresh volume, so without this a login shell starts
    # with neither the profile's PATH nor the user's settings. Left to
    # Home Manager when its own programs.bash writes a .bash_profile; both
    # would claim the file.
    home.file.".bash_profile" = lib.mkIf (!config.programs.bash.enable) {
        text = ''
            # From the devjail Home Manager module: a login shell in a box
            # reads .bashrc, as an interactive one does.
            if [ -f "$HOME/.bashrc" ]; then
                . "$HOME/.bashrc"
            fi
        '';
    };
}
