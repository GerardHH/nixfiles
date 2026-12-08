# Review guide

What I look for in a merge request, most important first. A draft: tune it
against what I actually comment on in real reviews.

## Intent and scope

- Does the change do what "Implemented solution" says? Name what it claims but
  doesn't do, and what it does but doesn't mention.
- Unrelated changes bundled in: refactors, renames or reformatting of code the
  intent doesn't touch. Ask to split them off.
- Files a change like this doesn't usually touch: build files, CI, tool
  configs, shared headers, other teams' modules.
- Size: if the request could be split into steps that each make sense alone,
  suggest where.

## Names

A name should tell a reader what a thing holds or does without reading its
definition. Check every name the change adds or renames.

- Variables, members and parameters are named after what they hold:
  `retry_count`, not `n`; `config_path`, not `path` when there are several
  paths around; `left_entry` and `right_entry` in a comparison, not `a` and
  `b`. Short loops and lambdas too: the name still saves the reader a look.
- Functions are named after what they do or return, and do no more than the
  name says: a `get_` or `is_` that also writes, logs or throws is a finding.
  Booleans read as a question (`is_ready`, `has_retries`).
- Units and kinds where they matter: `timeout_ms`, `angle_radians`,
  `user_ids` for a list.
- Generic names where a specific one exists: `data`, `info`, `result`,
  `value`, `tmp`, `obj`, `manager`, `handler`, `helper`, `utils`, `common`.
- Abbreviations a newcomer can't decode; the same thing named two ways, or
  two things named alike.
- Names the change made wrong: code that now holds or does something else
  under its old name.
- Names an API or the codebase's convention fixes stay as they are.

Suggest a better name where you can; a vague "unclear name" helps no one.

## Comments

A comment should add what the code can't say: why it's done this way, the
problem it solves, the choice made and the one rejected, a constraint from
outside (a hardware quirk, a bug in a library, a requirement), or a warning.

- Comments that repeat the code (`// increment counter` above `++counter`,
  a docstring that only restates the signature): suggest removing them.
  Common in AI-written code.
- Code whose why isn't obvious and has no comment: workarounds, magic
  numbers, unusual orderings, a check that looks unneeded, a deliberately
  ignored error. Ask for the why.
- Comments the change made stale or wrong: the code under them changed, the
  comment didn't.
- Commented-out code, and TODOs without a ticket or owner.
- A comment that explains confusing code where a better name or a small
  function would make the comment unneeded: suggest that instead.

## Readability

- Functions do one thing and read top to bottom: deep nesting, long
  parameter lists, flags that switch between two behaviours.
- Fits the surrounding code: same style, same patterns, same vocabulary.
- Magic numbers and strings without a name.

## Maintainability

- Duplication: search the repository for an existing helper that does the
  same; copy-paste within the change.
- More than the task needs: abstractions with one user, options nobody sets,
  layers of wrappers, checks for cases that can't happen. Common in
  AI-written code, as are verbose comments and inconsistent style between
  files.
- Dead code: unused functions, parameters, includes or imports, leftover debug
  output.
- Coupling: a module reaching into another's internals, new globals or
  singletons, hidden dependencies through shared state.
- Error handling: errors swallowed, logged and ignored, or handled at the
  wrong level; different from how the codebase does it elsewhere.
- Interface changes: who else calls it? Search for the callers outside the
  diff.
- Calls to functions or options you don't recognise: check with a quick
  search that they exist in this codebase or library version. Made-up APIs
  are a typical AI slip. A passing build already did this for compiled code;
  still check config options and code no compiler sees.

## Architecture fit

- Dependencies point the way the project's layers do (see `REVIEW.md` if the
  repository has one).
- New code lives where a reader would look for it.
- Uses the project's existing way of solving the problem, rather than adding a
  second one.

## Would we know if it broke

The build and CI tell whether the code compiles and the existing tests pass,
more reliably than reading can. Don't spend effort there, and when CI passed,
don't report what they would have caught (compile errors, missing includes,
warnings from a linter CI runs). Spend it on what they can't tell:

- Claims without a test: for each behaviour the intent claims, find the test
  that would fail if it were broken. None is a finding.
- Tests that agree with the code but not with the intent: when one agent
  wrote both, they share its misunderstanding. Read the test against the
  intent, not just the code.
- New branches and error paths without a test; bug fixes without a test that
  failed before.
- Tests changed to pass rather than the code fixed: loosened assertions,
  skipped or deleted tests.
- Tests check behaviour, not implementation details; their names say the case.
- Code that's hard to test often points at a design problem; say so.

Then dig where a bug would be costly and a test is unlikely to catch it, and
skim the rest:

- Concurrency: shared state, locks, ordering, callbacks from other threads.
- Lifetimes: ownership, dangling references, resources not released on every
  path.
- Error paths: what happens when a call fails, and whether anything tests it.
- Edges: empty, null, zero, overflow, the last element, off-by-one.
- Units, timing and hardware behaviour, and state that outlives a run (files,
  persisted config, migrations).

Report only what you can show from the code; if you can't confirm it, ask.

## How to phrase findings

- A question where the author may have a reason you can't see ("Why does X
  now reach into Y?").
- A suggestion with its why, not just "change this".
- About the code, never the author.
