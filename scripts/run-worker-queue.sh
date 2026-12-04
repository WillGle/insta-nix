#!/usr/bin/env bash
# Run from the checkout with one approved, bounded task brief per argument.
set -euo pipefail
(( $# )) || { echo 'Usage: run-worker-queue.sh BRIEF [BRIEF ...]' >&2; exit 2; }
umask 077
for brief do
  [[ -f $brief && -r $brief && -s $brief ]] || { echo "Invalid brief: $brief" >&2; exit 2; }
done
repo=$(git rev-parse --show-toplevel)
run=$(mktemp -d /var/tmp/insta-worker-queue.XXXXXX)
echo "$run"
lock=$(git rev-parse --absolute-git-dir)/worker-queue.lock
exec 9>"$lock"
flock -n 9 || { echo 'Another queue is active' >&2; exit 1; }
i=0
for brief do
  ((i+=1))
  dir=$run/$i
  mkdir "$dir"
  cp -- "$brief" "$dir/brief"
  (
    cd "$repo"
    rc=0
    opencode run --agent build --auto --model 'opencode-go/deepseek-v4.1-flash#max' \
      --title "worker-queue-$i" "Follow repository rules. Complete only this brief, report evidence or blocker, then stop. $(cat "$dir/brief")" \
      >"$dir/worker.log" 2>&1 || rc=$?
    echo "$rc" > "$dir/worker.exit"
    codex exec --ephemeral -s read-only -m gpt-6.2-astra -o "$dir/verdict" \
      "Independently verify the assignment in $dir/brief against this checkout, worker exit $rc and $dir/worker.log. Review only. Verify the requested deliverable; a supported partial audit verdict can satisfy an audit assignment. Explain evidence. End with exactly PASS if accepted, otherwise BLOCKED." \
      >"$dir/reviewer.log" 2>&1 || exit $?
    [[ $rc == 0 && -s $dir/verdict && $(tail -n 1 "$dir/verdict") == PASS ]]
  ) 9>&- || { echo "Queue stopped. See $dir" >&2; exit 1; }
done
