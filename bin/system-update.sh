#!/usr/bin/env bash
#
# Updates everything on this machine in one go:
# - Ubuntu's packages through apt
# - Nix flake and Home Manager profile through nix-update.sh
# - Flatpak apps when Flatpak is installed
#
# Usage:
#   system-update.sh [profile] [@]
#
# Arguments:
#   profile - forwarded to nix-update.sh; see there for the default.
#   @       - forwarded to nix-update.sh, and by it to home-manager switch.
#
# Outputs:
#   Writes progress to stdout and diagnostics to stderr.
#
# Returns:
#   0 on success; non-zero from the first step that fails, skipping the rest.

set -o errexit -o nounset -o pipefail

#shellcheck source=./../lib/common.sh
source "$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)/../lib/common.sh"

log "Updating apt packages"
sudo apt update
sudo apt upgrade --yes
sudo apt autoremove --yes

"${NIXFILES_BIN_DIR}/nix-update.sh" "$@"

if command -v flatpak >/dev/null; then
    log "Updating Flatpak apps"
    flatpak update --assumeyes
fi
