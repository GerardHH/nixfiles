{
    dotfilesDir,
    username,
    ...
}:
{
    # A config file or directory of this repository, as the path inside the
    # flake: Home Manager copies it to the store and links it from there. So
    # every profile, boxes too, runs only what a switch activated, not what an
    # agent wrote in the checkout since. See "The host: config on a switch only"
    # in docs/devjail.md.
    _module.args.link = repository_path: ../. + "/${repository_path}";

    home.username = username;
    home.homeDirectory = "/home/${username}";
    home.stateVersion = "26.05";
    home.sessionPath = [ "${dotfilesDir}/bin" ];

    # Both targets are plain Ubuntu rather than NixOS. Fixes glibc locale
    # warnings and puts Home Manager's data dirs on XDG_DATA_DIRS.
    targets.genericLinux.enable = true;

    xdg.enable = true;
}
