#!/usr/bin/env bash
# Usage: create-pr.sh <TICKET> <BASE_BRANCH> [--ready|--draft]
# Push (with checks), then open the PR with the title and body files in
# $PR_WORK. Opens as a draft by default (PR_DRAFT=1 in config.env); pass
# --ready (or set PR_DRAFT=0) to open as ready for review. Give --head: gh
# cannot find the branch if the push is not done.
source "$(dirname "$0")/common.sh"
TICKET="$1"; BASE="$2"
DRAFT="${PR_DRAFT:-1}"
case "${3:-}" in
  "") ;;
  --ready) DRAFT=0 ;;
  --draft) DRAFT=1 ;;
  *) echo "usage: create-pr.sh <TICKET> <BASE_BRANCH> [--ready|--draft]" >&2; exit 2 ;;
esac
case "$DRAFT" in
  0|1) ;;
  *) echo "invalid PR_DRAFT value: $DRAFT (expected 0 or 1)" >&2; exit 2 ;;
esac
TITLE=$(read_file "$PR_WORK/$TICKET-pr-title.txt") || exit 1
read_file "$PR_WORK/$TICKET-pr.md" >/dev/null || exit 1
if grep -q '—' "$PR_WORK/$TICKET-pr.md" "$PR_WORK/$TICKET-pr-title.txt"; then
  echo "the PR text has em dashes; fix them first"; exit 1
fi
"$SKILL_SCRIPTS/push-check.sh" || exit 1
GH_ARGS=(--base "$BASE" --head "$(git branch --show-current)" --title "$TITLE" --body-file "$PR_WORK/$TICKET-pr.md")
[ "$DRAFT" = "1" ] && GH_ARGS+=(--draft)
URL=$(gh pr create "${GH_ARGS[@]}" 2>&1 | tail -1)
echo "$URL"
[[ "$URL" =~ /pull/([0-9]+)$ ]] && echo "${BASH_REMATCH[1]}" > "$PR_WORK/$TICKET-pr-number"
