---
name: pr-workflow
description: Take work from a task or ticket to a green, reviewed PR. You stay the orchestrator; an implementer subagent (current model, with configured Advisor) writes code and tests, a scribe subagent (default newest gemini neon, no Advisor) authors docs, PR titles, and PR descriptions, and sequential reviewer models (default neon, astra, fable; no Advisor) review one at a time, with fixes between rounds, before and after opening the draft PR. Once CI is green and reviews pass, the PR is marked ready for review and the tracker ticket moves to In Review. Works for a single PR or a list of tickets as stacked PRs. Do not ask the user about the workflow. Use when the user asks to implement a ticket or task as a PR, work through tickets with subagents, use stacked PRs, or "only move on when green".
---

# PR workflow with herdr + pi subagents

You are the **orchestrator**. You do not write feature code. Base case is one PR; a list of tickets (such as
sub-issues of an epic) runs the same loop once per ticket, stacking each PR on the previous branch unless
items are unrelated or the user says otherwise. Move straight to the next item after each PR summary without
pausing.

Use the config-driven scripts in `scripts/` (`$PR_WORK/config.env`). Using this skill authorizes pushing
branches and opening PRs.

## Roles and defaults

Do not ask the user about workflow choices; use these defaults unless the prompt overrides them.

| item | default | config / notes |
| -- | -- | -- |
| implementer | current session model (`$PI_PROVIDER/$PI_MODEL`), one fresh worker per ticket | `IMPLEMENTER_MODEL`; omit `advisor` so global `~/.pi/agent/advisor.json` applies (never edit `advisor.json`) |
| scribe | newest `gemini neon` (`init.sh` resolves it), writes docs, PR title, and PR description | `SCRIBE_MODEL`; pass `advisor: false` |
| reviewers | newest `neon`, `astra`, `fable`, one at a time in order (`init.sh` resolves them), read-only | `REVIEWER_MODELS`; pass `advisor: false`. Round N uses index `(N-1) % count`. Never run reviewers in parallel |
| automated PR review | repo's own check (for example `claude-review`) | `CLAUDE_REVIEW_CHECK`; set to `""` if the repo has none |
| scope | what the prompt names: one task, one ticket, a list, or open epic sub-issues | |
| base branch | default branch for PR 1; previous PR's branch for later items in a stack | |
| PR state | created as draft (`PR_DRAFT=1`); marked ready (`gh pr ready`) at close-out once CI and reviews pass | pass `PR_DRAFT=0` to `init.sh` or `--ready` to `create-pr.sh` to open ready; skip `gh pr ready` if user asks to keep drafts |
| external actions | not authorized (publishing, release tags, deploys, infra changes) | park in `ORDER.txt` and continue |
| merges | never merge | user reviews and merges the PR or stack |
| pauses | none between items | stop only for real blockers: gpg signing failure, missing auth, or product decision with no safe default |

- **Model overrides:** Resolve user-named models with `$S/resolve-model.sh "<words>"` and pass full
  `provider/model` IDs to `init.sh`. Do not hardcode model IDs.
