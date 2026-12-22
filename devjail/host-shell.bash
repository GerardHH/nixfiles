# devjail's guard for git in the host's interactive bash. Load it from
# ~/.bashrc with `eval "$(devjail init bash)"`, after anything that sets
# PROMPT_COMMAND (a prompt theme).
#
# A box can write a repository of its own anywhere in its checkout: a nested
# .git, or a bare layout (HEAD, objects/, refs/) that git finds without one.
# Its config names programs (core.fsmonitor), and the host's git runs them as
# soon as it works in that folder: the shell's prompt runs `git status` at
# every cd (tested 2026-12-20, "To try" 9 in devjail/README.md). git has no
# setting that stops it from finding a repository further down, so in a
# checkout that has been in a box, this pins GIT_DIR and GIT_WORK_TREE to the
# checkout's own .git, whose config and hooks the box can't write. git then
# doesn't look for a repository at all (tested: the canary stays quiet, for
# git status and the prompt alike).
#
# The pin doesn't keep git out of submodules: status and diff go into each
# gitlink's folder and run the config they find there, which the box can
# write (a submodule's own .git, or its folder in .git/modules), tested
# 2026-12-22. So with the pin come settings, through GIT_CONFIG_COUNT, that
# keep the host's git out of them; see DEVJAIL_GIT_SETTINGS.
#
# The checkouts are those the launcher listed in
# ${XDG_STATE_HOME:-~/.local/state}/devjail/checkouts, a file no box sees. A
# checkout stays on that list for good, as what a box planted stays after it
# stops.
#
# The price: in such a checkout, git on the host sees the checkout's own
# repository only, from inside a submodule's folder too, and a submodule as
# its commit only.
#
# It acts at each prompt, so a command line that goes into a checkout and runs
# git in one go (`cd ~/project/sub && git status`) runs before the pin: go in
# first.
#
# Every name it leaves in the shell starts with DEVJAIL (or __devjail for its
# function), so it can't clash with the user's own.

DEVJAIL_CHECKOUTS_FILE="${XDG_STATE_HOME:-${HOME}/.local/state}/devjail/checkouts"

# What git on the host gets in a pinned checkout, as key=value. Each keeps it
# from running something the box wrote:
# - diff.ignoreSubmodules=dirty: status and diff compare a submodule's commit
#   with its gitlink, read from its refs, and never run git in its work tree,
#   where its config (core.fsmonitor) would run. "untracked" and "none" do
#   run it (tested 2026-12-22).
# - status.submoduleSummary=false: else status runs `git submodule summary`,
#   which works in each submodule.
# - submodule.recurse=false, fetch.recurseSubmodules=false,
#   push.recurseSubmodules=no: no checkout, fetch or push goes into a
#   submodule on its own. Submodules are fetched and pushed one by one, on
#   purpose.
# - core.hooksPath=/dev/null: the hooks are read-only in a box, but a
#   generic one (pre-commit's, husky's) runs a file from the project, which
#   the agent can write. Hooks run in the box, at its commits.
DEVJAIL_GIT_SETTINGS=(
    diff.ignoreSubmodules=dirty
    status.submoduleSummary=false
    submodule.recurse=false
    fetch.recurseSubmodules=false
    push.recurseSubmodules=no
    core.hooksPath=/dev/null
)

# Adds DEVJAIL_GIT_SETTINGS after any GIT_CONFIG_COUNT entries already set (my
# own), and records where they start in DEVJAIL_GIT_CONFIG_BASE. Exported, so
# a shell started from here can take them off again. Once is enough: a shell
# that inherited them has them already.
__devjail_add_git_settings() {
    [[ -z ${DEVJAIL_GIT_CONFIG_BASE:-} ]] || return 0
    local config_index="${GIT_CONFIG_COUNT:-0}"
    export DEVJAIL_GIT_CONFIG_BASE="${config_index}"
    local git_setting
    for git_setting in "${DEVJAIL_GIT_SETTINGS[@]}"; do
        export "GIT_CONFIG_KEY_${config_index}=${git_setting%%=*}"
        export "GIT_CONFIG_VALUE_${config_index}=${git_setting#*=}"
        config_index=$((config_index + 1))
    done
    export GIT_CONFIG_COUNT="${config_index}"
}

