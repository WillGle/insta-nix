#!/usr/bin/env bash
set -euo pipefail

dry_run=false
if [[ "${1:-}" == --dry-run && $# -eq 1 ]]; then
  dry_run=true
elif (( $# != 0 )); then
  echo 'usage: create-update-pr.sh [--dry-run]' >&2
  exit 2
fi
: "${GH_TOKEN:?Dependency PR token is not configured}"
: "${SELECTED_INPUT:?}" "${OLD_REVISION:?}" "${NEW_REVISION:?}" "${BASE_REVISION:?}" "${REPOSITORY:?}" "${RUNNER_TEMP:?}"
case "$SELECTED_INPUT" in nixpkgs|nixpkgs-unstable|home-manager|rofi-hub) ;; *) exit 2 ;; esac
[[ "$OLD_REVISION" =~ ^[0-9a-f]{40}$ && "$NEW_REVISION" =~ ^[0-9a-f]{40}$ && "$BASE_REVISION" =~ ^[0-9a-f]{40}$ ]]
[[ "$REPOSITORY" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]
[[ "$(git rev-parse HEAD)" == "$BASE_REVISION" ]]
latest_main="$(gh api "repos/$REPOSITORY/git/ref/heads/main" --jq '.object.sha')"
[[ "$latest_main" == "$BASE_REVISION" ]] || { echo 'Main changed while candidate was validating' >&2; exit 1; }
[[ "$(git diff --name-only)" == flake.lock && -z "$(git diff --cached --name-only)" && -z "$(git ls-files --others --exclude-standard)" ]]
old_lock="$(mktemp "$RUNNER_TEMP/old-lock.XXXXXX")"
candidate_info="$(mktemp "$RUNNER_TEMP/candidate-check.XXXXXX")"
cleanup() { rm -f -- "$old_lock" "$candidate_info"; }
trap cleanup EXIT
git show "$BASE_REVISION:flake.lock" > "$old_lock"
python3 "$(dirname -- "${BASH_SOURCE[0]}")/check-update-candidate.py" "$SELECTED_INPUT" "$old_lock" flake.lock > "$candidate_info"
python3 - "$candidate_info" "$OLD_REVISION" "$NEW_REVISION" <<'PY'
import json, sys
with open(sys.argv[1], encoding="utf-8") as handle:
    candidate = json.load(handle)
if not candidate["changed"] or candidate["oldRevision"] != sys.argv[2] or candidate["newRevision"] != sys.argv[3]:
    raise SystemExit("candidate revisions do not match the validated lockfile")
PY
branch="dependency-update/$SELECTED_INPUT"
existing="$(gh pr list --repo "$REPOSITORY" --state open --head "$branch" --json number --jq 'length')"
[[ "$existing" == 0 ]] || { echo 'Open candidate already exists; skipping'; exit 0; }
remote_branch="$(gh api "repos/$REPOSITORY/git/ref/heads/$branch" --jq '.ref' 2>"$RUNNER_TEMP/branch-error")" || {
  if ! grep -q 'HTTP 404' "$RUNNER_TEMP/branch-error"; then
    cat "$RUNNER_TEMP/branch-error" >&2
    exit 1
  fi
  remote_branch=""
}
[[ -z "$remote_branch" ]] || { echo 'Candidate branch exists; skipping'; exit 0; }
if [[ "$dry_run" == true ]]; then
  printf 'Dry run: would create %s for %s -> %s\n' "$branch" "$OLD_REVISION" "$NEW_REVISION"
  exit 0
fi
git config user.name 'insta-nix dependency bot'
git config user.email 'dependency-bot@users.noreply.github.com'
git switch -c "$branch"
git add -- flake.lock
git commit -m "Update $SELECTED_INPUT lock"
auth_header="$(printf 'x-access-token:%s' "$GH_TOKEN" | base64 -w0)"
echo "::add-mask::$auth_header"
git -c "http.extraheader=AUTHORIZATION: basic $auth_header" push origin "HEAD:refs/heads/$branch"
body_file="$RUNNER_TEMP/dependency-pr-body.md"
printf 'Update `%s` from `%s` to `%s`.\n\nA01 validation passed before this candidate was created. The PR validation workflow must also pass.\n' \
  "$SELECTED_INPUT" "$OLD_REVISION" "$NEW_REVISION" > "$body_file"
gh pr create --repo "$REPOSITORY" --base main --head "$branch" \
  --title "Update $SELECTED_INPUT lock" --body-file "$body_file"
