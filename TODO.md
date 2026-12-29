# TODO

- **Inbox:** new thoughts, one bullet each, unsorted. Capture now, sort later.
- **Now:** what I'm working on. One item, two at most.
- **Next:** sorted, top first.
- **Later:** worth keeping, not soon.
- **Stale:** untouched for more than six months, waiting for my review.

Every item carries the date it last changed: in its heading, or at the start of
an Inbox bullet. Bump the date when an item changes. An item older than six
months moves to Stale with its date unchanged. When I review it, it goes back to
another section with today's date, or gets deleted.

Delete an item when it's done; git history keeps it.

## Inbox

- 2026-11-15 · Give Claude Code and Copilot CLI access to language servers
  (clangd, nixd, …), as Copilot has through VSCode: definitions, references and
  diagnostics instead of grep. Claude Code already has an `LSP` tool (fed by
  plugins); check what it needs to use our servers, and whether Copilot CLI has
  the same or can get it through MCP. Ties in with
  devjail in Now. Its lua_ls lacks nvim's settings: see "Agents run
  formatters and analyzers" in Next.

- 2026-11-14 · Sandbox read denials with a leading `**` don't work on Linux:
  `Read(//**/.env)` and `Read(//**/secrets.d/**)` in
  `config/claude/settings.json` stop the Read tool only; a sandboxed `cat` of
  a `.env` succeeds (tested). Linux takes a wildcard only after the first
  directory name, so e.g. `~/**/.env`, `/run/**/secrets.d`; check which
  paths matter.

- 2026-11-17 · lazygit left open idles at ~50% of a core (seen: 32 min, its
  `git` and `delta` children respawning), enough to keep the laptop at 95 °C
  and throttling; closing it cooled things down, so for now I keep it closed.
  Suspects: the 10 s auto-refresh (`refresher.refreshInterval`) redrawing the
  main view through delta (`diffRenderers` in `config/lazygit/config.yml`),
  worst with a big diff or the `git list-tree` graph selected; check which
  panel, then raise the interval or limit the graph. The laptop also runs in
  `performance` platform profile, which makes light loads run hot.

- 2026-12-01 · Effort set to high in agentic.nvim (`<leader>ae`) before the
  first prompt, but the session ran at a low one (Claude saw 10 on every
  message). Check whether `default_thought_level` wins over it, or the change
  never reaches `claude-agent-acp`.

- 2026-12-02 · If Zen browser becomes my daily driver, automate its install.
  Now by hand: `flatpak` from apt, Flathub as a `--user` remote,
  `app.zen_browser.zen` installed `--user`; `bin/system-update.sh` updates it.
  Options: the apt package in `host-setup.sh` (`lib/host.sh` installed
  bubblewrap that way until 2026-12-02; see its git history) and remote and
  app as user steps there or in
  `install.sh`; or declare remote and app with nix-flatpak's Home Manager
  module (check its options and how it runs the install). Then also the
  default browser (`xdg-settings`, or `~/.config/mimeapps.list`, which
  exists unmanaged) and dropping the Firefox snap. Zen's settings in Nix
  would need the zen-browser flake instead (tried 2026-12-02, evaluated, not
  built): input on its `beta` branch following our nixpkgs and home-manager,
  its `homeModules.beta` with `nixGL.enable`, which needs
  `targets.genericLinux.nixGL.packages` set (that turns off Home Manager's
  unused `targets.genericLinux.gpu`); `setAsDefaultBrowser` off while
  `mimeapps.list` is unmanaged.

- 2026-12-21 · devjail's own podman housekeeping as commands of the tool,
  not cheats: list its boxes and home volumes (named `devjail-<project>-<hash>`
  and `…-home`), remove a project's home volume (Claude's login, history,
  cargo's cache; the box down), and remove the old `/nix` images. Each profile
  change leaves one behind (`localhost/devjail-nix:<tag>`, still tagged, so
  `podman image prune` keeps it); maybe the launcher removes them after loading
  a new one, keeping the tag `nixImage` evaluates to. Mind: plain podman
  prunes count a home volume as unused while its box is down.

## Now

### 2026-12-29 · devjail