- **Worker lifecycle (`herdr_subagent`):** Run the orchestrator at `high` thinking (`herdr_subagent` inherits
  it). Always `wait` with `timeoutSeconds: 600`; if `timedOut: true`, call `wait` again (never re-`start` or
  `send`). On `blocked`, tell the user to open the tab (`/subagents <id>`). On `failed`/`aborted`/`disconnected`,
  inspect `output` and `sessionFile`. `completed` means Pi stopped responding, not that deliverables passed:
  verify files/commits and `send` a follow-up if needed. Never run two workers at the same time (including
  read-only reviewers: each review round depends on the prior round's report and fixes). If `herdr_subagent`
  is unavailable, see [FALLBACK.md](FALLBACK.md).
- **Advisor:** In the implementer's first prompt, explicitly name the consequential decisions worth taking to
  the Advisor. If `preflight.sh` prints an Advisor `WARN`, continue and include it in the summary.

## One-time setup

```bash
test "$HERDR_ENV" = 1            # Stop if not in herdr.
S=~/.agents/skills/pr-workflow/scripts
# Override IMPLEMENTER_MODEL, SCRIBE_MODEL, REVIEWER_MODELS, or PR_DRAFT=0 only if requested.
eval "$($S/init.sh <RUN_ID> <REPO_PATH>)"   # Exports PR_WORK=~/.cache/pr-workflow/<RUN_ID>
$S/preflight.sh                  # Checks herdr, gpg signing, models, Advisor, gh auth, clean tree
```

Then prepare the run files:

- **Tickets:** Write `$PR_WORK/<ID>.md` with `Suggested branch: <branch>` (using the user's prefix, e.g.
  `murrayju/`) near the top, then description and comments. For Linear (via codemode MCP): `get_issue` with
  `includeRelations`, `list_comments`, and for epics `list_issues` with `parentId` (write epic to
  `$PR_WORK/<EPIC>.md`; use `gitBranchName`). For ad-hoc prompts: pick a short id and capture the task plus
  repo context.
- **Order:** Write `$PR_WORK/ORDER.txt`, one ticket per line, respecting blockers (unblockers first,
  whole-repo reformatting last). Mark `<ID> done #<PR>` as each finishes.
- **Briefs:** Customize `$PR_WORK/BRIEF.md` (repo rules, CI commands, builds, env notes; keep test coverage,
  committing, and deliverables). `$PR_WORK/SCRIBE.md` holds scribe rules.
- **CI facts:** Inspect `.circleci/config.yml` and `.github/workflows/*` to see which checks run on draft PRs
  vs only on `ready_for_review`, and how automated review triggers. Set `CLAUDE_REVIEW_CHECK` in
  `$PR_WORK/config.env` to its check name, or `""` if there is none.

## Per-PR loop

```bash
S=~/.agents/skills/pr-workflow/scripts
T=<ticket id>; BASE=<default branch or previous stacked branch>
```

1. **Preflight:** Run `$S/preflight.sh`. If gpg signing fails, stop and ask the user to unlock gpg. Keep
   `WARN` lines for the summary.
2. **Claim ticket** (tracker only): `save_issue({id, assignee: "me", state: "In Progress"})`, then confirm
   with `get_issue` (updates can silently fail; retry if needed).
3. **Branch and implementer:** Confirm clean tree and read `Suggested branch:` from `$PR_WORK/$T.md`. Create
   `$BRANCH` from `$BASE`:
   - Single/unstacked PR (or no `gh stack`): `git checkout -q "$BASE" && git checkout -q -b "$BRANCH"`.
   - Stacked PR with `gh stack`: set `git config --local rerere.enabled true`, then `gh stack init --base
     "$BASE" "$BRANCH"` for the first PR, or `gh stack top && gh stack add "$BRANCH"` for later PRs.
   Start the implementer via `herdr_subagent` (`name: "$T"`, `model: <IMPLEMENTER_MODEL>`, `cwd: <REPO>`, omit
   `advisor`) and save its worker ID in `$PR_WORK/$T-worker`. Prompt:
   `Read $PR_WORK/BRIEF.md first and follow it exactly. Your ticket: $PR_WORK/$T.md ($T). You are on branch $BRANCH, created from $BASE (see git log --oneline for earlier work in a stack). Your PR will target $BASE. <ticket-specific guidance: risky call sites, what to characterize first, prerequisites from earlier PRs, decisions for the Advisor, out-of-scope items>`
   Wait until settled.
4. **Validate implementation:** Read `$PR_WORK/$T-report.md`. Check clean `git status`, all commits signed
   (`git log --format='%h %G? %s' $BASE..HEAD` all `G`), key production diffs, and no leftover secrets
   (`find $PR_WORK /tmp -name '*env*'`). Verify test coverage: characterization-test commit before the change
   (or report explains why not), tests listed with what each protects, mutation-check result, and tests ran.
   If anything is missing or weak, `send` a follow-up to the implementer and `wait`.
5. **Scribe (docs, PR title, PR description):** While the implementer is idle, start the scribe
   (`name: "$T-scribe"`, `model: <SCRIBE_MODEL>`, `advisor: false`, `cwd: <REPO>`) and save its ID in
   `$PR_WORK/$T-scribe`. Point it at `$PR_WORK/SCRIBE.md`, `$PR_WORK/$T.md`, `$PR_WORK/$T-report.md`,
   `git log --oneline $BASE..HEAD`, `git diff --stat $BASE...HEAD`, any repo PR template, and orchestrator
   notes. It updates any needed user-facing docs (signed conventional commits, doc files only) and authors
   `$PR_WORK/$T-pr-title.txt` and `$PR_WORK/$T-pr.md`. Verify `$PR_WORK/$T-pr.md` is short and leads with
   `## Why` before `## What changed`, `$PR_WORK/$T-pr-title.txt` is one line with no em dashes, and if docs
   changed, `git status` is clean, commits are signed, and only doc files changed.
6. **Review pass 1 (pre-PR):** Run the reviewers sequentially, one at a time, completing the full
   review-triage-fix cycle in "Review rounds" before starting the next reviewer (never run reviewers in
   parallel). Fixes stay local.
7. **Open draft PR:** Read `$PR_WORK/$T-pr.md`. If pass 1 made material changes, or the description is too
   long or does not lead with `## Why`, `send` a follow-up to the idle scribe to rewrite `$PR_WORK/$T-pr.md`
   (and update `pr-title.txt` or docs if needed). Run `$S/review-summary.sh $T --update-pr`, then
   `$S/create-pr.sh $T $BASE` (pushes and opens a draft PR by default; pass `--ready` only if the user asked
   to open ready up front). For stacked PR #2+, link PRs bottom-to-top with `gh stack link <pr1> <pr2> ...`
   (omit `--open` so drafts stay drafts). Keep the tracker ticket `"In Progress"` while the PR is a draft
   (set `"In Review"` now only if opened ready).
8. **CI until green:** Run `$S/wait-pr.sh <PR> 80 --review` (first wait only; omit `--review` if
   `CLAUDE_REVIEW_CHECK` is empty or triggers only on `ready_for_review`). On failure, see "CI failures", have
   the idle implementer fix with new signed commits, `$S/push-check.sh`, and `$S/wait-pr.sh <PR> 80` until
   green.
9. **PR feedback:** Run `$S/fetch-feedback.sh $T` (`$PR_WORK/$T-feedback.md`). Do not wait for unreviewed
   humans. If feedback exists, send ONE prompt to the idle implementer naming the file, specifying fix vs
   reply-only per item, and requesting NEW signed commits, `$PR_WORK/$T-replies.md`, and notes for the
   scribe. If changes are material or affect docs, have the idle scribe update docs and `$PR_WORK/$T-pr.md`,
   then run `$S/review-summary.sh $T --update-pr`. Check the diff, run `$S/push-check.sh`, run
   `gh pr edit <PR> --body-file $PR_WORK/$T-pr.md` if `$PR_WORK/$T-pr.md` changed, and post replies with
   `$S/post-replies.py $T` (later rounds: `$T-replies2.md` and `$S/post-replies.py $T <PR> $PR_WORK/$T-replies2.md`).
10. **Review pass 2:** Check the last line of `$PR_WORK/$T-reviews.tsv` (column 5 is the reviewed SHA). If
    `git rev-parse --short HEAD` matches it, skip pass 2 and note it in the summary. Otherwise run the
    reviewers sequentially, one at a time (complete the full review-triage-fix cycle for each before starting
    the next; never in parallel); then, while the latest round had high or medium findings that changed code,
    run one more round (stop once a round has no high/medium findings to fix, or after 3 extra rounds and
    report open findings).
11. **Final push and CI:** If pass 2 or CI fixes made material changes, have the idle scribe update
    `$PR_WORK/$T-pr.md` (and affected docs). Run `$S/push-check.sh`, `$S/review-summary.sh $T --update-pr`,
    `gh pr edit <PR> --body-file $PR_WORK/$T-pr.md`, and `$S/wait-pr.sh <PR> 80`. If a CI fix changes
    production code, run one more review round. Never conclude while any check is red or pending.
12. **Mark ready and close out:** After CI is green and reviews pass, mark the PR ready (`gh pr ready <PR>`)
    unless the user asked to keep PRs as drafts. If marking ready triggers checks or automated review that
    skipped draft PRs, wait on them (`$S/wait-pr.sh <PR> 80` with `--review` if automated review triggers on
    `ready_for_review`) and address any new failures or feedback (looping back through steps 9 to 11) before
    proceeding. Once green and ready, move the tracker ticket to `"In Review"` (keep `"In Progress"` if the PR
    stays a draft). Close all idle workers created for `$T` (implementer in `$PR_WORK/$T-worker`, scribe in
    `$PR_WORK/$T-scribe`, reviewers recorded as `sub:<id>` in `$PR_WORK/$T-reviews.tsv`) via `herdr_subagent
    close`. Mark `<ID> done #<PR>` in `ORDER.txt`, print the PR summary, and start the next ticket
    immediately. After the last ticket, print a table of all PRs (for a stack, confirm with `gh stack view
    --json`).

## Review rounds

**Strictly sequential, never parallel.** Complete steps 1 to 3 for one reviewer before calling
`$S/start-review.sh --prepare` for the next. Each later reviewer receives the updated diff and earlier reports
so it verifies the fixes and avoids duplicate findings.

1. Run `$S/start-review.sh --prepare $T $BASE` (writes diff, log, and prompt including earlier reports and PR
   feedback; appends to `$PR_WORK/$T-reviews.tsv`; prints `round`, `model`, `id`, `prompt`, `output`).
   Start reviewer via `herdr_subagent` (`name: "$T-r$ROUND"`, `model: <model>`, `advisor: false`, `cwd: <REPO>`,
   `prompt: <contents of prompt file>`), then record it: `$S/start-review.sh --set-worker $T $ID <worker-id>`.
   (If `start` fails, retry with the same prompt file instead of re-running `--prepare`.) Wait until settled
   and verify `$PR_WORK/review/$ID-output.md` exists and includes a "What I checked" section; follow up if not.
2. Triage findings:
   - **Fix:** real bugs, test gaps, robustness issues, small cleanups in touched code.
   - **Defer:** pre-existing issues, product decisions, large refactors. File as follow-up tickets (post-PR:
     reply only; pre-PR: note in summary).
   - **Reject with evidence:** settle disputes between reviewers and the implementer with a reproduction or
     tool run, not by majority.
3. If there are items to fix, send ONE prompt to the idle implementer naming the report path, items to fix,
   and requiring NEW commits. Wait and verify commits. Only after the round's fixes are committed (or there
   are no items to fix) may you run `$S/start-review.sh --prepare` for the next reviewer.

