# Fallback: manual Herdr panes (without `herdr_subagent`)

Use these scripts in `scripts/` only when the `herdr_subagent` tool is not installed.

- **Implementer:** `$S/start-ticket.sh $T $BASE "<guidance>"` splits a pane, records `$PR_WORK/$T-pane`,
  launches `pi --thinking "$THINKING"` with a positional prompt, and asks it to `touch $PR_WORK/$T-done` as
  its very last action. Wait with `$S/wait-done.sh $T` (exit codes: `0` done, `3` timeout/call again, `5`
  idle without signal, `1` pane closed).
- **Scribe:** Run `pi --model "$SCRIBE_MODEL" --exclude-tools ask_advisor,record_advisor_outcome -p "<prompt>"`
  (or launch in a split pane with `launch_pi` and a done signal) to author docs, `$PR_WORK/$T-pr-title.txt`,
  and `$PR_WORK/$T-pr.md`.
- **Review round:** `$S/start-review.sh $T $BASE` (without `--prepare`) splits a pane below the ticket pane,
  passes `--exclude-tools ask_advisor,record_advisor_outcome`, and expects `touch ...-done`. Wait with
  `$S/wait-review.sh $T`.
- **Follow-ups:** `$S/prompt.sh <pane> "<prompt> As your very last action, touch $PR_WORK/$T-<signal>."`,
  then `$S/wait-done.sh $T <signal>`. `prompt.sh` sends once as a steering message if already working, or
  retries until `working`.
- **Close out:** `$S/close-panes.sh $T` closes only recorded panes (skipping `sub:*` and `$HERDR_PANE_ID`).

## Gotchas

- Always pass full `provider/model` IDs: `pi` resolves short names to the first catalog match and stays idle
  with an error on `model_not_found` instead of exiting.
- Target panes by pane ID (not agent name), and rely on signal files plus settled status (`wait-done.sh`
  handles lag and counts a pane closed only after 3 consecutive `pane_not_found` errors).
- Inspect a stuck pane with `herdr pane read <pane> --source recent-unwrapped --lines 80`, or check its
  session file via `herdr pane get <pane> | jq -r .result.pane.agent_session.value`.