Was "the devbox" until 2026-12-19. A container per project for the agent and me:
goals, decisions, open questions, experiments and how it works in
`devjail/README.md`, with the module; the plan, the boxes and the host's side in
`docs/devjail.md` (split 2026-12-20). Read both before working on this, and keep
them current: what gets built turns from plan into how it works. Steps 1 and 2
of its plan are done: host config on a switch only (2026-12-12), and nvim's
plugins through Nix (switched 2026-12-13). Left from step 2: removing
lazy.nvim's old clones (`lazy`, `lazy-rocks`, `lazylazy.nvim` in
`~/.local/share/nvim`) and the empty `site/pack/core` there that
`:checkhealth lazy` warns about. Its open items are in `docs/devjail.md`'s
"nvim's plugins through Nix": nvim itself from unstable, dropping
log-highlight.nvim and markdown-table-mode.nvim, mini.icons for
nvim-web-devicons, `<Tab>` in blink v1. Next (decided 2026-12-18): a first Rust
box, step 4 of the plan, for an open-source Rust project starting within days.
Its experiments are done: the git mounts ("To try" 2) and `/nix` as an image
podman mounts ("To try" 8, decided 2026-12-19, with the import of "To try" 7 as
the fallback). It's built as a module of its own from the start, to publish once
it matures (decided 2026-12-19): the README's "The module" and "The launcher".
Step 4 is split into sub-steps of a session each, with what "done" means for
each; start a session at the first one not done. 4.1, the name, is done:
`devjail` (decided 2026-12-19). 4.2, the module's skeleton and the `/nix` image
as a flake output, is done (2026-12-19; its test:
`devjail/tests/image-test.sh`). 4.3, the `devjail-rust` profile, is done
(2026-12-20). 4.4, the launcher, is done and in daily use on tsk (2026-12-23);
`devjail -- <command>` and the stop when a box's pane is closed are done and
tested on the host (2026-12-24; the stop runs from a watcher, as the host's bash
sends a second SIGHUP that kills the launcher in its trap), and so is
`image-test.sh` through the launcher (2026-12-28). Wished: a tmux key for
`devjail -- nvim`. 4.5, the fixes from the agent's review inside the box, is
done with its decisions (2026-12-23): no tripwire, the rest accepted or put off
to the proxy and seccomp. 4.6, the Rust project (`tsk`), and 4.7, a first real
session, are done (2026-12-23): days of work in the box. Built (2026-12-22): the
host guard loads with `eval "$(devjail init bash)"` and keeps the host's git out
of submodules and hooks, as a planted submodule got past the pin. Built
(2026-12-22): the push popup, `M-g` in a box's tmux pane running `devjail push`
on the host ("Credentials" in `devjail/README.md`); its test passes without
tmux. Tried on the host (2026-12-22): the popup opens; push stopped at an empty
`objects/info/alternates` Claude Code's sandbox left in tsk's `.git`, which now
passes (with entries it's shown and refused). Built (2026-12-22): `p` pushes,
`P` force-pushes a branch an amend or a rebase rewrote (the default branch with
a warning, as refusing it blocked amending on tsk's `main`); its test passes,
and all its keys work from the popup (2026-12-23). Wished (2026-12-23): lazygit
in the popup, for more involved work and its colours; a proposal in
`devjail/README.md`, "Credentials", with `e` opening the file in the box's nvim
and `o` off. Proposed there too: an inventory of the checkout's other
repositories, for real submodules ("git in a shared checkout"; open: refuse or
warn at a start).

Next the launcher's port from bash to Python (step 4.8 in `docs/devjail.md`,
with its order and what "done" means; decided 2026-12-28). Its first part, a
wider net of tests while the launcher is still bash, is done and passes on the
host (2026-12-28). Of the port itself, in `devjail/launcher/` beside
`launcher.sh`, all but `push` and `popup` is done (2026-12-29); left of it on
the host: `image-test.sh --launcher` with the port (the command is there). Next
`push` and `popup`; after the port, the gaps the tests and the port found (part
4 there). Then the proxy (step 6; Squid, not one we write), then seccomp (step
5), then the nixfiles box (step 7), in that order (decided 2026-12-23). One
machine, on the `lely` profile, whose switch is impure, so the nixfiles box
waits for the proxy; what it needs is listed under step 7 in `docs/devjail.md`.

## Next

### 2026-12-08 · An agent as first pass on colleagues' reviews

High priority, apart from devjail work. For merge requests by others (and their
agents), not my own agent's changes: those keep the flow in "How I take in
changes" below, and a review of my own work would be a second skill. Requests
written with agents come in bigger and looser, and reviewing them takes me ever
longer. Let an agent go over a request first, so I start from a list instead of
the raw diff.

- Built (2026-12-08): the `first-pass-review` skill
  (`config/agents/skills/first-pass-review/`), linked into `~/.claude/skills`
  by `home/modules/claude.nix`. Claude Code and Copilot in VSCode both read
  that folder; work code goes to Copilot only (see "Variants" in
  `devjail/README.md`). In nixfiles only, until I enjoy the way of working and
  the team is interested. I check out the branch in my own checkout. The
  skill asks for the target branch (main, master or a feature branch), the
  pasted description and the CI result (with the failing log, if any); the
  forge stays out of it for now. A missing "Implemented solution" or a failing
  pipeline becomes a finding at the top of the notes, with a comment for the
  author, and the review goes on. It stops early on a detached HEAD, when the
  tree isn't clean (a build directory the repo doesn't ignore counts), or when
  the checkout is behind
  (`scripts/review-scope.sh`, which also fetches and finds the merge base). It
  runs installed formatters and linters in check mode on the changed lines,
  with nothing the branch defines (scripts, `make`, pre-commit). It asks
  before running clang-tidy on a build older than the checkout (the build
  directory has nothing newer than HEAD's reflog). It reviews against
  `review-guide.md` (and a project's `REVIEW.md`), with passes of their own
  for names and comments, and writes `.review-notes.md` (ignored globally) in
  the agent-notes format, with a severity and an "ility" per item.
- First try in the work dev-container (2026-12-08), and changes from the
  agent's feedback: where git doesn't ignore `.review-notes.md` (the container
  has no global ignore), the script stops and the skill offers to add it to
  the clone's `.git/info/exclude`; an unknown target lists branches with that
  name in theirs (ticket IDs); a ticket may stand in for an empty "Implemented
  solution", checked against the change, with the comment for the author still
  in the notes; tests stay unrun, the agent names the test and command for a
  blocking finding instead.
- How much the agent checks that code works (decided 2026-12-08): not what
  the build and CI check; when CI passed, it leaves those findings out. It
  spends the effort on whether a test would catch each claimed behaviour
  breaking (an agent's tests can agree with its code and not with the
  intent), and on bugs tests rarely reach: concurrency, lifetimes, error
  paths, edges ("Would we know if it broke" in `review-guide.md`). A failing
  pipeline: the agent matches the log to the diff; caused by the change, a
  blocking finding, and findings on code the fix will touch are marked as
  such; set aside otherwise; a test failing only now and then goes to me.
- Next: switch on the work machine, check that VSCode lists the skill (type
  `/` in the chat), and try it on a few requests I've already reviewed.
  Compare with my own comments there and tune `review-guide.md`; my past
  review comments from the forge could also serve as examples in it.
- In VSCode's dev-container: the skill is linked on the host only, and the
  container has no nixfiles. Plan: mount `config/agents/skills` read-only at
  `~/.agents/skills` in the container (VSCode reads personal skills there),
  which also puts `scripts/review-scope.sh` at a path its terminal can reach.
  VSCode has no user-level mounts (feature request
  microsoft/vscode-remote-release#8436), so it's a `mounts` entry in the
  project's `devcontainer.json`, hidden from git with
  `git update-index --skip-worktree` so the review's clean-tree check passes
  (a branch that changes that file then refuses to check out:
  `--no-skip-worktree` and stash first). Check that Copilot lists the skill
  (`/` in the chat). Without touching the project: VSCode's dotfiles setting
  (`dotfiles.repository`, `dotfiles.installCommand`) clones a repo into every
  container it makes; an install command could link the skills into
  `~/.agents/skills` there, from what's pushed to GitHub.
- Later, with devjail: review in a checkout of its own per branch, so my
  tree stays mine and every review gets a clean build. Built and tested once
  as a worktree script on 2026-12-08, then dropped before it was committed. A
  dev-container belongs to the folder it's opened from (VSCode and the
  `devcontainer` CLI label it with that folder), so a worktree or clone in a
  folder of its own gets a container of its own by default. Two shapes:
  - A container per review checkout: fully apart, but a container start per
    review (VSCode installs its server and extensions in each, devjail
    the profile's image). Then not a git worktree: its `.git` file points at
    the main repo by absolute path, which a container that mounts only the
    project folder can't see (`worktree.useRelativePaths` adds a repository
    extension an older git in the image may refuse). A local clone per
    branch (`git clone` from my checkout, then `origin` set to the real
    remote) has a `.git` of its own.
  - One box per project, likely: it mounts the main checkout and
    `<repo>-reviews/` at the same paths as on the host, so worktrees' `.git`
    paths resolve, and I move between them with `cd` or Open Folder; each
    keeps its own build directory. Reviews then share the box's state
    (history, anything installed by hand) with my own work. Needs mounts I
    control: devjail's, or the team's `devcontainer.json` in VSCode. Fits
    the agent worktrees in "How I take in changes" below, which have the same
    `.git` problem.
  - VSCode with the one box: "Dev Containers: Attach to Running Container…"
    joins the devjail container, and Open Folder from there stays in it.
    Not "Reopen in Container" from a worktree on the host: that builds a new
    container for that folder, without the mounts. Attaching skips the
    project's `devcontainer.json` (extensions, `remoteUser`); "Dev
    Containers: Open Attached Container Configuration File" sets those per
    image, in VSCode's own settings. Copilot runs in the container either way.
    Not tried with worktrees yet.
  - A throwaway container per review also makes it safe for the agent to
    build and run the branch's tests, which the skill forbids on the host. Of
    use mainly for projects without CI.
- `.review-notes.md` in nvim: agent-review's parser reads the format, but
  matches notes against unstaged hunks, and a review needs the diff against
  the merge base (a second mode, or the notes as a plain list). In VSCode the
  locations aren't clickable; Markdown links (`[42](src/foo.cpp#L42)`) would
  be, if the parser learns them. See "Lists of results in trouble.nvim" and
  "GitLab/GitHub reviews in nvim" below.
- Comments from nvim, so I don't switch to the forge's web page to write
  them (2026-12-08). The notes are the draft: I go through
  `.review-notes.md` in nvim, drop and rewrite items, add my own, then send
  the kept ones as draft comments on their lines in one go, and publish the
  review on the forge (or from nvim). The agent never posts; I do. A must for
  whatever I pick: comments stay drafts until I'm done with the whole review,
  then go out together (GitLab's "Start a review", published with "Submit
  review"; a pending review on GitHub). A tool that posts each comment as I
  write it is out, as are comments the author sees before I've finished.
  Ways:
  - A plugin: gitlab.nvim (draft notes, published together; check) or
    octo.nvim (`:Octo review start`, comments stay pending until
    `:Octo review submit`). Either also lets me comment on lines while I read
    the diff, beside the notes. See "GitLab/GitHub reviews in nvim" below.
  - A small script of our own that turns the notes' items into draft
    comments: GitLab's `draft_notes` API (`glab api`, with a position from
    the request's `diff_refs`) or a pending GitHub review (`gh api`, a
    review without `event`). Items on lines outside the diff go in as general
    comments. Work uses GitLab, so `draft_notes` there.
  - VSCode has this from the forges themselves: GitHub Pull Requests
    (`GitHub.vscode-pull-request-github`; comments on diff lines, pending
    reviews) and GitLab Workflow (`GitLab.gitlab-workflow`; MR diffs and
    comments on lines; check that it can keep them as drafts, else it fails
    the must above). Both take self-hosted instances. GitLab
    Workflow is already installed in the work dev-container (2026-12-08); its
    personal access token needs the `api` scope (no narrower scope allows
    writing comments) and `read_user`. Trying it at work beside Copilot, and as
    a yardstick for the nvim setup.
- Claude Code's `/code-review` covers bugs; for personal code, compare it with
  the skill.
- Also the process side: ask authors for smaller requests and a description
  of intent, so the agent and I both have something to check against.

### 2026-12-12 · Agents run formatters and analyzers

Claude ran stylua and rumdl on the agent-review specs, but no Lua analyzer;
lua-language-server's check then found 10 real warnings (fixed). Make linting
something the agent can't skip. Moved below devjail (2026-11-17); once the
agents run in the dev-container, the tools come from its toolchain and the hook
runs there.

- Rule: in `config/claude/CLAUDE.md`, for every formatter and analyzer.
  Later in the shared `AGENTS.md`, for Copilot too.
- Hook: a `PostToolUse` hook on Edit/Write in `config/claude/settings.json`
  that runs the file's formatter and analyzers and hands the warnings back
  to the agent, so it doesn't depend on the rule. Per language: stylua and
  `lua-language-server --check` (Lua), rumdl (Markdown), shellcheck and shfmt,
  nixfmt, clang-format and clang-tidy. Copilot CLI: check whether it has
  hooks.
- Pre-commit as well as the hook, not instead of it: it runs at my commit,
  after the agent's turn, so the agent never sees its findings; it's the
  backstop for what reaches a commit, my own edits included.
- One command per project, e.g. `make lint` in agent-review and
  neotest-testmate, for the rule and the hook to find.
- lua-language-server's check outside nvim needs the settings nvim's `lua_ls`
  gets (`config/nvim/lua/plugins/lsp.lua`): LuaJIT, and as library
  `$VIMRUNTIME`, `${3rd}/luv`, `${3rd}/busted`, `${3rd}/luassert`. A
  `.luarc.json` per Lua project would carry them for the CLI, nvim and
  Claude Code alike (check how to name `$VIMRUNTIME` there; its store path
  changes with each nvim).
- Claude Code's own lua_ls (its diagnostics after an edit) runs without
  those settings, so it flags `vim` as undefined in every file and buries the
  real warnings. The `.luarc.json` may fix that; see also the language
  servers item in Inbox.

### 2026-12-13 · How I take in changes from Claude and Copilot

To explore (2026-11-17), after devjail in Now: the agent works in a git worktree
of its own, on its own branch, so its work arrives as a real merge request
instead of unstaged changes in my tree.

- A script on the host (or `bin/nix-devcontainer.sh` with a flag) creates the
  worktree (`git worktree add ../<repo>-<task> -b agent/<task>`) and opens the
  container on it; when done, it removes the worktree, keeping the branch for
  the merge request.
- Review: as a merge request on the forge, or locally (`main...agent/<task>`
  in a diff view); the same view as for colleagues' requests, see
  "GitLab/GitHub reviews in nvim" below. The unstaged flow below (agent-review,
  staging per hunk) still works inside the worktree, for rounds before a
  commit.
- Who commits: the container has no keys, but a local commit needs none
  (unless signed). Either the agent commits in its worktree, or the host
  script does when the agent is done. Pushing stays on the host.
- Mounts: a worktree's `.git` is a file that points at
  `<repo>/.git/worktrees/<name>` by absolute path, and it shares objects, refs,
  config and hooks with the main repo. The container's paths differ: mount the
  main `.git` at the same path, or use `worktree.useRelativePaths` (git 2.48+;
  check).
- Security: a writable shared `.git` lets the agent plant hooks or config that
  run on the host at my next git command in that repo. What devjail does about
  it: "git in a shared checkout" in `devjail/README.md`; check that it holds for
  a worktree, which has a `commondir` of its own.

The old flow, proposals in `/tmp/claude-1000` taken in with `claude-diff` and
`claude-take` (`config/bash/claude.sh`), didn't work well. Easy path first
(proposed 2026-11-14): Claude writes in the project, I review through git.

- `config/claude/settings.json`: `Edit(~/**)` and the sandbox's `~` and
  `~/nixfiles` write denials gone (a `denyWrite` entry overrides the working
  directory's default write access, so `~` had to go too);
  `blockWritesOutsideWorkingDirectories` keeps the Edit tool in the project
  and `/tmp/claude-1000` (`additionalDirectories`). `.git` stays writable
  for now: "don't stage or commit" is a rule in `config/claude/CLAUDE.md`,
  not enforced. Enforcing it takes a literal `denyWrite` entry per repo
  (Linux sandbox paths take no wildcard but a trailing `/**`); revisit with
  the harness choice below.
- agent-review, a local plugin (`config/nvim/local-plugins/agent-review`,
  spec and keys in `config/nvim/lua/plugins/agent-review.lua`): `<leader>ar`
  lists the unstaged hunks and untracked files with the agent's notes from
  `.agent-notes.md` (ignored in the global `config/git/ignore`) in
  trouble.nvim, and shows the changes in the files inline or side by side
  (`<leader>as`). What it does, the notes format and its known issue (the
  preview overlaps right after toggling to side by side) are in its
  `README.md`. The keys load the plugin before trouble looks for its source,
  so they stay in its own spec, not trouble's. The name is taken on GitHub
  (joelazar/agent-review.nvim, the other direction: my comments become a
  prompt for the agent); pick another if it's ever published. The agent
  rewrites the notes every turn to describe what's still unstaged; the same
  text makes the chat summary. Rules for both in `config/claude/CLAUDE.md`.
  Try it in real rounds and adjust. Compared with existing plugins
  (2026-11-15) and kept: the closest is codediff.nvim with review.nvim (git
  diff with stage/discard per hunk, typed comments exported as markdown, no
  quickfix); an idea worth taking is code-review.nvim's comment threads that
  the agent answers through a CLI.
- Taken in; the sandbox writes in the project and not elsewhere in home
  (tested). Left: real rounds with `<leader>ar`, to see how it works out.
- Previews in trouble (seen 2026-11-15): the first one shows the file
  without syntax highlighting or gitsigns; from the second on it highlights
  partly, still not as in an open buffer, which is what I'd like. Maybe
  trouble, maybe our source: its `preview` hook and `review_buffers` load
  files into real buffers for the preview
  (`lua/trouble/sources/agent_review.lua`). Check whether a file loaded only
  for the preview gets its `filetype`, treesitter and gitsigns (they attach
  on `BufReadPost`/`FileType`), and how trouble's own modes preview.
- Stale note lines: after I reset or edit a hunk, the notes' line numbers
  still point at the old lines until the agent's next turn (seen: a 3-line
  comment reset, every later note 3 lines off). Staging doesn't cause it (it
  leaves the working tree's lines alone); resets and edits do. All in the
  plugin, no change to the notes format:
  - Done: detection (`find_stale_paths`). A file's notes are stale when the
    file was written after the notes file and its hunks no longer pair up one
    to one with its note locations; marked `⚠` in trouble, `[stale?]` in
    quickfix, a warning once per set of files. Lining up alone was fooled by
    staging (a note left without its hunk) and by a reset that lands a note
    exactly on another hunk. Specs in `tests/unit` (`make test`).
  - Parked (2026-11-15) until the detection has been tried in real rounds.
  - Then, if needed: while fresh, record each note's hunk content (removed
    and added lines, plus a few context lines), in memory and under
    `stdpath("state")`, keyed by repo and notes content.
  - After that: once stale, find each note's hunk by that content, context
    breaking ties. Its hunk edited (removed lines still match), or a tie left:
    show the note as outdated (own group in trouble), don't guess. No snapshot:
    line matching plus the stale mark, as now. postilla.nvim and
    code-review.nvim match on content this way (researched 2026-11-15). If
    that proves flaky, GitLab's way instead: map lines through a diff between
    versions, for us `git diff` against a git tree snapshot of the working
    tree.
  - Specs to add with it: gitsigns-style reset in a buffer, an nvim restart
    (snapshot read back), identical hunks.
- Live reload: `:checktime` on `FocusGained`, `BufEnter` and `CursorHold`
  in `config/nvim/lua/autocommands.lua`, with a notice per reloaded file;
  `focus-events on` in `config/tmux/tmux.conf` (needs a `source-file` or a
  new tmux server). While `<leader>ar` is open, agent-review also watches
  `.agent-notes.md` and on a change reloads buffers and refreshes the list
  (`watch_notes`). Tested headless. Left: try both in a real round.
- Inside the sandbox, `git status` lists the protected names that don't
  exist in the project (`.bashrc`, `.gitconfig`, `.vscode`,
  `.claude/settings.json`, …) as untracked: bwrap's mount points, visible
  only in the sandbox's view, not on disk. Only the agent's own git checks
  see them.
- Still on proposals: Claude Code's own settings (`config/claude/`), which it
  refuses to write anyway, so `claude.sh` stays for those.
- nixfiles caveat: its configs come from the store since 2026-12-08, so an
  edit there reaches the host only on my switch. `bin/` and `lib/` still run
  from the checkout (decided 2026-12-12), so an edit there runs outside the
  sandbox at my next command: review before running nixfiles' scripts while
  Claude on the host has changes pending.

Goal: one setup, done once, that serves Claude Code and Copilot CLI alike (see
devjail in Now). The agent may write in the project, as long as I can read every
change and accept or reject it per line, per hunk, per file or all at once. Its
experiments still stay in `/tmp`.

Inspiration: smnatale/coderabbit.nvim. It runs the CodeRabbit CLI (`cr`) on
uncommitted changes, committed ones, or both (`review.type`, against
`review.base` or `review.base_commit`), and shows the findings as diagnostics
(critical/major/minor as ERROR/WARN/INFO), in a viewer grouped by file, and in
the quickfix list (`:CodeRabbitQuickfix`, or `quickfix.auto`); fixes come as
code actions, past reviews stay on disk (`:CodeRabbitHistory`). What appeals:
the quickfix list as the queue to work through, without leaving nvim.

Review through git, so it works the same for any agent: the agent edits the
working tree, I review the unstaged diff in nvim, and the index holds what I
accepted.

- Accept: `:Gitsigns stage_hunk` (a hunk, or the selected lines in visual
  mode), `git add <file>`, `git add --all`. Reject: `:Gitsigns reset_hunk`
  (same ranges), `git restore <file>`.
- Read: `:Gitsigns setqflist all` puts every hunk in the quickfix list to step
  through (see "Lists of results in trouble.nvim" below). Side by side,
  working tree against index: nvim's own `nvim.difftool` (loaded in
  `config/nvim/lua/plugins/difftool.lua`) or diffview.nvim, where
  `:diffget`/`:diffput` also take single lines. Pick it together with the
  forge reviews item below, so one diff view serves both.