## PR summary

```markdown
## <TICKET>: <PR title>
<PR url>, base `<BASE>`, CI green at `<sha>`.
<1 to 3 sentences: why this change was needed and what changed.>

Reviewers: <reviewer models in order>
<table from `$S/review-summary.sh $T`>
PR feedback: <n> comments (<who>): <n> fixed, <n> answered.
Needs you: <WARN lines, parked actions, open findings, manual checks; or "nothing">
```

For any `?` in `review-summary.sh` output, count in-diff findings from that report yourself.

## CI failures

Run `$S/ci-failures.sh <PR>` (or `job:<N>`). Never rerun without reading the failure first.

- **Infrastructure:** service startup or buildkit errors. Rerun failed jobs (`rerun_workflow` with
  `{workflowId, fromFailed: true}`).
- **Known flake:** check recent `main` statuses (`gh api repos/<owner>/<repo>/commits/<sha>/statuses`). If it
  also fails on `main`, rerun and file a ticket. Recurring flakes deserve their own small PR off `main`
  (verified with 2 to 3 green runs).
- **Real failure:** send job number, test, and error to the idle implementer. For timing-sensitive tests, ask
  for a fix that waits on a stable end state, verified with repeated runs under load.

## Stacked PRs (`gh stack`)

Stacked PRs let the user review and merge the whole stack at once. Never run `gh stack merge`.

