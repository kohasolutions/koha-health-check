# shellcheck shell=bash
# Background jobs: are the workers running, and is work piling up behind them?
#
#: Jobs | `jobs.worker`, `jobs.waiting` | a worker is not running (✗); jobs have been at "New" for over an hour (⚠) | [Jobs stuck at New](koha-background-jobs-stuck-new)
#
# Batch edits, record imports, holds queue updates and more are not done while the librarian waits: Koha writes a
# row in background_jobs and a worker does it. There is one worker per queue (Koha's get_worker_queues: default,
# long_tasks), so one can be down while the other works. The queue elastic_index has its own daemon: 50-search.sh.

khc_register instance check_workers
khc_register instance check_jobs_waiting

check_workers() {
  local inst=$1 queue down=() up=()
  declare -F is_worker_running >/dev/null || return 0 # no Koha helper to ask, or a Koha older than the workers
  while IFS= read -r queue; do
    if khc_koha is_worker_running "$inst" "$queue" >/dev/null; then up+=("$queue"); else down+=("$queue"); fi
  done < <(if declare -F get_worker_queues >/dev/null; then khc_koha get_worker_queues; else echo default; fi)
  if [ ${#down[@]} = 0 ]; then
    khc_result ok jobs.worker "The background job workers are running" "queues: ${up[*]}"
  else
    khc_result fail jobs.worker "A background job worker is not running: its jobs stay at \"New\"" \
      "Not running for: ${down[*]}" \
      "sudo koha-worker --all-queues --restart $inst"$'\n'"sudo tail -n 30 $KHC_LOGS/$inst/worker-error.log    # if it stops again: why" \
      koha-background-jobs-stuck-new
  fi
  return 0
}

check_jobs_waiting() {
  local inst=$1
  command -v koha-mysql >/dev/null 2>&1 || return 0
  khc_query "$inst" jobs.waiting "whether background jobs are waiting" \
    "SELECT queue, COUNT(*), MIN(enqueued_on) FROM background_jobs
     WHERE status = 'new' AND queue <> 'elastic_index' AND enqueued_on < '$(khc_ago "$inst" '1 hour')'
     GROUP BY queue ORDER BY queue" || return 0
  if [ -z "$KHC_ANSWER" ]; then
    khc_result ok jobs.waiting "No background job has waited over an hour"
  else
    # A warning: behind one very long import, waiting is normal. A worker that is down is the failure above.
    khc_result warn jobs.waiting "Background jobs have waited at \"New\" for over an hour" \
      "$(awk -F'\t' '{ printf "queue %s: %s waiting, oldest %s\n", $1, $2, $3 }' <<<"$KHC_ANSWER")" \
      "sudo koha-worker --all-queues --restart $inst    # not while a long import is running" \
      koha-background-jobs-stuck-new
  fi
  return 0
}
