test_case "Lineage is append-only, so cycles cannot form"
# Each target sits in an active project, so only the lineage rule can fire.
assert_failure "experiment predecessor cannot be rewired (would close a cycle)" \
  'experiments.predecessor_experiment_id is append-only' \
  run_sql_rolled_back "UPDATE experiments
     SET predecessor_experiment_id = (SELECT id FROM experiments WHERE title = 'Alpha Follow-up')
   WHERE title = 'Alpha Baseline'"
assert_failure "sample parent cannot be rewired (would close a cycle)" \
  'samples.parent_sample_id is append-only' \
  run_sql_rolled_back "UPDATE samples
     SET parent_sample_id = (SELECT id FROM samples WHERE sample_code = 'S-ALPHA-001-A')
   WHERE sample_code = 'S-ALPHA-001'"

test_case "Terminal projects stay terminal"
assert_failure "completed project cannot be reopened" \
  'is completed, a terminal status' \
  run_sql_rolled_back "UPDATE projects SET status = 'active' WHERE title = 'Project Beta'"

test_case "Experiments under a terminal project are frozen"
assert_failure "experiment in a completed project cannot be edited" \
  'is completed, so its experiments are frozen' \
  run_sql_rolled_back "UPDATE experiments SET hypothesis = 'edited' WHERE title = 'Beta Frozen Seed'"
assert_failure "experiment cannot move out of a completed project" \
  'is completed, so its experiments are frozen' \
  run_sql_rolled_back "UPDATE experiments
     SET project_id = (SELECT id FROM projects WHERE title = 'Project Alpha')
   WHERE title = 'Beta Frozen Seed'"
assert_failure "experiment cannot move into a completed project" \
  'is completed, so its experiments are frozen' \
  run_sql_rolled_back "UPDATE experiments
     SET project_id = (SELECT id FROM projects WHERE title = 'Project Beta')
   WHERE title = 'Gamma Planning Run'"
assert_failure "experiment in a completed project cannot be deleted" \
  'is completed, so its experiments are frozen' \
  run_sql_rolled_back "DELETE FROM experiments WHERE title = 'Beta Frozen Seed'"
assert_success "experiment in an active project can still be edited" \
  run_sql_rolled_back "UPDATE experiments SET hypothesis = 'edited' WHERE title = 'Alpha Follow-up'"
assert_success "experiment in a planning project can still be deleted" \
  delete_writable_experiment
