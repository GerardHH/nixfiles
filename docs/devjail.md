# devjail in nixfiles

How nixfiles builds and uses devjail, the module in `devjail/`: the plan, the
boxes nixfiles runs, and what the host needed first. What devjail is and how it
works, with its decisions, open questions and experiments, is in
[`devjail/README.md`](../devjail/README.md).

Status (2026-12-21): designed; steps 1 to 3 of the [plan](#plan) done, so far as
the Rust box needs them, and 4.1 to 4.3 of the first Rust box. 4.4, the
launcher, has a first, simple version, tried on the host; 4.5, the fixes from
the review inside the box, is built; 4.6, the Rust project, is built and
untried. "Planned" below means just that. As parts get built, their section
turns into how it works. Every claim marked _tested_ was tried, the rest comes
from documentation or source code, and _to try_ means neither.

This repository is public: no work hosts, paths or other project details here.

## Contents

- [Decided](#decided)
- [Plan](#plan)
- [The boxes](#the-boxes): Rust, nixfiles, work
- [The host](#the-host): what it needed first
- [What we learned](#what-we-learned)

## Decided

| Topic       | Decision                                                                                                              |
| ----------- | --------------------------------------------------------------------------------------------------------------------- |
| Host        | Its config changes only on a Home Manager switch, no longer live from the checkout; `bin/` still runs from there.     |
| nvim        | Its plugins come through Nix, with the profile; lazy.nvim still loads them ([how](#nvims-plugins-through-nix)).       |
| First boxes | nixfiles and work.                                                                                                    |

Copilot in a dev-container is fine at work: it's used there through VSCode
already.

## Plan

1. **Host config on a switch only.** Useful by itself, as Claude on the host
   writes in nixfiles today. See [The host](#the-host-config-on-a-switch-only).
   Done: config from the store (2026-12-08); open shells following a switch, and
   `get-clipboard off` in tmux (see
   [Starting a box](../devjail/README.md#starting-a-box)), both switched and
   checked 2026-12-12. Scripts from the store and a switch from HEAD were
   dropped.
2. **nvim's plugins through Nix.** See
   [nvim's plugins](#nvims-plugins-through-nix). Done: switched 2026-12-13,
   nvim and agentic.nvim run on it. Left: removing lazy.nvim's old clones from
   `~/.local/share/nvim`.
3. **The experiments** ("To try" in
   [`devjail/README.md`](../devjail/README.md#to-try)). The ones the Rust box
   needs are done: 2, 7 and 8 (2026-12-19). `/nix` comes as an image (8), with
   7's import as the fallback (decided 2026-12-19).
4. **A first Rust box** (planned 2026-12-18), for an open-source project of mine
   that starts within days. The core of the design and nothing more, see
   [The first Rust box](#the-first-rust-box), built as a module from the start
   (decided 2026-12-19, see [The module](../devjail/README.md#the-module)). Each
   sub-step is a session of its own; start at the first that isn't done:
   1. **The name.** Done: `devjail` (decided 2026-12-19). It goes to the
      module's folder, the launcher, the profile, the flake outputs and
      `~/.config/devjail/`; the docs keep "box" for the idea.
   2. **The module's skeleton and the image.** The `devjail/` folder and the
      flake outputs of [The module](../devjail/README.md#the-module), with the
      image function from `devjail/experiments/nix-image.nix`, and the Home
      Manager module with what every box needs: nix in the packages and a
      `.bash_profile` that reads `.bashrc` (step 4 of
      [Starting a box](../devjail/README.md#starting-a-box)). Done when
      `nix build .#nix-image-container` gives the stream script without
      `--impure`, and a box on its image activates and runs nvim, as the first
      box of `try-nix-image.sh` does. The experiments stay as they are (decided
      2026-12-19; maybe revisited), so the script keeps building from its own
      `nix-image.nix`. Done (2026-12-19, see
      [The module](../devjail/README.md#the-module)), _tested_ with the module's
      test, run from the checkout's root:

      ```bash
      devjail/tests/image-test.sh .#nix-image-container 'nvim --headless +quitall'
      ```

      All 10 checks passed (podman 5.7.0): the tag evaluates without `--impure`
      (4.8 s), the stream script builds (9.2 s) and loads (28.8 s), the labels
      are there, the box owns its store, `activate` runs offline (0.3 s), and a
      login shell finds nix from the profile and runs nvim.

   3. **The `devjail-rust` profile** in nixfiles: the container profile, the
      module's Home Manager module, and Claude with the box's own settings and
      `CLAUDE.md` ("The profile" in [The first Rust box](#the-first-rust-box)).
      Done when its image activates in a box and `claude-agent-acp` is on its
      `PATH`. Done (2026-12-20), _tested_: all 12 checks of `image-test.sh`
      passed, from the checkout's root:

      ```bash
      devjail/tests/image-test.sh .#nix-image-devjail-rust \
          'command -v claude-agent-acp' 'claude --version' 'nvim --headless +quitall'
      ```

   4. **The launcher**, `devjail` in the module
      ([The launcher](../devjail/README.md#the-launcher)). Done when it starts
      the Rust project's box from a host tmux pane, a second pane joins the same
      box, and the self-check passes. A first, simple version is built
      (2026-12-20): `home/modules/devjail.nix` puts it on the host for the
      personal and lely profiles, with the `devjail-rust` image for every box,
      and lely refuses its work checkouts (`refusePaths`). Tried on the host
      (2026-12-20), in a throwaway checkout on `ubuntu:24.04`: the box starts
      once its home volume is mounted with `nocopy`, a second pane joins, the
      self-check passes, and Claude's login works. Left: the same with the
      Rust project's box (4.6), and `image-test.sh` starting its box through
      the launcher instead of its own copy of the `podman run` arguments.
   5. **The fixes from the review inside the box** ("To try" 9 in
      [`devjail/README.md`](../devjail/README.md#to-try); next, decided
      2026-12-20). Done when the canary no longer fires on the host, with a
      nested repository and with a bare one. Built (2026-12-20), what each
      finding got in the README: the host shell's guard
      (`devjail/host-shell.bash`, loaded by `devjail init bash` from
      `config/bashrc` since 2026-12-22, which also keeps git out of submodules)
      for the window while the box runs, `safe.bareRepository = explicit` in
      `config/git/gitconfig`, the launcher's scan for both layouts and for index
      marks at a start, a join and the last shell's exit, `.git/info` read-only,
      the memory and pids limits, `--no-hosts`. The canary is _tested_ against
      the host's git and prompt, without a box, and the guard and the scan have
      a flake check, `devjail-host-shell` ("Tests" in
      [The module](../devjail/README.md#the-module)). The canary through a box
      is _tested_ (2026-12-21): both layouts planted from the box, `cd` and
      `git status` in each in a new host pane, and the canary stayed quiet; the
      self-check passed with `.git/info` read-only; the launcher warned about
      both at the last shell's exit. A joined shell's exit stays quiet, as it
      should: the box can still plant until its last shell leaves, so that
      exit's scan is the one that covers it all, and the guard stays on for a
      listed checkout anyway. The host serves the box nothing but mDNS (UDP 5353
      on all addresses, which at most names what's on the LAN, open to the box
      anyway until step 6); the rest listens on loopback only
      (`ss --tcp --udp --listening --numeric --processes`, 2026-12-21). Whatever
      I start later on all addresses, a dev server or a port podman publishes,
      is open to the box too. Whether pasta can stop mapping the host went to
      step 6 (proposed 2026-12-21), as only mDNS answers there now. The limits
      in the box are as set (2026-12-21): `/sys/fs/cgroup/memory.max` the
      settings' limit, `memory.swap.max` 0, `pids.max` 2048; by hand for now,
      later the launcher's test on the host (wished in "Tests"). Left, two
      decisions:
      - **A tripwire** (proposed 2026-12-20, undecided): at each prompt the
        guard knows the current folder and its checkout; it could also check
        each folder between them and warn when one holds a `.git` or a bare
        layout, which is exactly what git would have found. Instead of a watcher
        process on the host: inotify needs a watch per folder, and misses
        what's made in a new folder before its watch is added; fanotify
        watches a whole mount without that gap, but needs root.
      - **The rest, proposed as accepted or put off:** `rm -rf .git` (loses
        unpushed commits and the index, reaches nothing outside); what the
        home volume keeps (stays in the box); the token inside (Open 2); user
        namespaces (step 5); the LAN (step 6); no CPU limit.
   6. **The Rust project, cargo and rustup.** Built (2026-12-21): the
      project's `.devcontainer/devcontainer.json` (the MCR image pinned by
      tag) and `rust-toolchain.toml` (1.100.1, with `rust-analyzer`); cargo
      and rustup in the home volume, from the profile ("Cargo and rustup" in
      [The first Rust box](#the-first-rust-box)); rustaceanvim checked (in
      [nvim's plugins](#nvims-plugins-through-nix)). Tried in the box
      (2026-12-21): the first `cargo build` fetched the toolchain into
      `~/.rustup` (rustup's auto-install, with a notice saying so), the next
      didn't; rust-analyzer starts from nvim and completes; the prompt shows,
      and from 2026-12-21 with the container icon: oh-my-posh took it from
      the profile's name (`container`), which a box doesn't have, nor the
      profile marker `install.sh` writes, so `config/bashrc` exports
      `NIXFILES_CONTAINER` in any container and the theme goes by that
      (_to try_ in a new box).
      Left: the project has no `Cargo.toml` yet, so rust-analyzer took the
      lone `main.rs` for a cargo script, which needs nightly's `-Z` options,
      and failed to load the workspace; with a `Cargo.toml` (`cargo init`),
      rust-analyzer loads without errors. Also: the toolchain still there
      after a restart of the box (`ls ~/.rustup/toolchains`), and nvim's
      complaints on the MCR image, if any. Done when all of that holds. A
      second shell kept the home volume's toolchain once the fix in "Cargo
      and rustup" was in (2026-12-21).
   7. **A first real session** on the project with the agent; what it teaches
      goes back into the docs.
5. **Seccomp**, after the core of the Rust box: a profile of our own, see
   [Starting a box](../devjail/README.md#starting-a-box).
6. **The proxy**: Squid, its socket, shadow mode, the lists (see
   [Network](../devjail/README.md#network)). Then the agents run without
   prompts. With it, whether pasta's options can stop mapping the host for
   the box (moved here from 4.5, proposed 2026-12-21).
7. **The nixfiles box**: default image, Nix in the box.
8. **The work box**: the project's own image, Copilot, the private list of
   hosts.
9. **Move the agents off the host.** Claude's permission rules and sandbox there
   go, and with them the sandbox read-denial item in `TODO.md`. Until then its
   rules keep it off work code.
10. **More kinds**: a new entry in the settings, plus a devShell in a box with
    Nix (proposed) or an image of its own.

Size, roughly: 300–500 lines of bash and 150 of Nix.

## The boxes

### The first Rust box

Planned 2026-12-18: the core of the design, soon enough for an open-source Rust
project of mine, on my own GitHub. Its code is public, so the code leaking out
is no risk; what the box still guards is the host, the LAN and the model's
token. That makes it safe to start without the proxy, with the agent still
asking (below).

- **The project's `devcontainer.json`:** an `image:` only,
  `mcr.microsoft.com/devcontainers/rust:2.1.7-trixie` (image 2.1.7, released
  2026-11-20; a digest would pin it harder, but needs the registry, which
  the agent's sandbox can't reach), with no features, Dockerfile or
  `initializeCommand`. The same file serves contributors in VSCode. The
  toolchain comes from the project's `rust-toolchain.toml` (1.100.1,
  `minimal` with `rust-analyzer`, `rust-src`, `rustfmt` and `clippy`): the
  container profile has `languages.rust.provideTools = false`, so rustup
  brings it.
- **The launcher:** the module's `devjail` (see
  [The launcher](../devjail/README.md#the-launcher)), beside
  `bin/nix-devcontainer.sh`, which the work container keeps for now. It reads
  `image`, `containerEnv` and `postCreateCommand` with jq and runs plain
  `podman run`, with our own arguments only. So nothing from `.devcontainer/`
  runs on the host, and the image's `devcontainer.metadata` label adds no
  mounts: the agent editing that file changes only what runs in the box, so a
  confirmed copy can wait.
- **Its arguments:** every capability dropped, `no-new-privileges`,
  `--userns=keep-id`; the checkout read-write, `.git` as a mount of its own,
  `.git/hooks`, `.git/info` and `commondir` read-only, and `.git/config`
  immutable through `devjail lock` (see
  [git](../devjail/README.md#git-in-a-shared-checkout)); a home volume per
  project, for agent state, bash history and cargo's cache. No nixfiles, no
  `/etc/nix`, no daemon socket. podman's own seccomp profile until step 5.
- **Cargo and rustup:** the MCR Rust image is the official `rust:1-trixie`
  with the dev-container Rust feature on top, which sets `CARGO_HOME` and
  `RUSTUP_HOME` to `/usr/local/cargo` and `/usr/local/rustup`, owned by
  `vscode` and writable through its group `rustlang` (the image's sources on
  GitHub, read 2026-12-21). Whatever lands there goes at every stop, as every
  start is a new container: the toolchain rustup fetches for
  `rust-toolchain.toml`, and the crates cargo downloads. VSCode keeps its
  container between sessions, which is why a project's `devcontainer.json`
  usually leaves them alone. So the `devjail-rust` profile sets both to
  `~/.cargo` and `~/.rustup` in the home volume (`home.sessionVariables`,
  which `config/bashrc` sources), not the project's file, whose contributors
  have another home, and not the launcher, which knows no languages; it adds
  `~/.cargo/bin` at the end of `PATH`. The image's `PATH` keeps
  `/usr/local/cargo/bin` for `rustup` and its proxies, which take any
  `RUSTUP_HOME`. The image's own toolchain goes unused, and the first start
  installs the pinned one into the volume, once (_to try_). The feature also
  writes both variables, with the `/usr/local` paths, into the image's
  `/etc/bash.bashrc`, which every interactive bash reads before `~/.bashrc`;
  the session vars load only in the first shell, so a second one (`bash`,
  nvim's `:terminal`) got `/usr/local` back and rustup fetched the toolchain
  again (seen 2026-12-21). So the profile also writes them to
  `~/.config/bashrc.d/rust-homes.sh`, which `config/bashrc` sources in every
  shell, after `/etc/bash.bashrc` (_tested_ 2026-12-21: the image's
  `/etc/bash.bashrc` has the lines, and a nested `bash` keeps `~/.cargo` and
  `~/.rustup`).
- **The user:** the profile is built for `ubuntu` in `/home/ubuntu`, and the
  MCR images have `vscode` at uid 1000. The home volume mounted at
  `/home/ubuntu`, with `USER` and `HOME` set to match, covers it: `activate`
  runs, and so does nvim from the profile (_tested_ 2026-12-19). `--userns
  keep-id` alone doesn't make the box run as me: with the MCR Rust image the
  box ran as its root (uid 0, `HOME` `/root`), which keep-id maps to another
  uid on the host, so the checkout wasn't its and git refused it as dubious
  (_tested_ 2026-12-18, podman 4.9.3). So the launcher passes `--user` with
  my uid and gid as well: the box then runs as `vscode`, `HOME`
  `/home/vscode`, and owns the checkout (_tested_). An Ubuntu-based image,
  where uid 1000 is `ubuntu`, would fit the profile as it is.
- **Network:** open, the rootless default, which keeps the host's loopback
  closed (_tested_ 2026-12-20; which of slirp4netns and pasta podman 5.7.0
  picks is _to check_, pasta by podman 5's release notes). What listens on the
  host's other addresses is open to the box, through `host.containers.internal`
  (_tested_), and so is the LAN, until the proxy.
- **The profile:** `devjail-rust` in nixfiles (`home/profiles/devjail-rust`,
  built 2026-12-20): the container profile, the module's Home Manager module
  (added in `flake.nix`, as profiles get no flake inputs), and Claude
  (`claude.nix`). User `ubuntu`, as the container profile. Its image is
  nixfiles' `nix-image-devjail-rust`, which `nix flake check` builds too. Not
  in the container profile, which is work's. agentic.nvim loads once
  `claude-agent-acp` is on `PATH`.
  - Claude's settings and instructions are the box's own, through the
    `claude.settingsFile` and `claude.instructionsFile` options of `claude.nix`
    (defaults: the host's files). `config/claude/devjail/settings.json`: auto
    mode, the host's model, effort, status line and vim mode; no sandbox block,
    no permission rules, no `disableBypassPermissionsMode`, no plugins (the
    host's LSP plugins come from a marketplace the box can't count on).
    `config/claude/devjail/CLAUDE.md`: the host's, without the item on proposals
    in `/tmp/claude-1000` and `claude-take`, as a copy for now. Open: the host's
    file importing a shared part (`@…`), so the two can't drift apart.
  - Claude's box settings stay in nixfiles for now, and move into the module
    when a second box needs them.
- **`/nix`:** the profile's image, mounted at `/nix`, then `activate` at every
  start (see [Starting a box](../devjail/README.md#starting-a-box); _tested_
  with "To try" 8). The profile also gets nix and a `.bash_profile`, so the
  box's shells find its programs (proposed there, step 4).
- **Prompts:** auto mode, not bypass, as nothing limits the network yet (see
  [Agent config](../devjail/README.md#agent-config)). The model's token is
  inside: `/login` once in the box, kept in its home volume.
- **git:** pushing with `devjail push`, from `M-g` in the box's tmux pane or
  in a host shell in the checkout (2026-12-22; before, by hand with
  `git -c core.hooksPath=/dev/null -c push.default=current push origin`), and
  no upstreams (see [git](../devjail/README.md#git-in-a-shared-checkout)); the
  launcher sets `branch.autoSetupMerge = false` in the box. No signing. On the
  host only git in that checkout.
- **rustaceanvim:** checked (2026-12-21), nothing to change; see
  [nvim's plugins](#nvims-plugins-through-nix).

### The nixfiles box

The box with Nix in it:

- Its `/nix` is the profile's image, like every box's (see
  [Starting a box](../devjail/README.md#starting-a-box)), and here `nix` itself
  uses it as a single-user store, writable by the box's user until the box
  stops. Not the host's daemon socket.
- nixd, nixfmt, and through the proxy the nix cache and GitHub (flake inputs).
- `nix flake check`, and `nix-switch.sh` for the box's own profile: config is
  never linked live, in a box as on the host, so trying a change to nvim, bash
  or tmux takes a switch in the box (decided 2026-12-08; revisit if that gets
  in the way). The host takes it only on my switch there.
- With `/nix` from an image ("To try" 8), what the box adds to its store goes
  when the box stops (_tested_). That's fine (decided 2026-12-19): the agent
  makes the change in the box, where a switch holds until the box stops; or I
  restart the box, which builds a new image from the checkout. When I'm happy
  with it, I review the diff on the host (the checkout is shared, so there's
  nothing to pull) and run `nix-switch.sh`.
- That's where I edit nixfiles. Not in the host's nvim: its nixd evaluates the
  flake, so it would run on what the agent wrote.

### The work box

The project's own image, run with our own arguments only.

## The host

### The host: config on a switch only

Config no longer runs live from the checkout: it reaches the host on my switch,
after I've reviewed what changed.

```mermaid
flowchart LR
    edit["Edit in the box"] --> try["Switch in the box: try it"]
    try --> review["Review the diff on the host"]
    review --> switch["nix-switch.sh on the host"]
    switch --> store["Config copied to the store"]
    store --> active(["Host runs the new config"])
```

- **Config:** every module goes through `link` in `home/common.nix`, which gives
  the path inside the flake (`../. + "/${path}"`); Home Manager copies it to the
  store and links it from there. The same for every profile, boxes included: no
  config is linked live.
- **Open shells follow a switch** (2026-12-12): on the host, `PATH` has
  `~/.nix-profile/bin` as `nix.sh` puts it, a link each switch repoints. For
  pre-commit, which refuses executables under `$HOME` (it doesn't resolve
  links), `config/bashrc` puts a path outside `$HOME` first. On the host
  (2026-12-14, while pre-commit still runs there) that's
  `$XDG_RUNTIME_DIR/nix-profile/bin`, a link to `~/.nix-profile` that each
  shell recreates when the tmpfs lost it, so it follows a switch too. In a
  container it's the profile's resolved store path; that pins a shell to its
  generation, but a config change there means a new shell or box anyway.
  Checked 2026-12-12: a bash started from a clean environment has no store
  path. A tmux server keeps the `PATH` it started with and hands it to every
  new pane, so one started from a shell with the old `bashrc` passed the store
  path on until reset (`tmux set-environment -g PATH …`, or a new server).
- **Programs that write to their config**, which the store refuses:
  - btop: `save_config_on_exit` turned off.
  - navi: writes `navi.log` beside its cheats; only `cheats/` is linked now,
    so the log goes to `~/.config/navi` itself.
  - Claude Code: `settings.json`, e.g. through `/config`. It copes with it
    read-only (2026-12-08): a change in `/config` holds for the session only,
    lasting ones go in `config/claude/` and a switch.
  - lazy.nvim: its lock file is elsewhere already; the local plugins have no
    `doc/`, so it generates no help tags for them.
- **Not done** (decided 2026-12-12), as not worth the complexity:
  - Scripts from the store. `bin/` and `lib/` still run from the checkout, so an
    edit there runs at the next command, without a switch. They change only
    when I work on nixfiles, in its own box, and can't change by accident from
    another project's. A guard in the scripts wouldn't help: the agent it
    guards against could edit it too. The plan was the flake's source in the
    store at a fixed path on `PATH`, with the checkout's path given to the
    scripts that build from it or mount it.
  - A switch from HEAD that first shows the diff since the last activated
    commit. A switch builds the working tree, and I review before I switch.
    Should it come back: `git+file://…?ref=HEAD` leaves unstaged edits out and
    sets `self.rev`, which the generation could record (_tested_ on a toy
    repository).
- **The price:** a config change on the host takes a switch.

### nvim's plugins through Nix

Plugins come from nixpkgs-unstable instead of lazy.nvim's git clones, with the
profile: read-only, at the versions `flake.lock` pins, built already, and
without GitHub on the list. In use on the host since 2026-12-13.

```mermaid
flowchart LR
    nixpkgs["56 plugins from nixpkgs-unstable"] --> farm["One directory of links,<br/>named as lazy.nvim names them"]
    inputs["5 plugins from flake inputs,<br/>buildVimPlugin"] --> farm
    farm --> runtime["~/.local/share/nvim-nix/plugins"]
    runtime --> lazy["lazy.nvim: loads, never clones"]
    specs["config/nvim/lua/plugins: keys, opts, events"] --> lazy
```

- **Who does what:** Nix decides what exists (plugins, versions, per-profile
  flags). Lua keeps all behaviour, simple opts too. Not nixvim or nvf, which put
  the config in Nix; nixCats-nvim is the same idea as a framework.
- **Versions:** whatever nixpkgs-unstable has; a flake input only for a plugin
  nixpkgs lacks (decided 2026-12-12). `nix-update.sh` moves them all at once.
- **The directory:** `home/modules/nvim.nix` builds a `linkFarm` of every
  plugin the specs name, dependencies included (a `linkFarm` doesn't follow a
  plugin's own `dependencies`), each under lazy.nvim's name for it: the
  repository's basename or the spec's `name` (`catppuccin`, `blink.cmp`, where
  the nixpkgs attributes are `catppuccin-nvim`, `blink-cmp`). It's linked at
  `~/.local/share/nvim-nix/plugins`, beside `nvim-nix/runtime`, and `init.lua`
  finds it from `$NVIM_NIX_RUNTIME`, so it needs no variable of its own.
  `unstable` reaches the module through `extraSpecialArgs` in `flake.nix`.
- **From flake inputs:** agentic.nvim, nvim-recorder and vim-highlighter, which
  nixpkgs lacks (nothing like vim-highlighter either: persistent highlights of
  words in several colours, with jumps between them), and log-highlight.nvim
  and markdown-table-mode.nvim until their removal is decided (below). They're
  `flake = false` inputs, handed to `nvim.nix` as `nvimPluginSources` (keyed
  by lazy.nvim's name), which builds them with unstable's `buildVimPlugin`.
  That generates their help tags, and its require check loads every Lua module
  in a bare nvim, failing the build on one that doesn't load (tests are
  skipped); `nvimSkipModules` would name such a module. All five pass.
- **Unfree:** nixpkgs counts a plugin without a license as unfree:
  git-conflict.nvim and vim-qml, allowed by name on unstable in `flake.nix`.
  The evaluation refuses a new one until it's in that list.
- **lazy.nvim** stays, and with it the specs. `init.lua` takes lazy.nvim from
  the directory, and `dev = { path, patterns = { "" }, fallback = false }`
  sends every plugin with a URL there, never to a clone (decided 2026-12-12):
  a missing plugin shows as not installed. Without `$NVIM_NIX_RUNTIME`, nvim
  starts with no plugins and says so. Off: the update `checker` and luarocks
  (`rocks.enabled`). lazy's lock file can't be turned off, but as all plugins
  are local it has nothing to record; it stays in `stdpath("data")`, out of the
  read-only config. The specs have no `branch`, `version` or `build`, which do
  nothing for plugins from the directory.
- **blink.cmp:** 1.10.2 from the `v1` branch (we ran v2 from `main`, which needs
  blink.lib), with the fuzzy matcher built in the derivation
  (`target/release/libblink_cmp_fuzzy.so`), so the spec has no build hook and
  `nvim.nix` no Rust toolchain. blink picks the Rust matcher (_tested_
  2026-12-13). Its frecency database stays in `~/.local/share/nvim/blink`.
- **Grammars:** from unstable, as nvim-treesitter is, so its queries fit the
  parsers. nvim-treesitter's spec adds its own `runtime/` (the queries) to the
  runtimepath, so `nvim.nix` takes only the parser plugins.
- **rustaceanvim** went from 6.8.0 to 9.2.3 in the move, three major versions
  (checked 2026-12-21). Their breaking changes don't reach our spec in
  `lsp.lua` (loaded on `ft = "rust"`, no `vim.g.rustaceanvim`): 7.0 drops
  ra-multiplex, 8.0 reading `.vscode/settings.json` (codesettings.nvim
  instead), 9.0 nvim 0.11. Its config and the neotest adapter that `dap.lua`
  loads load headless. It runs rust-analyzer's check with clippy whenever
  `cargo-clippy` is on `PATH` (`tools.enable_clippy`, on by default), so the
  project's toolchain having clippy is what puts its warnings in nvim.
- **Local plugins:** agent-review, neotest-testmate and nvim.difftool stay
  `dir =` in their specs. Trying a plugin: `dir =` on a clone, or add it to the
  directory.
- **Adding a plugin:** its spec, and an entry in `nixpkgsPlugins` in `nvim.nix`
  under lazy.nvim's name for it. Not in nixpkgs: an input in `flake.nix` and an
  entry in `nvimPluginSources` instead. Matching our specs to nixpkgs went by
  repository URL, not by name, as some have moved (mini.\* to `nvim-mini`,
  bullets.vim to `bullets-vim`, nvim-dap to Codeberg); the ones nixpkgs builds
  from luarocks (fzf-lua, gitsigns, neotest, nvim-nio, nvim-web-devicons,
  rustaceanvim) carry an archive URL, so look those up by attribute. Where two
  attributes match, take the one on `main`: `nvim-treesitter`, not its
  `-legacy`. For a rerun: lazy.nvim's list of specs from a headless nvim
  (`require("lazy.core.config").spec.plugins`), and nixpkgs' `vimPlugins`
  evaluated from the store with `nix-instantiate --store dummy://
  --readonly-mode` (the sandbox can't reach the daemon).
- **Read-only directories:** a plugin that writes into its own directory at
  runtime fails; none seen so far. lazy.nvim's docs task runs `:helptags` on
  local plugins in `:Lazy build` and `:Lazy update`, which would fail on the
  store (_to try_; neither is needed now).
- **`:checkhealth lazy`** warns about existing packages in
  `~/.local/share/nvim/site/pack/core`: an empty `opt/` there, which nvim's
  `vim.pack` creates on any `vim.pack.get()` call. catppuccin makes one only
  with `auto_integrations`, which our spec leaves off. Removing the directory
  clears the warning; if it comes back, something calls `vim.pack`.
- **Open:**
  - nvim itself comes from nixos-26.05 (0.12.4); unstable has 0.12.6. Move it to
    unstable with its plugins?
  - log-highlight.nvim can go (proposed): nvim ships `syntax/log.vim`, the
    former vim-log-highlighting log-highlight.nvim grew from, and gives `*.log`
    the `log` filetype itself. We use none of the plugin's options. No
    treesitter grammar for logs in nixpkgs.
  - markdown-table-mode.nvim can go (proposed): rumdl, our Markdown formatter,
    aligns tables on save with MD060 `style = "aligned"`, on in `.rumdl.toml`
    here (off by default, so per project). The plugin aligned while typing,
    after `:Mtm`. nixpkgs has vim-table-mode and md-table-tidy.nvim, should
    that be missed. Dropping either is its input and its entry in
    `nvimPluginSources` in `flake.nix`, and its spec.
  - mini.icons (0.18.0 in nixpkgs) in place of nvim-web-devicons (proposed),
    whose nixpkgs version is from 2024-05 (newer file types lack icons).
    which-key, fzf-lua, render-markdown, trouble and mini.files use mini.icons
    themselves; lualine and barbecue only know nvim-web-devicons, which
    `MiniIcons.mock_nvim_web_devicons()` stands in for. The specs that name
    nvim-web-devicons as a dependency would name mini.icons instead.
  - blink v1 schedules the `cmp.*` calls, where v2 returned their result; our
    `<Tab>` function returns `cmp.accept()` and the like (_to try_: accepting
    and jumping through a snippet with `<Tab>`).

## What we learned

### What `bin/nix-devcontainer.sh` opens up now

The launcher replaces it. Until then, from inside its container:

- `~/nixfiles` is read-write: an edit there runs on the host at the next shell.
- `/nix`, `/etc/nix` and the daemon's socket: builds on the host, around any
  network limit.
- `initializeCommand` from the project runs on the host at the next start, and
  the Dockerfile builds with network and credentials.
- Whatever the project's `runArgs` mount, and an open network.

### A folder link that becomes a link inside it

When a Home Manager file goes from a link of a whole folder to a link of
something inside it (navi: `.config/navi` to `.config/navi/cheats`), the switch
creates the new link through the old one before removing it. The old link
pointed into the checkout, so the switch moved the tracked `config/navi/cheats`
to `cheats.backup` and put a store link in its place. The old link stayed, as
the new generation doesn't know its path. So remove the old link by hand before
such a switch, and check `git status` after it.
