RED=$(tput setaf 1 2>/dev/null || printf '')
GREEN=$(tput setaf 2 2>/dev/null || printf '')
YELLOW=$(tput setaf 3 2>/dev/null || printf '')
RESET=$(tput sgr0 2>/dev/null || printf '')

FAILURES=()

run_sql() {
  psql "$DB_URL" -X -v ON_ERROR_STOP=1 "$@"
}

test_case() {
  printf '\n%s==> TEST: %s%s\n' "$YELLOW" "$1" "$RESET"
}

assert_success() {
  local name="$1"
  shift
  if "$@"; then
    printf '%s✔ PASS:%s %s\n' "$GREEN" "$RESET" "$name"
  else
    printf '%s✘ FAIL:%s %s\n' "$RED" "$RESET" "$name"
    FAILURES+=("$name")
  fi
}

# assert_failure NAME EXPECTED_ERROR COMMAND...
# Passes only when COMMAND fails AND its output contains EXPECTED_ERROR (a
# constraint name, trigger message or column). Any other failure, such as a
# missing file, a SQL typo or a different constraint, is a FAIL.
assert_failure() {
  local name="$1" expected="$2"
  shift 2
  local output
  if output=$("$@" 2>&1); then
    printf '%s✘ FAIL:%s %s (unexpected success)\n' "$RED" "$RESET" "$name"
    FAILURES+=("$name")
  elif grep -qF -- "$expected" <<<"$output"; then
    printf '%s✔ PASS:%s %s (rejected by: %s)\n' "$GREEN" "$RESET" "$name" "$expected"
  else
    printf '%s✘ FAIL:%s %s (failed for the wrong reason; expected: %s)\n' \
      "$RED" "$RESET" "$name" "$expected"
    grep -E 'ERROR|No such file|psql:' <<<"$output" | head -3 | sed 's/^/    /'
    FAILURES+=("$name")
  fi
}

finish() {
  printf '\n'
  if (( ${#FAILURES[@]} == 0 )); then
    printf '%sAll pipeline assertions passed.%s\n' "$GREEN" "$RESET"
  else
    printf '%sPipeline failures:%s\n' "$RED" "$RESET"
    printf ' - %s\n' "${FAILURES[@]}"
    exit 1
  fi
}
