test_case "The freeze survives concurrency"
assert_success "measurement insert waits for a concurrent completion, then is rejected" \
  freeze_survives_concurrent_completion measurement
assert_success "experiment insert waits for a concurrent completion, then is rejected" \
  freeze_survives_concurrent_completion experiment