- **Create layers:** run `git config --local rerere.enabled true` once. Layer 1: `gh stack init --base "$BASE"
  "$BRANCH"`. Later layers: `gh stack top && gh stack add "$BRANCH"`. Keep all stack branches in one worktree.
- **Link PRs:** open each PR with `$S/create-pr.sh` (not `gh stack submit --auto`, which overwrites titles
  and bodies). Starting at PR #2, run `gh stack link <pr1> <pr2> ...` (or `gh stack link <stack-num> <new-pr>`),
  passing `--remote origin` if multiple remotes exist without `remote.pushDefault`. Omit `--open` so drafts
  stay drafts until close-out. If Stacked PRs are not enabled on the repo (exit 9), continue with `--base`
  chaining and note it under "Needs you".
- **Non-interactive safety:** always pass explicit arguments (`gh stack view --json`, `init --base ...`,
  `add <branch>`, `checkout <branch|pr|stack>`, `up/down/top/bottom`). Never run bare `view`, `submit`,
  `init`, `add`, `checkout`, `switch`, or `modify` under a PTY. Set `GH_STACK_NO_UPDATE_NOTIFIER=1` when
  parsing stderr.
- **Restack/sync (only when asked):** never force-push pushed branches unless asked. On an explicit restack:
  `gh stack checkout <branch>`, add a new signed commit, `gh stack rebase --upstack --no-trunk`, verify all
  rewritten commits remain signed (`%G?` = `G`), push with `gh stack push`, return with `gh stack top`. On
  conflict (exit 3), stop and report (`gh stack rebase --abort` restores branches).
