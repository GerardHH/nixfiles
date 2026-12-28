# shellcheck shell=bash
#
# Read by every bash the stand-in podman runs "in the box" (through BASH_ENV):
# answers in the box's place where this machine's own would decide the
# launcher's self-check. The rest runs for real.
#
# Environment:
#   STAND_IN_STATE - the stand-ins' folder (stand-ins/podman), of which:
#     box-paths   - paths outside the checkout that exist in the box, one a
#                   line, such as a podman socket.
#     store-owner - the uid that owns the box's /nix; the user's own without it.

# test -e, for the sockets the self-check looks for: this machine may have
# them. A bash builtin, so only a function gets in front of it.
test() {
    if (($# == 2)) && [[ $1 == -e && $2 == *.sock ]]; then
        grep --quiet --fixed-strings --line-regexp -- "$2" "${STAND_IN_STATE}/box-paths" 2>/dev/null
    else
        builtin test "$@"
    fi
}

# stat, for the owner of /nix/store and its database: root, or nobody at all,
# on this machine.
stat() {
    if [[ " $* " == *" /nix/store "* ]]; then
        local store_owner
        store_owner="$(cat "${STAND_IN_STATE}/store-owner" 2>/dev/null)" || store_owner="$(id --user)"
        printf '%s\n%s\n' "${store_owner}" "${store_owner}"
    else
        command stat "$@"
    fi
}

# User namespaces refused, so the launcher has no note to give about them.
unshare() {
    return 1
}
