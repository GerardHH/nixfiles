{
    pkgs,
    home-manager,
    devjail,
}:
let
    testUser = "devjail-test";
    mkTestHome =
        extraModules:
        home-manager.lib.homeManagerConfiguration {
            inherit pkgs;
            modules = [
                devjail.homeModules.devjail
                {
                    home.username = testUser;
                    home.homeDirectory = "/home/${testUser}";
                    home.stateVersion = "26.05";
                }
            ]
            ++ extraModules;
        };
    plainHome = mkTestHome [ ];
    bashHome = mkTestHome [ { programs.bash.enable = true; } ];

    image = devjail.lib.mkNixImage { homeConfiguration = plainHome; };
in
{
    home-module =
        pkgs.runCommand "devjail-home-module-check"
            {
                plainGeneration = plainHome.activationPackage;
                bashGeneration = bashHome.activationPackage;
                imageNix = pkgs.nix.out;
            }
            ''
                fail() {
                    printf 'FAIL %s\n' "$1" >&2
                    exit 1
                }
                bash_profile="$plainGeneration/home-files/.bash_profile"
                grep --quiet 'devjail' "$bash_profile" ||
                    fail ".bash_profile isn't the module's: $bash_profile"
                grep --quiet '\.bashrc' "$bash_profile" ||
                    fail ".bash_profile doesn't read .bashrc"
                test -f "$plainGeneration/home-path/etc/profile.d/nix.sh" ||
                    fail "the profile has no nix.sh, so a box's .bashrc can't find its programs"
                profile_nix="$(readlink --canonicalize "$plainGeneration/home-path/bin/nix")"
                image_nix="$(readlink --canonicalize "$imageNix/bin/nix")"
                test "$profile_nix" = "$image_nix" ||
                    fail "the profile's nix ($profile_nix) isn't the image's ($image_nix): the box would hold two"
                if grep --quiet 'devjail' "$bashGeneration/home-files/.bash_profile"; then
                    fail "with programs.bash, the .bash_profile is still the module's"
                fi
                touch "$out"
            '';

    # The host's side of the planted-repository defence: host-shell.bash and
    # the launcher's scan, against a canary (tests/host-shell-test.sh says
    # what it checks). Needs no podman, so it runs here; the same through a
    # real box waits for the launcher's own test on the host. bashInteractive,
    # as the test also runs a real interactive bash; ../. is the devjail
    # folder, with host-shell.bash and launcher.sh.
    host-shell =
        pkgs.runCommand "devjail-host-shell-check"
            {
                nativeBuildInputs = [
                    pkgs.bashInteractive
                    pkgs.git
                ];
            }
            ''
                bash ${./host-shell-test.sh} ${../.}
                touch "$out"
            '';

    # devjail push against a bare repository as the remote, and what a box
    # can plant in the checkout's .git (tests/push-test.sh says what it
    # checks). Needs no tmux or network; the popup itself is tried on the
    # host. ../. is the devjail folder, with launcher.sh and host-shell.bash.
    push =
        pkgs.runCommand "devjail-push-check"
            {
                nativeBuildInputs = [
                    pkgs.git
                    pkgs.less
                ];
            }
            ''
                bash ${./push-test.sh} ${../.}
                touch "$out"
            '';

    # The launcher's EXIT trap, with stand-ins for podman and tmux, ended
    # normally, by die and by signals (tests/exit-test.sh says what it
    # checks).
    exit = pkgs.runCommand "devjail-exit-check" { } ''
        bash ${./exit-test.sh} ${../.}
        touch "$out"
    '';

    nix-image =
        pkgs.runCommand "devjail-nix-image-check"
            {
                nativeBuildInputs = [ pkgs.jq ];
                imageStream = image;
                imageConfig = image.conf;
                expectedUser = testUser;
                expectedHome = "/home/${testUser}";
                expectedActivationPackage = plainHome.activationPackage;
                expectedNix = pkgs.nix.out;
            }
            ''
                test -x "$imageStream" || {
                    printf 'FAIL the stream script %s is not executable\n' "$imageStream" >&2
                    exit 1
                }
                jq --exit-status \
                    --arg user "$expectedUser" \
                    --arg home "$expectedHome" \
                    --arg activation_package "$expectedActivationPackage" \
                    --arg nix "$expectedNix" \
                    '.config.Labels == {
                        "devjail.user": $user,
                        "devjail.home": $home,
                        "devjail.activation-package": $activation_package,
                        "devjail.nix": $nix
                    } and .uid == "0" and .gid == "0"' \
                    "$imageConfig" >/dev/null || {
                    printf 'FAIL the image config has other labels or owners than expected:\n' >&2
                    jq '{ labels: .config.Labels, uid, gid }' "$imageConfig" >&2
                    exit 1
                }
                touch "$out"
            '';
}
