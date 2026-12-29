# A box's /nix as an image, for "To try" 8 in devjail/README.md: the profile's
# activation package and the nix from the same nixpkgs, with their store
# database, built by dockerTools. try-nix-image.sh builds it and mounts its
# /nix into a box (`--mount type=image,…,subpath=/nix,rw=true`), in place of a
# volume filled by the host.
#
# Evaluated with --impure, from the checkout as a git flake, so untracked files
# stay out as in a switch. The result is the script that streams the image to
# `podman load`; its imageName and imageTag (the hash of its config) evaluate
# without a build, so a launcher can tell an image is loaded already.
{
    # Absolute path of the nixfiles checkout.
    nixfilesDirectory,
    # The Home Manager configuration in it whose /nix this is.
    profile ? "container",
    # Text of one small extra path, to see how much of the image an update
    # brings anew; null for none.
    extraText ? null,
}:
let
    flake = builtins.getFlake "git+file://${nixfilesDirectory}";
    homeConfiguration = flake.homeConfigurations.${profile};
    inherit (homeConfiguration) pkgs;

    extraPaths = pkgs.lib.optional (extraText != null) (
        pkgs.writeTextDir "share/devjail-try/extra" extraText
    );
in
pkgs.dockerTools.streamLayeredImage {
    name = "devjail-try-nix";
    # nix's out alone: activate needs nix-env and nix-build, not its man pages
    # or headers. dockerTools also links these into the image's root, which
    # the box never sees, as only /nix is mounted.
    contents = [
        homeConfiguration.activationPackage
        pkgs.nix.out
    ]
    ++ extraPaths;
    # The store database, registered with the closure of contents, so nix in
    # the box knows the paths; made with the same nix as the box's, so their
    # schemas agree.
    includeNixDB = true;
    # Every file stays owned by root, dockerTools' default, so that the box
    # owns the store. Rootless podman keeps an image's root as the host's
    # user on disk, and keep-id shows that user as the box's uid. It doesn't
    # remap an image mounted with --mount type=image as it remaps the
    # container's own root: the first run (2026-12-19) built the files as uid
    # 1000, which podman kept as subuid 100999, and the box saw them as 999, so
    # it couldn't take the store's lock.
}
