# Host-level setup

Every target is plain Ubuntu managed by standalone Home Manager, which runs
unprivileged. Anything root-owned outside `$HOME` cannot be a module, so it
lives here as data plus an apply step in `bin/host-setup.sh`.

```text
host-setup.sh          # report what is missing
host-setup.sh apply    # install all of it, prompts for sudo
```

Profiles that need one of these fixes call the matching `check_*` from
`lib/host.sh` in their `preflight.sh`, so `nix-switch.sh` warns on every
activation instead of leaving it to be rediscovered.

Hooks do not inherit automatically the way `default.nix` imports do — a profile
built on another calls `inherit_profile_prerequisites`, which is how `lely`
picks up the checks `personal` declares.

## Fixes

### bwrap / AppArmor — the sandbox agent CLIs run shell commands in

**Symptom:** every Claude Code Bash command fails instantly with

```text
bwrap: loopback: Failed RTM_NEWADDR: Operation not permitted
```

**Cause:** Ubuntu ships `kernel.apparmor_restrict_unprivileged_userns=1`. A
binary with no AppArmor profile of its own is transitioned into
`/etc/apparmor.d/unprivileged_userns` when it creates a user namespace, and that
profile opens with `audit deny capability` — all capabilities stripped inside.
bwrap keeps its namespaces but loses `CAP_NET_ADMIN` and `CAP_SYS_ADMIN`, so it
can neither bring loopback up nor bind-mount. `config/claude/settings.json` sets
`failIfUnavailable: true` and `allowUnsandboxedCommands: false`, so there is no
fallback and every command dies.

**Fix:** `host/apparmor.d/nixfiles-bwrap` grants nixpkgs' bwrap `userns`, the
pattern Ubuntu ships for Chrome and Steam. That is the bwrap Claude Code runs:
nixpkgs' `claude-code` wrapper puts its `bubblewrap` first on Claude Code's
`PATH`. AppArmor matches the executable's path, so the profile attaches to
`/nix/store/*-bubblewrap-*/bin/bwrap`, which also survives store paths changing
on every update.

Its name is `nixfiles_bwrap`, not `bwrap`, and it leaves `/usr/bin/bwrap` alone:
Ubuntu 26.04's `/etc/apparmor.d/bwrap-userns-restrict` owns both. AppArmor keeps
one profile per name, so the old nixfiles profile, also named `bwrap`, and
Ubuntu's replaced each other, whichever loaded last.

Ubuntu's profile doesn't do for Claude Code: it runs everything bwrap starts
under `unpriv_bwrap`, which denies all capabilities, and Claude Code's
`apply-seccomp` helper creates a nested user namespace inside bwrap, which needs
them. Every command then fails with
`apply-seccomp: write /proc/self/setgroups … Permission denied`.
`bwrap_sandbox_works` tests that nested namespace too.

**Trade-off, accepted deliberately:** this re-opens unprivileged user namespaces
for one binary. That kernel restriction exists because userns have been a
recurring local privilege-escalation vector, and bwrap's whole purpose is
handing out namespaces, so anything that can exec it inherits the reach. Taken
anyway: without it the sandbox does not run at all, and that sandbox is the only
thing enforcing the `denyWrite` and network-allowlist rules against arbitrary
shell commands. The `permissions.deny` list is per-tool and is not a substitute.
The commands bwrap starts keep that reach too; Ubuntu's stricter pattern takes
it from them, but then Claude Code's sandbox doesn't run (above).

### udev / ZSA — Keymapp and Oryx reaching the keyboard

**Symptom:** Keymapp (from `home/modules/zsa.nix`) does not find the Voyager,
or finds it and fails to flash. Oryx in the browser cannot connect for live
training.

**Cause:** the keyboard's USB and hidraw device nodes belong to root, and
Ubuntu ships no rules for ZSA's vendor id (`3297`).

**Fix:** `host/udev/50-zsa.rules`, the Voyager lines from ZSA's Linux install
page, installed to `/etc/udev/rules.d/`. The apply step reloads udev and
replays events for devices already plugged in, so no replug is needed. The
hidraw rule grants write access through group `plugdev`; the apply step adds
the user to it if needed, which takes effect at the next login.

**Trade-off:** the USB rules set mode `0666`, as ZSA ships them: any local user
may write to the keyboard, flashing included. Kept rather than narrowed to
`plugdev`, so flashing matches the setup ZSA tests.

**Gotcha:** the check compares the installed file with the repo's, so an edit to
`host/udev/50-zsa.rules` reports as missing until `host-setup.sh apply` runs
again.
