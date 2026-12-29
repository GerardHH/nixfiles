# agentic.nvim wishlist

Wishes for agentic.nvim (carlos-algms/agentic.nvim), to raise with its author,
and for each what the config here does in the meantime and what it keeps if
upstream says no. Parked on 2026-12-13 as a side quest; check upstream before
picking it up again (next section), as newer versions may already cover some of
it.

Findings are from agentic at commit `4750d6c` (2026-11-08, upstream's newest on
2026-12-13) and claude-agent-acp 0.36.1. The config for agentic is
`config/nvim/lua/plugins/agentic.lua`.

## Before picking this up again

- The agentic in use: the `agentic-nvim` input's `rev` in `flake.lock`
  (`bin/nix-update.sh` moves it to upstream's newest). Compare it with
  upstream's commits since `4750d6c`, and read what changed in session handling
  (`session_manager.lua`, `session_registry.lua`, `session_navigation.lua`) and
  the window layout (`ui/widget_layout.lua`).
- Search upstream's issues, pull requests and discussions for each wish; one
  may have been asked or built since.
- Check that the internals the config relies on still exist (listed under each
  wish). A renamed function errors; a renamed field may fail silently.
- How to raise things, from agentic's `CONTRIBUTING.md`: bug fixes may go
  straight to a pull request; a new user-facing feature, config option or
  public API needs a discussion or issue first. Pull requests always as
  draft, one concern each. It prefers explicit hooks over autocommands
  ("a last resort", to be justified), `Logger.notify` over `vim.notify`, and
  no provider-specific code. Checks: `make validate` (stylua, selene,
  lua-language-server) and Busted specs next to each module.

## Overview

"Upstream" is where each wish stands there: update it with the link once posted.
"Config now" is what the config has for it today, "If declined" what it keeps if
upstream says no.

| Wish                | Kind    | Upstream     | Config now           | If declined        |
| ------------------- | ------- | ------------ | -------------------- | ------------------ |
| 1. Session status   | feature | not asked    | the notice (431c8a4) | build on internals |
| 2. Prompt height    | bug     | repro first  | workaround (65a8264) | keep it            |
| 3. Keep the session | option  | not asked    | override (e6839a1)   | keep it            |
| 4. `session/close`  | bug     | not reported | none                 | none               |

## 1. Session status in the session list and the status line

### The problem

Since agentic runs sessions in the background (#297), and the config keeps the
current session when a new one starts (wish 3), several sessions run at once.
From the editor there's no way to tell which of them needs attention:

- The session list (`<leader>al`, agentic's `select_session()`) shows each
  session's title, provider and key, and a dot for the one on screen in this
  tab. Nothing says whether a session is working, waiting for a permission
  answer, or finished in the background.
- Nothing reaches the status line, so it doesn't show at a glance that a
  session waits for an answer.
- The list is only reachable from inside the chat (it's a widget keymap), not
  from any buffer.

TUIs that run several agents (Claude Code's agent view, the plugins below) all
have such a list.

### What it should do

States, one per session, the first that fits:

| State   | Meaning                                                                                 |
| ------- | --------------------------------------------------------------------------------------- |
| waiting | a permission question waits for an answer                                               |
| working | a turn is running                                                                       |
| failed  | the last turn ended in an error, and the session hasn't been opened since               |
| done    | the last turn ended while the session wasn't on screen, and it hasn't been opened since |
| idle    | anything else                                                                           |

"waiting" comes before "working": agentic counts a session as generating while a
question waits. "failed" and "done" end when the session is opened or gets a new
prompt.

In the session list:

- Each row starts with the state as a word, so a fuzzy picker matches "wait"
  or "fail". An icon beside it is fine, but the word stays.
- Rows by latest state change, newest first: a session that just finished or
  started waiting rises to the top. In agentic's current order (most recently
  shown first, then by key) a waiting session sits wherever it happens to be.
- No times in the row ("working 2m"): the state matters, not since when.
- Still through `vim.ui.select`, so any picker that registers for it shows the
  list (fzf-lua here).
- Reachable from anywhere: a global key, not only the widget's.

In the status line:

- A short summary of the sessions that aren't idle, e.g. `1 waiting · 2
  working`, empty when all are idle.
- Works with lualine and with a plain `statusline`.
- Doesn't load agentic: before agentic is loaded it returns nothing.
- Up to date without polling: redrawn when a status changes.

### What agentic has, and what it lacks

The facts are all there:

| What                    | Where in agentic                           | Public? |
| ----------------------- | ------------------------------------------ | ------- |
| live sessions           | `session_registry.list()`, `get(key)`      | no      |
| switch to a session     | `session_registry.show_session(key)`       | no      |
| title                   | `session.chat_history.title`               | no      |
| provider name           | `SessionState:get_provider_name()` (#271)  | yes     |
| working                 | `session.is_generating`                    | no      |
| waiting                 | `session.permission_manager:has_pending()` | no      |
| on screen in this tab   | `session.widget:get_visible_tab_id()`      | no      |
| turn ended, ok or error | `on_response_complete` hook                | yes     |
| prompt sent             | `on_prompt_submit` hook                    | yes     |
| question asked          | `on_request_permission` hook               | yes     |

The list itself is `SessionNavigation.select()` in
`lua/agentic/session_navigation.lua`: a `vim.ui.select` over
`SessionRegistry.list()`, rows built from title, provider and key. Hooks run
through `vim.schedule` (`lua/agentic/utils/hooks.lua`), so the editor API is
safe in them, and they fire for background sessions too.

The public interface leaves gaps. With hooks and public functions only:

- A restored session fires no hook: `on_create_session_response` fires for new
  sessions only (`session_manager.lua`), so it's unknown until its first
  prompt.
- No hook on destroy, so a list kept from hooks keeps dead sessions.
- No hook when a permission question is answered, so "waiting" can't end on
  time.
- Titles aren't in any hook payload.
- No public way to switch to a live session by key;
  `restore_session_by_id(session_id)` comes closest (it shows a live session
  when one owns that id).
- The hook payloads' `tab_page_id` is deprecated, and there's nothing public to
  tell whether a session is on screen.

### Why it belongs in agentic

- Only the ACP client knows the live states. A permission question is a
  request the agent sent and agentic hasn't answered; a running turn is a
  request agentic sent that hasn't returned. The adapter speaks ACP over its
  stdin and stdout, which agentic owns, and ACP has no call that reports a
  session's state. A second adapter process would only have sessions of its
  own. The same holds for Copilot's ACP server.
- Building it next to agentic means relying on the internals marked "no"
  above, plus the session key and the list function it replaces. Of nine
  internal names checked (those, and `provider_config`, which the public
  getter can replace), five came with the background-sessions rewrite in
  August 2026 (#297): `has_pending`, `get_visible_tab_id`, `session_key`,
  `show_session`, `select_session`. Four date from before March 2026:
  `is_generating`, `chat_history.title`, `provider_config`,
  `session_registry`. Agentic's session code changes most
  (`session_manager.lua`: 3–12 commits a month, fewer lately), so expect a
  break about once or twice a year. A renamed field wouldn't error but show a
  wrong state.
- Claude Code's own hooks are a source outside the client, and they'd also
  cover the CLI in a terminal. But under ACP a permission question goes to the
  client, so its `Notification` hook may never report "waiting" (not checked).

### Proposed change in agentic

1. **A status per session.** `SessionManager:get_status()` returning the states
   above, also on the public `SessionState`, so headers can show it. "failed"
   and "done" need the last turn's result and whether it was seen: set in the
   response callback when the session isn't on screen, cleared in
   `show_session` and on a new prompt.
2. **One hook, `on_session_status_change`**, with the session's key, id, title,
   and old and new status. Fires on every change, including a permission
   answered, a turn ending and a session destroyed: the gaps above.
3. **Public functions:** `list_sessions()` returning plain tables (key, id,
   title, provider, status, on screen, time of the last change), and
   `show_session(key)`.
4. **The session list uses them:** the state as a word in each row, and an
   option for the order (latest change, or as now).
5. **A status-line function:** `statusline()` returning the summary,
   `status_counts()` for one's own, highlight groups per state, a redraw when a
   status changes, and a README section for lualine and a plain `statusline`.

Out of scope: a built-in notice. When notices were asked for, agentic added a
hook for them (`on_request_permission`, #246) and left the notice to users; the
status hook makes one a few lines in a user's config.

Related upstream work: open PR #337 ("keep generation active across overlapping
prompts") and issue #336 change how "working" is tracked, which the status
builds on. Nothing like this proposal was asked for among the newest 100 issues
and pull requests (checked 2026-12-13; discussions not searched).

### Existing plugins

Searched 2026-12-13. All watch the agents' own CLIs in terminal buffers, fed by
Claude Code's hooks or by the terminal, or extend another client; none reads
agentic's sessions.

- zach-short/agent-status.nvim: busy, waiting, done; `:AgentStatus` lists
  sessions waiting first, also ones outside nvim; `:AgentStatusNext`; a notice
  when a session starts to wait, and a reminder; `counts()`, `statusline()`,
  and a `User AgentStatusChanged` event. Its interface is the model for the
  status-line part, and it would cover the CLI-in-a-terminal route
  (sidekick.nvim), if that is ever used.
- goropikari/claude.nvim: waiting for approval, working, idle, in a snacks.nvim
  picker; needs terminals.nvim, and writes its hooks into
  `~/.claude/settings.json` itself.
- kva4/agent-dashboard.nvim: a floating dashboard for OpenCode, Claude Code and
  `agy` by last activity, a mark for unseen finished turns, a tmux badge.
- YochLin/agent-session.nvim: any agent CLI side by side, running, idle or
  stopped, desktop notices.
- yongLivelo/codecompanion-agents.nvim: for codecompanion; a picker over past
  sessions and a lualine part with `●` while working.

### In the config here

- Now: a notice when a session not on screen in this tab finishes, fails or
  asks permission (431c8a4), from the `on_response_complete` and
  `on_request_permission` hooks. It reads three internals to find the
  session's title and whether it's on screen (`session_registry.get`,
  `chat_history.title`, `widget:get_visible_tab_id()`). With the status hook
  and `list_sessions()` upstream, it can drop them.
- If declined: build the list and the status-line part in the config, on the
  internals above. Read agentic's session list each time rather than mirroring
  it from hooks (exact, can't drift); hooks only for "done"/"failed" and the
  change times. Check at startup that every internal still exists, and fall
  back to agentic's own list with one warning. The status-line part then needs
  the state code in a small file of its own (e.g.
  `config/nvim/lua/agentic_sessions.lua`), as `lualine.lua` can't require a
  plugin spec.

### Draft for the discussion

> **Session status in the session picker and the status line**
>
> Since background sessions (#297) I often have several sessions running at
> once, and I can't tell from the editor which one needs me. The session picker
> shows title, provider and key, but not whether a session is working, waiting
> for a permission answer, or finished while I was elsewhere, and nothing
> reaches the status line.
>
> agentic already knows all of this (`is_generating`, pending permission
> requests, the response callback), but only through internals. I tried building
> it in my config and found gaps in the public interface: no hook when a session
> is restored or destroyed, none when a permission request is answered, and no
> public way to list sessions or switch to one by key.
>
> Proposal, in small PRs if you're open to it:
>
> 1. A status per session (`waiting`, `working`, `failed`, `done`, `idle`),
>    from `SessionManager:get_status()` and on `SessionState`. `failed` and
>    `done` mean the last turn ended while the session wasn't shown, until it's
>    shown again or gets a new prompt.
> 2. An `on_session_status_change` hook with key, id, title, old and new
>    status, fired on every change (including a permission answered and a
>    session destroyed).
> 3. Public `list_sessions()` (plain tables) and `show_session(key)`.
> 4. The status as a word in each picker row, so fuzzy matching on "wait"
>    works, and an option to order rows by latest status change.
> 5. A `statusline()` function (e.g. `1 waiting · 2 working`) plus
>    `status_counts()`, with highlight groups and a redraw on change, that
>    doesn't load agentic when called early.
>
> #337 changes how generation is tracked, so the status would build on it.
> Notices stay out of scope: the new hook makes them a few lines in a user's
> config, as `on_request_permission` (#246) did.
>
> Does this fit where you want agentic to go? Happy to adjust the names or the
> split, and to send the PRs.

## 2. The prompt keeps its height when a split closes

### The problem

In the side layout (`windows.position` right or left), closing a full-width
split, such as trouble's `<leader>ar` list opened with `botright`, gives its
rows to the prompt: chat and prompt end up about 50/50. The prompt should keep
its height, and the chat get the rows.

### What agentic has

agentic already tries to prevent this. In the side layout it sets `winfixheight`
on the prompt window, and `winfixwidth` on the chat (`ui/widget_layout.lua`),
which tells nvim to keep those sizes when other windows open or close. It also
keeps the widget's size when it switches sessions (`widget.size`). In the bottom
layout the prompt sits beside the chat, and the problem doesn't show. So
something doesn't work as intended, and the cause isn't known yet: agentic's
layout code, nvim's own resizing, or the config here. The config only equalizes
windows on an explicit `<C-w>=` (`keymaps.lua`) or the maximize toggle
(`window.lua`).

### Next step

Reproduce it with agentic's own minimal config (`repro/repro.lua`, with a
`Dockerfile` beside it): only agentic, a chat in the side layout, then a
`botright` split opened and closed. Then with trouble instead of a plain split.
That tells whose bug it is.

- agentic's: a bug report with the repro, or a fix as a pull request (bug fixes
  may go straight to one). The fix should come from the cause; the config's
  two autocommands are a workaround, and agentic calls autocommands a last
  resort.
- nvim's: report it there (`winfixheight` not honoured), and agentic might
  still want a workaround.
- The config's: fix it there.

### In the config here

- Now (65a8264): `keep_prompt_heights` in the plugin spec. A `WinResized`
  autocommand remembers each prompt window's height, but only when the tab's
  split count and the screen height are unchanged, so resizes by hand count
  and shifts from splits opening or closing don't. A `WinClosed` autocommand
  then, on the next tick, sets every prompt in that tab back to its remembered
  height, or to `windows.input.height`. Prompts are found by their
  `AgenticInput` filetype; off in the bottom layout. It reads agentic's
  `agentic.config` (`windows.position`, `windows.input.height`).
- If declined, or nvim's: keep it.

### Draft for the report

To be filled in from the repro:

> **Prompt window loses its height when a full-width split closes**
>
> With `windows.position = "right"`, open the chat, then open and close a
> full-width split below everything (`:botright split`, or a plugin's list
> opened that way). The prompt window gets the freed rows instead of the chat,
> so chat and prompt end up about equal. The prompt has `winfixheight` set
> (`widget_layout.lua`), so I expected it to keep its height.
>
> Repro with `repro/repro.lua`: [steps, nvim version, what happens].
>
> I work around it with a `WinResized` and `WinClosed` pair that restores the
> prompt's height, but that's a workaround for something `winfixheight` should
> already cover.

## 3. An option to always keep the current session

### The problem

Starting a new session, restoring one, or `/new` asks every time what to do with
the current one: "Keep current session in the background" or "Destroy current
session". With background sessions, keeping is nearly always the right answer,
and there's no option for it.

### What agentic has

All three go through one function, `SessionRegistry.choose_session_lifecycle` in
`lua/agentic/session_registry.lua` (called twice there, and from
`session_restore.lua`): a `vim.ui.select` with those two choices, calling back
with "destroy or not".

### Proposed change

A config option read by that function, e.g. `sessions.on_replace = "ask" |
"keep" | "destroy"` (name open), with `"ask"` as the default so nothing
changes for others. Maybe "destroy" should still ask while the current session
is generating, as destroying cancels its turn. It's a new config option, so a
discussion or issue first; independent of wish 1, so its own post, or a related
line in that discussion.

### In the config here

- Now (e6839a1): the plugin spec's `config` replaces
  `session_registry.choose_session_lifecycle` with one that always keeps.
- With the option: one line in `opts`, no internals.
- If declined: keep the override.

### Draft for the request

> **Option to skip the keep/destroy question when switching sessions**
>
> Since background sessions, `new_session()`, restoring a session and `/new` ask
> whether to keep the current session or destroy it. I keep it nearly every
> time. Would an option for that fit, e.g.`sessions.on_replace =
> "ask" | "keep" | "destroy"`, defaulting to `"ask"`? All three paths go
> through `SessionRegistry.choose_session_lifecycle`, so it would be a small
> change there. Happy to send a PR.

## 4. Destroying a session closes it at the agent

### The problem

Destroying a session (`destroy_session()`, `<leader>aK` here) leaves its agent
process running until nvim quits.

### What agentic and the adapter do

- agentic: `SessionManager:destroy()` calls `ACPClient:cancel_session()`,
  which sends `session/cancel` only. That stops a running turn but doesn't end
  the session. agentic never sends `session/close`.
- claude-agent-acp 0.36.1 keeps one `claude` process per session, started
  when the session starts. It stops one only on `session/close`, or for all
  sessions when the connection closes (nvim quitting). It announces the
  capability (`sessionCapabilities.close`).
- So every destroyed session's `claude` process lives on, idle, until nvim
  quits. Today destroying frees agentic's list and windows, but not the
  process, which also makes the keep-or-destroy choice in wish 3 matter less
  than it seems.

### Proposed change

After `session/cancel`, send `session/close` when the agent announces
`sessionCapabilities.close`; skip it otherwise. A bug fix, so it may go straight
to a pull request. Check whether Copilot's ACP server announces it too (the
capability check covers it either way).

### In the config here

Nothing sensible: it lives inside agentic's ACP client. If declined, nvim
quitting stays the only way to stop those processes.

### Draft for the report

> **Destroyed sessions keep their agent process until Neovim quits**
>
> `destroy_session()` sends `session/cancel` but never `session/close`. With
> claude-agent-acp, each session has its own `claude` process, which the adapter
> only stops on `session/close` or when the connection closes, so a destroyed
> session's process keeps running until Neovim quits. The adapter announces
> `sessionCapabilities.close`. Sending `session/close` after the cancel, when
> the agent announces it, would end them. Happy to send a PR.
