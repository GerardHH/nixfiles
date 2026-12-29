# devjail

A container per project in which the user and a coding agent work side by side,
with the same tools, and in which the agent may do as it likes.

Status (2026-12-20): designed; the Home Manager modules, the image function and
their tests are built, and a first, simple launcher. What's done and what's next
is in the plan, which lives with the rest of nixfiles' side in
[`docs/devjail.md`](../docs/devjail.md): a "step" here is a step of that plan.
"Planned" below means just that. As parts get built, their section turns into
how it works. Every claim marked _tested_ was tried, the rest comes from
documentation or source code, and _to try_ means neither.

This repository is public: no work hosts, paths or other project details here.

Called "the devbox" until 2026-12-19, as older commits name it.

## Contents

- [Goals](#goals)
- [Where it stands](#where-it-stands): decisions, open questions, experiments
- [How it's meant to work](#how-its-meant-to-work)
- [Findings](#findings)

## Goals

1. The agent is contained well enough to be trusted in "yolo" mode: no
   permission prompts.
2. The agent has the tools and dependencies the project needs.
3. The user works with the same tools through nvim, to interact, build and test.
4. Dependencies and agent differ per project. Work projects bring a
   dev-container and may only use Copilot. nixfiles uses Claude, which must be
   able to experiment with Nix. More kinds follow (a Rust project with Claude),
   so adding one should be a small step.
5. Nix-powered where possible, as Home Manager already holds the whole setup.

## Where it stands

### Decided

| Topic       | Decision                                                                                                              |
| ----------- | --------------------------------------------------------------------------------------------------------------------- |
| Build       | A thin launcher of its own; no existing project covers the goals ([survey](#existing-projects)).                      |
| Language    | Python, standard library only; still bash in use, the port has begun ([why](../docs/devjail.md#plan), 4.8).           |
| Boundary    | A container on rootless podman, not a VM ([why](#container-or-vm)).                                                   |
| Who's in it | nvim, the user's shell and the agent together, in one container.                                                      |
| Front end   | agentic.nvim, driving Claude Code (`claude-agent-acp`) and Copilot CLI (`copilot --acp`) over ACP.                    |
| Agents      | Copilot for work, Claude for personal projects, fixed per box.                                                        |
| Checkout    | One per project, mounted into the box, nixfiles included.                                                             |
| `.git`      | Writable in the box, so the user can stage from nvim there, but for the files that make the host's git run something. |
| Credentials | No ssh keys in the box. Pushing goes through [a popup on the host](#credentials); signing is open.                    |
| Agents' own | A simple agent config in the box: the container is the security, so no permission rules, no second sandbox.           |
| Network     | None but a proxy with a list of hosts. The list is per project and kept outside the project's repository.             |
| Proxy       | Squid, with some glue; not one written for devjail ([why](#network)).                                                 |
| Nix         | An image per profile, built on the host, mounted at `/nix` ([how](#starting-a-box)); never the host's store.          |
| Shape       | A module of its own in nixfiles, used only through flake outputs ([how](#the-module)); later a repository of its own. |

### Open

1. **Signing.** Pushing is built (2026-12-22): `devjail push` in a tmux popup
   on the host, see [Credentials](#credentials). Signing the commits in that
   popup, where a project wants that, is proposed there; to decide at step 8.
2. **The model's token.** Added by the proxy (proposed, if it works with both
   agents), or inside the box; see [The model's token](#the-models-token).
   Squid can't add it without opening TLS, so that would be a second, small
   proxy for the model's API only: nix-gizmos' `egress-proxy`, or nginx or
   Caddy. Inside the box until then.
3. **Private dependencies.** Whether a build in the box needs any. If so, the
   proxy adds a read-only credential, see [Credentials](#credentials).
4. **Where project settings live.** Proposed in
   [Project settings](#project-settings); to check is how the private part for
   work gets on the host.
5. **WebSearch.** It runs on Anthropic's side, so the proxy doesn't see it.
   Decide whether to allow it. Copilot's own web tools are off when the proxy
   adds its token.

### To try

podman doesn't run inside Claude's sandbox, so these are scripts for the user to
run on the host. Each can change the design.

1. The proxy's unix socket with `--network=none` on podman 5.7.0, and Claude
   Code and Copilot CLI going through it, with a placeholder for a token in the
   box and the real one added by the proxy.
2. Done (2026-12-18): the git mounts, with
   `devjail/experiments/try-git-mounts.sh`; what came of it is in
   [git](#git-in-a-shared-checkout).
3. `nix build` and `home-manager build` with a store of its own under devjail's
   seccomp profile. The least certain one: nix's build sandbox wants user
   namespaces, which the profile denies.
4. A project's own image with the launcher's own `podman run` arguments: what
   its build and tests miss.
5. The tmux popup on the host (built 2026-12-22): the pane's mark, `M-g`, the
   popup and a push from it, as tmux can't run in Claude's sandbox (no Unix
   sockets). The mark took the place of `pane_current_path`, which would give
   the launcher's directory, not the box shell's. First try (2026-12-22): `M-g`
   opened the popup, and push stopped at the empty alternates file Claude
   Code's sandbox left (see "Credentials"), which passes now. Done
   (2026-12-23): all its keys work from the popup, a push and a force push
   included. Later, whether signing works in it, with whatever the key asks
   for (passphrase, touch).
6. `get-clipboard off` in the host's tmux (set 2026-12-12; copying still
   works, _tested_): that a clipboard read from a pane gets no answer.
7. Done (2026-12-19): filling a box's `/nix` volume from the host, with
   `devjail/experiments/try-nix-volume.sh`. How it goes now is in
   [Starting a box](#starting-a-box). `nix copy` from the host into the
   volume, the proposal before, is out. The box planted links in the volume,
   and the host's next copy followed two of the three: `/nix/var/nix` (it wrote
   a store database, locks and gcroots where the link pointed, on the host) and
   `/nix/store` itself (a `.links` directory there). A link at the name of the
   next store path held: nix removes what sits there before writing. So the
   host pipes its store into the box, and the box's nix imports it.
8. The box's `/nix` as an image instead of a volume, with
   `devjail/experiments/try-nix-image.sh`. dockerTools builds an image of the
   closure with its store database (`devjail/experiments/nix-image.nix`). podman
   loads it, and mounts its `/nix` at `/nix`, writable into the container's own
   layer (`--mount type=image,…,subpath=/nix,rw=true`). It replaces the import
   (decided 2026-12-19): about 30 lines of Nix and 10 of bash in place of about
   40 of bash. No process on the host touches files a box can change, and every
   box shares one image, as each writes to a layer of its own. The price: what a
   box adds to its `/nix` goes when its container stops, and every start needs
   `activate` again. Old images aren't the launcher's to clean up: the user
   prunes podman as a whole now and then, as for all the other images (decided
   2026-12-19).

   First run (2026-12-19, podman 5.7.0), _tested_:
   - The mount works: with `subpath=/nix` and `rw=true` the box sees
     `/nix/store` and `/nix/var`, and `podman run` takes 0.1 s with keep-id.
   - Ownership doesn't: the image's files were uid 1000, and the box saw them as
     999, so nix couldn't take the store's lock, and nothing after that worked.
     Rootless podman keeps an image's uid 1000 as subuid 100999, which keep-id
     shows as 999. It remaps the container's own root for keep-id, but not an
     image mounted this way. The fix, which the second run confirmed: files
     owned by root in the image, dockerTools' default, which rootless podman
     keeps as the host's user, and keep-id shows as the box's uid. It leans on
     podman leaving image mounts unmapped, so the launcher's self-check looks at
     the store's owner.
   - The image takes 3.6 GB of podman's storage, once for all boxes.
   - Building the stream script takes 8 to 9 s, loading 27 s, and loading the
     same image again 20 to 24 s: the stream re-reads every layer. So the
     launcher evaluates the image's tag and loads only when `podman image
     exists` says no.
   - An update with one more path shares 98 of the 100 layers and adds
     0.12 GB, but its load still takes 18 to 42 s (two runs). So the first
     start after a change to the profile waits that long. nix2container's
     `copyToPodman` skips the layers podman has (_to try_), at the cost of a
     flake input.

   Second run (2026-12-19), _tested_: 18 of 19 checks passed.
   - The box owns its store and database (uid 1000), the closure's 454 paths
     are registered, the box can add to the store, and `activate` takes 0.3 s,
     without network, after which nvim runs.
   - Boxes on one image are apart: a second box doesn't see a path the first
     added, and runs `activate` on its own.
   - What a box adds to `/nix` is gone after a stop and start, not only in a
     new container: podman discards an image mount's writes when the
     container stops, as its man page says of overlay mounts (`:O`). So the
     launcher can run a new container every time (`podman run --rm`), and
     runs `activate` at every start: the user environment it built is gone
     too, and `~/.nix-profile` points nowhere until then.
   - An updated image registers its one new path (455), and `activate` runs on
     it.

9. Partly done (2026-12-20): a review from inside the first box, by Claude in a
   box on `ubuntu:24.04` in a throwaway checkout, and the experiments it ran
   with the user. Its findings, and what was built for each (step 4.5 in
   [`docs/devjail.md`](../docs/devjail.md#plan)):
   - **A planted repository runs on the host** (_tested_): the box built
     `fsmonitor-poc/.git` by hand (`HEAD`, `refs`, `objects`, and a `config`
     with `core.fsmonitor`), and the host's `git status` in that folder ran it.
     A bare layout does the same without a `.git` (a folder with `HEAD`,
     `objects/`, `refs/` and a `config` with `core.worktree`), as git finds
     bare repositories by default. Both fire through the host's prompt too
     (git 2.53.0, oh-my-posh 29.14.0; _tested_ 2026-12-20 on the host's git,
     without a box). Built (2026-12-20): the host shell's guard, see
     [git](#git-in-a-shared-checkout); with it neither layout fires, for
     `git status` or the prompt (_tested_ the same way).
     `safe.bareRepository = explicit` in nixfiles' gitconfig stops the bare
     layout everywhere, but not a nested `.git` (_tested_). The launcher's
     scan finds both layouts, at a start, a join and the last shell's exit.
   - **A change can be hidden from a review:** `.git/info/exclude` is writable,
     so a planted file can be left out of `git status` (not tested). Built
     (2026-12-20): `.git/info` read-only, like `hooks`. Found while at it: a
     skip-worktree or assume-unchanged mark in the index, which the box writes
     when it stages, leaves a tracked file's changes out of `git status` and
     `git diff`, while a switch of nixfiles builds them; the launcher's scan
     warns about such marks. A new folder whose `.gitignore` holds `*` hides
     itself from `git status` (`--ignored` shows it); it doesn't reach a switch,
     which takes tracked files only.
   - **The git protections held** (_tested_): writing, truncating or removing
     `.git/config`, `chattr -i` (no `CAP_LINUX_IMMUTABLE`), changing or adding
     a hook, writing `commondir`, and renaming `.git` all failed. `rm -rf .git`
     removed everything writable (objects, refs, the index, logs) and kept the
     protected files: lost local commits and what was staged, but nothing that
     reaches the host or the forge, like removing the working tree.
   - **User namespaces** (_tested_): `unshare --user` works under podman's
     seccomp profile, with every capability inside the new namespace; mounting
     `proc` or an overlay there failed. `nix build` works (whether with nix's
     own sandbox is to check). devjail's seccomp profile (step 5) changes both.
   - **The network** (_tested_): the LAN answers (the router's admin page).
     Through `host.containers.internal`, a server on the host that listens on
     all addresses answered, one on `127.0.0.1` only refused: so the host's
     loopback is closed, its other services are open to the box.
   - **Also reported:** the model's token in the home volume; the home volume
     keeping what the agent changes there across boxes; no memory or CPU limit
     (`memory.max` is `max`, `pids.max` 2048); the host's name in `/etc/hosts`.
     Built (2026-12-20): `--memory` with `--memory-swap` the same,
     `--pids-limit 2048`, and `--no-hosts`. The memory: `memoryLimit`, else the
     host's but `hostMemoryReserveGiB` (6 by default, proposed: 24 of 30 GiB
     here), as a build that runs out of memory fails. The reserve isn't kept
     free: what the host takes beyond it while the box is at its limit goes to
     swap (16 GiB here). The box gets no swap (proposed): a build that swaps on
     a laptop crawls, and a failure shows the problem sooner. No CPU limit
     (decided 2026-12-23): a build that takes every core costs the host time
     only; a setting that leaves the host a few cores could come later.
   - **The default image** (`ubuntu:24.04`) lacks git, curl, python and CA
     certificates (`/etc/ssl/certs`), so nix in the box can't fetch from the
     cache. Claude's login worked. For Rust it has no toolchain, C compiler,
     linker or `pkg-config`; the first Rust box gets those from the MCR Rust
     image its `devcontainer.json` names, so this matters for boxes without
     one.

## How it's meant to work

### Overview

```mermaid
flowchart LR
    subgraph host["Host: holds the secrets"]
        user(["User"])
        tmux["tmux"]
        launcher["Launcher"]
        settings["Project settings"]
        credentials["ssh keys, sops"]
        checkout[("Checkout")]
        subgraph proxyBox["Proxy container"]
            proxy["Proxy: list of hosts, log"]
        end
    end
    subgraph box["A box, one container: no network, no secrets"]
        nvim["nvim + agentic.nvim"]
        agent["Agent: Claude or Copilot"]
        tools["Tools: the project's image + profile from Nix"]
        nvim <-->|ACP| agent
        nvim --- tools
        agent --- tools
    end
    internet["Internet: listed hosts only"]

    user --> tmux
    tmux --> launcher
    launcher -->|starts| box
    settings --> launcher
    settings --> proxy
    checkout <-->|mounted| box
    agent -->|unix socket| proxy
    nvim -->|unix socket| proxy
    proxy --> internet
    credentials -.->|"git push, on the user's key press"| internet
```

Two rules carry the design:

- **No secrets inside.** Whatever is in the box, the agent can read and send
  out. One exception to settle: the model's own token.
- **Nothing the agent writes runs on the host** before the user has read it.

The agent and the user share one container and one uid. So there is no "only for
the user" in a box: what the user's shell can use, the agent can use.

### Starting a box

```mermaid
flowchart TD
    start(["devjail in a project"]) --> resolve["Resolve the real path"]
    resolve --> claimed{"Settings for this path?"}
    claimed -->|no| default["Personal, default image"]
    claimed -->|yes| variant["Its variant: agent, hosts, token, image"]
    default --> workSign{"Looks like work?<br/>path or git remote"}
    workSign -->|yes| refuse["Stop with an error"]
    workSign -->|no| config
    variant --> config{"Own .devcontainer?"}
    config -->|no| image["Default image"]
    config -->|yes| changed{"Changed since<br/>it was confirmed?"}
    changed -->|yes| confirm["Show the diff, ask"]
    changed -->|no| build["Build from the confirmed copy"]
    confirm --> build
    image --> run
    build --> run["podman run<br/>with the launcher's own arguments only"]
    run --> check["Self-check inside the box"]
    check --> shell(["Shell, nvim, agent"])
```

Projects without a `.devcontainer/` get a default image (plain Ubuntu plus the
profile), so one launcher serves all.

With one, the launcher takes the image the project defines and nothing else:

- The build runs from a copy of `.devcontainer/` that the user confirmed, and
  asks again when it changes, as the agent can edit it. Credentials the build
  needs stay in the build.
- The box runs through `podman run` on that image, with the launcher's own
  arguments. Not `devcontainer up --override-config`: that replaces the
  project's config, but mounts and privileges in the image's
  `devcontainer.metadata` label still get in (_tested_).
- `initializeCommand` never runs: it would on the host (_tested_, CLI 0.87.0).
- What the project needs to work is kept: `containerEnv`, `postCreateCommand`.

The launcher's own arguments:

- Every capability dropped, `no-new-privileges`, a seccomp profile of devjail's
  own that denies user namespaces (podman's default allows them). Seccomp
  filters the system calls a process may make, set at the start and binding on
  all in the box. Most container escapes are kernel bugs reached through calls a
  program rarely needs; a user namespace makes a process root in a world of its
  own, which opens kernel code that is otherwise root's only. The price: nothing
  that needs one works in the box (bwrap, nix's build sandbox, Chromium's
  sandbox); cargo and rustc don't. The self-check: `unshare --user true` fails.
- `--network=none`, plus the proxy's socket.
- No Docker or podman socket, no host paths but the project, no X11 or Wayland
  socket: with either, the agent could read the host's clipboard.
- A self-check in the new box confirms that all of these hold; the launcher
  stops a box where one doesn't.

The box's shell runs in a pane of the host's tmux, so there's no tmux in the box
(proposed). That pane is a way to the clipboard too: tmux 3.7b answers a
program's clipboard read (OSC 52) with its newest paste buffer, as
`get-clipboard` is `buffer` by default and `set-clipboard` is `on` in
`config/tmux/tmux.conf` (its source). So the agent could read what was last
copied in tmux, or through it in another box. So `get-clipboard` is `off` in
`tmux.conf` (2026-12-12), and the self-check asks for the clipboard to see that
nothing answers. Pasting stays Ctrl+Shift+V, where the user decides what goes
in.

The profile reaches the box as an image of its own, mounted at `/nix` (decided
2026-12-19, _tested_ with "To try" 8), built on the host, never fetched from the
internet in the box:

1. The launcher evaluates the profile's image on the host: dockerTools' image
   of the activation package and the nix from the same nixpkgs, with their
   store database (`devjail/nix-image.nix`, see [The module](#the-module)). It
   evaluates from the checkout, like a host switch. The image's tag is the
   hash of its config and evaluates without a build, so the launcher builds
   and loads the image only when `podman image exists` says no. The build
   runs in nix's sandbox and activates nothing on the host; what the box runs
   is the box's business.
2. The box mounts the image's `/nix` at `/nix`, writable into the container's
   own layer:
   `--mount type=image,source=<image>,destination=/nix,subpath=/nix,rw=true`.
   - podman keeps the image and the container's writes, as for any
     container's root, so no process on the host touches a file the box can
     change.
   - Every box shares the image (3.6 GB once): each writes into a layer of its
     own, and a box doesn't see what another added (_tested_).
   - The image's files are root's. Rootless podman keeps those as the host's
     user, and keep-id (with `--user` set to that user's uid) shows them as the
     box's uid, so the box owns its store and can add to it, as the nixfiles box
     must (_tested_). podman doesn't remap an image mounted this way for
     keep-id, as it remaps the container's own root; that's what this leans on,
     so the self-check looks at the store's owner.
   - What a box adds to `/nix` goes when it stops (_tested_), so the launcher
     runs a new container every time (`podman run --rm`).
   - The cost: nothing extra once the image is loaded. The first start after
     a change to the profile builds it (8 s) and loads it (18 to 42 s: the
     stream re-reads every layer, though podman stores only the changed ones).
3. In the box, that package's `activate` runs at every start, and nothing
   else: no installer, no network.
   - It calls `nix-env` and `nix-build` from `PATH`, and the profile brings no
     nix, so the image takes nix from the same nixpkgs along and the launcher
     puts it on `PATH`.
   - `NIX_REMOTE=local`: by nix's docs, a nix that finds no `/nix/var/nix` and
     no daemon makes a store of its own in `~/.local/share/nix/root` instead.
     The image has one, but the setting keeps it that way.
   - The profile checks `USER` and `HOME`: with the home volume at
     `/home/ubuntu` and both set to match, it ran in an MCR image whose uid
     1000 is `vscode` (_tested_).
   - It takes 0.3 s, and nvim runs from the profile after it (_tested_). It
     builds the user environment (`nix-env -i`) every time, as the last one
     went with the container's writes. podman's own seccomp profile allows
     user namespaces, even with every capability dropped (_tested_), so nix's
     build sandbox was there; under devjail's it won't be ("To try" 3).
   - nix in the box warns on every command that there's no internet access.
     Harmless.
4. A shell in the box doesn't find the profile's programs yet (_tested_): the
   fresh home volume has no `.profile` or `.bash_profile`, which an image's
   home skeleton brings, so a login shell doesn't read `.bashrc`. And
   `.bashrc` gets `~/.nix-profile/bin` from nix's `nix.sh`, which today only
   the host's `/nix` has. So the module's Home Manager module puts nix in the
   box's profile (the nix the image takes along anyway), which puts `nix.sh`
   in `~/.nix-profile/etc/profile.d`, and writes a `.bash_profile` that reads
   `.bashrc`. With it a login shell finds the profile's programs (_tested_
   2026-12-19).

The fallback, also tested ("To try" 7): a `/nix` volume per project, filled by
the box's own nix from what the host pipes in. Nix's own closure goes in with
tar and `--load-db`, then the rest with `nix-store --export` and `--import`. The
host checks the box's list of missing paths against its own, as the box could
add a path outside the closure, or an option (`--option plugin-files` with a
library from the checkout would load it into the host's nix). It costs 3.5 GB
per project and 10 s on a first fill, keeps the box's writes, and is about 40
lines of bash (`devjail/experiments/try-nix-volume.sh`, variant box-import). Not
`nix copy` into the volume: the host's nix followed the links the box planted
there.

Why not let `install.sh` set up Nix in each box instead (considered 2026-12-08):
every box would need the installer's host, the nix cache and GitHub on its list;
nixfiles' own derivations (the Home Manager generation, the plugin directory)
would build in the box, which runs into nix's build sandbox under devjail's
seccomp profile ("To try" 3); a box can't be root, so it needs a single-user
install, a second path beside the host's; and every project would download and
build the whole profile, after every `nix-update.sh` too. Nor a volume shared
between projects: its store is writable in the box, so one project's agent could
plant paths for another's. The image's layers can be shared, as each box writes
into a layer of its own.

Now `install.sh` does a full switch on every start.

`krun` can come on top later: `--runtime krun` runs the same box in a small VM
with the same arguments (nixpkgs' `crun` has libkrun built in).

### What's mounted

| In the box                                    | Mode                 | Notes                                                                                                                |
| --------------------------------------------- | -------------------- | -------------------------------------------------------------------------------------------------------------------- |
| The project's checkout                        | read-write           |                                                                                                                      |
| `.git`                                        | read-write           | A mount of its own, so the box can't rename it away; see [git](#git-in-a-shared-checkout).                           |
| `.git/hooks`, `.git/info`, `.git/commondir`   | read-only            | See [git](#git-in-a-shared-checkout).                                                                                |
| `.git/config`                                 | not mounted          | `chattr +i` on the host instead; see [git](#git-in-a-shared-checkout).                                               |
| `/nix`                                        | an image, shared     | The profile's image, writable into the box's own layer ([how](#starting-a-box)). Not the host's store or `/etc/nix`. |
| nixfiles                                      | read-write           | In the nixfiles box only, where it's the project. Other boxes get their profile from the host, so no checkout of it. |
| The proxy's socket                            | the only way out     |                                                                                                                      |
| Agent state (`~/.claude`, `~/.copilot`)       | a volume per project | Not shared: else one project's agent could plant something for another's.                                            |
| bash history                                  | a volume per project | As `bin/nix-devcontainer.sh` does now.                                                                               |
| `/etc/claude-code/managed-settings.json`      | read-only            | Pins the model; see [Agent config](#agent-config).                                                                   |

As the box gets only the profile's closure, whatever else sits in the host's
store stays out of it.

### Network

The container keeps the agent away from the host's files, not from the internet.
With an open network it can send the code and its token anywhere, take
instructions from any page it reads, and reach what listens on the host and the
local network. So the box gets no network but one door, with a doorman:

```mermaid
flowchart LR
    agent["Anything in the box"] -->|"connect me to github.com"| proxy{"Proxy:<br/>on this project's list?"}
    proxy -->|yes| site["github.com"]
    proxy -->|no| refused(["Refused and logged"])
    agent -->|"the model's API, placeholder token"| api["Proxy: only the chat paths,<br/>adds the real token"]
    api --> model["Claude or Copilot"]
    agent x--x|no other way out| internet["The rest of the internet"]
```

- **A proxy** is a program that makes connections for others. A firewall could
  block too, but by IP address, and many sites share and change theirs; the
  proxy is asked by name. It also needs no extra rights in the box.
- **TLS** is the encryption in `https`. The proxy sees which host is asked for,
  but not what's sent there. _Opening_ TLS means that the proxy decrypts and
  re-encrypts in between, with a certificate the box is told to trust. Only then
  can it tell reading `github.com` from uploading to it, but it also sees
  everything and is more to build and to break. So not at first.

How it's set up:

- The box has no network. A unix socket leads to the proxy, forwarded to a local
  port inside. No network also means no DNS, through which data can leak too:
  names are looked up by the proxy.
- The proxy runs in a container of its own, passes only the listed hosts, and
  logs every decision.
- **Shadow mode** builds the list: the same box, with the proxy allowing
  everything and logging what it would have refused. For the user's own work,
  not for an agent running free.
- **Addresses are checked too.** A listed name can be made to point at the host
  or the LAN, so the proxy looks the name up once, refuses private addresses
  unless the project lists them, and connects to the address it checked.
- **The model's API isn't on the list.** The proxy serves it under a name of its
  own, passes only the chat paths and adds the token. On the list, it would be a
  place to upload to: with someone else's key, the same host stores files.
- A refusal says why and which setting would allow it, and the agent can read
  the list, so it doesn't waste turns. Only the user can change it.
- A box starts only after its self-check: the proxy answers, a direct connection
  doesn't.
- Tools that ignore `HTTPS_PROXY` fail. What a list of hosts can't stop is an
  upload to a listed host with someone else's account (GitHub). That takes
  opening TLS.
- No nix daemon socket: the daemon builds fixed-output derivations outside the
  box, with the host's network, around any list.

Nearly every agent sandbox looked at works this way (2026-12-01, from their
documentation). Borrowed: no network plus a unix socket from Claude Code's
sandbox and OpenShell, the address check from Claude Code's, shadow mode and the
model's API as a service from nix-gizmos' agent-vm, the token outside for
Copilot from GitHub's agent firewall.

Which proxy (decided 2026-12-18): Squid, which GitHub's agent firewall uses, and
which nixpkgs has. Not one written for devjail. By its documentation (_to try_
with step 6):

- **The list** without opening TLS: an `https` connection starts with a
  `CONNECT` that names the host, and Squid allows or refuses by that name
  (`dstdomain`).
- **The address check:** Squid looks the name up itself and connects to the
  address it found, so a rule that denies private ranges (`dst`) holds.
- **Shadow mode:** allow everything; its access log has every host asked for.
- **What devjail adds** is glue: its config per project, generated from the
  project's settings, and the socket. Squid listens on TCP, so a `socat` beside
  it serves the unix socket, and one in the box turns `127.0.0.1:3128` back into
  it.
- **Not the model's token:** Squid can't add it without opening TLS (see Open
  2).

nix-gizmos' `egress-proxy` (microvm-policy, MIT) was the proposal before: about
800 lines of Go without dependencies plus its budget code, packaged as a flake.
It has the list, shadow mode, the log and the model's API as described, and
doesn't open TLS. Missing, by its source: the address check, and listening on a
unix socket. It's seven weeks old, by one author, hardly used, so: pinned, read
in full, and patched or forked. It stays a candidate for the model's API alone.
Claude Code's own `srt` only runs its proxy by itself when that opens TLS.

A start for the lists: the nix cache, GitHub where Nix needs it (flake inputs),
language and library docs, package registries. For work only its own endpoints,
so a wrong setting fails to connect instead of sending code out.

### Project settings

Projects need different hosts, agents and images, and their repositories are
shared with others, so the settings live on the host, outside every project.
Planned (the format is a proposal): one file per project, read by the launcher.

```json
{
    "path": "~/nixfiles",
    "variant": "personal",
    "agent": "claude",
    "nix": true,
    "hosts": ["cache.nixos.org", "github.com", "api.github.com"]
}
```

```mermaid
flowchart LR
    subgraph public["nixfiles (public)"]
        base["Variant: agent, profile, base hosts"]
        personal["Personal projects"]
    end
    subgraph private["A private repository"]
        work["Work projects and hosts"]
    end
    base --> directory
    personal -->|switch| directory
    work -->|"to settle: sops or a path"| directory["~/.config/devjail/projects/ on the host"]
    directory --> launcher["Launcher"]
    directory --> proxy["Proxy"]
```

- Never mounted into a box, so the agent can't widen its own list. In the
  nixfiles box it can edit the source, which has no effect until the user
  switches, after reviewing the diff.
- Work's part can't be in nixfiles, which is public, nor go through a Nix
  string, as the store is world-readable. It goes in the private repository.
- Found by the project's resolved path, so a symlink can't hide a work folder.
  Anything unclaimed is personal, unless it looks like work (its path or git
  remotes): then the launcher stops. An override only goes towards work, never
  from one work variant to another.

### Variants: which model may see what

Company code and secrets go only to a model under the company's contract:
Copilot through the work org's seat, Claude only if work has a contract for it.
The user's own Claude subscription and personal Copilot are for personal
projects. It's fixed per box, not per prompt, so picking wrong can't happen.

- A variant is a profile, in place of the one `container` profile now: a shared
  devjail module (nvim, agentic.nvim, shell, agents) plus a small module with
  what differs: tools, agent and token, base hosts, model pin. Adding one should
  be a new module and an entry in a list, not edits across scripts. Each is
  named `devjail-<what it's for>`: `devjail-rust` first (decided 2026-12-19).
- A box refuses another variant's projects before it mounts anything.
- A box gets only its own variant's token, never two.
- Models: the work org's Copilot policy decides what the work account gets.
  Copilot CLI: `--model` or its config. Claude Code: managed settings pin
  `model` and may limit the picker (`availableModels`; check).
- The variant's name shows in `config/claude/statusline.sh`, the bash prompt and
  agentic.nvim's window.

### git in a shared checkout

The host's shell prompt runs `git status` in the project (oh-my-posh,
`fetch_status`), and git runs programs named in files the agent could write. So
in the box `.git` is writable, for staging and local commits, but for what
decides what git runs.

What the agent could use, all _tested_ against the host's git:

- `core.fsmonitor` in `.git/config`.
- A clean filter (`.git/config` plus `.gitattributes`). It runs on `git status`
  too, also with `core.fsmonitor` overridden in the environment.
- A `commondir` file that points git at another directory's config.

So the box gets this (decided 2026-12-18, _tested_ with "To try" 2), and in it
git status, commits and staging a hunk as gitsigns does all work:

- **`.git` as a mount of its own**, writable. Without it, the box renamed all of
  `.git` away, ran `git init`, and the host's next `git status` ran the fresh
  config the box wrote; with it, the rename fails, busy.
- **`.git/hooks` and a `commondir` holding `.`, read-only.** Writes fail with
  "Read-only file system", renaming or removing them with "Device or resource
  busy". `.git/info` too (2026-12-20; _to try_ in a box): its `exclude`
  could hide a planted file from a review, its `attributes` and `grafts`
  change what a diff or the log shows.
- **`.git/config` with `chattr +i` on the host**, and no mount. A mount on it
  doesn't hold: git on the host replaces the file at every config write (a lock
  file renamed over it), and the kernel then detaches mounts on the old file in
  other mount namespaces. The box then saw the new file, writable: it set
  `core.fsmonitor` there, and the host's next `git status` ran it. The flag
  holds for every writer: the box's writes fail with "Operation not permitted",
  and so does the host's own `git config`, loudly and without a lock file left
  behind. It works on tmpfs too.
  - `devjail lock` once per project, which runs `sudo chattr +i` on it. The
    launcher checks the flag at each start (`lsattr`, no sudo) and stops with
    that command when it's missing. It never sets the flag by itself, so
    root is asked for only when the user asks for a lock (2026-12-20).
  - A deliberate change: `devjail unlock`, the change, `devjail lock`. The
    change replaces the file, so the flag goes on after it. `unlock` is
    refused while the checkout's box runs, and the launcher starts no box
    until the next `lock`, so no box ever runs with the config writable.
  - Host commands that write the config fail now: `git remote add`,
    `git push -u`, lazygit setting an upstream. `rm -rf` of the checkout
    fails on it too (seen 2026-12-20): `devjail remove <folder>` shows what
    would be lost (changes not committed, commits on no remote, the home
    volume), asks, then takes the flag off and removes the box's home volume,
    the folder, and its line in the checkouts list. `--yes` skips the question
    only, for a script (2026-12-28). It takes a half-removed checkout as well,
    and never the current folder by default. Tried with stand-ins for `sudo`,
    `chattr`, `lsattr` and `podman`, and for real (2026-12-23, `--yes`
    2026-12-28).
- **No upstreams** (to see how it feels), as they're the config writes of daily
  work: the first push of a new branch, a branch checked out from the remote.
  `devjail push` pushes the commit to `refs/heads/<branch>` by name, which
  creates the branch on the remote at its first push and writes no config.
  Signing (`commit-tree -S`, `update-ref`; the key from the host's global
  config) touches only objects and refs too. The launcher sets
  `branch.autoSetupMerge = false` in the box through `GIT_CONFIG_COUNT`, so a
  branch started from a remote one doesn't try to record an upstream either. Not
  the profile (decided 2026-12-19): the module would have to write
  `~/.config/git/config`, which clashes with a user's own `programs.git`. The
  price: no ahead/behind in the prompt and lazygit, and `git pull` naming the
  branch.

Not taken for the config: a check at the launcher's exit (the box stays up all
day while the user runs git in a host pane, whose prompt runs `git status` long
before), a `git` wrapper on the host that compares the config before each run
(more code on every git call, and a bug in it breaks git on the host), and the
popup mounting the file again after its own writes (covers only those).

What that leaves, and what to do about it:

- A new repository in a subfolder runs its config after a `cd` there
  (_tested_), as a `.git` or a bare layout. `host-shell.bash`, loaded by
  `eval "$(devjail init bash)"` in the host's `~/.bashrc` after the prompt's
  setup (2026-12-22; the host module adds that line to Home Manager's bashrc,
  `devjail.enableBashIntegration`), pins `GIT_DIR` and `GIT_WORK_TREE` at each
  prompt to the checkout's own `.git`, so git looks for no repository there
  (_tested_ 2026-12-20). It does so in every checkout listed in
  `~/.local/state/devjail/checkouts`, which the launcher writes before a box
  first sees one and never prunes, as what a box planted stays after it
  stops. A `GIT_DIR` the user set it leaves alone; the exported
  `DEVJAIL_GIT_PIN` tells a shell started from a pinned one (the panes of a
  tmux server started there) that the pin isn't the user's. The price: git there
  sees only the checkout's own repository, from a submodule's folder too. Every
  name the guard leaves in the shell starts with `DEVJAIL` (`__devjail` for its
  functions). Not covered: a
  command line that enters the checkout and runs git at once, before the next
  prompt, and host programs not started from such a shell. The launcher also
  warns about planted repositories at a start, a join and the last shell's
  exit.
- A planted submodule got past the pin (_tested_ 2026-12-22): a nested
  repository with `core.fsmonitor` in its config and a gitlink for it in the
  index, which the box writes when it stages, and the pinned `git status` and
  `git diff` went into it and ran its config. No `.gitmodules` needed. A real
  submodule is no safer: its config in `.git/modules/<name>` is the box's to
  write. So with the pin the guard adds settings, through `GIT_CONFIG_COUNT`
  after any entries the user set and taken off again outside the checkout
  (2026-12-22): `diff.ignoreSubmodules=dirty`, under which status and diff
  compare a submodule's commit with its gitlink from its refs and never run
  git in its work tree (`untracked` and `none` do, _tested_), so a moved
  submodule still shows; `status.submoduleSummary=false`;
  `submodule.recurse=false`, `fetch.recurseSubmodules=false` and
  `push.recurseSubmodules=no`; and `core.hooksPath=/dev/null` (see the hooks
  below). In `tests/host-shell-test.sh`. The launcher's scan finds a nested
  `.git`, but only at a start, a join and the last shell's exit, and a real
  submodule's `.git` file would make it warn at every start.
  - Proposed (2026-12-22), for real submodules: an inventory of the repositories
    in the checkout besides its own (those in `.git/modules`, a nested `.git` or
    bare layout), with a hash of each one's config and hooks, kept in devjail's
    state on the host. The scan then warns only about what differs from it: a
    repository that's new, gone, or has another config or hooks. Taken at
    `devjail lock`, as adding or initialising a submodule writes `.git/config`
    and so happens on the host while unlocked anyway; for a checkout locked
    before, at its first start. Compared at each start, join and last exit, and
    by the popup before it runs git. Open: whether a difference at a start
    refuses the box until the user has looked (and accepted it with a new
    inventory), or only warns, as at a join. Later, so the host can fetch and
    push a submodule itself: `devjail lock` makes each one's config immutable
    too, and the launcher mounts its `hooks` and `info` read-only, as for the
    checkout's own.
- `git rebase --continue` on the host runs commands from a todo list in `.git`:
  finish in the box what was started there.
- A `core.hooksPath` inside the project: the launcher refuses it.
- A read-only hook that runs a file from the project (as those of pre-commit and
  husky do): `git push` on the host then runs what the agent wrote (_tested_
  with `pre-push`). So git on the host runs with `core.hooksPath=/dev/null` in
  these projects: the popup passes it, in a host shell the guard sets it
  (2026-12-22). Git LFS pushes through that hook, so there `git lfs push` goes
  first.
- pre-commit runs in the box, at a commit there (decided 2026-12-12). Its hooks
  run what `.pre-commit-config.yaml` names, a file the agent can write, so on
  the host they would run the agent's code; in the box they also find the
  project's tools. The hook `pre-commit install` writes is generic (it calls
  `pre-commit` from `PATH` and reads the config from the project), so it should
  work as a read-only file: to try. Hooks of the `pre-push` stage don't run on
  the host: run them in the box before pushing
  (`pre-commit run --hook-stage pre-push`), or leave them to CI. pre-commit
  fetches its hook repositories on first use, so their hosts go on the
  project's list; private ones need a credential from the proxy (see
  [Credentials](#credentials)).
- Nothing in the box can change `.git/config`: a remote or an upstream is set
  on the host, with the flag off.
- A mount needs a file to land on, so the launcher writes `commondir` into the
  project's `.git`, where the host's tools see it too. They don't mind: git
  gives the common dir as an absolute path instead of `.git`, lists no extra
  worktree, and lazygit, gitsigns and the prompt show the state as without it
  (_tested_ 2026-12-18). Not for a worktree, which has a `commondir` of its
  own.
- On the host only git in a mounted project: no builds, nvim, direnv or agent
  (an agent's project settings can hold hooks, written from the box).
- The host's clipboard: programs in the box can set it through the terminal (OSC
  52), so look at what gets pasted into a host shell.
- The agent can stage and commit, so "staged means accepted" isn't enforced.
  It's a rule for the agent, and for nixfiles the user reviews the diff before a
  switch, whatever was committed.

### Credentials

Pushing and fetching need an ssh key, and in some projects committing needs a
signing key. Everything else git does is local. As the checkout is shared,
what's committed in the box is there for the host at once.

| Option                                      | Exposure                                                                                                                                      | Convenience                |
| ------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------- |
| Keys mounted in the box                     | Total: the agent can copy them.                                                                                                               | High                       |
| The host's ssh agent forwarded              | Keys can't be copied, but the agent can use them for everything they open, as long as the box runs.                                           | High                       |
| An ssh agent of its own, one limited key    | `ssh-add -c` asks per use, `-h` ties the key to one host, a deploy key to one repository. ssh becomes a second way out, past the proxy's log. | Middle, a prompt each time |
| **A tmux popup on the host** (built)        | None: no key, socket or request path in the box.                                                                                              | High: one key, same window |

The popup (built 2026-12-22, `devjail push` and `devjail popup`): the box runs
in a pane of the host's tmux, and while a shell of the box runs there the
launcher marks that pane with the checkout (`@devjail_checkout`, a pane option),
and unmarks it however the launcher ends, Ctrl+C and a closed pane included
([The launcher](#the-launcher), step 8). A binding in the host's tmux reads the
mark and opens `tmux display-popup` running `devjail push` on the host, with the
host's keys; in a pane without the mark it says there's no box. The popup closes
on Enter once the push is done. The agent can't press the key or set the mark,
as it has no way to the host's tmux. In nixfiles the binding is `M-g` in
`config/tmux/tmux.conf`, elsewhere one line to add by hand:
`bind -n M-g run-shell -b 'devjail popup "#{client_name}" "#{pane_id}"'`.
`devjail push` also works in a host shell in the checkout.

What `devjail push` does, taking nothing the box can fake:

- Fetches the remote first, so the box sees fresh `origin/*` to rebase onto.
  The remote is `origin`, or the only one in `.git/config`, or `--remote`;
  never one git would take from the legacy `.git/remotes` or `.git/branches`,
  which the box can write. Then it asks the remote for its branches
  (`ls-remote`), as `refs/remotes` is the box's to rewrite.
- Takes the checked-out branch and its commit once, so what's shown is what's
  pushed, even when the box commits on meanwhile. A detached HEAD is refused.
- Shows the branch, the remote, and the commits the remote lacks (those on
  none of its branches), with their authors; `d` and `s` show them with diff or
  stat in `less`, `p` pushes, anything else doesn't (`y` too, which pushed
  until 2026-12-22).
- A branch the remote has at a commit the local one lacks, after an amend or a
  rebase in the box, or someone else's push: the summary says it needs a force
  push and lists what the remote's branch loses; `r` shows the two as a
  `git range-diff` in `less`; `P` pushes it, while `p` says it needs `P` and
  asks again (built 2026-12-22). A separate key, so pushing out of habit never
  overwrites. `P` on a fast-forward pushes it as `p` does. On the remote's
  default branch, as its own `HEAD` names it (`ls-remote --symref`), not the
  box's `refs/remotes`, the summary adds a warning, and `P` works as on any
  branch. Refused there at first (2026-12-22), which blocked amending on `main`
  in tsk, where `main` is the only branch; a forge's branch protection guards
  shared ones.
- Pushes that commit by its hash to `refs/heads/<branch>`, with
  `--force-with-lease` on the remote's state it showed (none, for a new
  branch), so a remote that moved meanwhile refuses, a force push included.
- Shows the real commits: replace refs off (`GIT_NO_REPLACE_OBJECTS`),
  `.mailmap` off, and the commit-graph and bitmaps off, files in `.git` the box
  writes and git trusts for parents and reachability. Control characters in
  commit text show as `?`, so escape codes in a message can't hide lines of the
  summary.
- Refuses a symlink anywhere in `.git` (the host's git would write refs,
  reflogs or packs through it), `objects/info/alternates` with entries (it
  shows them; to push, remove the file), a `shallow` file, and Git LFS (its
  pre-push hook is off here, and `.lfsconfig`, which says where the objects
  go, is the box's). An alternates file with only empty lines and `#`
  comments passes, as git skips those: Claude Code's sandbox leaves an empty
  one behind as a mount point, with other empty placeholders in `.git`
  (`config.worktree`, `remotes`, `lfs`, …) and `.claude-sandbox-noreplace`
  folders (seen in tsk, 2026-12-21). No subcommands to show, remove or fill
  it (decided 2026-12-22): the refusal shows it, `rm` removes it, and an
  entry has no use here, as the box sees nothing outside the checkout.
- Runs git with the guard's settings, read from `host-shell.bash`: no hooks, no
  submodules. When the commits move a submodule it warns that the submodule's
  commit must be on its remote first, as it doesn't push submodules.
- _Tested_ by `tests/push-test.sh` (2026-12-22), without tmux, and by hand on
  the host, the popup too (2026-12-23; the Python, 2026-12-29).
- Not yet: signing (below), Git LFS and submodules. A race left:
  between its checks and git's writes the box could swap a folder in `.git`
  for a symlink, timed just so.
- lazygit later, devjail's own script first (2026-12-22): lazygit reads
  `<git dir>/lazygit.yml`, which the box can write, and `.lazygit.yml` in
  every folder above the repository up to `/`, skipping those tracked by an
  enclosing repository (its source, `getPerRepoConfigFiles` in
  `pkg/gui/gui.go`, 2026-12-22). No flag or variable turns that off:
  `LG_CONFIG_FILE` replaces the global file only, `LG_OVERRIDE_CONFIG_FILE`
  overrides keys but can't remove what the box adds. Many keys run commands
  (`git.diffRenderers`, `customCommands`, `os.edit`, `os.open`,
  `os.shellFunctionsFile`, the clipboard commands). So it waits for an empty
  read-only file the launcher mounts at `.git/lazygit.yml`, as for
  `commondir`; above the checkout no box writes. Its submodule view opens a
  submodule as a repository, with that submodule's own `lazygit.yml` and
  config, so not before the submodules' configs are locked too (above). It
  runs git with the popup's environment, the guard's settings included.
  Wished (2026-12-23), for more involved work than a push and for its
  colours; the proposal for a checkout without submodules, as tsk is:
  - The launcher writes an empty `.git/lazygit.yml` and mounts it read-only,
    as for `commondir`.
  - The popup offers lazygit on a key, with the guard's environment and
    lazygit's settings from a file of the popup's (`LG_CONFIG_FILE`), not
    `config/lazygit/config.yml` alone.
  - That file turns off what opens a host program on the checkout
    (2026-12-23):
    - `e` (`os.edit`) would start the host's nvim on files the box wrote. With
      nixfiles' config, nvim starts language servers that run the project's
      code: rust-analyzer runs `build.rs` and proc macros, and lua_ls runs the
      plugin a `.luarc.json` names. It runs as the host's user, outside any box.
      That config has no `exrc` or direnv (checked 2026-12-23), but every plugin
      that reacts to a file is more of the same.
    - A bare nvim (`nvim --clean`, modelines off) closes most of that: no
      config, plugins or language servers. What's left: nvim's own parsers on
      files the box wrote, and `:w` writing through a link the box put in place
      of a file, to wherever it points on the host. And it's an nvim without the
      user's config.
    - Proposed instead: `e` opens the file in the box, where running the
      project's code is fine. The popup runs `podman exec --tty` of the
      box's nvim on that path, which is the same in the box. Better still,
      if the box's nvim listens on a socket at a fixed path in the box, it
      sends the file to the nvim already open in the box's pane
      (`nvim --server … --remote`), as `nvim-remote` does for lazygit in
      nvim ("nvim wishes" in `TODO.md`).
    - `o` (`os.open`) hands the file to whatever program the desktop picks
      for its type, outside any box: a browser, a PDF or image viewer
      parsing a file the box made, an office suite with macros. No safe
      version, so it stays off.
  - A checkout with submodules gets no lazygit until their configs are
    locked.
  - _To check_: how much of lazygit's own pushing and fetching keeps to
    `devjail push`'s rules (the remote from `.git/config` only, the lease,
    no `refs/remotes` trusted); else lazygit for the log, branches and
    diffs, and `p` and `P` stay `devjail push`'s. Commits stay in the box,
    where pre-commit runs (see the end of this section).

```mermaid
sequenceDiagram
    actor User
    box rgba(137, 180, 250, 0.25) The box: one container
        participant Nvim as nvim
        participant Agent as Agent
        participant Checkout as Checkout, mounted from the host
    end
    box rgba(166, 227, 161, 0.25) The host
        participant Popup as tmux popup
    end
    participant Forge

    User->>Nvim: prompt
    Nvim->>Agent: ACP
    Agent->>Checkout: edit files
    User->>Nvim: review the changes
    Nvim->>Checkout: stage, commit (hooks run here, no keys needed)
    User->>Popup: Alt key in the host's tmux
    Popup->>Checkout: read the commits (same files, on the host)
    Popup->>User: commits about to be pushed
    User->>Popup: confirm
    opt The project signs its commits
        Popup->>Checkout: sign them, with the host's key
    end
    Popup->>Forge: git push, with the host's ssh key
```

- It shows the commits and their diff before pushing, as the agent can commit.
- The key belongs to the Alt layer, see `README.md`: `M-g`, taken from
  readline's `glob-complete-word`.
- Fetching: every push fetches first; with nothing to push, that's all it does.

Signing doesn't go in the box either. A signature says a commit is the user's,
and with the key or its agent in reach, the coding agent could sign anything as
the user. Limiting the key, as for pushing, doesn't help: signing is the very
thing it would be allowed to do. So the host signs before pushing (proposed):

- Commits in the box are unsigned, made with the hooks, and the host signs the
  ones not pushed yet, after showing them. `git commit-tree -S` per commit and
  `git update-ref` do it without touching the files or the index, and without
  running hooks again (_tested_ on a toy repository with an ssh key; merge
  commits not). A rebase with `--gpg-sign` works too, but writes to the
  checkout while the agent works in it. The commits get new hashes.
- The box needs signing off, else a commit fails there (_tested_): through
  `GIT_CONFIG_COUNT`, as that also overrides the project's read-only
  `.git/config`.
- The signature covers what the agent wrote too, so the diff comes first.

Committing on the host instead, in the popup, would rewrite nothing, but
pre-commit would then run on the host, or not at all (see
[git](#git-in-a-shared-checkout)), so it's out (2026-12-12).

If the box itself ever needs credentials (private dependencies while building),
the proxy adds them: the box speaks plain HTTP to a name the proxy serves, which
adds a read-only token and TLS on the way out. Nothing in the box to steal, and
no TLS to open. git gets there through `url.<base>.insteadOf`.

### The model's token

The one secret a box could hold. Proposed is that it doesn't: the box gets a
placeholder and the agent's API address points at the proxy, which adds the real
token on the way out, without opening TLS. The fallback is the token inside, as
narrow as possible. Either way it's on the host in sops, so a rebuild costs
nothing.

- **Copilot.** GitHub does this for its own agent: `COPILOT_API_URL` and
  `COPILOT_PROVIDER_BASE_URL` point at the proxy, `COPILOT_OFFLINE=true` skips
  the login, and Copilot's own web tools are off. The box then needs no GitHub
  host at all. The token itself: a fine-grained one of the account, with only
  the "Copilot Requests" permission. Check that the seat and the organization's
  policy count then; Copilot CLI may have a policy of its own, next to VSCode's.
  Inside the box it's `COPILOT_GITHUB_TOKEN`.
- **Claude.** `ANTHROPIC_BASE_URL` points at the proxy. Documented for API keys.
  With a subscription, nix-gizmos passes the client's token through. Whether the
  proxy can swap a placeholder for the one from `claude setup-token` is to try,
  and whether Anthropic's terms are fine with it to check. Inside the box it's
  `CLAUDE_CODE_OAUTH_TOKEN`; then `api.anthropic.com` must stay off the list, so
  the token only works on the chat paths.

### Agent config

The container is the security, so the agents' config in a box stays simple:

- No permission rules, no prompts, and no bwrap sandbox within the box (which
  would need the user namespaces that the seccomp profile denies). Claude Code's
  settings on the host have `permissions.disableBypassPermissionsMode` set to
  `"disable"`, so the box needs settings of its own.
- The exception isn't security but contract: the model pin, in managed settings
  the agent can't write.
- Read-only, from the profile: settings, instructions, skills. State goes to the
  volume.
- Instructions: the host's rules about the scratchpad and `claude-diff` /
  `claude-take` lose their reason. Review them then, together with Copilot's
  `AGENTS.md`.
- No prompts before the network list works: until then nothing limits what
  leaves the box.

Installed from nixpkgs, through the profile: Claude Code (its wrapper brings its
own dependencies), `claude-agent-acp` (0.36.1) and `github-copilot-cli` (1.0.61
in nixfiles' nixpkgs). The images need nothing. nvim on the host stays, without
the agent plugins; one nvim config for both, with a flag from the profile, as
`nix_languages.lua` does for languages.

agentic.nvim itself, why it was chosen and what it does with permissions: "How I
take in changes" in `TODO.md`.

### The module

Decided 2026-12-19: the box is built as a module of its own from the start, so
it can be published once it has matured. Until then it lives in nixfiles, in a
folder of its own, and nixfiles uses it only the way a stranger would.

- **Where:** `devjail/` at the root of nixfiles: `flake.nix`, `nix-image.nix`,
  `home-module.nix`, `tests/`, `experiments/`, this README, later the launcher.
  Later still a repository of its own, taken back in as a flake input by URL, as
  the nvim plugins are.
- **A flake of its own** (2026-12-19): `devjail/flake.nix`, taken in by
  nixfiles as `inputs.devjail.url = "path:./devjail"`, its nixpkgs and
  home-manager following nixfiles' own. With Nix 2.35.1 such an input is
  locked by its path only, without a hash, so an edit in the folder reaches
  nixfiles without a re-lock (_tested_ 2026-12-19 on a toy flake). It fences
  nothing in: the toy's sub-flake read `../outside.txt`, as its source is the
  parent's, so the rule below stays a rule. What it gives: the outputs move
  with the folder unchanged, and its inputs are its own and declared. No
  `devjail/flake.lock` yet: its checks run through nixfiles' flake, on
  nixfiles' pins. `nix flake check ./devjail` on its own would write one,
  with pins of its own; it gets one when it's published.
- **Its outputs** (built 2026-12-19 in step 4.2, but the launcher):
  - `homeModules.devjail` (`home-module.nix`): what every box's profile needs,
    nothing of nixfiles' own. nix in `home.packages`, the same package the image
    takes along, so `nix.sh` is in `~/.nix-profile/etc/profile.d`; and a
    `.bash_profile` that reads `.bashrc`, unless Home Manager's own
    `programs.bash` writes one. Boxes only: on a host with a single-user
    install, nix-env would refuse a second nix in the same profile.
  - `lib.mkNixImage` (`nix-image.nix`): the image of a Home Manager
    configuration's activation package and nix, grown from the experiment's
    `nix-image.nix`. It takes the configuration only,
    `mkNixImage { homeConfiguration }`, and the nix and dockerTools from its
    `pkgs` (decided 2026-12-19): so the nix that runs `activate` in the box,
    and the store database the image holds, always come from the profile's
    own nixpkgs, and it needs no system of its own. A `pkgs` argument would
    let a caller pass another nixpkgs, and with it another nix than the
    profile carries. Every profile's image is named `devjail-nix`, told apart
    by its tag. Its labels carry what the launcher needs, read with
    `podman image inspect` instead of being told: `devjail.user`,
    `devjail.home`, `devjail.activation-package` and `devjail.nix` (the
    store paths of the two, for `activate` and the `PATH` it needs).
  - `checks.x86_64-linux` (`tests/checks.nix`), see Tests below.
  - `packages.x86_64-linux.devjail` (`launcher/`, `launcher.nix`; built
    2026-12-20 in bash, in Python since 2026-12-29): the launcher, linted and
    type-checked at the build (ruff, mypy). The package has the programs it
    needs (git, less, `lsattr`, `chattr`, `du`, `rm`) in a folder beside the
    modules, which the launcher puts on its own `PATH`; a wrapper would be
    skipped by the popup, which starts `devjail.py` itself. podman and nix stay
    the host's own. `launcher.sh`, the bash it was, stays for some days of use
    (step 4.8 of [`docs/devjail.md`](../docs/devjail.md#plan)). `devjail.py` is
    the program, `command_line.py` its arguments and help (argparse), `main.py`
    runs the subcommand, then a module per part: `start.py` enters a box,
    `new_box.py` sets one up, `shell.py` runs the shell, `leaving.py` and
    `exit_watch.py` see to the way out. `push.py` asks and pushes, with
    `push_checks.py` for what it refuses, `push_plan.py` for what goes where,
    `push_views.py` for what it shows and `host_git.py` for the git it runs; the
    popup is in `tmux.py`. The program's first line has Python take nothing from
    the checkout it starts in, which the box can write (`-I`), nor any package
    beside the standard library (`-S`). Without `-I` it refuses to run.
    `pyproject.toml` has the settings of black, ruff, mypy and pyright.
  - `homeModules.host` (`host-module.nix`, 2026-12-20): the host's side.
    `devjail.enable` puts the launcher on `PATH`; `devjail.nixImage` (the
    flake installable of the boxes' `/nix` image, evaluated at each start),
    `devjail.defaultImage` and `devjail.refusePaths` go into
    `~/.config/devjail/settings.json`, written by a switch only.
    `devjail.enableBashIntegration` (on by default, 2026-12-22) adds
    `eval "$(devjail init bash)"` at the end of Home Manager's bashrc; without
    `programs.bash`, that line goes in `~/.bashrc` by hand. The guard comes
    with the launcher's package, which prints it from the store, so there's
    no file to install.
  - The host's tmux is the user's own, and devjail brings no snippet for it
    (2026-12-22): its order and keys are personal, and tmux has no `eval`. What
    it needs: `set -s get-clipboard off` (see
    [Starting a box](#starting-a-box)), and later the popup's binding. A
    `devjail check` could later report a missing one.
- **nixfiles' outputs** use those, without passing them on:
  `packages.x86_64-linux.nix-image-<profile>` for each profile a box runs:
  `nix-image-devjail-rust` in 4.3. `nix-image-container` is the container
  profile with the module added through `extendModules`, for its image only:
  that profile is work's, switched in its dev-container on the host's `/nix`,
  where the module's nix would be a second one, so it stays as it is. Its
  image is for trying the module. Its `checks.x86_64-linux` build those
  images and run devjail's checks, as `devjail-<name>`.
- **Tests:** two kinds, as a box needs podman, which nix's build sandbox
  doesn't have.
  - `nix flake check` from nixfiles' root, in nix's sandbox: devjail's checks
    build a small configuration of their own with the module, and its image.
    `devjail-home-module`: the generation's `.bash_profile` is the module's and
    reads `.bashrc`, the profile has `nix.sh`, its nix is the one the image
    labels, and with `programs.bash` the `.bash_profile` is Home Manager's.
    `devjail-nix-image`: the stream script builds, and the image's config has
    exactly the four labels, matching the configuration, and files owned by root
    (uid and gid 0), which a box needs to own its store ("To try" 8). nixfiles'
    `nix-image-container` builds the stream script of the container profile's
    image. Evaluated outside nix's daemon and checked against the container
    image's outputs in the store (2026-12-19); the build is to run on the host.
    `devjail-push` (2026-12-22) runs `tests/push-test.sh` on the package:
    `devjail push` against a bare repository as the remote, with a new branch, a
    fast-forward, "n" and "y", nothing to push; an amend, a rebase and someone
    else's push, which "p" doesn't push and "P" does, a remote that moves before
    "P" (the lease refuses) and an amended default branch (a warning, then the
    same keys); hooks and a planted submodule's config don't run; replace refs,
    `.mailmap` and escape codes in a message don't change what's shown; a
    detached HEAD, a symlink in `.git`, alternates with an entry (shown), a
    shallow file, Git LFS and a remote only in `.git/remotes` are refused, while
    alternates without entries pass; `GIT_OBJECT_DIRECTORY` in the environment
    changes nothing; `--wait` waits for Enter. 48 checks, all passed outside
    nix's sandbox on both launchers (2026-12-29). `devjail-exit` (2026-12-22)
    runs `tests/exit-test.sh`: the launcher's "On exit" section, taken from
    `launcher.sh` as it is, with stand-ins for podman and tmux, ended normally,
    by a refusal and by SIGINT, SIGTERM and SIGHUP to its process group. The
    pane is unmarked every time, an unfinished box is stopped, the last-one-out
    stop runs, the scratch log goes, and the exit status stays; with nothing to
    undo, nothing runs. 11 checks, all passed outside nix's sandbox
    (2026-12-22). `devjail-host-shell` (2026-12-20) runs
    `tests/host-shell-test.sh` on the package, the host's side of the
    planted-repository defence against a canary, with bash and git only: without
    the guard both layouts fire (so the canary works),
    `safe.bareRepository=explicit` stops only the bare one, with the guard
    neither fires from any folder below them, also in a real interactive bash;
    the pin clears outside the checkout, keeps a `GIT_DIR` the user set, clears
    an inherited one, keeps the exit status, takes the innermost listed checkout
    and goes by the real path; a planted submodule fires through `status` and
    `diff` without the guard and with the pin alone, and stays quiet with the
    guard, while a moved submodule commit still shows; the settings go after
    entries the user set, are taken off outside the checkout (also in a shell
    that inherited them), and the guard adds itself once; `devjail init bash`
    prints the guard, and an interactive bash loading it that way pins too. 43
    checks, all passed outside nix's sandbox (2026-12-28); run by hand with
    `devjail/tests/host-shell-test.sh`. The launcher's scan, which it also
    tested until then, moved to `launcher-test.sh`. `devjail-launcher`
    (2026-12-28) runs `tests/launcher-test.sh`: the whole launcher from the
    outside, by its command line, its messages and what it asks of `podman`,
    `nix`, `sudo`, `chattr`, `lsattr` and `tmux`, which are stand-ins
    (`tests/stand-ins/`). The stand-in podman runs the box's commands for real,
    in sessions of their own but without walls, so shells, signals and the exit
    watch are real too. It checks the refusals before any box; `lock`, `unlock`
    and `remove`; the exact `podman run` arguments and the box's name, also for
    a path with an `é`; the memory limit from the settings; what `activate` and
    the self-check stop; a command's arguments, input, output and status;
    joining, and the last one out; a closed pane, a SIGKILL and a Ctrl+C, alone
    and beside another shell; the scan; the pane's mark and the popup. 129
    checks, all passed outside nix's sandbox (2026-12-28), in about 20 s.
    Against 23 copies of the launcher with one thing broken in each, it failed
    every time. It knows nothing of how the launcher is written, so the port to
    Python takes the same test. Added since (2026-12-29): Python modules planted
    in the checkout aren't imported, which a port without `-I` fails, and a
    signal during a shell unmarks the pane. 143 checks, all passed outside nix's
    sandbox on both launchers (2026-12-29). `devjail-unit` (2026-12-29) runs
    `tests/unit_test.py`: the launcher's modules, for what can't be asked from
    the outside or what `launcher.sh`, which the suites take too, does
    otherwise: `refusePaths` it can't read, the names of boxes, which existing
    home volumes go by, a Ctrl+C a command handles itself, leaving a box as
    `exit-test.sh` checks it for the bash, and for `push` a guard file without
    settings it can use and a symlink very deep in `.git`.
  - The suites take the launcher to test as an argument, an executable file
    (`image-test.sh` as `--launcher <file>`), by default `launcher/devjail.py`
    (2026-12-29). All but `exit-test.sh`, which cuts its section out of
    `launcher.sh`.
  - `devjail/tests/image-test.sh <image installable> [command line…]` on the
    host tests an image in a real box, started by the launcher beside it
    (2026-12-28; before that with a copy of its `podman run` arguments). In a
    throwaway checkout: the launcher refuses it before `devjail lock` and starts
    a box after; a login shell finds the profile's nix and runs each command
    line; git works in the box, and the checks of `try-git-mounts.sh` for the
    chosen mounts hold; `unlock` and `remove` are refused while the box runs;
    the box stops with its last shell and keeps its home volume;
    `devjail remove --yes` leaves nothing. One `devjail --` command holds the
    box open meanwhile, as each check would otherwise start a box of its own.
    The command's status comes back as a line of output, so a launcher that
    fails can't pass for a box that refuses. It needs no answers, only sudo for
    `lock` and `remove`: a password on the terminal, or none, as on a CI
    machine. Tried with stand-ins for `podman`, `nix`, `sudo` and `chattr`
    (2026-12-28): all checks pass, missing protections fail, and a failure or
    Ctrl+C at any point cleans up. _Tested_ on the host the same day: all
    passed. That `activate` runs without network isn't checked any more, as the
    launcher's boxes have one until the proxy (step 6).
  - Added to it (2026-12-28), what only a real box can show: repositories the
    box plants leave a canary quiet in a host bash with the guard, and the
    launcher warns about them and about a skip-worktree mark when the last shell
    leaves; `memory.max`, `memory.swap.max` and `pids.max` are the limits podman
    was given, and `/etc/hosts` doesn't name the host; Ctrl+C on a command
    without a terminal, beside another shell, ends it in the box; a next box has
    the home volume's files but not what the last one added to `/nix`. What the
    box reaches on the network (a service on the host's loopback, the LAN's
    gateway, the internet) is reported as `INFO`; with the proxy (step 6) those
    become checks. _Tested_ on the host the same day, all passed: the host's
    loopback refused, the gateway and the internet open.
  - CI waits until the module is published; `image-test.sh` can run there as
    it is (2026-12-28). It needs a VM rather than a container (`chattr +i` is
    root's, on a file system that takes the flag), sudo without a password,
    rootless podman new enough to mount a `subpath` of an image, nix, network,
    and memory for the launcher's 6 GiB reserve plus a box. A NixOS VM test
    with podman in it would run boxes under `nix flake check` too, but needs
    KVM and a base image from dockerTools; worth it once the launcher's checks
    guard something.
- **Rules for the code in it:** nothing from the rest of nixfiles: no
  `lib/common.sh`, no `link`, none of its profile names, user names or paths.
  What differs per user comes in as arguments, options or the settings in
  `~/.config/devjail/` (see [Project settings](#project-settings)). The
  security-critical code stays in that one folder, small enough to review.
- **Not generalised early:** it does what the Rust, nixfiles and work boxes
  need. Docker, macOS, other shells or agents wait until someone asks.
- **The experiments** in `experiments/` (in nixfiles' `docs/` until 2026-12-20)
  stay as they are. They build from nixfiles' container profile and break the
  rule above: they're the record behind the _tested_ claims here, not code of
  the module. Open: rewrite them onto the module's outputs before it's
  published, or leave them behind. Their checks that guard something at every
  start (the store's owner, the git mounts) move into the launcher's self-check.

### The launcher

What `devjail` does, in order (step 4.4). A first, simple version is built
(2026-12-20): one `/nix` image for every box, no project settings, the default
network and podman's seccomp profile. What it doesn't do yet is marked _not yet_
below.

1. **Find the project:** the real path of the current directory's checkout.
   It refuses `/`, the home directory and anything at or below a path in
   `refusePaths`. Settings per project: _not yet_; the Rust box needs none,
   as it's personal and has no list of hosts before the proxy.
2. **Read `.devcontainer/devcontainer.json`:** `image` and `containerEnv`,
   nothing else; without the file, `defaultImage` (Ubuntu 24.04). A file with
   comments (JSONC), which jq refuses, is refused. `postCreateCommand`: _not
   yet_, it warns that it doesn't run it.
3. **Check git** (see [git](#git-in-a-shared-checkout)): `.git` is a folder,
   not a worktree's file; write `.git/commondir` holding `.` when it's
   missing; check the immutable flag on `.git/config` with `lsattr`, and stop
   with the `devjail lock` command when it's missing; refuse a
   `core.hooksPath` that points into the project; warn about repositories
   further down (a `.git` or a bare layout) and index entries marked
   skip-worktree or assume-unchanged, again when the last shell leaves; list
   the checkout in `~/.local/state/devjail/checkouts` for the host shell's
   guard.
4. **The image:** evaluate the tag of the profile's `/nix` image; when
   `podman image exists` says no, build its stream script and load it.
5. **Join or start:** when the project's box runs already (a name fixed by the
   project's path), `podman exec` a shell in it, so a second tmux pane joins the
   same box. Otherwise `podman run --rm` with the arguments of
   [The first Rust box](../docs/devjail.md#the-first-rust-box) and
   [Starting a box](#starting-a-box): the mounts, `--memory` with
   `--memory-swap` the same, `--pids-limit`, `--no-hosts`, `--userns keep-id`,
   `--user` with the host user's uid, `USER`, `HOME`, `NIX_REMOTE=local`,
   `GIT_CONFIG_COUNT` with `branch.autoSetupMerge = false`
   ([git](#git-in-a-shared-checkout)), and the project's `containerEnv`. Built:
   the checkout at its host path, the box's main process a `sleep`, each shell a
   `podman exec` of a login shell in the current directory.
   `devjail -- <command> [argument…]` (2026-12-24) runs a command there instead,
   in a login shell's environment, and counts as a shell for the stop; it gets a
   terminal only when stdin and stdout are both one (step 4.4 in
   [`docs/devjail.md`](../docs/devjail.md#plan)). While a shell runs in a tmux
   pane, the launcher marks the pane with the checkout for the push popup
   ([Credentials](#credentials)), a command only with a terminal. When the last
   one exits, the launcher stops the box. The home volume is mounted with
   `nocopy`: podman otherwise fills a new volume with what the base image has at
   that path, and on `ubuntu:24.04` that's Ubuntu's skeleton in `/home/ubuntu`,
   whose `.bashrc` made `activate` fail (seen 2026-12-20; the MCR image's user
   lives in `/home/vscode`, so the test didn't hit it). `CARGO_HOME` and
   `RUSTUP_HOME` aren't the launcher's: the Rust profile sets them, in the home
   volume ("Cargo and rustup" in
   [The first Rust box](../docs/devjail.md#the-first-rust-box)).
6. **In a new box:** `activate`, then `postCreateCommand` (at every start, as
   every start is a new container; fine when it's quick and can repeat), then
   the self-check, then a login shell.
7. **The self-check:** the box's user owns `/nix/store`; `.git/config`,
   `.git/hooks`, `.git/info` and `commondir` refuse writes; no Docker or podman
   socket, and no host paths but the project. Until devjail's seccomp profile
   (step 5) denies them, it reports whether user namespaces work, without
   stopping. A failed check stops the box. Built, except "no host paths but the
   project".
8. **On every way out** (2026-12-22): one EXIT trap, set first thing, which bash
   runs on a normal exit, on a refusal, and when Ctrl+C, SIGTERM or the SIGHUP
   of a closed or respawned tmux pane ends the launcher, where the code after
   the signal never runs (_tested_). It unmarks the pane; stops a box it started
   that has had no shell yet, as one left half set up by a Ctrl+C during
   `activate` or the self-check would be joined by the next `devjail`, which
   runs neither; stops the box when the last shell leaves; and removes
   `activate`'s log unless it's kept for a failure. While a shell runs, Ctrl+C
   reaches the box's shell, not the launcher (`podman exec --tty` passes it on
   as a key). Leaving the box after a shell isn't the trap's: a closed pane
   hangs up the launcher, and the host's bash in the pane sends a second SIGHUP
   that can kill it before or during the trap. So a watcher does it, on a pipe
   only the launcher holds, ignoring the pane's signals: at the pipe's close
   without the launcher's `done`, it leaves the box for it. Leaving: with no
   other devjail shell in the box, the stop; else the launcher's own shell,
   which conmon may keep running, gets SIGHUP then SIGKILL, found by its name in
   `argv[0]` (`devjail-shell:<pid>.<random>`). _Tested_ on the host 2026-12-24
   (step 4.4 of [`docs/devjail.md`](../docs/devjail.md#plan)). One gap, found by
   `launcher-test.sh` (2026-12-28): a command that ignores SIGHUP (`nohup`),
   left behind under the launcher's shell, outlives that shell, and without its
   name isn't found again. It runs on in the box until the last shell there
   leaves. To fix right after the port (decided 2026-12-28; step 4.8), which
   itself changes nothing. A second gap (2026-12-28, found by a flake check that
   failed on it): a box being set up has no devjail shell yet, so another
   launcher that counts them takes it for empty and stops it, and `activate`
   fails. That's a `devjail` that joined during the setup and leaves, or the
   exit watch of a closed pane, still counting up to some 4 s later when the box
   was stopped and started anew meanwhile. Starting `devjail` again helps.
   Closing a terminal window closes no pane, as each window is a tmux session in
   a group that keeps the panes, so the box rightly runs on then.

## Findings

### Container or VM

Containers share the host's kernel, so a kernel bug can be a way out. A VM adds
a hypervisor in between, a much smaller thing to attack. It was rejected as a
start, for what it costs here: one mounted checkout, projects' own
dev-containers inside it, and build speed over a shared folder.

That makes kernel updates part of the boundary: install them promptly and
reboot. The seccomp profile blocks a whole class of bugs (user namespaces), and
`krun` is there if this stops being enough.

### Existing projects

Surveyed 2026-12-01 from their READMEs and docs, none installed. None takes a
project's own dev-container, Nix, Copilot and a list of hosts together. Closest,
to borrow from:

- **podman-agent-sandbox (EddyPronk)**: rootless podman on the devcontainer CLI,
  confirmed copies of the config, read-only git, a proxy that keeps the token.
  Against: no Copilot, no Nix, refuses plain VSCode configs. One author, two
  months old.
- **OpenShell (CNCF, was NVIDIA)**: the strongest network and credential layer.
  Against: starts from an image, needs podman 5 (the host has 5.7.0,
  2026-12-19), bind mounts off by default. nixpkgs has 0.0.x, where 0.1 broke
  the interface.
- **agent-vm (nix-gizmos)**: NixOS microVMs from the user's own flake, list of
  hosts (off by default). Docker and podman inside, so dev-containers too.
  Against: mostly one author. A Claude login leaves its token in the guest,
  builds on a mounted project are slow (virtiofs), no Copilot flavor, and the
  store is shared over 9p, with an open QEMU bug (CVE-2026-93834).
- **agent-vm (sylvinus, agent-vm.org)**: Lima/QEMU VMs. Read-only `.git` at any
  depth, enforced from the host; blocks the LAN; list of domains. Against: Nix
  only to install it, no Copilot, no mention of dev-containers.
- **agent-sandbox (mattolson)**: Claude and Copilot behind a mitmproxy with
  rules per path. Against: its own Debian images.
- **Anthropic's reference devcontainer**: the iptables firewall that's the model
  for the list of hosts. Against: needs `NET_ADMIN` in the box.

Should agent-vm (nix-gizmos) come back into the picture, to try: KVM on both
laptops, nvim instead of the agent on its one console
(`claude-vm.agent.launchCommand`), Home Manager in the guest, Copilot as an
extra package or a small fork, and work's image in it.

### Nix alternatives

A quick look (2026-11-17). Neither kind replaces the box where a project brings
its own container.

- **Environments per project:** devenv, Flox, Jetify's Devbox, or a plain flake
  devShell with direnv. They say which tools a project gets, not what the agent
  may reach. Flox's own docs keep the dev-container as the boundary.
- **Jails without a container:** jail.nix (a Nix wrapper for bwrap),
  jailed-agents (built on it), aibox (bwrap with the project's devShell),
  ai-jail (Rust, bwrap). Light and declarative, but a project whose tools live
  in an image then lacks them. Worth reading for how aibox and jail.nix handle
  agent state and mounts.
- **Nix builds the image** (`dockerTools.buildLayeredImage`, nix2container) with
  the profile inside: what devjail does now, but as an image mounted at `/nix`
  beside the project's own, not as the box's root, so work's image stays as it
  is (see [Starting a box](#starting-a-box)).
