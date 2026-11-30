# Last on purpose: on a schema without these keys the second import succeeds,
# and the duplicate titles would break every later title lookup.
test_case "Importer lookup keys are real keys"
assert_failure "re-importing experiments CSV is rejected, not duplicated" \
  'experiments_project_id_title_key' \
  ingest_experiments samples/experiments_valid.csv
assert_failure "re-importing projects CSV is rejected, not duplicated" \
  'projects_title_key' \
  ingest_projects samples/projects_valid.csv