- Also to compare: codediff.nvim (VSCode-style diff with a list of changed
  files; check). Its list of changed files is covered by `<leader>ar` in
  trouble now, which leaves codediff.nvim only its diff rendering.
- Jump between hunks: `]c`/`[c` (gitsigns' `nav_hunk`, nvim's own `]c` in a
  diff window) beside `<leader>ghn`/`<leader>ghp`
  (`config/nvim/lua/plugins/git.lua`). mini.diff overlaps gitsigns (signs,
  hunks, staging); only worth it for its overlay of the diff in the buffer,
  which gitsigns' `preview_hunk_inline` partly gives.
- Keep the agent's changes apart from mine: start from a clean tree (commit or
  stash first), or the worktree above.
- "Staged means I accepted it" stays a rule: `.git` is writable in devjail
  so I can stage there, and the agent shares it (decided 2026-12-01).
- Or as git conflicts: the agent writes conflict markers, I pick a side with
  git-conflict.nvim (see its item below).
- The other way round, the agent reviewing my changes: coderabbit.nvim with
  Claude or Copilot in place of `cr`. `claude -p` (or `/code-review`), or
  `copilot -p`, on uncommitted changes or the branch against `main`, printing
  `file:line: message` lines that `:cexpr`/`:cfile` load into quickfix, or
  `vim.diagnostic.set` under its own namespace. Check whether coderabbit.nvim
  can take another CLI (`cli.binary`, `cli.extra_args`; it parses `cr`'s
  output, so likely not), else a small plugin of our own.
