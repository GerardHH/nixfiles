# devjail

A container per project in which a coding agent and I work side by side, with
the same tools, and in which the agent may do as it likes.

Status (2026-12-19): designed; steps 1 to 3 of the [plan](#plan) done, so far as
the Rust box needs them, and the name of 4.1. Next a first Rust box, built as a
module, from step 4.3 (4.2 done). "Planned" below means just that. As parts get
built, their section turns into how it works. Every claim marked _tested_ was
tried, the rest comes from documentation or source code, and _to try_ means
neither.

This repository is public: no work hosts, paths or other project details here.

Called "the devbox" until 2026-12-19, as older commits name it.

## Contents

- [Goals](#goals)
- [Where it stands](#where-it-stands): decisions, open questions, experiments
- [Plan](#plan)
- [How it's meant to work](#how-its-meant-to-work)
- [What we learned](#what-we-learned)

## Goals

1. The agent is contained well enough to be trusted in "yolo" mode: no
   permission prompts.
2. The agent has the tools and dependencies the project needs.
3. I use the same tools through nvim, to interact, build and test.
4. Dependencies and agent differ per project. Work projects bring a
   dev-container and may only use Copilot. nixfiles uses Claude, which must be
   able to experiment with Nix. More kinds follow (a Rust project with Claude),
   so adding one should be a small step.
5. Nix-powered where possible, as Home Manager already holds the whole setup.

## Where it stands

### Decided

| Topic       | Decision                                                                                                              |
| ----------- | --------------------------------------------------------------------------------------------------------------------- |
| Build       | Our own thin launcher; no existing project covers the goals ([survey](#existing-projects)).                           |
| Boundary    | A container on rootless podman, not a VM ([why](#container-or-vm)).                                                   |
| Who's in it | nvim, my shell and the agent together, in one container.                                                              |
| Front end   | agentic.nvim, driving Claude Code (`claude-agent-acp`) and Copilot CLI (`copilot --acp`) over ACP.                    |
| Agents      | Copilot for work, Claude for personal projects, fixed per box.                                                        |
| Checkout    | One per project, mounted into the box, nixfiles included.                                                             |
| `.git`      | Writable in the box, so I can stage from nvim there, but for the files that make the host's git run something.        |
| Credentials | No ssh keys in the box. The open part is [how to push and sign](#credentials).                                        |
| Agents' own | A simple agent config in the box: the container is the security, so no permission rules, no second sandbox.           |
| Network     | None but a proxy with a list of hosts. The list is per project and kept outside the project's repository.             |
| Proxy       | Squid, with glue of our own; not one we write ([why](#network)).                                                      |
| Nix         | An image per profile, built on the host, mounted at `/nix` ([how](#starting-a-box)); never the host's store.          |
| Shape       | A module of its own in nixfiles, used only through flake outputs ([how](#the-module)); later a repository of its own. |
| Host        | Its config changes only on a Home Manager switch, no longer live from the checkout; `bin/` still runs from there.     |
| nvim        | Its plugins come through Nix, with the profile; lazy.nvim still loads them ([how](#nvims-plugins-through-nix)).       |
| First boxes | nixfiles and work.                                                                                                    |

Copilot in a dev-container is fine at work: it's used there through VSCode
already.

### Open

1. **Pushing and signing.** Proposed: a key in the host's tmux that opens a
   popup on the host, which also signs the commits where a project wants that,
   see [Credentials](#credentials). To decide with the first box that needs it:
   pushing at step 7 (the Rust box pushes from a host shell until then),
   signing at step 8.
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

podman doesn't run inside Claude's sandbox, so these are scripts for me to run
on the host. Each can change the design.

1. The proxy's unix socket with `--network=none` on podman 5.7.0, and Claude
   Code and Copilot CLI going through it, with a placeholder for a token in the
   box and the real one added by the proxy.
2. Done (2026-12-18): the git mounts, with
   `docs/devjail-experiments/try-git-mounts.sh`; what came of it is in
   [git](#git-in-a-shared-checkout).
3. `nix build` and `home-manager build` with a store of its own under our
   seccomp profile. The least certain one: nix's build sandbox wants user
   namespaces, which the profile denies.
4. A project's own image with our own `podman run` arguments: what its build and
   tests miss.
5. The tmux popup: whether `pane_current_path` of a pane that runs podman is the
   project's directory. And whether signing works in it, with whatever the key
   asks for (passphrase, touch).
6. `get-clipboard off` in the host's tmux (set 2026-12-12; copying still
   works, _tested_): that a clipboard read from a pane gets no answer.
7. Done (2026-12-19): filling a box's `/nix` volume from the host, with
   `docs/devjail-experiments/try-nix-volume.sh`. How it goes now is in
   [Starting a box](#starting-a-box). `nix copy` from the host into the
   volume, the proposal before, is out. The box planted links in the volume,
   and the host's next copy followed two of the three: `/nix/var/nix` (it wrote
   a store database, locks and gcroots where the link pointed, on the host) and
   `/nix/store` itself (a `.links` directory there). A link at the name of the
   next store path held: nix removes what sits there before writing. So the
   host pipes its store into the box, and the box's nix imports it.
8. The box's `/nix` as an image instead of a volume, with
   `docs/devjail-experiments/try-nix-image.sh`. dockerTools builds an image of
   the closure with its store database
   (`docs/devjail-experiments/nix-image.nix`). podman loads it, and mounts its
   `/nix` at `/nix`, writable into the container's own layer
   (`--mount type=image,…,subpath=/nix,rw=true`). It replaces the import
   (decided 2026-12-19): about 30 lines of Nix and 10 of bash in place of about
   40 of bash. No
   process on the host touches files a box can change, and every box shares one
   image, as each writes to a layer of its own. The price: what a box adds to
   its `/nix` goes when its container stops, and every start needs `activate`
   again. Old images aren't the launcher's to clean up: I prune podman as a
   whole now and then, as for all the other images (decided 2026-12-19).

   First run (2026-12-19, podman 5.7.0), _tested_:
   - The mount works: with `subpath=/nix` and `rw=true` the box sees
     `/nix/store` and `/nix/var`, and `podman run` takes 0.1 s with keep-id.
   - Ownership doesn't: the image's files were uid 1000, and the box saw them
     as 999, so nix couldn't take the store's lock, and nothing after that
     worked. Rootless podman keeps an image's uid 1000 as subuid 100999, which
     keep-id shows as 999. It remaps the container's own root for keep-id, but
     not an image mounted this way. The fix, which the second run confirmed:
     files owned by root in the image, dockerTools' default, which rootless
     podman keeps as me, and keep-id shows as the box's uid. It leans on
     podman leaving image mounts unmapped, so the launcher's self-check looks
     at the store's owner.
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

## Plan

1. **Host config on a switch only.** Useful by itself, as Claude on the host
   writes in nixfiles today. See [The host](#the-host-config-on-a-switch-only).
   Done: config from the store (2026-12-08); open shells following a switch,
   and `get-clipboard off` in tmux (see [Starting a box](#starting-a-box)),
   both switched and checked 2026-12-12. Scripts from the store and a switch
   from HEAD were dropped.
2. **nvim's plugins through Nix.** See
   [nvim's plugins](#nvims-plugins-through-nix). Done: switched 2026-12-13,
   nvim and agentic.nvim run on it. Left: removing lazy.nvim's old clones from
   `~/.local/share/nvim`.
3. **The experiments** above. The ones the Rust box needs are done: 2, 7 and
   8 (2026-12-19). `/nix` comes as an image (8), with 7's import as the
   fallback (decided 2026-12-19).
4. **A first Rust box** (planned 2026-12-18), for an open-source project of
   mine that starts within days. The core of the design and nothing more, see
   [The first Rust box](#the-first-rust-box), built as a module from the start
   (decided 2026-12-19, see [The module](#the-module)). Each sub-step is a
   session of its own; start at the first that isn't done:
   1. **The name.** Done: `devjail` (decided 2026-12-19). It goes to the
      module's folder, the launcher, the profile, the flake outputs and
      `~/.config/devjail/`; this doc keeps "box" for the idea.
   2. **The module's skeleton and the image.** The `devjail/` folder and the
      flake outputs of [The module](#the-module), with the image function from
      `docs/devjail-experiments/nix-image.nix`, and the Home Manager module with
      what every box needs: nix in the packages and a `.bash_profile` that
      reads `.bashrc` (step 4 of [Starting a box](#starting-a-box)). Done when
      `nix build .#nix-image-container` gives the stream script without
      `--impure`, and a box on its image activates and runs nvim, as the
      first box of `try-nix-image.sh` does. The experiments stay as they are
      (decided 2026-12-19; maybe revisited), so the script keeps building
      from its own `nix-image.nix`. Done (2026-12-19, see
      [The module](#the-module)), _tested_ with the module's test, run from
      the checkout's root:

      ```bash
      devjail/tests/image-test.sh .#nix-image-container 'nvim --headless +quitall'
      ```

      All 10 checks passed (podman 5.7.0): the tag evaluates without
      `--impure` (4.8 s), the stream script builds (9.2 s) and loads
      (28.8 s), the labels are there, the box owns its store, `activate` runs
      offline (0.3 s), and a login shell finds nix from the profile and runs
      nvim.

   3. **The `devjail-rust` profile** in nixfiles: the container profile, the
      module's Home Manager module, and Claude with the box's own settings and
      `CLAUDE.md` ("The profile" in [The first Rust box](#the-first-rust-box)).
      Done when its image activates in a box and `claude-agent-acp` is on its
      `PATH`.
   4. **The launcher**, `devjail` in the module
      ([The launcher](#the-launcher)). Done when it starts the Rust project's
      box from a host tmux pane, a second pane joins the same box, and the
      self-check passes.
   5. **Cargo and rustup** in the home volume ("Cargo and rustup" in
      [The first Rust box](#the-first-rust-box)), and rustaceanvim's jump from
      6.8.0 to 9.2.2 checked against `lsp.lua`. Done when the project builds
      and rust-analyzer answers in nvim in the box, after a restart too,
      without fetching the toolchain again.
   6. **A first real session** on the project with the agent; what it teaches
      goes back into this doc.
5. **Seccomp**, after the core of the Rust box: a profile of our own, see
   [Starting a box](#starting-a-box).
6. **The proxy**: Squid, its socket, shadow mode, the lists (see
   [Network](#network)). Then the agents run without prompts.
7. **The nixfiles box**: default image, Nix in the box.
8. **The work box**: the project's own image, Copilot, the private list of
   hosts.
9. **Move the agents off the host.** Claude's permission rules and sandbox there
   go, and with them the sandbox read-denial item in `TODO.md`. Until then its
   rules keep it off work code.
10. **More kinds**: a new entry in the settings, plus a devShell in a box with
    Nix (proposed) or an image of its own.

Size, roughly: 300–500 lines of bash and 150 of Nix.

## How it's meant to work

### Overview

```mermaid
flowchart LR
    subgraph host["Host: holds the secrets"]
        me(["Me"])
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

    me --> tmux
    tmux --> launcher
    launcher -->|starts| box
    settings --> launcher
    settings --> proxy
    checkout <-->|mounted| box
    agent -->|unix socket| proxy
    nvim -->|unix socket| proxy
    proxy --> internet
    credentials -.->|"git push, on my key press"| internet
```

Two rules carry the design:

- **No secrets inside.** Whatever is in the box, the agent can read and send
  out. One exception to settle: the model's own token.
- **Nothing the agent writes runs on the host** before I've read it.

The agent and I share one container and one user. So there is no "only for me"
in a box: what my shell can use, the agent can use.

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
    config -->|yes| changed{"Changed since<br/>I confirmed it?"}
    changed -->|yes| confirm["Show the diff, ask"]
    changed -->|no| build["Build from the confirmed copy"]
    confirm --> build
    image --> run
    build --> run["podman run<br/>with our own arguments only"]
    run --> check["Self-check inside the box"]
    check --> shell(["Shell, nvim, agent"])
```

Projects without a `.devcontainer/` get a default image (plain Ubuntu plus the
profile), so one launcher serves all.

With one, the launcher takes the image the project defines and nothing else:

- The build runs from a copy of `.devcontainer/` that I confirmed, and asks
  again when it changes, as the agent can edit it. Credentials the build needs
  stay in the build.
- The box runs through `podman run` on that image, with our own arguments. Not
  `devcontainer up --override-config`: that replaces the project's config, but
  mounts and privileges in the image's `devcontainer.metadata` label still get
  in (_tested_).
- `initializeCommand` never runs: it would on the host (_tested_, CLI 0.87.0).
- What the project needs to work is kept: `containerEnv`, `postCreateCommand`.

Our own arguments:

- Every capability dropped, `no-new-privileges`, a seccomp profile of our own
  that denies user namespaces (podman's default allows them). Seccomp filters
  the system calls a process may make, set at the start and binding on all in
  the box. Most container escapes are kernel bugs reached through calls a
  program rarely needs; a user namespace makes a process root in a world of its
  own, which opens kernel code that is otherwise root's only. The price:
  nothing that needs one works in the box (bwrap, nix's build sandbox,
  Chromium's sandbox); cargo and rustc don't. The self-check: `unshare --user
  true` fails.
- `--network=none`, plus the proxy's socket.
- No Docker or podman socket, no host paths but the project, no X11 or Wayland
  socket: with either, the agent could read the host's clipboard.
- A self-check in the new box confirms that all of these hold: a box set up
  wrong is the easiest one to get out of.

The box's shell runs in a pane of the host's tmux, so there's no tmux in the box
(proposed). That pane is a way to the clipboard too: tmux 3.7b answers a
program's clipboard read (OSC 52) with its newest paste buffer, as
`get-clipboard` is `buffer` by default and `set-clipboard` is `on` in
`config/tmux/tmux.conf` (its source). So the agent could read what was last
copied in tmux, or through it in another box. So `get-clipboard` is `off` in
`tmux.conf` (2026-12-12), and the self-check asks for the clipboard to see that
nothing answers. Pasting stays Ctrl+Shift+V, where I decide what goes in.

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
   - The image's files are root's. Rootless podman keeps those as me, and
     keep-id (with `--user` set to my uid) shows them as the box's uid, so the
     box owns its store and can add to it, as the nixfiles box must
     (_tested_). podman doesn't remap an image mounted this way for keep-id,
     as it remaps the container's own root; that's what this leans on, so the
     self-check looks at the store's owner.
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
     build sandbox was there; under ours it won't be ("To try" 3).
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
lines of bash (`docs/devjail-experiments/try-nix-volume.sh`, variant
box-import). Not `nix copy` into the volume: the host's nix followed the links
the box planted there.

Why not let `install.sh` set up Nix in each box instead (considered 2026-12-08):
every box would need the installer's host, the nix cache and GitHub on its list;
our own derivations (the Home Manager generation, the plugin directory) would
build in the box, which runs into nix's build sandbox under our seccomp profile
("To try" 3); a box can't be root, so it needs a single-user install, a second
path beside the host's; and every project would download and build the whole
profile, after every `nix-update.sh` too. Nor a volume shared between projects:
its store is writable in the box, so one project's agent could plant paths for
another's. The image's layers can be shared, as each box writes into a layer of
its own.

Now `install.sh` does a full switch on every start.

`krun` can come on top later: `--runtime krun` runs the same box in a small VM
with the same arguments (nixpkgs' `crun` has libkrun built in).

### What's mounted

| In the box                                    | Mode                 | Notes                                                                                                                |
| --------------------------------------------- | -------------------- | -------------------------------------------------------------------------------------------------------------------- |
| The project's checkout                        | read-write           |                                                                                                                      |
| `.git`                                        | read-write           | A mount of its own, so the box can't rename it away; see [git](#git-in-a-shared-checkout).                           |
| `.git/hooks`, `.git/commondir`                | read-only            | See [git](#git-in-a-shared-checkout).                                                                                |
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
  everything and logging what it would have refused. With my own work, not with
  an agent running free.
- **Addresses are checked too.** A listed name can be made to point at the host
  or the LAN, so the proxy looks the name up once, refuses private addresses
  unless the project lists them, and connects to the address it checked.
- **The model's API isn't on the list.** The proxy serves it under a name of its
  own, passes only the chat paths and adds the token. On the list, it would be a
  place to upload to: with someone else's key, the same host stores files.
- A refusal says why and which setting would allow it, and the agent can read
  the list, so it doesn't waste turns. Only I can change it.
- A box starts only after its self-check: the proxy answers, a direct connection
  doesn't.
- Tools that ignore `HTTPS_PROXY` fail. What a list of hosts can't stop is an
  upload to a listed host with someone else's account (GitHub). That takes
  opening TLS.
- No nix daemon socket: the daemon builds fixed-output derivations outside the
  box, with the host's network, around any list.

Nearly every agent sandbox we looked at works this way (2026-12-01, from their
documentation). Borrowed: no network plus a unix socket from Claude Code's
sandbox and OpenShell, the address check from Claude Code's, shadow mode and the
model's API as a service from nix-gizmos' agent-vm, the token outside for
Copilot from GitHub's agent firewall.

Which proxy (decided 2026-12-18): Squid, which GitHub's agent firewall uses, and
which nixpkgs has. Not one we write. By its documentation (_to try_ with step
6):

- **The list** without opening TLS: an `https` connection starts with a
  `CONNECT` that names the host, and Squid allows or refuses by that name
  (`dstdomain`).
- **The address check:** Squid looks the name up itself and connects to the
  address it found, so a rule that denies private ranges (`dst`) holds.
- **Shadow mode:** allow everything; its access log has every host asked for.
- **What stays ours** is glue: its config per project, generated from the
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
  nixfiles box it can edit the source, which has no effect until I switch, with
  the diff in front of me.
- Work's part can't be in nixfiles, which is public, nor go through a Nix
  string, as the store is world-readable. It goes in the private repository.
- Found by the project's resolved path, so a symlink can't hide a work folder.
  Anything unclaimed is personal, unless it looks like work (its path or git
  remotes): then the launcher stops. An override only goes towards work, never
  from one work variant to another.

### Variants: which model may see what

Company code and secrets go only to a model under the company's contract:
Copilot through the work org's seat, Claude only if work has a contract for it.
My own Claude subscription and personal Copilot are for personal projects. It's
fixed per box, not per prompt, so picking wrong can't happen.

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
  busy".
- **`.git/config` with `chattr +i` on the host**, and no mount. A mount on it
  doesn't hold: git on the host replaces the file at every config write (a lock
  file renamed over it), and the kernel then detaches mounts on the old file in
  other mount namespaces. The box then saw the new file, writable: it set
  `core.fsmonitor` there, and the host's next `git status` ran it. The flag
  holds for every writer: the box's writes fail with "Operation not permitted",
  and so does the host's own `git config`, loudly and without a lock file left
  behind. It works on tmpfs too.
  - `sudo chattr +i .git/config` once per project. The launcher checks the flag
    at each start (`lsattr`, no sudo) and stops with that command when it's
    missing.
  - A deliberate change: `sudo chattr -i`, the change, `sudo chattr +i`. The
    change replaces the file, so the flag goes on after it; the box sees the
    change at once and is refused again after.
  - Host commands that write the config fail now: `git remote add`,
    `git push -u`, lazygit setting an upstream. Removing the checkout takes
    `chattr -i` first.
- **No upstreams** (to see how it feels), as they're the config writes of daily
  work: the first push of a new branch, a branch checked out from the remote.
  The popup, or a host shell until then, pushes with `-c push.default=current`,
  which creates the branch on the remote at its first push and writes no config.
  Signing (`commit-tree -S`, `update-ref`; the key from the host's global
  config) touches only objects and refs too. The launcher sets
  `branch.autoSetupMerge = false` in the box through `GIT_CONFIG_COUNT`, so a
  branch started from a remote one doesn't try to record an upstream either. Not
  the profile (decided 2026-12-19): the module would have to write
  `~/.config/git/config`, which clashes with a user's own `programs.git`. The
  price: no ahead/behind in the prompt and lazygit, and `git pull` naming the
  branch.

Not taken for the config: a check at the launcher's exit (the box stays up all
day while I use git in a host pane, whose prompt runs `git status` long before),
a `git` wrapper on the host that compares the config before each run (more code
on every git call, and a bug in it breaks git on the host), and the popup
mounting the file again after its own writes (covers only those).

What that leaves, and what to do about it:

- A new repository in a subfolder runs its config when I `cd` there (_tested_):
  the launcher looks for new `.git`s.
- `git rebase --continue` on the host runs commands from a todo list in `.git`:
  finish in the box what was started there.
- A `core.hooksPath` inside the project: the launcher refuses it.
- A read-only hook that runs a file from the project (as those of pre-commit and
  husky do): `git push` on the host then runs what the agent wrote (_tested_
  with `pre-push`). So git on the host runs with `core.hooksPath=/dev/null` in
  these projects: the popup passes it, in a host shell it needs a setting of its
  own. Git LFS pushes through that hook, so there `git lfs push` goes first.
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
- The agent can stage and commit, so "staged means I accepted it" isn't
  enforced. It's a rule for the agent, and for nixfiles I review the diff
  before a switch, whatever was committed.

### Credentials

Pushing and fetching need an ssh key, and in some projects committing needs a
signing key. Everything else git does is local. As the checkout is shared, what
I commit in the box is there for the host at once.

| Option                                      | Exposure                                                                                                                                      | Convenience                |
| ------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------- |
| Keys mounted in the box                     | Total: the agent can copy them.                                                                                                               | High                       |
| The host's ssh agent forwarded              | Keys can't be copied, but the agent can use them for everything they open, as long as the box runs.                                           | High                       |
| An ssh agent of its own, one limited key    | `ssh-add -c` asks per use, `-h` ties the key to one host, a deploy key to one repository. ssh becomes a second way out, past the proxy's log. | Middle, a prompt each time |
| **A tmux popup on the host** (proposed)     | None: no key, socket or request path in the box.                                                                                              | High: one key, same window |

The popup: the box runs in a pane of the host's tmux. A binding there opens
`tmux display-popup` in the project's directory, on the host, running `git push`
or lazygit with the host's keys. It closes when done. The agent can't press it,
as it has no access to the host's tmux.

```mermaid
sequenceDiagram
    actor Me
    box rgba(137, 180, 250, 0.25) The box: one container
        participant Nvim as nvim
        participant Agent as Agent
        participant Checkout as Checkout, mounted from the host
    end
    box rgba(166, 227, 161, 0.25) The host
        participant Popup as tmux popup
    end
    participant Forge

    Me->>Nvim: prompt
    Nvim->>Agent: ACP
    Agent->>Checkout: edit files
    Me->>Nvim: review the changes
    Nvim->>Checkout: stage, commit (hooks run here, no keys needed)
    Me->>Popup: Alt key in the host's tmux
    Popup->>Checkout: read the commits (same files, on the host)
    Popup->>Me: commits about to be pushed
    Me->>Popup: confirm
    opt The project signs its commits
        Popup->>Checkout: sign them, with the host's key
    end
    Popup->>Forge: git push, with the host's ssh key
```

- It shows the commits and their diff before pushing, as the agent can commit.
- The key belongs to the Alt layer, see `README.md`.
- Fetching goes the same way.

Signing doesn't go in the box either. A signature says a commit is mine, and
with the key or its agent in reach, the coding agent could sign anything as me.
Limiting the key, as for pushing, doesn't help: signing is the very thing it
would be allowed to do. So the host signs before pushing (proposed):

- Commits in the box are unsigned, made with the hooks, and the host signs the
  ones not pushed yet, after showing them. `git commit-tree -S` per commit and
  `git update-ref` do it without touching the files or the index, and without
  running hooks again (_tested_ on a toy repository with an ssh key; merge
  commits not). A rebase with `--gpg-sign` works too, but writes to the
  checkout while the agent works in it. The commits get new hashes.
- The box needs signing off, else a commit fails there (_tested_): through
  `GIT_CONFIG_COUNT`, as that also overrides the project's read-only
  `.git/config`.
- I sign what the agent wrote too, so the diff comes first.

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
in our nixpkgs). The images need nothing. nvim on the host stays, without the
agent plugins; one nvim config for both, with a flag from the profile, as
`nix_languages.lua` does for languages.

agentic.nvim itself, why it was chosen and what it does with permissions: "How I
take in changes" in `TODO.md`.

### The module

Decided 2026-12-19: the box is built as a module of its own from the start, so
it can be published once it has matured. Until then it lives in nixfiles, in a
folder of its own, and nixfiles uses it only the way a stranger would.

- **Where:** `devjail/` at the root of nixfiles: `flake.nix`,
  `nix-image.nix`, `home-module.nix`, `tests/`, later the launcher and a
  README. Later still a repository of its own, taken back in as a flake input
  by URL, as the nvim plugins are.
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
  - `homeModules.devjail` (`home-module.nix`): what every box's profile
    needs, nothing of ours. nix in `home.packages`, the same package the
    image takes along, so `nix.sh` is in `~/.nix-profile/etc/profile.d`; and a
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
  - `packages.x86_64-linux.devjail` (step 4.4): the launcher, as
    `writeShellApplication` (which runs shellcheck at the build), with its
    tools on its `PATH` (jq, git, `lsattr`); podman stays the host's own.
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
    `devjail-home-module`: the generation's `.bash_profile` is the module's
    and reads `.bashrc`, the profile has `nix.sh`, its nix is the one the
    image labels, and with `programs.bash` the `.bash_profile` is Home
    Manager's. `devjail-nix-image`: the stream script builds, and the image's
    config has exactly the four labels, matching the configuration, and
    files owned by root (uid and gid 0), which a box needs to own its store
    ("To try" 8). nixfiles' `nix-image-container` builds the stream script of
    our profile's image. Evaluated outside nix's daemon and checked against
    the container image's outputs in the store (2026-12-19); the build is to
    run on the host.
  - `devjail/tests/image-test.sh <image installable> [command line…]` on the
    host does with an image what the launcher will: evaluates its tag without
    `--impure`, builds and loads it when podman lacks it, reads its labels,
    and starts a box on it with the launcher's arguments so far. In the box it
    checks that the box owns its store, that `activate` runs offline, that a
    login shell finds the profile's nix, and runs each command line in such a
    shell. It removes the box and its home volume, and keeps the image. In
    step 4.4 it should start the box through the launcher, not through a copy
    of its `podman run` arguments, so the two can't drift apart; the checks of
    `try-git-mounts.sh` join it then.
  - CI waits until the module is published. A NixOS VM test with podman in
    it would run boxes under `nix flake check` too, but needs KVM and a base
    image from dockerTools; worth it once the launcher's checks guard
    something.
- **Rules for the code in it:** nothing from the rest of nixfiles: no
  `lib/common.sh`, no `link`, no profile names, user names or paths of ours.
  What differs per user comes in as arguments, options or the settings in
  `~/.config/devjail/` (see [Project settings](#project-settings)). The
  security-critical code stays in that one folder, small enough to review.
- **Not generalised early:** it does what our Rust, nixfiles and work boxes
  need. Docker, macOS, other shells or agents wait until someone asks.
- **The experiments** in `docs/devjail-experiments/` stay as they are. Their
  checks that guard something at every start (the store's owner, the git
  mounts) move into the launcher's self-check.

### The launcher

What `devjail` does, in order (proposed; step 4.4):

1. **Find the project:** the real path of the current directory's checkout,
   and its settings in `~/.config/devjail/` if any. The Rust box needs none
   yet: it's personal, and has no list of hosts before the proxy.
2. **Read `.devcontainer/devcontainer.json`:** `image`, `containerEnv` and
   `postCreateCommand`, nothing else. The format allows comments (JSONC),
   which jq refuses: strip them first, or refuse a file that has them.
3. **Check git** (see [git](#git-in-a-shared-checkout)): `.git` is a folder,
   not a worktree's file; write `.git/commondir` holding `.` when it's
   missing; check the immutable flag on `.git/config` with `lsattr`, and stop
   with the `sudo chattr +i` command when it's missing; refuse a
   `core.hooksPath` that points into the project; warn about `.git` folders
   further down.
4. **The image:** evaluate the tag of the profile's `/nix` image; when
   `podman image exists` says no, build its stream script and load it.
5. **Join or start:** when the project's box runs already (a name fixed by the
   project's path), `podman exec` a shell in it, so a second tmux pane joins
   the same box. Otherwise `podman run --rm` with the arguments of
   [The first Rust box](#the-first-rust-box) and
   [Starting a box](#starting-a-box): the mounts, `--userns keep-id`,
   `--user` with my uid, `USER`, `HOME`, `NIX_REMOTE=local`, `CARGO_HOME`,
   `RUSTUP_HOME`, `GIT_CONFIG_COUNT` with `branch.autoSetupMerge = false`
   ([git](#git-in-a-shared-checkout)), and the project's `containerEnv`.
6. **In a new box:** `activate`, then `postCreateCommand` (at every start, as
   every start is a new container; fine when it's quick and can repeat), then
   the self-check, then a login shell.
7. **The self-check:** the box's user owns `/nix/store`; `.git/config`,
   `.git/hooks` and `commondir` refuse writes; no Docker or podman socket, and
   no host paths but the project. Until our seccomp profile (step 5) denies
   them, it reports whether user namespaces work, without stopping.

### The first Rust box

Planned 2026-12-18: the core of the design, soon enough for an open-source Rust
project of mine, on my own GitHub. Its code is public, so the code leaking out
is no risk; what the box still guards is the host, the LAN and the model's
token. That makes it safe to start without the proxy, with the agent still
asking (below).

- **The project's `devcontainer.json`:** an `image:` only, a pinned
  `mcr.microsoft.com/devcontainers/rust`, with no features, Dockerfile or
  `initializeCommand`. The same file serves contributors in VSCode. The
  toolchain comes from the project's `rust-toolchain.toml`, with
  `rust-analyzer` among its components: the container profile has
  `languages.rust.provideTools = false`, so the image brings it.
- **The launcher:** the module's `devjail` (see [The launcher](#the-launcher)),
  beside `bin/nix-devcontainer.sh`, which the work container keeps for now. It
  reads `image`, `containerEnv` and `postCreateCommand` with jq and runs plain
  `podman run`, with our own arguments only. So nothing from `.devcontainer/`
  runs on the host, and the image's `devcontainer.metadata` label adds no
  mounts: the agent editing that file changes only what runs in the box, so a
  confirmed copy can wait.
- **Its arguments:** every capability dropped, `no-new-privileges`,
  `--userns=keep-id`; the checkout read-write, `.git` as a mount of its own,
  `.git/hooks` and `commondir` read-only, and `chattr +i` on `.git/config`
  (see [git](#git-in-a-shared-checkout)); a home volume per project, for agent
  state, bash history and cargo's cache. No nixfiles, no `/etc/nix`, no daemon
  socket. podman's own seccomp profile until step 5.
- **Cargo and rustup:** the MCR Rust image keeps `CARGO_HOME` and
  `RUSTUP_HOME` in `/usr/local` (by its Dockerfile as I recall it; check with
  `podman image inspect`), writable through a group the box's user may not get
  with `--user`. Whatever lands there goes at every stop, as every start is a
  new container: the toolchain rustup fetches for `rust-toolchain.toml`, and
  the crates cargo downloads. So the launcher points both at folders in the
  home volume (`~/.cargo` and `~/.rustup`, proposed) and keeps
  `/usr/local/cargo/bin` on `PATH` for `rustup` and `cargo` themselves. The
  first start then installs the pinned toolchain into the volume, once.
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
  closed (_to check_ which of slirp4netns and pasta podman 5.7.0 picks; pasta,
  by podman 5's release notes). The LAN is reachable until the proxy.
- **The profile:** `devjail-rust` in nixfiles (`home/profiles/devjail-rust`,
  decided 2026-12-19): the container profile, the
  module's Home Manager module, and Claude (`claude.nix`) with settings of its
  own: auto mode, no sandbox block, no `disableBypassPermissionsMode`; and a
  `CLAUDE.md` without the host's rules on `/tmp/claude-1000` and
  `claude-take`. Not in the container profile, which is work's. agentic.nvim
  loads once `claude-agent-acp` is on `PATH`. Claude's box settings stay in
  nixfiles for now, and move into the module when a second box needs them.
- **`/nix`:** the profile's image, mounted at `/nix`, then `activate` at
  every start (see [Starting a box](#starting-a-box); _tested_ with "To try"
  8). The profile also gets nix and a `.bash_profile`, so the box's shells find
  its programs (proposed there, step 4).
- **Prompts:** auto mode, not bypass, as nothing limits the network yet (see
  [Agent config](#agent-config)). The model's token is inside: `/login` once in
  the box, kept in its home volume.
- **git:** pushing from a host shell, with
  `git -c core.hooksPath=/dev/null -c push.default=current push origin`, and no
  upstreams (see [git](#git-in-a-shared-checkout)); the launcher sets
  `branch.autoSetupMerge = false` in the box. No signing. On the host only git
  in that checkout.
- **Before the Rust work:** rustaceanvim's jump from 6.8.0 to 9.2.2 (see
  [nvim's plugins](#nvims-plugins-through-nix)), checked against `lsp.lua`.

### The nixfiles box

The box with Nix in it:

- Its `/nix` is the profile's image, like every box's (see
  [Starting a box](#starting-a-box)), and here `nix` itself uses it as a
  single-user store, writable by the box's user until the box stops. Not the
  host's daemon socket.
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
  - rustaceanvim went from 6.8.0 to 9.2.2 in the move, three major versions:
    check `lsp.lua` against its changelog.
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
- **agent-vm (nix-gizmos)**: NixOS microVMs from our own flake, list of hosts
  (off by default). Docker and podman inside, so dev-containers too. Against:
  mostly one author. A Claude login leaves its token in the guest, builds on a
  mounted project are slow (virtiofs), no Copilot flavor, and the store is
  shared over 9p, with an open QEMU bug (CVE-2026-93834).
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
  the profile inside: what we do now, but as an image mounted at `/nix` beside
  the project's own, not as the box's root, so work's image stays as it is (see
  [Starting a box](#starting-a-box)).