- **Without `gh stack`:** use `git checkout -q "$BASE" && git checkout -q -b "$BRANCH"` and `$S/create-pr.sh`.
  Cross-cutting fixes (like a CI flake) belong in a standalone PR off `main`, not in the stack.

## Tracker hygiene and special cases

- **Linear:** claim at start (`"In Progress"`), move to `"In Review"` when the PR is marked ready at close-out
  (keep `"In Progress"` if the PR stays a draft). File follow-ups as new `"Backlog"` tickets with `relatedTo`
  (not as PR comments). Comment on another ticket if a finding belongs there; if a PR fixes a side ticket,
  comment the PR link and update its state to match.
- **No-op ticket:** if investigation shows no change is needed, have the implementer write only the report,
  comment findings on the ticket, move it back to Backlog, and delete the empty branch.
- **Unauthorized external action:** park it in `ORDER.txt` with the reason, continue, and list it under
  "Needs you". List unverifiable checks (e.g. staging deploys) under "Manual checks still needed".
- **User asks to pause:** finish the current PR to green, close its workers, and print a status summary.

## Writing rules and key gotchas

- **Style:** no em dashes in prose, titles, or headings; short sentences; active voice. Replies are first
  person as the PR author with commit SHAs.
- **PR descriptions (`$PR_WORK/$T-pr.md`):** short, final state only (no attempt history or command logs).
  Always lead with `## Why` (motivation) before `## What changed`, followed by optional `## Decisions and open
  questions`, optional `## Manual checks still needed`, `## Reviews` (table from `review-summary.sh`), and
  `Closes <TICKET>`. Rewrite on later material changes; do not append history.
- **Do not run dependent steps in parallel** (e.g. multiple review rounds, push and `create-pr`, or reading
  files a worker is still writing). Never push while an implementer is working (if it happens, recover with
  `git reset --soft origin/<branch>` and a new commit, not a force-push).
- **gpg expiry:** if commit signing fails, stop and ask the user to unlock gpg; review and commit any work
  a worker left staged.
- **Side PRs:** use a `git worktree` instead of switching branches in the shared checkout.
- **Shared machine state:** do not "repair" container runtimes or system services; report the issue.
