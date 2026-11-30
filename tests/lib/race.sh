# Freeze race: session B completes a project and holds the row lock; session A
# inserts a measurement (or an experiment) into that project while B is open.
#
# freeze_survives_concurrent_completion measurement|experiment
#
# Passes only when all of these hold:
#   - A was seen waiting on a lock while B was open (the lock did the work,
#     not late timing);
#   - A failed with the freeze trigger's message;
#   - no row landed in the completed project.

# poll_sql SECONDS SQL: returns 0 as soon as SQL yields 't', 1 at the deadline.
poll_sql() {
  local deadline=$((SECONDS + $1))
  while (( SECONDS <= deadline )); do
    [[ $(run_sql -tAc "$2") == t ]] && return 0
    sleep 0.1
  done
  return 1
}

freeze_survives_concurrent_completion() {
  local kind="$1"
  local dir; dir=$(mktemp -d)
  local tag="race-$kind-$$-$RANDOM"
  local project="Project Race ($kind)"

  run_sql -q <<SQL || return 1
INSERT INTO projects (title, description, status)
VALUES ('$project', 'Completed while a $kind is being inserted', 'active');
INSERT INTO experiments (project_id, title, hypothesis, status, start_date, lead_researcher_id)
SELECT id, 'Race Experiment', 'The freeze holds under concurrency', 'active', '2024-03-01',
       (SELECT id FROM researchers WHERE email = 'alice@example.org')
  FROM projects
 WHERE title = '$project';
SQL

  local a_sql marker landed_sql
  case "$kind" in
    measurement)
      a_sql="INSERT INTO measurements (experiment_id, measurement_type, value, recorded_at, notes, researcher_id)
SELECT e.id, 'text', '{\"note\": \"race\"}', now(), '$tag',
       (SELECT id FROM researchers WHERE email = 'alice@example.org')
  FROM experiments e JOIN projects p ON p.id = e.project_id
 WHERE p.title = '$project' AND e.title = 'Race Experiment';"
      marker='completed project, so new measurements are not allowed'
      landed_sql="SELECT count(*) FROM measurements WHERE notes = '$tag'"
      ;;
    experiment)
      a_sql="INSERT INTO experiments (project_id, title, hypothesis, status, start_date, lead_researcher_id)
SELECT id, '$tag', 'Inserted while the project is being completed', 'active', '2024-03-02',
       (SELECT id FROM researchers WHERE email = 'alice@example.org')
  FROM projects
 WHERE title = '$project';"
      marker='is completed, so new experiments are not allowed'
      landed_sql="SELECT count(*) FROM experiments WHERE title = '$tag'"
      ;;
    *) echo "    unknown kind: $kind"; return 1 ;;
  esac

  # Session B: complete the project and keep the transaction open.
  PGAPPNAME="${tag}-b" run_sql -q >"$dir/b.out" 2>&1 <<SQL &
BEGIN;
UPDATE projects SET status = 'completed' WHERE title = '$project';
SELECT pg_sleep(4);
COMMIT;
SQL
  local b_pid=$!

  if ! poll_sql 5 "SELECT EXISTS (SELECT 1 FROM pg_stat_activity
                    WHERE application_name = '${tag}-b' AND wait_event = 'PgSleep')"; then
    echo "    session B never reached pg_sleep"
    wait "$b_pid" || true
    return 1
  fi

  # Session A: write into the project while B still holds the row.
  PGAPPNAME="${tag}-a" run_sql -q -c "$a_sql" >"$dir/a.out" 2>&1 &
  local a_pid=$!

  local lock_wait=no
  if poll_sql 2 "SELECT EXISTS (SELECT 1 FROM pg_stat_activity
                  WHERE application_name = '${tag}-a' AND wait_event_type = 'Lock')"; then
    lock_wait=yes
  fi

  local b_rc=0 a_rc=0
  wait "$b_pid" || b_rc=$?
  wait "$a_pid" || a_rc=$?

  local landed rejected=no
  landed=$(run_sql -tAc "$landed_sql")
  grep -qF "$marker" "$dir/a.out" && rejected=yes

  echo "    B exit $b_rc; A waited on lock: $lock_wait; A exit $a_rc; A rejected by freeze: $rejected; rows landed: $landed"
  rm -rf "$dir"
  [[ $b_rc == 0 && $lock_wait == yes && $rejected == yes && $landed == 0 ]]
}
