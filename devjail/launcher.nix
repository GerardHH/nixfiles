# The launcher, `devjail`, as a package: the Python of launcher/, linted and
# type-checked at the build. podman and nix stay the host's own: podman's
# rootless setup (subuids, storage) belongs to the host, and the image must be
# built by the nix that owns the host's store.
{
    lib,
    stdenvNoCC,
    coreutils,
    e2fsprogs,
    git,
    less,
    mypy,
    python3,
    ruff,
}:
let
    # What the launcher runs besides the host's own programs.
    tools = [
        (lib.getExe' coreutils "du")
        (lib.getExe' coreutils "rm")
        # For the immutable flag on .git/config.
        (lib.getExe' e2fsprogs "chattr")
        (lib.getExe' e2fsprogs "lsattr")
        (lib.getExe git)
        (lib.getExe less)
    ];
in
stdenvNoCC.mkDerivation {
    name = "devjail";
    # Only what the package is made of, so a change to a test or the README
    # doesn't build it again.
    src = lib.fileset.toSource {
        root = ./.;
        fileset = lib.fileset.unions [
            ./host-shell.bash
            ./launcher
            ./pyproject.toml
        ];
    };
    nativeBuildInputs = [ python3 ];
    nativeCheckInputs = [
        mypy
        ruff
    ];
    dontConfigure = true;
    dontBuild = true;

    # A mistake stops the switch, not a box. With the settings of
    # pyproject.toml; the caches would only be thrown away.
    doCheck = true;
    checkPhase = ''
        runHook preCheck
        ruff check --no-cache launcher
        mypy --cache-dir=/dev/null launcher
        runHook postCheck
    '';

    # As in the source: host-shell.bash in the folder above the modules, where
    # `devjail init bash` finds it. The tools go in a folder beside them that
    # the launcher puts on its PATH (use_packaged_tools in main.py). Not with
    # a wrapper: the popup starts devjail.py itself, and would miss it.
    installPhase = ''
        runHook preInstall
        package_folder="$out/lib/devjail"
        mkdir --parents "$package_folder/tools" "$out/bin"
        cp --recursive launcher host-shell.bash "$package_folder"
        ln --symbolic ${lib.escapeShellArgs tools} "$package_folder/tools"

        # The package's own Python, with the options of the first line kept.
        substituteInPlace "$package_folder/launcher/devjail.py" \
            --replace-fail '#!/usr/bin/env -S python3 ' '#!${python3.interpreter} '
        # Compiled here, as the launcher never saves compiled modules (-B) and
        # couldn't in the store. Unchecked: nix sets every file's time to 1970,
        # so Python would take the compiled ones for outdated.
        python3 -I -m compileall -q --invalidation-mode unchecked-hash "$package_folder/launcher"

        ln --symbolic "$package_folder/launcher/devjail.py" "$out/bin/devjail"
        runHook postInstall
    '';

    meta = {
        description = "Runs a project's box, and pushes from it with the host's keys";
        mainProgram = "devjail";
    };
}
