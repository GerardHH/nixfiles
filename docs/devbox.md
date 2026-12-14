# Devbox

A container per project in which a coding agent and I work side by side, with
the same tools, and in which the agent may do as it likes.

Status (2026-12-13): designed; steps 1 and 2 of the [plan](#plan) done.
"Planned" below means just that. As parts get built, their section turns into
how it works. Every claim marked _tested_ was tried, the rest comes from
documentation or source code, and _to try_ means neither.

This repository is public: no work hosts, paths or other project details here.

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
| Nix         | A store of its own per box, filled from the host (proposed, [how](#whats-mounted)); never the host's store or daemon. |
| Host        | Its config changes only on a Home Manager switch, no longer live from the checkout; `bin/` still runs from there.     |
| nvim        | Its plugins come through Nix, with the profile; lazy.nvim still loads them ([how](#nvims-plugins-through-nix)).       |
| First boxes | nixfiles and work.                                                                                                    |

Copilot in a dev-container is fine at work: it's used there through VSCode
already.

### Open

1. **Pushing and signing.** Proposed: a key in the host's tmux that opens a
   popup on the host, which also signs the commits where a project wants that,
   see [Credentials](#credentials). To decide with the first box that needs it:
   pushing at step 4, signing at step 5.
2. **The model's token.** Added by the proxy (proposed, if it works with both
   agents), or inside the box; see [The model's token](#the-models-token).
3. **Private dependencies.** Whether a build in the box needs any. If so, the
   proxy adds a read-only credential, see [Credentials](#credentials).
4. **Where project settings live.** Proposed in
   [Project settings](#project-settings); to check is how the private part for
   work gets on the host.
5. **The proxy.** Which one; proposed is nix-gizmos' `egress-proxy`, adapted,
   see [Network](#network).
6. **WebSearch.** It runs on Anthropic's side, so the proxy doesn't see it.
   Decide whether to allow it. Copilot's own web tools are off when the proxy
   adds its token.

### To try

podman doesn't run inside Claude's sandbox, so these are scripts for me to run
on the host. Each can change the design.

1. The proxy's unix socket with `--network=none` on podman 4.9.3, and Claude
   Code and Copilot CLI going through it, with a placeholder for a token in the
   box and the real one added by the proxy.
2. The read-only mounts over `.git/config`, `.git/hooks` and `.git/commondir`:
   staging and committing from nvim in the box, and what the host's git does to
   the mounts when it rewrites `.git/config`.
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
7. Filling a box's `/nix` volume from the host: `nix copy --to
   'local?root=<the volume's path>'` of the activation package's closure, then
   its `activate` in the box. Whether rootless podman's uid mapping and the
   copied files agree on the owner, so the box's user can read the store (and
   write it, in the nixfiles box).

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
3. **The experiments** above.
4. **The nixfiles box**: launcher (`bin/nix-devcontainer.sh` becomes `devbox`),
   proxy, default image, Nix in the box, Claude.
5. **The work box**: the project's own image, Copilot, the private list of
   hosts.
6. **Move the agents off the host.** Claude's permission rules and sandbox there
   go, and with them the sandbox read-denial item in `TODO.md`. Until then its
   rules keep it off work code.
7. **More kinds**, Rust first: a new entry in the settings, plus a devShell in a
   box with Nix (proposed) or an image of its own.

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
    subgraph box["The devbox, one container: no network, no secrets"]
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
    start(["devbox in a project"]) --> resolve["Resolve the real path"]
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
  that denies user namespaces (podman's default allows them).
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

The profile reaches the box through a `/nix` volume of its own (proposed
2026-12-08), filled from the host, never from the internet:

1. The launcher builds the profile's activation package on the host
   (`homeConfigurations.<profile>.activationPackage`), from the checkout like a
   host switch. That builds in nix's sandbox and activates nothing on the host;
   what the box runs is the box's business.
2. When its store path differs from the one the box last activated (check where
   Home Manager keeps that link), it copies the closure into the box's volume
   (`nix copy`); only the paths the volume lacks travel.
3. In the box, that package's `activate` runs, and nothing else: no installer,
   no evaluation, no build, no network.

Why not let `install.sh` set up Nix in each box instead (considered 2026-12-08):
every box would need the installer's host, the nix cache and GitHub on its list;
our own derivations (the Home Manager generation, the plugin directory) would
build in the box, which runs into nix's build sandbox under our seccomp profile
("To try" 3); a box can't be root, so it needs a single-user install, a second
path beside the host's; and every project would download and build the whole
profile, after every `nix-update.sh` too. The volume can't be shared between
projects: its store is writable in the box, so one project's agent could plant
paths for another's.

Now `install.sh` does a full switch on every start.

`krun` can come on top later: `--runtime krun` runs the same box in a small VM
with the same arguments (nixpkgs' `crun` has libkrun built in).

### What's mounted

| In the box                                    | Mode                 | Notes                                                                                                                |
| --------------------------------------------- | -------------------- | -------------------------------------------------------------------------------------------------------------------- |
| The project's checkout                        | read-write           |                                                                                                                      |
| `.git/config`, `.git/hooks`, `.git/commondir` | read-only            | See [git](#git-in-a-shared-checkout).                                                                                |
| `/nix`                                        | a volume per project | Filled from the host, see [Starting a box](#starting-a-box). Not the host's store, daemon socket or `/etc/nix`.      |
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

Which proxy: proposed is nix-gizmos' `egress-proxy` (microvm-policy, MIT), about
800 lines of Go without dependencies plus its budget code, packaged as a flake.
It has the list, shadow mode, the log and the model's API as described, and
doesn't open TLS. Missing, by its source: the address check, and listening on a
unix socket. It's seven weeks old, by one author, hardly used, so: pinned, read
in full, and patched or forked. The fallback is Squid, which GitHub uses; Claude
Code's own `srt` only runs its proxy by itself when that opens TLS.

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
    work -->|"to settle: sops or a path"| directory["~/.config/devbox/projects/ on the host"]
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
  devbox module (nvim, agentic.nvim, shell, agents) plus a small module with
  what differs: tools, agent and token, base hosts, model pin. Adding one should
  be a new module and an entry in a list, not edits across scripts.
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

So `.git/config`, `.git/hooks` and a `commondir` holding `.` are mounted
read-only. git works with such a `commondir` (_tested_); the mounts are to try.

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
- git on the host rewriting `.git/config` replaces the file and so drops the
  mount: to try.
- Nothing in the box can change `.git/config`: adding a remote or setting an
  upstream happens on the host.
- A mount needs a file to land on, so the launcher writes `commondir` into the
  project's `.git`, where the host's tools see it too: to try with lazygit and
  gitsigns. Not for a worktree, which has a `commondir` of its own.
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
    box rgba(137, 180, 250, 0.25) The devbox: one container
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

### The nixfiles box

The box with Nix in it:

- Its `/nix` volume is filled like every box's (see
  [Starting a box](#starting-a-box)), and here `nix` itself uses it as a
  single-user store, writable by the box's user. Not the host's daemon socket.
- nixd, nixfmt, and through the proxy the nix cache and GitHub (flake inputs).
- `nix flake check`, and `nix-switch.sh` for the box's own profile: config is
  never linked live, in a box as on the host, so trying a change to nvim, bash
  or tmux takes a switch in the box (decided 2026-12-08; revisit if that gets
  in the way). The host takes it only on my switch there.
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
  Against: starts from an image, needs podman 5 (the host has 4.9.3), bind
  mounts off by default. nixpkgs has 0.0.x, where 0.1 broke the interface.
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
  the profile inside: an option for the default image. Work brings its own
  image, so there the profile still comes in through the box's `/nix` volume.