# Takes them off again, and only when GIT_CONFIG_COUNT still ends with them:
# entries added after them would go too, so then they stay (harmless outside a
# checkout, as they only keep git out of submodules and hooks).
__devjail_remove_git_settings() {
    [[ -n ${DEVJAIL_GIT_CONFIG_BASE:-} ]] || return 0
    local config_base="${DEVJAIL_GIT_CONFIG_BASE}"
    local config_end=$((config_base + ${#DEVJAIL_GIT_SETTINGS[@]}))
    [[ ${GIT_CONFIG_COUNT:-} == "${config_end}" ]] || return 0
    local config_index
    for ((config_index = config_base; config_index < config_end; config_index++)); do
        unset "GIT_CONFIG_KEY_${config_index}" "GIT_CONFIG_VALUE_${config_index}"
    done
    if ((config_base == 0)); then
        unset GIT_CONFIG_COUNT
    else
        export GIT_CONFIG_COUNT="${config_base}"
    fi
    unset DEVJAIL_GIT_CONFIG_BASE
}

# Sets or clears the pin for the current directory. DEVJAIL_GIT_PIN is
# exported with it, so a program or shell started from here (a tmux server
# among them, which hands its environment to every new pane) can tell the pin
# from a GIT_DIR of my own, and a shell there clears it when it's elsewhere.
__devjail_pin_git() {
    # Kept for the next entry of PROMPT_COMMAND and the prompt, which show it.
    local last_status=$?
    local physical_directory registered_checkout pinned_checkout=""
    physical_directory="$(pwd -P 2>/dev/null)" || physical_directory="${PWD}"
    if [[ -r ${DEVJAIL_CHECKOUTS_FILE} ]]; then
        while IFS= read -r registered_checkout; do
            [[ -n ${registered_checkout} ]] || continue
            if [[ ${physical_directory} == "${registered_checkout}" || ${physical_directory} == "${registered_checkout}/"* ]]; then
                # The longest wins, for a checkout inside another.
                if ((${#registered_checkout} > ${#pinned_checkout})); then
                    pinned_checkout="${registered_checkout}"
                fi
            fi
        done <"${DEVJAIL_CHECKOUTS_FILE}"
    fi

    # A GIT_DIR that isn't the pin's is someone's own: left alone, and the
    # settings with it.
    local own_git_dir=false
    if [[ -n ${GIT_DIR:-} && ${GIT_DIR} != "${DEVJAIL_GIT_PIN:-}/.git" ]]; then
        own_git_dir=true
    fi

    if [[ -n ${pinned_checkout} && ${own_git_dir} == false ]]; then
        export DEVJAIL_GIT_PIN="${pinned_checkout}"
        export GIT_DIR="${pinned_checkout}/.git"
        export GIT_WORK_TREE="${pinned_checkout}"
        __devjail_add_git_settings
    elif [[ -z ${pinned_checkout} && -n ${DEVJAIL_GIT_PIN:-} ]]; then
        if [[ ${own_git_dir} == false ]]; then
            unset GIT_DIR GIT_WORK_TREE
        fi
        __devjail_remove_git_settings
        unset DEVJAIL_GIT_PIN
    fi
    return "${last_status}"
}

# Last in PROMPT_COMMAND, so the entries before it see the command's status
# first; the prompt's own git runs later still, when bash expands PS1. Once,
# should ~/.bashrc run again in the same shell.
if [[ " ${PROMPT_COMMAND[*]} " != *" __devjail_pin_git "* ]]; then
    PROMPT_COMMAND+=(__devjail_pin_git)
fi
