{ ... }:
{
    imports = [
        ../personal
        ./artifactory.nix
        ./secrets.nix
        ./ssh.nix
    ];

    # Work checkouts never get a box: the box's agent is a personal Claude, and
    # work code may only go to work's Copilot ("Variants" in devjail/README.md).
    # Until the work box (step 8) has a variant of its own.
    devjail.refusePaths = [ "~/git/lely" ];
}
