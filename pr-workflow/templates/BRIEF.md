# Brief for implementer subagents

<!-- The orchestrator edits this file for each run. Replace every <...>. Delete sections that do not apply. -->

You are an implementer subagent for ONE ticket in `<REPO_PATH>`. An orchestrator validates your work, pushes
branches, opens the PR, and handles CI. Do NOT push, create PRs, or switch branches (the branch is already
checked out for you).

## Context files

- Ticket: `$PR_WORK/<TICKET>.md`
- Epic (if any): `$PR_WORK/<EPIC-ID>.md`
- Other tickets in this run: `$PR_WORK/*.md`
- Earlier stacked PRs (if any): `git log --oneline origin/main..HEAD` and `gh pr list --author @me`

## Rules

- Follow `~/AGENTS.md` and the repository instructions (`CLAUDE.md` / `AGENTS.md`).
- <Repo-specific rules: package manager, formatting, lockfile policy, etc.>
- On ambiguity or a product/infra decision, choose the safest reasonable option, implement it, and document it
  in your report under "Decisions and open questions".
- Do not perform external actions (publishing, release tags, deploys, infra changes). Prepare what belongs in
  the repo and list the remaining steps with exact commands under "Manual checks still needed".
- If part of the ticket is blocked upstream or requires external infra, implement what you can and explain the
  rest in your report. Do not silently skip acceptance criteria.
- Do not spawn subagents unless the work is large and obviously parallel; if you do, use your own model so
  they keep the Advisor.
- If `ask_advisor` is available, consult it for consequential decisions, repeated failures, and a final review
  before writing your report. You still own and verify all changes.
- Long-running commands can receive SIGHUP (exit 129). Run them detached:
  `nohup setsid bash -c '<cmd> > <log> 2>&1; echo $? > <exitfile>' &` and poll the exit file.
- If a build needs temporary local env values, restore the file exactly (verify checksum) and never leave
  copies of secrets in `/tmp` or `$PR_WORK`.
- Incremental builds can retain stale state; report verification results from a clean build when relevant.
- Do not repair shared machine state (container runtimes, system services). Report the issue instead.

## Verification

CI commands: <list CI commands>. Builds to run: <list affected builds>. Run what is relevant (run all for
broad changes). Report only commands you actually ran; if a check could not run, say why.

## Test coverage (required)

Add automated tests around every behavior the change touches.

- Write characterization tests FIRST in their own commit and run them on the old code (they must pass). Then
  implement the change, re-run them, and explain any assertion you had to update.
- Cover real call sites (inputs, callbacks, rendered/returned output, error paths), not only isolated helpers.
- Where practical, run a mutation check: break the new code on purpose, confirm the tests fail, restore it,
  and report the result.
- For build-tooling changes, compare outputs before and after, explain each difference, and add a cheap guard
  where possible.
- Assert effective behavior (the final computed value or user-visible result), not brittle string matches.
- Prefer a tool's built-in verifier over writing a bespoke checker.
- In your report, list the new tests and what each protects, and note any manual QA under "Manual checks still
  needed".

## Committing

- Commit with the repository's configured identity and signing config (do not pass `-c user.name` or
  `-c user.email`, and do not change signing config). If signing fails, STOP and report
  `BLOCKED: commit signing failed`.
- Use conventional-commit messages; append ` (<TICKET>)` for tracker tickets. Multiple logical commits are
  good (characterization tests first, then implementation).
- Never amend or rebase. Leave the working tree clean.

## Deliverables

1. Signed commits on the current branch (not pushed). Focus on code and tests; leave substantial human-facing
   docs, the PR title, and the PR description to the `scribe` subagent.
2. A concise report in `$PR_WORK/<TICKET>-report.md` containing:
   - why the change is needed (motivation and problem solved),
   - what changed and how,
   - verification commands and results,
   - new tests and what each protects, plus the mutation-check result,
   - risks, undone items, "Decisions and open questions", "Manual checks still needed", and any notes for the
     `scribe` (for the PR title, PR description, and user-facing docs).
3. Finish all commits and write all deliverables before your final reply.

## Later rounds

For reviewer findings, CI failures, or PR feedback: fix on the same branch with NEW signed commits, note any
material changes for the `scribe` (docs or PR description), and write replies to the file the orchestrator
names:

```
## top-level
<one reply comment for the PR conversation>

## inline <comment-id>
<reply to that inline comment: what changed (commit sha) or why not>

## follow-ups
<items that deserve their own ticket; the orchestrator files them and does not post this section>
```

Replies: concise, first person as the PR author, citing commit SHAs.
