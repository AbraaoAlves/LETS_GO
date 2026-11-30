test_case "Invalid CSV rows rejected by database invariants"
# Required lookups that don't resolve become NULL, so they fail on NOT NULL.
# Optional lookups that don't resolve become id 0, so they fail on the FK.
assert_failure "researcher role enum rejects postdoc" \
  'invalid input value for enum researcher_role' \
  ingest_researchers samples/researchers_invalid_role.csv
assert_failure "researcher name is required" \
  'null value in column "name" of relation "researchers"' \
  ingest_researchers samples/researchers_invalid_name.csv
assert_failure "project status enum rejects archived" \
  'invalid input value for enum project_status' \
  ingest_projects samples/projects_invalid_status.csv
assert_failure "project title is required" \
  'null value in column "title" of relation "projects"' \
  ingest_projects samples/projects_invalid_title.csv
assert_failure "project researcher rejects unknown researcher email" \
  'null value in column "researcher_id" of relation "project_researchers"' \
  ingest_project_researchers samples/project_researchers_invalid_email.csv
assert_failure "project researcher PK rejects duplicate pair" \
  'project_researchers_pkey' \
  ingest_project_researchers samples/project_researchers_invalid_duplicate.csv
assert_failure "sample code uniqueness rejects duplicate" \
  'samples_sample_code_key' \
  ingest_samples samples/samples_invalid_duplicate_code.csv
assert_failure "sample parent FK rejects missing parent" \
  'samples_parent_sample_id_fkey' \
  ingest_samples samples/samples_invalid_parent.csv
assert_failure "experiment end date cannot precede start" \
  'experiments_end_not_before_start' \
  ingest_experiments samples/experiments_invalid_end_before_start.csv
assert_failure "experiment rejects unknown project title" \
  'null value in column "project_id" of relation "experiments"' \
  ingest_experiments samples/experiments_invalid_project.csv
assert_failure "completed project rejects new experiment" \
  'is completed, so new experiments are not allowed' \
  ingest_experiments samples/experiments_invalid_frozen_project.csv
assert_failure "numeric measurement unit is required by CHECK" \
  'measurements_value_shape' \
  ingest_measurements samples/measurements_invalid_missing_unit.csv
assert_failure "numeric measurement cast rejects bad number" \
  'invalid input syntax for type numeric: "12.x"' \
  ingest_measurements samples/measurements_invalid_bad_numeric.csv
assert_failure "measurement rejects unknown experiment" \
  'null value in column "experiment_id" of relation "measurements"' \
  ingest_measurements samples/measurements_invalid_experiment.csv
assert_failure "completed project rejects new measurement" \
  'completed project, so new measurements are not allowed' \
  ingest_measurements samples/measurements_invalid_frozen_project.csv

test_case "Direct database invariants that CSV identity cannot express"
assert_failure "experiment cannot directly follow itself" \
  'experiments_no_direct_self_predecessor' \
  reject_experiment_self_predecessor
assert_failure "numeric value cannot be a JSON string" \
  'measurements_value_shape' \
  reject_numeric_json_string
assert_failure "measurement UPDATE is rejected" \
  'measurements are immutable after insert' \
  update_seed_measurement
assert_failure "measurement DELETE is rejected" \
  'measurements are immutable after insert' \
  delete_seed_measurement
