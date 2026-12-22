# The launcher, `devjail`, as a package. writeShellApplication runs shellcheck
# at the build and puts its tools on PATH ahead of the host's. podman and nix
# stay the host's own: podman's rootless setup (subuids, storage) belongs to
# the host, and the image must be built by the nix that owns the host's store.
{
    writeShellApplication,
    coreutils,
    e2fsprogs,
    findutils,
    git,
    gnugrep,
    gnused,
    jq,
    less,
}:
writeShellApplication {
    name = "devjail";
    runtimeInputs = [
        coreutils
        # lsattr, for the immutable flag on .git/config.
        e2fsprogs
        findutils
        git
        gnugrep
        gnused
        jq
        less
    ];
    # The script's commands for the box are in single quotes on purpose, so
    # they expand in the box. Its own file-wide directive doesn't reach here,
    # as writeShellApplication puts its `set` line before the script.
    excludeShellChecks = [ "SC2016" ];
    # `devjail init bash` prints host-shell.bash from the store: its path in
    # place of the placeholder, so the package carries the guard and no
    # module has to install it.
    text = builtins.replaceStrings [ "@hostShellFile@" ] [ "${./host-shell.bash}" ] (
        builtins.readFile ./launcher.sh
    );
}
