# Orchestrating a milestone

For the agent that runs a milestone's tickets with subagents while the user is away (the `mattpocock-skills:implement-spec` skill). These are the user's standing rules: follow them without asking again. Where this file differs from the skill, this file wins. It stands alone: the firmware repo's orchestration doc doesn't apply to this run.

**The current milestone is v2,** sound editing. v1 is done. Where this file says "the spec", "the epic" or `<m>`, read the current milestone's row:

| | v2 (current) | v1 (done) |
|---|---|---|
| Spec | [docs/spec-v2.md](../spec-v2.md), which builds on [docs/spec.md](../spec.md) | [docs/spec.md](../spec.md) |
| Order | §18.1 | §13.1 |
| Ticket table | §18.2 | §13.2 |
| Parking rules, limits and risks | §19, and v1 §14 | §14 |
| Epic | [#159](https://github.com/gismya/deluge-engine/issues/159) | [#1](https://github.com/gismya/deluge-engine/issues/1) |
| Branch prefix `<m>` | `v2/` | `v1/` |
| Reference design for G tickets | `prototype/editor/test/goldens/` on branch `prototype/editor` (06117e0) for the Editor screen; for G31 to G35, the Kits goldens `prototype/editor/test/goldens/kits/` at a73e0b1 (spec-v2 §13.0; not `kits/variants/`); v1's for the Piece and Setup screens | `prototype/screens/test/goldens/` on branch `prototype/screens` (a83f1bf) |
| Whole-run review starts at | 4efbaee, the merge commit of the v2 spec's PR (#158) | fb02504 |

- The tickets are the epic's sub-issues, wired with native blocking links.
- **H tickets** (v2) are human-in-the-loop sessions with the user, labelled `ready-for-human` from the start. Never give one to an implementer. List them in the state file's top section. A ticket blocked by an H ticket waits; that isn't parking. H1 (v2) closes with a docs PR that updates spec-v2 §13 and says `Closes #<H1>`. Merge it yourself after a review pass, under the docs-only rule; the Kits tickets stay blocked until it merges.
- **No integration branch.** `main` takes that role:
  - E and G PRs go straight into `main`, and F PRs into the firmware's `generative`.
  - You merge them yourself, with no merger subagent and no draft PR.

## State and resuming

- **Notes dir:** `~/.cache/deluge-engine/`, outside the repo.
  - `notes/<ticket>.md`: one handoff per ticket.
  - `orchestrator-state-<milestone>.md` (`orchestrator-state-v2.md`; v1's was `orchestrator-state.md`, leave it as it is): your state. It records, per PR, the review round, the local check results and the agent threads, plus "Questions for the user" and "Defaults and fallbacks taken". With it, a fresh session can take over.
  - Everything else there is earlier work: `firmware/`, `wt-perform`, `wt-prototype`, and the spikes' card images, WAVs and findings. Leave it untouched, and make your own worktrees.
- **The state file's first line** reads: "On resume (a restart or a compaction), re-read `docs/agents/orchestration.md`, and list the scheduled tasks: delete an old heartbeat bound to a dead thread and start your own." A summary of the session keeps the work but drops these rules.
- **The state file's top section** is the user's summary. Keep it current at every heartbeat, so it's right whenever they come back:
  - what merged, and what's open;
  - the questions;
  - the defaults and fallbacks taken;
  - the H tickets waiting for the user, and (v2) any template ranges narrowed for H2;
  - the Parity report, with the listening pack's path.
- **Heartbeat:** while subagents run, and while you're paused, keep a T3 `schedule_task` bound to your thread every 55 minutes (`{type: 'interval', everyMs: 3300000}`). Each beat checks every running agent and open PR, advances what's ready, and updates the state file. Without T3, use a one-shot `CronCreate` 55 minutes ahead, re-armed each time it fires.
- A trap that later agents need goes under its topic in the matching file under `docs/implementation-notes/` (the index `docs/implementation-notes.md` lists them), in the ticket's PR: only gotchas the code doesn't show, one to three sentences, ticket in brackets. The handoffs are for this run only.

## Choosing tickets

- **Next ticket:** the earliest in the spec's order that is open, has all its blockers closed, isn't in progress, and isn't labelled `needs-info` or `ready-for-human`.
- **Parallelism:** in v1, F1 to F4 started in parallel, each in its own firmware worktree. Otherwise run at most two implementers at once: one on an E or F ticket and one on a G ticket when both are free, since they touch different folders. G tickets build against the fake Backend, so they never wait for the Engine.
- **Pass each implementer** the NITs that earlier reviews left in the code it will touch.
- **Implementers don't close, edit or comment on tickets:** you do.

## Implementer brief

Include this in each implementer's prompt, with the ticket, its branch and its worktree.

1. Read `AGENTS.md`, the ticket and the spec sections it links (for v2, `docs/spec-v2.md` and the v1 sections it builds on), `docs/implementation-notes.md` and its topic files, and the handoffs in `~/.cache/deluge-engine/notes/`, for the code you'll touch. For background on that code, read the spike findings in `docs/`:
   - `spike-findings.md`, the host build;
   - `perform-findings.md`, Perform;
   - `setup-findings.md`, Setups;
   - `edit-findings.md`, editing a playing preset and saving it (v2);
   - for v2, the research the spec's Background lists, on its branches (the settings catalogue, file transfer, the slicer).
2. Work in your own worktree on `<m><ticket>-<slug>`, from `origin/main`. Check `git merge-base --is-ancestor origin/main HEAD`. If it fails, run `git fetch origin && git switch -C <branch> origin/main`. `git reset` and `git rebase` are blocked for agents. Bring a branch up to date by merging `origin/main` into it.
3. Build test-first with the `tdd` skill. It asks you to confirm the test seams with the user, which a subagent can't do: choose the seams yourself, preferring existing ones, and list them in your report.
4. Before reporting:
   - merge `origin/main`;
   - run `python3 tools/check.py` until it passes: the full check before the first push (under the shared lock, item 8); on fix rounds and merges of `main`, `python3 tools/check.py --changed` on the tree with `main` merged in, which picks the steps the change touches and prints why;
   - report the head the checks ran on (check.py prints it) and the steps;
   - push with `git enginepush -u <branch>`;
   - open a PR into `main`, with the body from the `mattpocock-skills:pr` skill, a `Closes #<ticket>` line, and the choices the spec left open.
5. Write `~/.cache/deluge-engine/notes/<ticket>.md` (outside the repo), short:
   - where the code lives;
   - the seams later tickets extend;
   - what's deferred;
   - the choices the spec left open;
   - checks only a human can do.
6. **Report:**
   - the PR URL, branch and head SHA;
   - the head the checks ran on (with current `main` merged in);
   - the checks you ran, with results;
   - human checks left, and anything deferred.

   Under **Tooling problems**, list any tool, skill, script or repo doc that got in your way and what you did instead. The user's rule is that tooling gets fixed during the build.
7. **Finish your own long commands in the same turn:** builds, `tools/check.py`, delugemu renders. Run them in the foreground with a long Bash timeout (up to 600000 ms, repeated). Or run them in the background with Bash `run_in_background` and `timeout: 7200000` (the default background limit is 30 minutes, and Parity renders take longer):
   - append an exit marker: `cmd > LOG 2>&1; echo "cmd exit=$?" >> LOG`;
   - wait with Monitor and an until-loop on that line, `until grep -q 'cmd exit=' LOG; do sleep 30; done`, with `timeout_ms: 1800000`, re-armed until the line appears;
   - a background task that ends without its `exit=` line was killed: report it with the log's tail.

   `t3_background_wait` is only a quick check. It can return while the job still runs.

   Your last message is the report. A status line such as "waiting for …" ends the turn and gets read as the result.
8. **Shared machine:** the firmware's own milestone run (M5 in v1) may use this Mac at the same time.
   - Run at most 4 delugemu instances at once, per v1 spec §9.2. These are icount runs (`gen_emu.py capture`), so they take no slot from the firmware's real-time emulator pool.
   - Run one `check_all.py` at a time.
9. **On review findings:** fix them on the same branch, push, and report what you changed and what you declined, with the reason. Before fixing a MUST, look for other cases of the same bug and fix those too. Add each round to your handoff, because a later round may start in a fresh session.
10. **Keep your context small.** Send long output (builds, checks, render logs) to a file and read only its tail or its failures. Read files in the ranges you need.

**F tickets** (firmware seams) replace steps 2 and 4 with these:
- Read the firmware's `AGENTS.md`; its rules apply.
- Work in your own worktree of `~/source/deluge-generative` on `<m><ticket>-<slug>`, from `origin/generative`. Check `git merge-base --is-ancestor origin/generative HEAD`, and use `git switch -C` as in step 2 if it fails.
- Before reporting:
  - merge `origin/generative`;
  - run `./dbt exec "pre-commit run --files <paths>"` before `git add`;
  - run `python3 scripts/generative/check_all.py --base generative` (5 to 10 minutes; use the background pattern from step 7);
  - run `./dbt sizediff --base generative`.
- Push with `git delugepush -u <branch>`. Open the PR into `generative`, fill the firmware's PR template, and link the deluge-engine ticket by its full URL.
- Name the `sizediff` result in the PR. When it shows no change, no hardware run is needed, because no ARM code changed. Say so in the PR.
- Add the `docs/upstream-candidates.md` entry.

## Reviews and merging

- **One review pass per PR**, from a fresh agent given the diff and the ticket, not your conclusions. Send the fixes to the implementer's thread; make small ones yourself. After a fix round, the same reviewer re-checks only `git diff <reviewed head>..HEAD` against its MUSTs. A big fix gets a full pass again: a design change, or about 150 lines or more.
- **For G tickets,** the reviewer also compares the new golden images with the milestone's reference design (the table at the top) and lists the differences.
- **Merge E and G PRs yourself** with `gh pr merge <n> --merge`, when the review is happy and the implementer's local checks passed on the final head with current `main` merged in. There is no CI (the user removed it on 2026-12-10). The full `tools/check.py` runs once before the first push; later rounds run the steps they touch. If `main` moved after the last check, have the branch merge `main` and run its touched steps again before you merge.
- **A PR that only changes documentation** (Markdown under `docs/`, `GLOSSARY.md`, `README.md`, `AGENTS.md`, skill text) may merge after its review pass once `python3 tools/check.py --only guards` passed locally (it confirms the PR holds no WAV, image or build output).
- **Merge F PRs into `generative` yourself, whatever their size,** when:
  - `./dbt sizediff` shows no change;
  - **Run tests** is green;
  - the review is happy.

  A seam that changes the Release build (F5 in v1, and any other) waits for the user: label its ticket `ready-for-human` and add a line to the state file.
- **Closing tickets:**
  - E and G: close the ticket if `Closes` didn't.
  - F: nothing closes the ticket automatically. Comment "Done in <firmware PR URL>", then close it: when its pin PR merges (in v1, right after the seam merged if E1 hadn't landed yet).

  Closing unblocks what the ticket blocked.
- **The submodule pin:**
  - v1's E1 pinned to a `generative` commit holding every seam merged so far (spec §3.3).
  - Each later seam merge needs its own small pin PR on `<m>pin-<seam>`. It gets a review pass and the local checks like an E PR.
  - Pin to the seam's merge commit, not the tip of `generative`, so the pin doesn't take the firmware run's commits along.
  - A seam's ticket counts as done for the tickets it blocks only once its pin PR has merged.
- **NITs never hold up a merge.** Hand each to the next implementer working in that code, or add it to `nit-backlog.md` in the notes dir (source PR, file, problem, fix). One implementer fixes the backlog in batches, in its own reviewed PR.
- **Context past 450k tokens:** before sending a fix round, check the implementer's context with `python3 ~/source/deluge-generative/scripts/agents/agent_context.py --match deluge-engine`. Use `--match deluge-generative` for F implementers. Past 450k, send the round with `freshContext: true` and a self-contained brief: the PR, the branch and head, the handoff, the implementer brief, and the findings in full.

**Reviewer brief** (include in each review prompt):
- The diff is `git diff $(git merge-base origin/<base> HEAD)...HEAD`. Drop findings outside it.
- Raise a MUST only for a behaviour bug against the spec or the ticket. Everything else is a NIT, with file and fix.
- Finish every command and sub-agent you start in the same turn. Your last message is the verdict: HAPPY, or CHANGES with the MUSTs.

## Tickets on GitHub

- **Too large for one session:** split it. Create the second ticket as a sub-issue of the epic with its blocking links, and add it to the spec's ticket table in the same PR.
- **A seam an implementer finds** (spec-v2 §4.4): the implementer reports it; you cut the F ticket under the epic. The E ticket lands without the item that needs the seam, and you cut a follow-up, blocked by the F ticket, for that item.
- **Links use the issue's numeric `id`, not its number.** Read it with `gh api repos/gismya/deluge-engine/issues/<n> --jq .id`. Pass it as an integer with `-F`:
  - sub-issue: `gh api -X POST repos/gismya/deluge-engine/issues/<epic n>/sub_issues -F sub_issue_id=<id>`
  - blocking: `gh api -X POST repos/gismya/deluge-engine/issues/<blocked n>/dependencies/blocked_by -F issue_id=<blocker id>`

  Before a bulk edit, list what exists, then edit those issues by number. A script that creates where it should edit leaves duplicates.

## Parking and questions

The spec's running-unattended section lists the few cases that park a ticket. To park one:
- add the `needs-info` label, or `ready-for-human` for a seam with a `sizediff` change;
- comment on the ticket with what's needed;
- add a line under "Questions for the user" in the state file.

Then take the next free ticket. The run never stops as a whole.

A design choice the spec left open isn't a question. The implementer picks the simplest thing that meets the ticket and records it in the handoff and the PR. You record it under "Defaults and fallbacks taken".

Never block on a human. Checks only a human can do, such as listening, go in the handoffs and the state file.

## The firmware's own milestone run

The firmware may run its own milestone at the same time (in v1 it was M5, spec issue gismya/deluge-generative#492). It shares this Mac and the firmware's `generative` branch.
- Whoever merges into `generative` second merges `origin/generative` into their branch first and reruns the checks.
- To ask that run for something, comment on its spec issue. Never push to its branches.

## When no ticket is free or in progress

The run ends when every remaining ticket is closed, parked, or waiting for the user.

1. Run `mattpocock-skills:code-review` on `main`, starting from the milestone's spec revision (the table at the top), to find problems no single PR shows. File each real finding as a ticket under the epic and fix it like any other. Come back here when they're closed or parked.
2. Make sure the state file's top section is complete.
3. Delete the heartbeat. Clean up the worktrees and merged branches the run made, keeping those of open PRs (seams waiting for the user, and parked tickets').