- Pointing the agent at code: `<leader>rl` copies `path/from/root:42`, or
  `:42-58` for a visual range (`config/nvim/lua/copy_reference.lua`, git
  root else the cwd; the root the status line in "nvim wishes" below can
  reuse); `<leader>rf` the function around the cursor as `path:42 Class::name`
  (treesitter; tried on C++, Lua, Python, bash, Nix and Rust);
  `<leader>rp` the file's path alone, `<leader>rd` its directory, and
  `<leader>rP`, `<leader>rD` the same absolute; `<leader>rs` the symbol
  under the cursor at its declaration, through the language server's go to
  definition (else the cursor itself), as `path:3 x (argument of
  Greeter::greet)`, `total (local in …)`, `Greeter::count_` (tried headless
  with clangd, lua_ls, pyright and nixd). Without a server a use in a body
  reads `(in …)`, as treesitter can't tell where it was declared;
  treesitter's `locals` queries could, if that proves to matter. Maybe: the
  selection as a fenced code block with the language from `filetype`
  (```` ```cpp ````; a small map where names differ, e.g. `sh` → `bash`), the
  reference above it, on another `<leader>r` key.

Instead of or on top of that, approval per edit as it happens, from nvim:

- claudecode.nvim (coder) speaks Claude Code's IDE protocol, the one VSCode
  uses: each edit opens as a diff to accept or reject. Claude only.
- ACP (Agent Client Protocol): Copilot CLI has an ACP server (GitHub docs:
  `copilot-cli-reference/acp-server`), Claude Code works through Zed's
  adapter (`claude-agent-acp`, on the Agent SDK), and nvim clients such as
  codecompanion.nvim drive either. One front-end for both, each subscription
  in its own harness: decided (2026-11-17) for keeping work on Copilot and
  personal on Claude, with agentic.nvim in devjail (see Now). Check
  whether the adapter counts as Claude Code under Anthropic's terms (below);
  claudecode.nvim runs the Claude Code binary itself, so it's safe either
  way. Plugins to try (2026-11-17):
  - codecompanion.nvim: adapters `claude_code` (`claude-agent-acp`) and
    `copilot_acp` (`copilot --acp --stdio`). Edits ask permission in the
    chat: `gv` shows the diff, `g1`–`g4` always/once/reject/cancel; `gty`
    switches Ask, Auto and YOLO; `/resume` loads the agent's sessions;
    `:CodeCompanionCLI` runs the agent's own TUI instead.
  - Our Claude settings through the adapter (its source, checked
    2026-11-17): it loads `settingSources` user, project and local, so
    `config/claude/settings.json` applies (deny rules, sandbox, auto mode),
    and Claude's own tools run in Claude Code, so Bash stays in bwrap. Its
    permission questions go to the client, whose YOLO and Auto modes answer
    them itself (allow once). From npm it runs the SDK's bundled `claude`;
    nixpkgs' `claude-agent-acp` wraps it with `CLAUDE_CODE_EXECUTABLE` set
    to nixpkgs' `claude-code`, so install it through nix. It offers the
    client "Bypass permissions" whenever it doesn't run as root
    (`ALLOW_BYPASS`), whatever the settings say; Claude Code then refuses
    the switch, as `permissions.disableBypassPermissionsMode` is
    `"disable"` (tried 2026-11-19: agentic shows "rejected because of
    internal error"). That setting also blocks
    `--dangerously-skip-permissions`; the box gets settings of its own
    ("Agent config" in `devjail/README.md`). CLAUDE.md, `TODO.md` and memory
    load as in the CLI (checked 2026-11-19). Effort: the adapter takes the
    starting level from a top-level `effortLevel` only, not from
    `modelSettings`, so ours (`high` for Opus) doesn't reach it; it falls
    back to `xhigh`, else `high` (its source). Copilot CLI gets none of
    this: its own rules, the container as the boundary.
  - agentic.nvim (carlos-algms): ACP only, providers `claude-agent-acp` and
    `copilot-acp`; edits as split or inline diff (`]c`/`[c`), permission
    buttons; sessions shared with the terminal CLI. Needs nvim 0.11.
    Decided (2026-11-17), as the thinner wrapper. Its source (checked
    2026-11-17): it offers the agent no file or terminal access of its
    own and sends no `_meta`, so Claude does all edits and commands
    itself under our settings; every permission question waits for me (no
    auto-approve); the agent inherits nvim's whole environment, plus
    `CLAUDE_CODE_ENTRYPOINT=agentic-nvim` so `claude --resume` sees its
    sessions. `<S-Tab>` cycles the agent's modes, which can land on
    "Bypass permissions" (refused, see above), and a provider's
    `default_mode` sets one per session. Effort per session: `<leader>ae`
    picks it (the adapter's `effort` config option); sessions start at
    high (`default_thought_level` under `acp_providers` in our spec). It
    installs neither adapters nor agents ("for security reasons"):
    `claude-agent-acp` and `copilot` come from nix. On trial on the host
    (2026-11-19): spec and keys in `config/nvim/lua/plugins/agentic.lua`
    (`<leader>aa` chat, `<leader>ac` add context; loads only where
    `claude-agent-acp` is on `PATH`), adapter in `home/modules/claude.nix`.
    Its keys inside the widget moved from `<localleader>` (our space, so
    they clashed with our `<leader>` groups) to `<leader>a`: `m` model, `e`
    effort, `o` options, `l`, `]` and `[` sessions, `P` provider, `K`
    destroy session, `p` paste image. Its context panels stay where agentic
    puts them, between chat and prompt: moving them below the prompt (by
    wrapping its internal `WidgetLayout.open`) made a referenced file's
    panel too tall, so that's dropped for now. lualine shows its windows as
    panels, like dap-ui's; render-markdown draws the chat (`AgenticChat` in
    its `file_types`, in `config/nvim/lua/plugins/markdown.lua`). Sessions
    start in auto mode. A new or restored session keeps the current one in
    the background without asking (our override of agentic's internal
    `choose_session_lifecycle`; check it after an update). Destroying one
    (`<leader>aK`) sends the adapter `session/cancel` only, never
    `session/close`, so its `claude` process lives until nvim quits. `/`
    commands don't work from its prompt (`/effort high` reached Claude as
    plain text, 2026-11-19); fine, effort goes
    through `<leader>ae`. It may have been the session's first prompt, which
    agentic sends with an extra block after it (its source); try one later in a
    session. Usage: the chat's winbar shows context used and the session's
    cost at API prices; plan limits don't come through, as the adapter drops
    `rate_limit_event` and sends none (its source, 2026-12-01). Files go in
    through agentic's own `@` picker or a
    `<leader>rl` reference. Left: try the keys; check that the `@` picker
    works beside blink.cmp (it didn't once, cause not pinned down;
    agentic's README turns blink off in `AgenticInput` for that);
    `:checkhealth agentic`; then real rounds beside the terminal CLI.
    As sessions now pile up in the background (2026-12-13), a session not
    open in the current tab notifies when it finishes, fails or asks
    permission (agentic's `on_response_complete` and
    `on_request_permission` hooks in our spec; it reads three of
    agentic's internals). Each session's state in `<leader>al` and in the
    status line goes upstream instead of a version of our own built on
    agentic's internals (decided 2026-12-13). That and three more wishes
    (the prompt keeping its height, an option to always keep the current
    session, destroy sending `session/close`) are in
    `docs/agentic-nvim-wishlist.md`: per wish the findings, a draft post
    for the author, our workaround and what stays ours if declined. Parked
    as a side quest; next, when there's time: check upstream for what newer
    versions already cover (the doc's first section), then post.
  - sidekick.nvim (folke): the real CLIs (`claude`, `copilot`) in a
    terminal, with keys to send the file, selection or diagnostics;
    sessions in tmux survive restarts. No adapter, so no terms question.
    Its Copilot next-edit suggestions need the Copilot language server.
  - Also listed: avante.nvim (Cursor-like sidebar, ACP among its
    providers), hermes.nvim (Ruddickmg; new, check).
  - The adapter's npm name: `@zed-industries/claude-agent-acp` in
    codecompanion's guide, `@agentclientprotocol/claude-agent-acp` in
    agentic's; check which is current.

Claude subscription outside Claude Code (checked 2026-11-17): not allowed.
Anthropic's legal page (code.claude.com, "Legal and compliance") limits plan
logins to Claude Code and its own apps; third-party apps may not route requests
through plan credentials. Enforced since 2026-04-04, with such use billed as
extra usage; OpenCode dropped its Claude login after legal demands (2026-03).
Plan logins in the Agent SDK and `claude -p` still draw from plan limits
(support article, update 2026-10-07). So in Pi or OpenCode, Claude means an API
key (per token), or Claude models through Copilot.

One harness for both, e.g. Pi (earendil-works/pi, was badlogic/pi-mono): a
minimal agent CLI you extend yourself (extensions, skills, prompt templates; an
RPC mode over JSONL for editors, and a TypeScript SDK). It takes a Copilot token
(`COPILOT_GITHUB_TOKEN`) and Anthropic credentials (`ANTHROPIC_API_KEY` or
`ANTHROPIC_OAUTH_TOKEN`; it still offers a Claude Pro/Max login, which the terms
above rule out). OpenCode is the other candidate: GitHub supports it officially
with Copilot Pro, Pro+, Business and Enterprise (changelog 2026-01-16); ask
whether the work org allows it. Out of the box Pi has no permission system or
sandbox and runs with my rights. Community extensions add both
(`pi install npm:<name>`):

- Permissions: `@gotgenes/pi-permission-system` (allow/ask/deny per tool and
  path, e.g. deny `~/.ssh/*` and paths outside the project),
  `pi-permission-modes` (allow/ask/deny, bash commands parsed with
  tree-sitter), `pi-simple-permissions` (default/auto/yolo modes).
- Sandbox for bash: `@erichll/pi-sandbox`, `@nqbao/pi-sandbox`, `pi-sandbox`
  (chrisarderne), `@sysid/pi-sandbox`. The last two build on pi-mono's own
  example sandbox extension, on forks of `@anthropic-ai/sandbox-runtime`, the
  library behind Claude Code's sandbox (check). On Linux: bubblewrap, socat,
  ripgrep. Settings: writable paths, denied paths within them, network.
- Stand-in for auto mode: `@erichll/pi-auto-review`, a model that decides the
  `ask` cases and falls back to me on error or timeout.
- A write-up that combines the three: "A Pi setup with permission, sandbox,
  and auto-review" (ptgamr.substack.com).

Limits: extensions run inside Pi's process with my rights, so they're policy,
not a boundary. The sandbox covers bash only; Pi's read/write/edit tools run in
Node and obey only the permission rules, and other extensions' tools stay
unsandboxed. Each is third-party code to review before installing. For a
boundary, Pi's docs (pi.dev, "Run Pi in an isolated environment") list all of Pi
in a container (plain Docker; we have `bin/nix-devcontainer.sh`), Docker
Sandboxes (keeps the provider credential on the host), NVIDIA OpenShell, or the
Gondolin extension (a QEMU micro-VM for the built-in tools only; passes the host
environment in, so no credential boundary). Likely shape: Pi in the container,
plus a permission extension. We'd still lose Claude Code's plugins (LSP) and
skills, and auto mode becomes a third-party stand-in. Which instruction files it
reads: check.

Or keep both harnesses and share their config from nixfiles:

- Instructions: one `AGENTS.md` per project, which Copilot CLI reads; Claude
  Code reads `CLAUDE.md`, which can be just `@AGENTS.md`. Global:
  `config/claude/CLAUDE.md` and Copilot's user-level file (check where; it
  keeps its config in `~/.copilot`, moved by `COPILOT_HOME`).
- Skills: both support them; check whether one folder of `SKILL.md`s works
  for both, linked into `~/.claude/skills` and Copilot's.
- MCP servers: Claude's config and Copilot's `~/.copilot/mcp-config.json`,
  generated from one list in nix.
- Hooks and permissions differ (Copilot: `--allow-tool`, `--deny-tool`,
  `/sandbox enable`); keep them per harness, short.
- Language servers: see the Inbox item.

Then:

- The same write rules for Copilot as for Claude (see the easy path above).
- Rewrite the rules in `config/claude/CLAUDE.md` (or the shared `AGENTS.md`)
  to match what we pick.

### 2026-12-21 · nvim wishes

From my notes; each a small change in `config/nvim`. Keys to the layers in
`README.md` and the groups in `which-key.lua`.

Looks:

- Highlight the enclosing brackets with the cursor between them. nvim's own
  matchparen only does so with the cursor on a bracket. Without a plugin: a
  `CursorMoved` autocmd (debounced) that finds the enclosing pair
  (`searchpairpos`, skipping strings and comments, or the treesitter node)
  and marks both ends with extmarks in a namespace of its own. Plugin
  alternative: vim-matchup (`matchup_matchparen_hi_surround_always`; check).
- One global status line: `globalstatus = true` in
  `config/nvim/lua/plugins/lualine.lua` (`laststatus=3`). Check the dap-ui
  and neotest windows: their `panels` extension there then shows only while
  one has focus, and they lose their own titles (a `winbar` per panel could
  take that over). File name as a path from the project root
  (`vim.fs.root(0, ".git")`, else the cwd): lualine's `filename` with
  `path = 1` is relative to the cwd only, so a small function of our own.
  The path is also what the copy-a-reference keys in "How I take in
  changes" above use. Look into how to show which window is current once
  windows have no status line of their
  own: a `winbar` with the file name, dimmed in the others (`WinBarNC`);
  inactive windows dimmed (`NormalNC`); a coloured `WinSeparator` for the
  active window (through its `winhighlight`; check). Not the cursorline:
  every window keeps its own, by choice (2026-12-06). Ties in with "Merge
  nvim's statusline into the tmux status" in Later.

Editing:

- Persistent undo: `undofile = true`, files in `~/.local/state/nvim/undo`.
  Check whether that survives a container rebuild (volume?), and prune old
  files now and then (nvim never does).
- `]]`/`[[` to the next/previous occurrence of the word under the cursor, and
  all occurrences highlighted. Now: LSP `document_highlight` on `CursorHold`
  marks references already (`LspAttach` in
  `config/nvim/lua/plugins/lsp.lua`); `*`/`#` jump by text. `]]`/`[[` are
  nvim's section motions (`{` in column 1), rarely useful. Options: keys of
  our own over the `textDocument/documentHighlight` positions, falling back
  to `*`/`#` without LSP; or snacks.nvim's `words` module, which does this
  on `]]`/`[[` (see "nvim plugins to evaluate" in Later).
- Format only changed lines: `vim.lsp.buf.format({ range = … })` per hunk
  from `require("gitsigns").get_hunks()`, in the `BufWritePre` autocmd in
  `lsp.lua`. Needs range formatting from the formatter: clang-format and
  stylua through none-ls (check); black has `--line-ranges`; nixfmt and
  shfmt have none (whole file, or skip). conform.nvim has a recipe for it
  (check). Maybe per repo: whole file in mine, changed lines at work.
- Toggle format on save: `vim.g.format_on_save` (session) and
  `vim.b.format_on_save` (buffer, from `.editorconfig`) exist in `lsp.lua`;
  add a `:FormatToggle` command (buffer or session) and a key, and show the
  state in the status line. rustaceanvim's own `BufWritePre` in `lsp.lua`
  formats `*.rs` regardless; route it through the same check.

Windows and tabs:

- Tabs as sets of windows (code, a review, debugging). The tabline is our
  own since 2026-12-21 (`config/nvim/lua/options/tabline.lua`): shown with
  two or more tabs, each named `vim.t.name` if set, else after its file
  window (agentic's chat and other non-file windows skipped), `[+]` when one
  of its windows has unsaved changes. Left: a rename key that sets
  `vim.t.name`, in the `<leader>T` group (`keymaps.lua`, next/previous on
  `<C-S-h/l>`), and a check that resession keeps tabs and their names.

Files and git:

- File explorer: mini.files now (`<leader>ve`, preview on, in `mini.lua`;
  syncs with `=`). oil.nvim has previews now too: compare, as a float
  (`oil.open_float`), syncing on `:w`. Or keep mini.files, if it can sync on
  `:w` (check its docs; else a `BufWriteCmd` that calls
  `MiniFiles.synchronize()`).
- lazygit's `e`: `os.editPreset: "nvim"` in `config/lazygit/config.yml`
  starts a new nvim, also from `<leader>gg` (lazygit.nvim's float).
  lazygit's `nvim-remote` preset does both: inside nvim (`$NVIM` is set in
  its terminals) it opens the file in that nvim, on its own it starts nvim
  (check how it closes lazygit.nvim's float). First hunk on open: a custom
  `edit` command with `+'Gitsigns nav_hunk first'` (check that gitsigns has
  attached by then; it does so async).

### 2026-10-04 · setlocale warnings in the work container

bash warns it cannot set `en_US.UTF-8` (LC_CTYPE, LC_COLLATE). Our config sets
no `LANG`; the image's glibc has no such locale, and `LOCALE_ARCHIVE_2_27` only
helps nix programs. Find where `LANG` comes from (image `ENV`, devcontainer.json
`containerEnv`/`remoteEnv`), then e.g. `--remote-env LANG=C.UTF-8` in
`bin/nix-devcontainer.sh`.

### 2026-10-05 · git-conflict.nvim breaks on nvim 0.12

Opening a file with merge conflicts errors in nvim:
`git-conflict.lua:655: attempt to call field 'disable' (a nil value)`, from the
`GitConflictDetected` autocmd. git-conflict.nvim (a1badcd) still calls
`vim.diagnostic.disable(bufnr)`, which nvim 0.12 removed; our
`disable_diagnostics = true` in `config/nvim/lua/plugins/git.lua` triggers it.
Resolving a conflict (`<leader>gct`, then saving) fails too, at
`git-conflict.lua:665` in `GitConflictResolved`:
`enable: expected boolean, got number`, as it calls the old
`vim.diagnostic.enable(bufnr)`. It fires once from `choose` and again from the
later re-parse (`process`, line 673). Goal beyond the error: hide errors and
warnings while a buffer has conflict markers, as they clutter the conflict and
make it harder to read; the markers alone already break the parse, so the
diagnostics are mostly noise. Fix: set `disable_diagnostics = false` and do it
ourselves from those two autocmds with
`vim.diagnostic.enable(false, { bufnr = … })` and
`vim.diagnostic.enable(true, { bufnr = … })`, or find a maintained fork. Check
that diagnostics come back after the last conflict is resolved.

### 2026-10-08 · Log podman in to the work registry

Log podman in to the work registry automatically, so pulls in
`bin/nix-devcontainer.sh` don't need a manual `podman login`. Rootless podman
keeps logins in `$XDG_RUNTIME_DIR/containers/auth.json` (tmpfs), so they're gone
after a reboot. The work profile already has the credentials as sops secrets
(`artifactory-machine`, `-username`, `-password` in
`home/profiles/lely/artifactory.nix`), so no new secret is needed if the
registry is that Artifactory. Options: a `credHelpers` entry in
`~/.config/containers/auth.json` naming a small `docker-credential-<name>`
script that prints the sops secrets on demand (nothing stored, podman asks when
needed); or a systemd user unit / activation step running
`podman login --authfile … --password-stdin`. A sops template can't write
`auth.json` itself, as its `auth` field is base64 of `user:password`. Check
first which registry the work images come from.

### 2026-10-04 · Wierd drawing in gutter

Container only: opening a `.cpp` file (test or not) the first time puts `TEST`
in the sign column; line numbers overwrite it only partly, and closing and
reopening the buffer brings it back. Next time, find the owner with

```lua
:lua =vim.api.nvim_buf_get_extmarks(0, -1, 0, -1, { details = true, type = "sign" })
```

Suspect: todo-comments, whose highlight pattern `.*<(KEYWORDS)\s*` needs no `:`
and so matches `TEST` in `TEST_CASE`, before treesitter can tell it isn't a
comment. The leftover remnants hint at a glyph that nvim and the terminal draw
at different widths (the container forces `TERM=xterm-256color`).

### 2026-10-07 · tmux plugins through nix

Replace tpm (`~/.tmux/plugins`) with nix-installed plugins, with the same split
as nvim's ("nvim's plugins through Nix" in `docs/devjail.md`):
`config/tmux/tmux.conf` stays a linked file (all `@options` and behaviour,
reloadable with `source-file`). Nix writes one `run-shell <plugin>.rtp` line per
plugin to `~/.local/share/tmux-nix/plugins.conf`, which `tmux.conf` sources with
`source-file -q` where tpm's `run` is now. Not home-manager's `programs.tmux`:
config in nix strings, tmux-sensible on top unless `sensibleOnTop = false`, and
its `tmux.conf` clashes with the linked `config/tmux` directory. nixpkgs has
`tmuxPlugins.tmux-which-key` (pyyaml wrapped in; our
`@tmux-which-key-xdg-enable` already keeps its generated `init.tmux` out of the
plugin dir). It has no dreamsofcode-io/catppuccin-tmux: package the fork with
`mkTmuxPlugin` (`rtpFilePath = "catppuccin.tmux"`; it only reads its own dir),
or move to `tmuxPlugins.catppuccin` (official v2: `@catppuccin_flavor`, status
line set up by hand).

### 2026-12-08 · GitLab/GitHub reviews in nvim

Review merge and pull requests in nvim: read the diff, comment on lines, reply
to threads, approve. First use: posting my review of a colleague's request,
starting from the agent's notes ("Comments from nvim" in "An agent as first pass
on colleagues' reviews" above). Ties in with "How I take in changes from Claude
and Copilot" above: ideally the same diff view and quickfix flow for an agent's
changes and a colleague's request. Candidates: octo.nvim (GitHub only; PRs,
review threads, through the `gh` CLI) and harrisoncramer/gitlab.nvim (GitLab
only; MR comments and approvals, on diffview.nvim, with a small Go server it
builds; check). Neither covers both; just reading a diff works for either with
the branch fetched and a local diff view. Work uses GitLab (2026-12-08), so
gitlab.nvim first; check whether it's self-hosted. Tokens: same question as
"Copilot CLI in the container" (sops through `nixfiles-secrets`), plus
`gh`/`glab auth`; commenting through GitLab's API needs the `api` scope.

### 2026-11-14 · Lists of results in trouble.nvim

Decided: trouble everywhere a list is to work through. It's installed
(`config/nvim/lua/plugins/trouble.lua`) and shows the agent's changes
(`<leader>ar`); next are the LSP results (references first), then diagnostics.
What's below was the comparison; trim it as the lists move.

Where the result is a list to work through (references, diagnostics, grep hits),
show it as a list that stays open, and keep fzf-lua for picking one thing
(files, buffers, help, keymaps, commands). Now in
`config/nvim/lua/plugins/fzf.lua`: `<leader>lf` (`FzfLua lsp_finder`, references
and the like), `<leader>ld`/`<leader>lD` (diagnostics),
`<leader>fs`/`<leader>fc` (grep). Already on quickfix: `<leader>Cd`
(diagnostics, in `nvim-bqf.lua`), `<leader>vt` (todo-comments), and nvim's own
defaults `grr` (references), `gri` (implementations) and `gO` (document symbols,
location list). Ways in: plain `vim.lsp.buf.references()` and friends (their
`on_list` option sends results anywhere), `:grep` with ripgrep as `grepprg`, or
keep fzf-lua and send its results on (it has actions to send the selection to
quickfix or to trouble; check the keys).

Where the list lives, to compare:

- Plain quickfix with nvim-bqf, as now (`nvim-bqf.lua`: preview window, fzf
  filter). `:colder`/`:cnewer` bring back earlier lists, `:packadd cfilter`
  gives `:Cfilter` to narrow one. The quickfix list is also what `:cdo`,
  `:cfile` and `:Gitsigns setqflist` use. nvim-bqf's preview pops up as a
  float, which I found annoying in the agent review; trouble previews in
  the main window instead.
- quicker.nvim (stevearc): a better quickfix buffer, not a new list. Edit the
  lines and `:w` writes them back to the files (rename or fix across all
  hits), expand and collapse context lines around an entry (keys of our own,
  its README uses `>`/`<`), aligned columns with highlighted code. Check
  whether it works beside nvim-bqf (both take over the qf window) or which to
  keep.
- trouble.nvim (folke, v3): its own list window beside quickfix, grouped per
  file as a tree, with preview, follow-cursor and refresh as you edit.
  Modes quickfix lacks: `lsp` (definitions, references, implementations and
  type definitions in one, like `lsp_finder`), `lsp_incoming_calls` and
  `lsp_outgoing_calls` (call hierarchy as a tree), `symbols` (document
  outline, in place of `gO`), `diagnostics` filtered per buffer or severity.
  It can show the quickfix and location lists too (`qflist`, `loclist`).
  Catppuccin's `lsp_trouble = true` is already on in `catppuccin.lua`.
  Downside: a second list with its own keys; quickfix stays for `:cdo` and
  the like.
- Open: whether quickfix keeps a role beside trouble (`:cdo`, editing hits
  with quicker), and whether nvim-bqf stays at all.
- More to look at: glance.nvim (references and definitions in a VSCode-like
  peek float, editable in place; check it's maintained), and outline plugins
  (aerial.nvim, outline.nvim) if trouble's `symbols` falls short.

Keys to the layers in `README.md` and the groups in `which-key.lua` (`<leader>C`
is Quickfix, `<leader>l` LSP); trouble's keys go under one of those, not a group
of its own.

## Later

### 2026-10-26 · Publish neotest-testmate as a plugin

After it has proven itself at work.
`config/nvim/local-plugins/neotest-testmate/` is a neotest adapter that runs C++
test executables directly, like VSCode's C++ TestMate, instead of through CTest,
with nvim-dap for debug runs. Supports Catch2 v2/v3 and GTest/GMock
(`catch2.lua`, `gtest.lua`, `xml.lua`; framework picked by `#include`). Fixtures
in its `tests/fixtures/`: `cmake-catch2` (Catch2 v3) and `colcon` (a colcon
workspace: Catch2 v2, GTest in `src/toolbox/greeter`, and there also a Catch2
test that mocks with GMock, `greeter_catch2_test.cpp`). Each has a
`*crash_test*` executable that crashes on purpose, for
`tests/unit/crash_spec.lua`. Keep work project details out of this repo; facts
only.

Specs (plenary busted; `tests/unit` calls the adapter, `tests/integration` runs
neotest itself, `tests/suite` is a `<leader>tp` run of `colcon`) run where the
fixtures were built, as the adapter finds an executable by the source paths in
it: in the plugin's own container (`.devcontainer/`, with the tools every
fixture builds with, and ptrace for codelldb). From `~/nixfiles`:
`bin/nix-devcontainer.sh config/nvim/local-plugins/neotest-testmate -- make check`
(deps, fixtures, specs); in the container's shell, `make check`, or `make test`
to rerun the specs only. In Claude's sandbox the fixtures must be on a writable
path: neotest's `lib.files.exists` uses `os.rename(path, path)`, which fails on
the read-only repo (EROFS), so discovery silently finds nothing. So Claude
builds a scratch copy of the plugin in the session scratchpad, `colcon`'s
packages by plain CMake (no colcon on the host), and runs `make test` there
(configure offline with `-DFETCHCONTENT_SOURCE_DIR_CATCH2=` and `_GOOGLETEST=`
the repo builds' `_deps/*-src`). DEBUG log for a run:
`:lua require("neotest.logging"):set_level("debug")`, then
`~/.local/state/nvim/neotest.log`.

To look into, to make it a proper plugin:

- Own repo, and a name: "TestMate" is someone else's VSCode extension.
- Drop the neotest-ctest dependency by vendoring its Catch2 query, its only
  remaining use.
- Configuration: the options in `init.lua` (`build_dirs`, `executable_glob`,
  `dap_adapter`, `break_on_failure`, through `adapter.setup`). Are they the
  right ones, validated (`vim.validate`) and documented? What else a project
  may need, e.g. other build layouts, environment variables or extra
  arguments for the run.
- Other OSes: macOS and Windows. Linux-isms to check: the executable-bit test
  in `find_executable` (Windows has none; executables end in `.exe`), exit
  code 128 + signal (`exit.lua`), the loader's 127 and `install/setup.bash`
  in `exit_hints`, and path separators.
- CI for the specs: `make check` in `.devcontainer/`, e.g. with GitHub's
  `devcontainers/ci`. The image then needs nvim, ripgrep, a C++ parser and
  codelldb (for `tests/integration/debug_spec.lua`) itself, which
  `bin/nix-devcontainer.sh` brings from nixfiles now. Then a matrix over the
  OSes above and nvim stable/nightly; outside the container the fixtures need
  their own toolchain, and colcon only exists on Linux.
- Test the claim that Catch2 v2/v3 is supported, beyond the two versions the
  fixtures pin.
- Plugin basics: README (install, setup, options), vimdoc in `doc/`,
  `:checkhealth` (ripgrep, the C++ parser, nvim-dap and the dap adapter),
  LICENSE, the minimum nvim version, tagged releases with a changelog (maybe
  luarocks), and lint in CI (stylua, lua-language-server type checks).

### 2026-12-01 · `install.sh`: reword its last line

"Done. Open a new shell, then rebuild with: 'nix-switch.sh'" reads as two
required steps. No rebuild is needed: `hm_switch` already activated the profile;
`nix-switch.sh` is for later changes. In the container, `nix-devcontainer.sh`
already drops into a new shell. Open: on a fresh host, the shell that ran
`install.sh` lacks the new PATH and bashrc, so "open a new shell" may still be
needed there. Check, then reword it, or leave it out where it isn't needed.
(Skipping the switch when nothing changed is in `devjail/README.md`, "Starting a
box".)

### 2026-10-16 · Completion for `bin/nix-devcontainer.sh`

Bash completion for its arguments: the workspace folder (directories with a
`.devcontainer/`), then `devcontainer up`'s own options, which it forwards
(`--remove-existing-container` among them).

### 2026-10-06 · nixd completion for our own options

nixd completion and hover docs for our own options, such as
`languages.<name>.packages` from `home/modules/languages/default.nix`. Likely
set up already: `config/nvim/lua/plugins/lsp.lua` points nixd's
`options.home-manager` at `homeConfigurations.<personal|container>.options` of
`~/nixfiles`, which holds our options next to home-manager's. Check whether it
works in e.g. `home/modules/languages/nix.nix`, and whether the
`attrsOf submodule` under `languages` gets completion. If not, see `:LspLog`,
and whether files outside the configuration's entry point need their own options
expression.

### 2026-12-19 · Smoke test after `bin/nix-update.sh`

One script with a section per program, each failing loudly when a nixpkgs bump
breaks our config. Open: a separate `bin/` script or a step at the end of
`nix-update.sh`; run in the container too (skip what the profile lacks).
Sections, most valuable first:

- nvim: `nvim --headless`, open a sample file per language, fail on startup
  errors (`v:errmsg`, `:messages`), lazy.nvim plugins that failed to load, LSP
  clients that didn't attach (covers `languages.<name>.packages`; `--version` on
  each as a fallback), and errors from `:checkhealth`. It should catch the
  git-conflict.nvim break in Next (nvim 0.12 removed `vim.diagnostic.disable`),
  which needs a file with conflict markers. The neotest-testmate specs (`tests/`
  and `Makefile` in its directory) show the setup: headless nvim, sandboxed XDG
  directories.
- bash: `bash --login -i -c exit` with empty stderr. Covers the `config/bashrc`
  integrations: navi, zoxide, oh-my-posh (`theme.toml`), carapace,
  bash-completion, `fzf/fzf.sh`, fzf-tab-completion.
- tmux: `tmux -L smoketest new-session -d`, check `show-messages` for config
  errors, then `kill-server`. Covers tpm plugins (tmux-which-key needs pyyaml),
  and the nix-installed ones once "tmux plugins through nix" lands.
- Other profiles: `nix build --dry-run` of
  `homeConfigurations.<profile>.activationPackage` for each profile, as
  `nix-update.sh` only builds the active one. Flake `checks` would be the
  natural home: they exist since 2026-12-19, for devjail (its checks and the
  container profile's `/nix` image; "The module" in `devjail/README.md`).
- devjail: `nix flake check`, then `devjail/tests/image-test.sh` on each
  `nix-image-<profile>` output, as a bump changes every box's image.
- Links and secrets: no dangling links under `~/.ssh` (sops-nix failed to
  decrypt), `~/.config` or `~/.claude` (a `link "config/…"` target moved);
  `ssh -G <host>` parses the generated config.
- git: `git config --list` parses (lely guard include too);
  `git -c core.pager=delta log -p -1 | cat` runs delta with our config. lazygit
  can't check its config headless; `--version` only.
- Claude Code: `jq empty` on `settings.json` and `keybindings.json`; piping
  `{"vim":{"mode":"INSERT"}}` into `statusline.sh` prints `-- INSERT --`.
- devcontainer: `devcontainer --version` (the docker → `emptyDirectory` override
  in `devcontainer.nix` is fragile across bumps).
- alacritty (personal, lely): the nixGL wrapper is the fragile part, and
  `--version` doesn't touch GL; `alacritty -e true` in the graphical session.

### 2026-10-16 · Nested tmux in the container

The container shell runs in a host tmux pane (every alacritty window starts in
tmux, group `main`, via `[terminal.shell]` in
`config/alacritty/alacritty.toml`), so tmux inside it is nested (prefix clash,
two status lines). Nothing starts tmux in the container. Options: don't run it
there, or give the inner one a different prefix, or a key that turns the outer
one off so keys pass through.

Alternative to tmux as the multiplexer: nvim with `:terminal` buffers for
shells, and its sessions for layout. One less layer and one set of keys, but
shells die with nvim.

### 2026-12-21 · Pasting host → container only works with Ctrl+Shift+V

(the terminal's own paste), not with nvim's `p` or the middle mouse button; a
selection copied in tmux's copy mode doesn't reach `p` either (seen 2026-12-21).
By design for now: without wl-copy/xclip,
`config/nvim/lua/options/clipboard.lua` copies through OSC 52 but serves `+`/`*`
pastes from what that nvim last copied, because most terminals refuse OSC 52
reads. With `mouse` on, a middle click goes to nvim, which pastes `*`;
Shift+middle click is the terminal's own primary paste.

The two options so far let the agent in devjail read the host's clipboard, so
they're out: bind-mounting the Wayland socket (with wl-clipboard), or OSC 52
reads answered by tmux ("Starting a box" in `devjail/README.md`). Left: Ghostty
asking me per read ("Ghostty" below), if tmux can pass the read on
(`get-clipboard request`; check). Or leave it.

Proposed (2026-12-21), for tmux's copy mode only: tmux pushes a selection copied
in a box's pane into that box, and nothing else. The text was on that pane, so
the box had it already (bar host scrollback from before the box started in that
pane). The launcher marks the pane before its `podman exec`
(`tmux set-option -p -t "$TMUX_PANE" @devjail_box <box>`) and unmarks it after;
`copy-command` in `config/tmux/tmux.conf` also pipes to
`podman exec --interactive <box>`, writing a file in the box when the pane has
the mark; `clipboard.lua` pastes that file when it is newer than nvim's own last
copy. Copies in host panes never reach a box.

### 2026-10-03 · fzf bash completion after any command

`**<Tab>` only triggers for commands it knows, e.g. not after
`tmux source-file`. Goal: path completion after any command, and bash completion
for tmux.

### 2026-12-01 · Ghostty, for Mermaid diagrams and pictures in nvim

For now live-preview.nvim (`<leader>vp`, in
`config/nvim/lua/plugins/markdown.lua`) shows Markdown with its Mermaid diagrams
in the browser, on the host only. In a container it can't open a browser, and
its server listens on the container's `127.0.0.1` (reachable from the host only
with `--network=host`, as work containers have; not at all in devjail). Find the
nicest way to see them in nvim itself, which also covers the container.

Pictures need a terminal with the Kitty graphics protocol. Alacritty lacks it
(check whether 0.17 still does); Ghostty (1.4.0 in nixpkgs) has it, and so do
kitty and WezTerm. From source and docs, nothing tried. A switch to Ghostty
touches:

- The package: the nixGL wrapper of `home/modules/alacritty.nix`, and alacritty
  in "Smoke test" above.
- `config/alacritty/alacritty.toml`: font and theme, the tmux start, and the
  CSI-u codes that let Ctrl-Shift-letter through. Ghostty may not need those
  (check, with tmux's extended keys). `README.md` names Alacritty for both.
- tmux's `allow-passthrough`, off by default. `on` lets every program in the
  pane send escape codes to the terminal around tmux, so set it on the pane
  that needs it only (`tmux set-option -p`).
- Ghostty's own limits, for devjail: `clipboard-read` is `ask` by default
  (`deny` is safer), and `clipboard-write` `allow`, which `clipboard.lua` needs.
  Leave `title-report` off. Through the Kitty protocol a program can name a file
  for Ghostty to load, which is then one on the host: only shown, but check for
  a way to turn that off. `image-storage-limit = 0` turns off all pictures.

Then in nvim:

- snacks.nvim's `image` module (proposed) draws pictures and Mermaid blocks
  where they sit, and supports Ghostty. It needs ImageMagick, and for Mermaid
  `mmdc` (mermaid-cli, in nixpkgs), which starts Chromium. In devjail:
  - It doesn't see the host's tmux or Ghostty: `TMUX` isn't set, and tmux
    answers for the terminal. `SNACKS_TMUX=true` and `SNACKS_GHOSTTY=true`
    force both.
  - It sends a picture's path, which Ghostty can't open on the host.
    `SNACKS_SSH=true` makes it send the bytes.
  - Chromium's sandbox wants the user namespaces the box's seccomp profile
    denies, so `mmdc` needs `--no-sandbox` there.
- diagram.nvim (3rd, on image.nvim) does Mermaid, PlantUML, D2 and gnuplot, also
  over the Kitty protocol. image.nvim's ueberzugpp backend works in any
  terminal, but on Wayland only for some compositors, and it misplaces images in
  tmux.
- Text in the buffer: the `mermaid-ascii` CLI (not in nixpkgs) draws flowcharts
  and sequence diagrams as ASCII; no plugin known, a keymap could pipe the block
  under the cursor into a float. Needs neither Ghostty nor passthrough.

### 2026-12-13 · nvim plugins to evaluate

- snacks.nvim (folke): a bundle of small modules (picker, image, notifier,
  dashboard, words, …), each enabled on its own. Installed since 2026-12-13
  for `bufdelete` (`<leader>bq`/`bo`/`ba`,
  `config/nvim/lua/plugins/snacks.lua`), lazy-loaded on those keys with every
  other module off. Its `image` module is a candidate for "Ghostty, for
  Mermaid diagrams and pictures in nvim" above, its `words` for the `]]`/`[[`
  wish in "nvim wishes" in Next; its picker overlaps fzf-lua.
- nvim-hlslens: match index next to search results.
- blink-ripgrep.nvim: blink.cmp source with words from the whole project.
- treesj: split/join on treesitter nodes; overlaps mini.splitjoin.
- tiny-inline-diagnostic.nvim: nicer inline diagnostics.
- nvim-chainsaw: insert and remove log statements.

### 2026-12-13 · nvim without lazy.nvim

Nix brings the plugins now ("nvim's plugins through Nix" in `docs/devjail.md`),
so lazy.nvim mostly just loads them. It stays for now, as the rewrite isn't
needed for devjail. Dropping it is possible later, from the same directory of
plugins, and changes all plugin files:

- Nix puts the plugins on the packpath (`pack/nix/{start,opt}`), and the config
  moves to nvim's standard layout: `plugin/` for setup, `lua/` for modules,
  `lsp/<server>.lua` for server configs, `after/ftplugin/<ft>.lua` per filetype.
- Open: start LSP from `after/ftplugin` per filetype, or generically with
  `vim.lsp.enable` over the servers in `nix_languages.lua`.
- Lazy-loading by hand where it matters (`opt` and `packadd` on an event or key;
  lz.n if that grows). What the specs do now (`keys`, `opts`, `dependencies`,
  `ft`, `cmd`) moves into plain Lua.
- The language support in `home/modules/languages/` changes with it. With or
  without lazy.nvim, language plugins (rustaceanvim, SchemaStore.nvim) could go
  in `languages.<name>.plugins`.

### 2026-11-03 · nvim's own catppuccin instead of the plugin

nvim 0.12 ships `colors/catppuccin.vim` in `$VIMRUNTIME` (Latte for
`background=light`, Mocha for dark), so `:colorscheme catppuccin` works without
catppuccin/nvim (`config/nvim/lua/plugins/catppuccin.lua`). Do we still need the
plugin? The bundled one is a port of Vim's (Colortemplate, vim/colorschemes) and
covers the core groups only: syntax, UI, diff, `Pmenu*`, quickfix, markdown. It
has no treesitter `@` groups, no `Diagnostic*` or LSP groups, none of the
integrations we turn on (gitsigns, dap, noice, which-key, flash, navic,
indent-blankline, …), no other flavours and no options (our italic virtual text,
underlined diagnostics); those fall back to nvim's default links. Also on the
plugin: `lualine.lua` reads `catppuccin.palettes.mocha`, and `dap.lua` copies
colours from its dap integration. With both installed the plugin wins
(`g:colors_name` is `catppuccin-mocha`). To check: disable the plugin and
compare C++, Lua and Nix files with diagnostics, a diff and the dap UI; keep the
plugin if the gaps show. One plugin fewer in "nvim's plugins through Nix" in
`docs/devjail.md`.

### 2026-10-04 · Code-aware spell checker in nvim

Baseline without installs: `:set spell`, which with treesitter only checks
comments and strings. Candidates, all in nixpkgs with an nvim-lspconfig config:
codebook (tree-sitter based, splits identifiers like `camelCase`), typos-lsp
(list of known misspellings, few false positives), harper (spelling and grammar
in comments and Markdown). ltex-ls-plus (LanguageTool) is heavier, on a JRE.

### 2026-10-03 · TUIs to look into

- TUIOS: window manager inside the terminal.
- superfile: file manager; compare with yazi, which is in use now.

### 2026-11-14 · Merge nvim's statusline into the tmux status

Show nvim's statusline (lualine, `config/nvim/lua/plugins/lualine.lua`) in the
tmux status, which already sits at the top (`status-position top` in
`config/tmux/tmux.conf`), so nvim needs no status line of its own. The empty
line under nvim's statusline is the command line; `cmdheight=0` hides it with
any option below. Options:

- vim-tpipeline: evaluates the current window's `statusline` (lualine works,
  nvim-recorder's slots in it too) and writes it into the tmux status, then
  sets `laststatus=0`. Needs `focus-events on`. Its autoembed takes over
  `status-left`/`status-right`, which catppuccin-tmux fills now; else
  `g:tpipeline_autoembed = 0` and put its `#(cat …vimbridge)` in our own
  status format. Splits lose their own status line, as with the global
  status line in "nvim wishes" in Next (do that first); a `winbar` with the
  file name covers that. Check what
  the status shows when the focus moves to a pane without nvim.
- Own bridge, no plugin: autocmds (`ModeChanged`, `BufEnter`,
  `DiagnosticChanged`, …) run `tmux set-option -p @nvim_mode …` for
  `$TMUX_PANE`, the status format shows `#{@nvim_mode}` in tmux's own styles,
  and `VimLeave` unsets them. Full control, but each field built by hand.
- Terminal title: nvim's `title`/`titlestring` sets the pane title, which the
  status shows with `#{pane_title}`. Plain text, no colours; least work.
- Without tmux: lualine as `tabline`/`winbar`, `laststatus=0`,
  `cmdheight=0`. At the top too, but beside the tmux status, not merged.
- Matching only, not merging: tmuxline.vim generates a tmux status in the
  statusline's colours; catppuccin on both sides already gives that.

### 2026-10-03 · Window manager: noctalia

Look into noctalia when picking a window manager (the Super layer); maybe after
moving to NixOS, maybe not.

### 2026-10-03 · Register each test case with CTest (for the team)

`catch_discover_tests` / `gtest_discover_tests` gives per-test results in
ctest/colcon/CI, crash isolation, `--rerun-failed` and `-j`. At work, CTest now
knows one test per package (plain `add_test`). Catch2 v2 can only discover at
build time, so the executable must start during `colcon build`.

## Stale
