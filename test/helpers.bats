setup() {
  load test_helper
}

@test "dybatpho::expect_args have right spec" {
  test_function() {
    local arg1 arg2
    dybatpho::expect_args arg1 arg2 -- "$@"
    assert_equal "${arg1}" "this is first arg"
    assert_equal "${arg2}" "this is second arg"
  }
  test_function "this is first arg" "this is second arg"
}

@test "dybatpho::expect_args not have right spec" {
  test_function() {
    local arg1 arg2
    dybatpho::expect_args arg1 arg2 "$@"
  }
  run --separate-stderr test_function "this is first arg" "this is second arg"
  assert_failure
  assert_stderr --partial "Expected variable names,"
}

@test "dybatpho::expect_args not have enough args" {
  test_function() {
    local arg1 arg2
    dybatpho::expect_args arg1 arg2 -- "$@"
  }
  run --separate-stderr test_function
  assert_failure
  assert_stderr --partial "Expected args:"
  run --separate-stderr test_function "1"
  assert_failure
  assert_stderr --partial "Expected args:"
}

@test "dybatpho::expect_args with invalid variable name" {
  test_function() {
    dybatpho::expect_args bad-name -- "$@"
  }
  run --separate-stderr test_function "value"
  assert_failure
  assert_stderr --partial "Invalid variable name: bad-name"
}

@test "dybatpho::expect_args fills a caller variable named like its own locals" {
  # The arguments were collected into plain locals, so a caller variable with
  # one of their names was shadowed and never received its value.
  local name
  for name in variable_name variable_names is_error; do
    eval "_probe() { local ${name}; dybatpho::expect_args ${name} -- \"\$@\"; printf '%s' \"\${${name}}\"; }"
    run_traced _probe "value of ${name}"
    assert_success
    assert_output "value of ${name}"
  done
}

@test "dybatpho::still_has_args logic" {
  declare -a opts=('opt1' 'opt2' '--opt3')
  run_traced dybatpho::still_has_args "${opts[@]}"
  assert_success
  refute_output
  opts=()
  # Guarded: Bash 4.3 treats an empty array as unset under `set -u`.
  run_traced dybatpho::still_has_args ${opts[@]+"${opts[@]}"}
  assert_failure
  refute_output
}

@test "dybatpho::still_has_args with single arg" {
  run_traced dybatpho::still_has_args "single"
  assert_failure
  refute_output
}

@test "dybatpho::expect_envs have right envs" {
  export DYBATPHO_TEST_ENV1="test1"
  export DYBATPHO_TEST_ENV2="test2"
  dybatpho::expect_envs DYBATPHO_TEST_ENV1 DYBATPHO_TEST_ENV2
}

@test "dybatpho::expect_envs not have right envs" {
  run --separate-stderr dybatpho::expect_envs DYBATPHO_TEST_ENV1 DYBATPHO_TEST_ENV2
  assert_failure
  assert_stderr --partial "Environment variable \`DYBATPHO_TEST_ENV1\` isn't set"
  export DYBATPHO_TEST_ENV1="test1"
  run --separate-stderr dybatpho::expect_envs DYBATPHO_TEST_ENV1 DYBATPHO_TEST_ENV2
  assert_failure
  assert_stderr --partial "Environment variable \`DYBATPHO_TEST_ENV2\` isn't set"
}

@test "dybatpho::expect_envs not have enough envs" {
  dybatpho::expect_envs
}

@test "dybatpho::expect_envs with empty env value" {
  export EMPTY_ENV=""
  run --separate-stderr dybatpho::expect_envs EMPTY_ENV
  assert_failure
  assert_stderr --partial "Environment variable \`EMPTY_ENV\` isn't set"
}

@test "dybatpho::expect_envs and require_envs_any refuse a name that is not a variable name" {
  # An indirect expansion of `a[$(...)]` ran the command in the subscript.
  local marker="${BATS_TEST_TMPDIR}/ran"
  run --separate-stderr dybatpho::expect_envs "a[\$(touch ${marker})]"
  assert_failure
  assert_stderr --partial "Invalid environment variable name"
  run --separate-stderr dybatpho::require_envs_any "a[\$(touch ${marker})]"
  assert_failure
  assert_stderr --partial "Invalid environment variable name"
  assert_file_not_exist "${marker}"
}

@test "dybatpho::require installed tool" {
  dybatpho::require "bash"
}

@test "dybatpho::require finds an installed tool with hashing turned off" {
  # `hash` refuses every name under `set +h`, which made every tool look
  # missing; a missing one must still be refused.
  require_without_hashing() { (
    set +h
    dybatpho::require "$@"
  ); }
  run_traced -0 require_without_hashing bash
  run --separate-stderr -127 require_without_hashing "dyfoooo"
  assert_stderr --partial "dyfoooo isn't installed"
}

@test "dybatpho::require not installed tool" {
  run --separate-stderr -127 dybatpho::require "dyfoooo"
  assert_failure
  assert_stderr --partial "dyfoooo isn't installed"
  run --separate-stderr -200 dybatpho::require "dyfoooo" 200
  assert_failure
  assert_stderr --partial "dyfoooo isn't installed"
}

@test "dybatpho::require checks a command given as a path" {
  # `hash` accepts any name holding a `/` without looking, so a path has to be
  # checked for an executable file.
  local dir="${BATS_TEST_TMPDIR}/require_path"
  mkdir -p "${dir}"
  printf '#!/usr/bin/env bash\n' > "${dir}/tool"
  chmod +x "${dir}/tool"
  printf 'data\n' > "${dir}/plain"

  run_traced -0 dybatpho::require "${dir}/tool"

  run --separate-stderr -127 dybatpho::require "${dir}/absent"
  assert_stderr --partial "${dir}/absent isn't installed"
  run --separate-stderr -127 dybatpho::require "${dir}/plain"
  assert_stderr --partial "${dir}/plain isn't installed"
  run --separate-stderr -5 dybatpho::require "${dir}" 5
  assert_stderr --partial "${dir} isn't installed"
}

@test "dybatpho::require with custom exit code" {
  run --separate-stderr -99 dybatpho::require "nonexistent_command_xyz" 99
  assert_failure
  assert_stderr --partial "nonexistent_command_xyz isn't installed"
}

# A command on PATH that answers `--version` with whatever the test decided.
require_fake_tool() {
  local dir="${BATS_TEST_TMPDIR}/require_bin"
  mkdir -p "${dir}"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" %q\n' "$2" > "${dir}/$1"
  chmod +x "${dir}/$1"
  PATH="${dir}:${PATH}"
  # `hash` remembers where a command was, and an earlier lookup of the same
  # name would otherwise win over the one just installed.
  hash -r
}

@test "dybatpho::require accepts a command that satisfies the range" {
  require_fake_tool faketool "faketool 1.7.1"
  dybatpho::require faketool '>=1.6'
  dybatpho::require faketool '^1.2'
  dybatpho::require faketool '>=1.0 <2'
}

@test "dybatpho::require rejects a command that is older than the range" {
  require_fake_tool faketool "faketool 1.5.0"
  run --separate-stderr -127 dybatpho::require faketool '>=1.6'
  assert_stderr --partial "faketool >=1.6 is required, found 1.5.0"
}

@test "dybatpho::require reports a range failure with a custom exit code" {
  require_fake_tool faketool "faketool 1.5.0"
  run --separate-stderr -3 dybatpho::require faketool '>=1.6' 3
  assert_stderr --partial "faketool >=1.6 is required, found 1.5.0"
}

@test "dybatpho::require normalizes a version that is not full semver" {
  # `tar` says `1.35`, which is not a semver at all until it is coerced.
  require_fake_tool faketool "tar (GNU tar) 1.35"
  dybatpho::require faketool '>=1.30'
  run --separate-stderr -127 dybatpho::require faketool '>=1.40'
  assert_stderr --partial "found 1.35"
}

@test "dybatpho::require treats a distribution's build marker as the release" {
  # Read as a pre-release, `3.12-modified` would rank below `3.12` and be
  # rejected by a range that the very same grep satisfies.
  require_fake_tool faketool "grep (GNU grep) 3.12-modified"
  dybatpho::require faketool '>=3.12'
}

@test "dybatpho::require fails when the version cannot be read" {
  local dir="${BATS_TEST_TMPDIR}/require_bin"
  mkdir -p "${dir}"
  printf '#!/usr/bin/env bash\nexit 0\n' > "${dir}/faketool"
  chmod +x "${dir}/faketool"
  PATH="${dir}:${PATH}"
  hash -r
  run --separate-stderr -127 dybatpho::require faketool '>=1.0'
  assert_stderr --partial "version can't be determined"
}

@test "dybatpho::require still reads a bare second argument as an exit code" {
  # Ranges arrived after this argument already meant an exit code, so only an
  # operator makes it a range. `4` stays an exit code even though it would be a
  # valid range anywhere else.
  run --separate-stderr -4 dybatpho::require "nonexistent_command_xyz" 4
  assert_stderr --partial "isn't installed"
  require_fake_tool faketool "faketool 1.0.0"
  dybatpho::require faketool 4
}

@test "dybatpho::require checks the command exists before it checks the version" {
  run --separate-stderr -127 dybatpho::require "nonexistent_command_xyz" '>=1.0'
  assert_stderr --partial "nonexistent_command_xyz isn't installed"
}

@test "dybatpho::is with empty" {
  run dybatpho::is
  assert_failure
}

@test "dybatpho::is without a value still stops with the argument message" {
  # The argument check only runs when a value is missing; it must still name
  # this function and the arguments it expected.
  run --separate-stderr dybatpho::is true
  assert_failure
  assert_stderr --partial "dybatpho::is: Expected args: condition input"
  # An empty value is a value, not a missing one.
  run_traced dybatpho::is empty ""
  assert_success
  run_traced dybatpho::is set ""
  assert_failure
}

@test "dybatpho::is command" {
  run_traced dybatpho::is "command" "bash"
  assert_success
  refute_output
  run_traced dybatpho::is "command" "dyfoooo"
  assert_failure
  refute_output
}

@test "dybatpho::is function" {
  dyfoo() {
    :
  }
  run_traced dybatpho::is "function" "dyfoo"
  assert_success
  refute_output
  run_traced dybatpho::is "function" "dyfoooo"
  assert_failure
  refute_output
}

@test "dybatpho::is file" {
  run_traced dybatpho::is "file" "${BASH_SOURCE[0]}"
  assert_success
  refute_output
  run_traced dybatpho::is "file" "dyfoooo"
  assert_failure
  refute_output
}

@test "dybatpho::is dir" {
  run_traced dybatpho::is "dir" "$(dirname "${BASH_SOURCE[0]}")"
  assert_success
  refute_output
  run_traced dybatpho::is "dir" "dyfoooo"
  assert_failure
  refute_output
}

@test "dybatpho::is link" {
  local temp="${BATS_TEST_TMPDIR}/link"
  ln -sf "${BASH_SOURCE[0]}" "${temp}"
  run_traced dybatpho::is "link" "${temp}"
  assert_success
  refute_output
  run_traced dybatpho::is "link" "dyfoooo"
  assert_failure
  refute_output
}

@test "dybatpho::is exist" {
  run_traced dybatpho::is "exist" "$(dirname "${BASH_SOURCE[0]}")"
  assert_success
  refute_output
  run_traced dybatpho::is "exist" "dyfoooo"
  assert_failure
  refute_output
}

@test "dybatpho::is readable" {
  local temp="$(mktemp -p "${BATS_TEST_TMPDIR}")"
  chmod +r "${temp}"
  run_traced dybatpho::is "readable" "${temp}"
  assert_success
  refute_output
  chmod a-r "${temp}"
  run_traced dybatpho::is "readable" "${temp}"
  assert_failure
  refute_output
}

@test "dybatpho::is writeable" {
  local temp="$(mktemp -p "${BATS_TEST_TMPDIR}")"
  chmod +w "${temp}"
  run_traced dybatpho::is "writeable" "${temp}"
  assert_success
  refute_output
  chmod -w "${temp}"
  run_traced dybatpho::is "writeable" "${temp}"
  assert_failure
  refute_output
}

@test "dybatpho::is executable" {
  local temp="$(mktemp -p "${BATS_TEST_TMPDIR}")"
  chmod +x "${temp}"
  run_traced dybatpho::is "executable" "${temp}"
  assert_success
  refute_output
  chmod -x "${temp}"
  run_traced dybatpho::is "executable" "${temp}"
  assert_failure
  refute_output
}

@test "dybatpho::is set" {
  local dyfoooo=""
  run_traced dybatpho::is "set" "${dyfoooo}"
  assert_failure
  refute_output
  dyfoooo="v"
  run_traced dybatpho::is "set" "${dyfoooo}"
  assert_success
  refute_output
}

@test "dybatpho::is with unset variable" {
  local unset_var
  run_traced dybatpho::is "set" "${unset_var:-}"
  assert_failure
}

@test "dybatpho::is empty" {
  local dyfoooo=""
  run_traced dybatpho::is "empty" "${dyfoooo}"
  assert_success
  refute_output
}

@test "dybatpho::is number" {
  run_traced dybatpho::is "number" "1.11"
  assert_success
  refute_output
  run_traced dybatpho::is "number" "1a"
  assert_failure
  refute_output
}

@test "dybatpho::is number with negative number" {
  run_traced dybatpho::is "number" "-123.45"
  assert_success
  refute_output
}

@test "dybatpho::is int" {
  run_traced dybatpho::is "int" "11"
  assert_success
  refute_output
  run_traced dybatpho::is "int" "1.11"
  assert_failure
  refute_output
  run_traced dybatpho::is "int" "1a"
  assert_failure
  refute_output
}

@test "dybatpho::is int with negative int" {
  run_traced dybatpho::is "int" "-456"
  assert_success
  refute_output
}

@test "dybatpho::is int and number refuse what printf would coerce" {
  # These used to go through `printf '%d'` and `printf '%f'`, which take a
  # leading quote as a character code, read `0x` as hexadecimal, skip leading
  # blanks, and follow `LC_NUMERIC`.
  local value
  for value in "'a" '"a' 0x1F " 12" "12 " 1,5 inf nan ""; do
    run_traced -1 dybatpho::is int "${value}"
    run_traced -1 dybatpho::is number "${value}"
  done
  # A leading zero is octal to Bash arithmetic, so `010` would count as 8 and
  # `08` stop a script; an int is a value arithmetic reads as written.
  run_traced -1 dybatpho::is int 010
  run_traced -1 dybatpho::is int 08
  run_traced -0 dybatpho::is int 0
  run_traced -0 dybatpho::is int +7
  run_traced -0 dybatpho::is number 1e3
  run_traced -0 dybatpho::is number .5
  run_traced -0 dybatpho::is number 010
}

@test "dybatpho::is int and number never accept what validate_is rejects" {
  # The two checks share one meaning of a number; `is int` is only stricter
  # about leading zeros, which arithmetic reads as octal.
  local value status expected
  for value in 0 7 -7 +7 010 08 1.5 .5 5. -1e3 1E+3 1e 'x' "'a" 0x1F 1,5 "" " 1" inf; do
    if dybatpho::is int "${value}"; then
      dybatpho::validate_is int "${value}" || fail "is int accepts '${value}', validate_is does not"
    fi
    dybatpho::is number "${value}" && status=0 || status=1
    dybatpho::validate_is number "${value}" && expected=0 || expected=1
    assert_equal "${status}" "${expected}"
  done
}

@test "dybatpho::is true" {
  run_traced dybatpho::is "true" "0"
  assert_success
  refute_output
  run_traced dybatpho::is "true" "tRuE"
  assert_success
  refute_output
  run_traced dybatpho::is "true" "YeS"
  assert_success
  refute_output
  run_traced dybatpho::is "true" "oN"
  assert_success
  refute_output
  run_traced dybatpho::is "true" ""
  assert_failure
  refute_output
  run_traced dybatpho::is "true" "dyfoooo"
  assert_failure
  refute_output
}

@test "dybatpho::is false" {
  run_traced dybatpho::is "false" "1"
  assert_success
  refute_output
  run_traced dybatpho::is "false" "FaLsE"
  assert_success
  refute_output
  run_traced dybatpho::is "false" "nO"
  assert_success
  refute_output
  run_traced dybatpho::is "false" "oFf"
  assert_success
  refute_output
  run_traced dybatpho::is "false" ""
  assert_failure
  refute_output
  run_traced dybatpho::is "false" "dyfoooo"
  assert_failure
  refute_output
}

@test "dybatpho::is something undefined" {
  run_traced dybatpho::is "fool" "I'm in love"
  assert_failure
  refute_output
}

@test "dybatpho::coalesce returns first non-empty value" {
  assert_equal "$(dybatpho::coalesce "" "" "fallback" "other")" "fallback"

  assert_equal "$(dybatpho::coalesce "" "0" "later")" "0"
}

@test "dybatpho::coalesce fails when all values are empty or missing" {
  run dybatpho::coalesce "" ""
  assert_failure
  refute_output

  run --separate-stderr dybatpho::coalesce
  assert_failure
  assert_stderr --partial "Expected at least one value"
}

@test "dybatpho::command_exists_all verifies every command" {
  dybatpho::command_exists_all bash cat

  run_traced dybatpho::command_exists_all bash definitely_missing_command_xyz
  assert_failure
}

@test "dybatpho::coalesce_cmd prints first available command" {
  assert_equal "$(dybatpho::coalesce_cmd definitely_missing_command_xyz bash cat)" "bash"

  run_traced dybatpho::coalesce_cmd definitely_missing_command_xyz another_missing_command_xyz
  assert_failure
}

@test "dybatpho::int_or reads a whole number in base ten and falls back on anything else" {
  local n text
  dybatpho::int_or n "08" 5
  assert_equal "${n}" 8
  dybatpho::int_or n "-012" 5
  assert_equal "${n}" -12
  dybatpho::int_or n "-0" 5
  assert_equal "${n}" 0
  for text in "" "abc" "1.5" "+3" " 7" "12345678901234567890" 'x[$(id)]' "0x10"; do
    dybatpho::int_or n "${text}" 5
    assert_equal "${n}" 5
  done
}

@test "dybatpho::int_or clamps into the range it is given" {
  local n
  dybatpho::int_or n 9000 30 5 3600
  assert_equal "${n}" 3600
  dybatpho::int_or n 1 30 5 3600
  assert_equal "${n}" 5
  dybatpho::int_or n nope 1 5 3600
  assert_equal "${n}" 5
  dybatpho::int_or n 42 30 5
  assert_equal "${n}" 42
  dybatpho::int_or n 42 30 "" 10
  assert_equal "${n}" 10
}

@test "dybatpho::int_or refuses a default, a range or a name the caller wrote wrong" {
  run -1 dybatpho::int_or n 3 x
  assert_output --partial "Default must be a whole number"
  run -1 dybatpho::int_or n 3 1 a
  assert_output --partial "Smallest value"
  run -1 dybatpho::int_or n 3 1 0 b
  assert_output --partial "Largest value"
  run -1 dybatpho::int_or __dybatpho_n 3 1
  run dybatpho::int_or '1n' 3 1
  assert_failure
}

@test "dybatpho::default_env sets a variable named like its own locals" {
  # The name and default were held in plain locals, so a variable called
  # `env_name` or `default_value` was shadowed and never set.
  local name
  for name in env_name default_value; do
    eval "_probe() { unset ${name}; dybatpho::default_env ${name} fallback > /dev/null; printf '%s' \"\${${name}-unset}\"; }"
    run_traced _probe
    assert_success
    assert_output "fallback"
  done
}

@test "dybatpho::default_env assigns and preserves environment values" {
  _default_env_assigns() {
    unset DYBATPHO_SAMPLE_ENV
    dybatpho::default_env DYBATPHO_SAMPLE_ENV "fallback"
    printf '%s\n' "${DYBATPHO_SAMPLE_ENV}"
  }
  run_traced _default_env_assigns
  assert_success
  assert_output - << EOF
fallback
fallback
EOF

  _default_env_preserves() {
    export DYBATPHO_SAMPLE_ENV="custom"
    dybatpho::default_env DYBATPHO_SAMPLE_ENV "fallback"
    printf '%s\n' "${DYBATPHO_SAMPLE_ENV}"
  }
  run_traced _default_env_preserves
  assert_success
  assert_output - << EOF
custom
custom
EOF
}

@test "dybatpho::require_envs_any accepts any configured environment variable" {
  export DYBATPHO_ENV_ONE=""
  export DYBATPHO_ENV_TWO="configured"
  dybatpho::require_envs_any DYBATPHO_ENV_ONE DYBATPHO_ENV_TWO

  export DYBATPHO_ENV_ONE=""
  export DYBATPHO_ENV_TWO=""
  run --separate-stderr dybatpho::require_envs_any DYBATPHO_ENV_ONE DYBATPHO_ENV_TWO
  assert_failure
  assert_stderr --partial "Expected at least one environment variable"
}

@test "dybatpho::assert succeeds and fails with clear messages" {
  dybatpho::assert '[[ 1 -eq 1 ]]'

  run --separate-stderr dybatpho::assert '[[ 1 -eq 2 ]]' "numbers mismatch"
  assert_failure
  assert_stderr --partial "numbers mismatch"
}

_test_retry() {
  count=$((count + 1))
  if [ "${count}" -lt 3 ]; then
    return 1
  else
    return 0
  fi
}

@test "dybatpho::retry out of retries" {
  count=0
  run dybatpho::retry 1 _test_retry
  assert_failure
  assert_output --partial "No more retries left to run _test"
}

@test "dybatpho::retry success in max retries" {
  count=0
  run_traced --separate-stderr dybatpho::retry 2 _test_retry
  assert_success
  assert_stderr --partial "Retrying in 4 seconds (2/2)"
}

@test "dybatpho::retry success before max retries" {
  count=0
  run_traced --separate-stderr dybatpho::retry 3 _test_retry
  assert_success
  assert_stderr --partial "Retrying in 4 seconds (2/3)"
  refute_stderr --partial "Retrying in 8 seconds (3/3)"
}

@test "dybatpho::retry --on retries the listed codes and returns any other at once" {
  local attempts=0
  _test_retry_codes() {
    attempts=$((attempts + 1))
    return "${codes[attempts - 1]}"
  }
  local -a codes=(1 6 0)
  DYBATPHO_RETRY_BASE_DELAY=0 DYBATPHO_RETRY_MAX_DELAY=0 \
    dybatpho::retry --on 1,6 5 -- _test_retry_codes 2> /dev/null
  assert_equal "${attempts}" 3

  attempts=0
  codes=(1 3 0)
  local status=0
  DYBATPHO_RETRY_BASE_DELAY=0 DYBATPHO_RETRY_MAX_DELAY=0 \
    dybatpho::retry --on 1 5 -- _test_retry_codes 2> /dev/null || status=$?
  assert_equal "${status}" 3
  assert_equal "${attempts}" 2

  attempts=0
  codes=(1 1 1)
  status=0
  DYBATPHO_RETRY_BASE_DELAY=0 DYBATPHO_RETRY_MAX_DELAY=0 \
    dybatpho::retry --on 1 2 -- _test_retry_codes 2> /dev/null || status=$?
  assert_equal "${status}" 1
  assert_equal "${attempts}" 3
}

@test "dybatpho::retry --on refuses a list that is not exit codes" {
  local bad
  for bad in "" "a" "1,,2" "1;id" "1234" "-1" "256" "1,300"; do
    run -1 dybatpho::retry --on "${bad}" 2 -- true
    assert_output --partial "--on expects exit codes"
  done
}

@test "dybatpho::retry --on reads a code with a leading zero as the status it names" {
  local attempts=0 status=0
  _test_retry_one() {
    attempts=$((attempts + 1))
    return 1
  }
  DYBATPHO_RETRY_BASE_DELAY=0 DYBATPHO_RETRY_MAX_DELAY=0 \
    dybatpho::retry --on 01,006 2 -- _test_retry_one 2> /dev/null || status=$?
  assert_equal "${status}" 1
  assert_equal "${attempts}" 3
}

@test "dybatpho::wait_until returns once the command succeeds, silently" {
  local marker="${BATS_TEST_TMPDIR}/ready"
  (
    sleep 1
    : > "${marker}"
  ) &
  run_traced --separate-stderr dybatpho::wait_until --timeout 10 --interval 0.2 -- test -e "${marker}"
  assert_success
  refute_output
  refute_stderr
}

@test "dybatpho::wait_until returns 124 once the deadline passes" {
  local start="${SECONDS}"
  run_traced -124 dybatpho::wait_until --timeout 1 --interval 0.2 -- false
  ((SECONDS - start < 4))
}

@test "dybatpho::wait_until doubles the pause up to --max-interval and never sleeps past the deadline" {
  local tries=0
  _count_try() {
    tries=$((tries + 1))
    return 1
  }
  local start="${SECONDS}" status=0
  dybatpho::wait_until --timeout 4 --interval 1 --max-interval 2 -- _count_try || status=$?
  assert_equal "${status}" 124
  # Tries at about 0, 1, 3 and 4 seconds: the pauses were 1, 2, then cut to the 1 left.
  ((tries >= 3 && tries <= 5))
  ((SECONDS - start <= 6))
}

@test "dybatpho::wait_until cuts a long pause to the deadline, and never gives up before it" {
  # Without --max-interval too: a 4 second pause is cut to what is left.
  local start="${SECONDS}" status=0
  dybatpho::wait_until --timeout 1 --interval 4 -- false || status=$?
  assert_equal "${status}" 124
  # The wait ends within a second past the timeout, and the whole-second clock
  # read here adds up to one more: 3 at most, well short of the 4 second pause.
  ((SECONDS - start <= 3))
  # The whole-second clock may tick at once; the wait still lasts the timeout.
  # Timed rather than counted: a loaded runner fits few tries in a second.
  local tries=0 began ended
  _count_short() {
    tries=$((tries + 1))
    return 1
  }
  status=0
  __dybatpho_log_now_ms_into began
  dybatpho::wait_until --timeout 1 --interval 0.1 -- _count_short || status=$?
  __dybatpho_log_now_ms_into ended
  assert_equal "${status}" 124
  ((ended - began >= 1000))
  ((tries > 1))
  # A timeout of 0 tries once.
  tries=0
  status=0
  dybatpho::wait_until --timeout 0 --interval 0.1 -- _count_short || status=$?
  assert_equal "${status}" 124
  assert_equal "${tries}" 1
}

@test "dybatpho::wait_until runs --each after every failed try, and stops on its failure" {
  local tries=0 seen=""
  _never() {
    tries=$((tries + 1))
    return 1
  }
  _note() { seen+="$1 "; }
  local status=0
  dybatpho::wait_until --timeout 1 --interval 0.2 --each _note -- _never || status=$?
  assert_equal "${status}" 124
  [[ "${seen}" == "1 2 "* ]]
  _give_up() { (($1 < 2)) || return 7; }
  status=0
  tries=0
  dybatpho::wait_until --timeout 30 --interval 0.1 --each _give_up -- _never || status=$?
  assert_equal "${status}" 7
  assert_equal "${tries}" 2
}

@test "dybatpho::wait_until backs off with --jitter, capped, as retry does" {
  local tries=0 start="${SECONDS}" status=0
  _count_jitter() {
    tries=$((tries + 1))
    return 1
  }
  dybatpho::wait_until --timeout 3 --interval 1 --max-interval 1 --jitter -- _count_jitter || status=$?
  assert_equal "${status}" 124
  # Each pause is 1 second, plus up to 1 of jitter, capped at the 1 of --max-interval.
  ((tries >= 2 && tries <= 5))
  ((SECONDS - start <= 5))
}

@test "dybatpho::wait_until answers 128+N when a trapped signal interrupts a pause" {
  local script="${BATS_TEST_TMPDIR}/interrupted.sh"
  cat > "${script}" << 'SCRIPT'
. "${1}/init.sh"
trap 'printf "handled\n"' USR1
( sleep 1; kill -s USR1 "$$" ) &
SECONDS=0
status=0
dybatpho::wait_until --timeout 30 --interval 10 -- false || status=$?
printf 'status=%s fast=%s\n' "${status}" "$((SECONDS < 5))"
SCRIPT
  run bash "${script}" "${DYBATPHO_DIR}"
  assert_success
  assert_line "handled"
  assert_line "status=$((128 + $(kill -l USR1))) fast=1"
}

@test "dybatpho::wait_until refuses options it does not know or cannot use" {
  local -a bad
  local args
  for args in "--timeout x -- true" "--timeout 1 --interval abc -- true" "--timeout 1 --bogus 2 -- true" \
    "--timeout 1" "--timeout 1 --" "--timeout 1 --interval 0.5 --max-interval 4 -- true" \
    "--timeout 1 --interval 1 --max-interval 08 -- true" "--interval" "-- true" \
    "--timeout 1 --jitter -- true" "--timeout 1 --each no_such_function_here -- true" "--timeout 1 --each"; do
    read -r -a bad <<< "${args}"
    run -1 dybatpho::wait_until "${bad[@]}"
  done
}

@test "dybatpho::retry_until --quiet polls without a banner or a final warning" {
  run_traced --separate-stderr dybatpho::retry_until --quiet 2 0 -- false
  assert_failure
  refute_stderr
  run_traced --separate-stderr dybatpho::retry_until 1 0 -- false
  assert_failure
  assert_stderr --partial "No more retries left"
}

@test "dybatpho::retry with immediate success" {
  count=0
  _test_retry() {
    return 0
  }
  run_traced dybatpho::retry 3 _test_retry
  assert_success
  refute_output --partial "Retrying"
}

@test "dybatpho::retry sleeps between attempts" {
  local sleep_args_file="${BATS_TEST_TMPDIR}/sleep-args"
  # `_test_retry` keeps its own `count`; it must not be the one `retry` counts
  # attempts with, or the second failure is never retried.
  count=0
  stub_repeated sleep ": echo \"\$*\" >> ${sleep_args_file}"
  run_traced --separate-stderr dybatpho::retry 2 _test_retry retry-target
  unstub sleep
  assert_success
  assert_stderr --partial "Retrying in 2 seconds (1/2)"
  assert_stderr --partial "Retrying in 4 seconds (2/2)"
  assert_equal "$(tr '\n' ' ' < "${sleep_args_file}")" '2 4 '
}

@test "__dybatpho_helpers_backoff_into grows exponentially and stops at the cap" {
  DYBATPHO_RETRY_BASE_DELAY=2
  DYBATPHO_RETRY_MAX_DELAY=30
  DYBATPHO_RETRY_JITTER=false

  local delay
  backoff() {
    __dybatpho_helpers_backoff_into delay "$@"
    printf '%s\n' "${delay}"
  }
  # 2, 4, 8, 16, then the cap rather than 32.
  assert_equal "$(backoff 1)" "2"
  assert_equal "$(backoff 2)" "4"
  assert_equal "$(backoff 3)" "8"
  assert_equal "$(backoff 4)" "16"
  assert_equal "$(backoff 5)" "30"
  assert_equal "$(backoff 20)" "30"
}

@test "__dybatpho_helpers_backoff_into honours a different base and cap" {
  DYBATPHO_RETRY_BASE_DELAY=1
  DYBATPHO_RETRY_MAX_DELAY=5
  DYBATPHO_RETRY_JITTER=false
  local delay
  backoff() {
    __dybatpho_helpers_backoff_into delay "$@"
    printf '%s\n' "${delay}"
  }

  assert_equal "$(backoff 1)" "1"
  assert_equal "$(backoff 3)" "4"
  assert_equal "$(backoff 4)" "5"
}

@test "__dybatpho_helpers_backoff_into adds jitter without exceeding the cap" {
  DYBATPHO_RETRY_BASE_DELAY=2
  DYBATPHO_RETRY_MAX_DELAY=30
  DYBATPHO_RETRY_JITTER=true

  backoff() {
    local out
    __dybatpho_helpers_backoff_into out "$@"
    printf '%s\n' "${out}"
  }
  # Jitter is random, so the contract is a range: at least the undisturbed
  # delay, at most one base delay more, and never past the cap.
  local i delay varied=false first
  first="$(backoff 3)"
  for i in $(seq 1 25); do
    delay="$(backoff 3)"
    [ "${delay}" -ge 8 ] || fail "jitter reduced the delay below the base: ${delay}"
    [ "${delay}" -le 10 ] || fail "jitter exceeded one base delay: ${delay}"
    [ "${delay}" = "${first}" ] || varied=true
  done
  # 25 draws from three values collide only about one run in 2.8 million.
  [ "${varied}" = true ] || fail "jitter never changed the delay in 25 draws"

  DYBATPHO_RETRY_MAX_DELAY=8
  for i in $(seq 1 10); do
    assert_equal "$(backoff 3)" "8"
  done
}

@test "__dybatpho_helpers_backoff_into takes explicit settings and an override" {
  local delay
  __dybatpho_helpers_backoff_into delay 3 5 100 false
  assert_equal "${delay}" "20"
  __dybatpho_helpers_backoff_into delay 3 5 100 false 7
  assert_equal "${delay}" "7"
  __dybatpho_helpers_backoff_into delay 3 5 100 false 900
  assert_equal "${delay}" "100"
  # A long run stops doubling at the cap instead of overflowing.
  __dybatpho_helpers_backoff_into delay 200 1 3600 false
  assert_equal "${delay}" "3600"
}

@test "__dybatpho_helpers_backoff_into reads a leading zero in base ten" {
  # `Retry-After: 08` is legal HTTP; as an octal literal it stopped the script.
  local delay
  __dybatpho_helpers_backoff_into delay 1 2 30 false 08
  assert_equal "${delay}" "8"
  __dybatpho_helpers_backoff_into delay 2 09 30 false
  assert_equal "${delay}" "18"
  __dybatpho_helpers_backoff_into delay 1 2 09 false 30
  assert_equal "${delay}" "9"
}

@test "dybatpho::retry waits longer each time and never past the cap" {
  local sleep_args_file="${BATS_TEST_TMPDIR}/sleep-args"
  DYBATPHO_RETRY_BASE_DELAY=2
  DYBATPHO_RETRY_MAX_DELAY=5
  DYBATPHO_RETRY_JITTER=false

  _never_succeeds() {
    return 1
  }
  stub_repeated sleep ": echo \"\$*\" >> ${sleep_args_file}"
  run_traced dybatpho::retry 4 _never_succeeds capped-target
  unstub sleep
  assert_failure

  # 2, 4, then the cap twice instead of 8 and 16.
  assert_equal "$(tr '\n' ' ' < "${sleep_args_file}")" "2 4 5 5 "
}

@test "dybatpho::retry uses provided description in warning" {
  _always_fail() {
    return 7
  }
  run dybatpho::retry 0 _always_fail custom-description
  assert_failure
  assert_output --partial "No more retries left to run custom-description."
}

@test "dybatpho::retry_until retries with a fixed delay" {
  local sleep_args_file="${BATS_TEST_TMPDIR}/retry-until-sleep-args"
  _retry_until_flaky() {
    count=$((count + 1))
    [[ "${count}" -ge 3 ]]
  }
  count=0
  stub_repeated sleep ": echo \"\$*\" >> ${sleep_args_file}"
  run_traced --separate-stderr dybatpho::retry_until 3 1 _retry_until_flaky retry-until-target
  unstub sleep
  assert_success
  assert_stderr --partial "Retrying in 1 seconds (2/3)"
  run_traced cat "${sleep_args_file}"
  assert_success
  assert_output - << EOF
1
1
EOF
}

@test "dybatpho::retry and retry_until keep their banner out of the command's output" {
  _retry_prints_late() {
    count=$((count + 1))
    ((count > 1)) && printf 'payload\n'
    ((count > 1))
  }
  stub_repeated sleep ": true"
  local captured
  count=0
  captured="$(dybatpho::retry 2 -- _retry_prints_late 2> /dev/null)"
  assert_equal "${captured}" "payload"
  count=0
  captured="$(dybatpho::retry_until 2 0 -- _retry_prints_late 2> "${BATS_TEST_TMPDIR}/stderr")"
  unstub sleep
  assert_equal "${captured}" "payload"
  # The banner adds its own ellipsis; the message used to carry a second one.
  run_traced cat "${BATS_TEST_TMPDIR}/stderr"
  assert_output --partial "(1/2)... "
  refute_output --partial "......"
}

@test "dybatpho::retry and retry_until run a command after -- as words, never as shell" {
  local marker="${BATS_TEST_TMPDIR}/pwned" seen="${BATS_TEST_TMPDIR}/seen"
  # Kept apart: a value with both a single quote and a line break in a traced
  # command's arguments ends kcov's recording.
  local quoted="it's \"quoted\" \$(touch ${marker}) \`touch ${marker}\` a  b"
  local multiline="first line"$'\n'"second line"
  _record_words() { printf '<%s>' "$@" > "${seen}"; }

  run_traced dybatpho::retry 0 -- _record_words "${quoted}" "${multiline}" ""
  assert_success
  assert_equal "$(cat "${seen}")" "<${quoted}><${multiline}><>"
  refute [ -e "${marker}" ]

  rm -f -- "${seen}"
  run_traced dybatpho::retry 0 "described" -- _record_words "${quoted}" ";" "|"
  assert_success
  assert_equal "$(cat "${seen}")" "<${quoted}><;><|>"

  rm -f -- "${seen}"
  run_traced dybatpho::retry_until 0 0 -- _record_words "${multiline}" '$(id)'
  assert_success
  assert_equal "$(cat "${seen}")" "<${multiline}><\$(id)>"
  run_traced dybatpho::retry_until 0 0 "described" -- _record_words "${quoted}"
  assert_success
  refute [ -e "${marker}" ]
}

@test "dybatpho::retry -- names the description, or else the quoted command, when it gives up" {
  run dybatpho::retry 0 "probe" -- false
  assert_failure
  assert_output --partial "No more retries left to run probe."
  run dybatpho::retry 0 -- test "a b" = "c"
  assert_failure
  assert_output --partial 'No more retries left to run test a\ b = c.'
  stub sleep ":"
  run dybatpho::retry_until 1 1 "fixed probe" -- false
  unstub sleep
  assert_failure
  assert_output --partial "No more retries left to run fixed probe."
  run dybatpho::retry 1 --
  assert_failure
  assert_output --partial "Expected a command after --"
  run dybatpho::retry_until 1 1 "described" --
  assert_failure
}

@test "dybatpho::assert -- runs a check as words and stops with its message" {
  local marker="${BATS_TEST_TMPDIR}/pwned"
  dybatpho::assert -- test -n "\$(touch ${marker})"
  dybatpho::assert "has spaces" -- test "a b" = "a b"
  refute [ -e "${marker}" ]

  run --separate-stderr dybatpho::assert "numbers mismatch" -- test 1 -eq 2
  assert_failure
  assert_stderr --partial "numbers mismatch"
  run --separate-stderr dybatpho::assert -- test "x y" = z
  assert_failure
  assert_stderr --partial 'Assertion failed: test x\ y = z'
  run --separate-stderr dybatpho::assert "nothing to run" --
  assert_failure
  assert_stderr --partial "Expected a command after --"
}

@test "a command run by assert or retry after -- sees the caller's variables" {
  local argv="caller" label="caller" message="caller" condition="caller"
  local seen="${BATS_TEST_TMPDIR}/seen"
  _look() { printf '%s %s %s %s' "${argv}" "${label}" "${message}" "${condition}" > "${seen}"; }
  dybatpho::assert -- _look
  assert_equal "$(cat "${seen}")" "caller caller caller caller"
  dybatpho::retry 0 -- _look
  assert_equal "$(cat "${seen}")" "caller caller caller caller"
}

@test "dybatpho::retry_until returns the final failure code" {
  _retry_until_fail() {
    return 9
  }
  stub sleep ":"
  run dybatpho::retry_until 1 1 _retry_until_fail fixed-delay-target
  unstub sleep
  assert_failure 9
  assert_output --partial "No more retries left to run fixed-delay-target."
}

@test "dybatpho::breakpoint wait for output" {
  # Fed directly so the key dispatch runs in this shell; unknown keys loop.
  dybatpho::breakpoint <<< "hoaApq"

  run_traced --separate-stderr dybatpho::breakpoint 2>&1 <<< "hoaApq"
  assert_success
  refute_output
  assert_stderr --partial "Breakpoint hit"
}

@test "dybatpho::is checks empty, true, and false values" {
  local empty_value=""
  dybatpho::is empty "${empty_value}"
  run_traced ! dybatpho::is empty "filled"

  dybatpho::is set "filled"
  run_traced ! dybatpho::is set ""

  dybatpho::is true "yes"
  run_traced ! dybatpho::is true "maybe"
  dybatpho::is false "off"
  run_traced ! dybatpho::is false "maybe"
}

@test "dybatpho::coalesce and dybatpho::coalesce_cmd fail without candidates" {
  run_traced ! dybatpho::coalesce "" ""
  run_traced ! dybatpho::coalesce_cmd "dybatpho-missing-command-a" "dybatpho-missing-command-b"
}

@test "retry helpers give up after the retry budget is exhausted" {
  stub_repeated sleep ": true"

  local status=0
  dybatpho::retry 1 "false" "always failing" || status=$?
  assert_equal "${status}" "1"

  status=0
  dybatpho::retry_until 1 0 "false" "always failing" || status=$?
  assert_equal "${status}" "1"
}

@test "dybatpho::provides names the module a function came from" {
  assert_equal "$(dybatpho::provides semver_valid)" "semver"
  # The prefix is what you have already typed when you stop to ask, so it is
  # accepted either way.
  assert_equal "$(dybatpho::provides dybatpho::semver_valid)" "semver"
  assert_equal "$(dybatpho::provides trim)" "string"
  assert_equal "$(dybatpho::provides provides)" "helpers"
  # The bootstrap defines functions of its own.
  assert_equal "$(dybatpho::provides version)" "init"
  run_traced ! dybatpho::provides no_such_function_at_all
}

@test "dybatpho::provides --path points at the line that defines the function" {
  local location file line
  location="$(dybatpho::provides --path semver_valid)"
  file="${location%:*}"
  line="${location##*:}"
  assert_equal "${file}" "${DYBATPHO_DIR}/src/semver.sh"
  # The claim is only worth something if the line really holds the definition.
  assert_equal "$(sed -n "${line}p" "${file}")" "function dybatpho::semver_valid {"
}

@test "dybatpho::provides leaves extdebug as it found it" {
  # The lookup needs `extdebug`, which also changes how DEBUG and RETURN traps
  # behave, so a caller must not be able to tell it was ever on.
  shopt -u extdebug
  dybatpho::provides semver_valid > /dev/null
  run_traced ! shopt -p extdebug
  shopt -s extdebug
  dybatpho::provides semver_valid > /dev/null
  run_traced -0 shopt -p extdebug
  shopt -u extdebug
}

@test "dybatpho::describe prints the comment the source carries" {
  run_traced -0 dybatpho::describe semver_valid
  assert_line --index 0 --partial "dybatpho::semver_valid  (semver,"
  assert_output --partial "Return success when the string is a valid semver"
  assert_output --partial '@arg $1 string Version string to validate'
  assert_output --partial "@exitcode 0 Valid semver"
  # The marker introducing the prose is noise once the prose is on screen.
  refute_output --partial "@description"
  # The comment markers themselves are not documentation either.
  refute_line --regexp '^#'
}

@test "dybatpho::describe steps over a shellcheck directive above the function" {
  # `dybatpho::trim` carries one between its comment and its definition, and it
  # is addressed to a linter rather than to a reader.
  run_traced -0 dybatpho::describe trim
  refute_output --partial "shellcheck"
  assert_output --partial "Trim leading and trailing whitespace"
}

@test "dybatpho::describe refuses a function this shell does not have" {
  run_traced ! dybatpho::describe no_such_function_at_all
}

@test "dybatpho::function_list lists the loaded public API in order" {
  run_traced -0 dybatpho::function_list
  assert_line "dybatpho::semver_valid"
  assert_line "dybatpho::trim"
  # Internals are not the API, and `declare -F` is right there for them.
  refute_line --regexp '^__dybatpho_'
  local listed sorted
  listed="${output}"
  sorted="$(printf '%s\n' "${listed}" | LC_ALL=C sort)"
  assert_equal "${listed}" "${sorted}"
}

@test "dybatpho::function_list limits itself to one module" {
  run_traced -0 dybatpho::function_list semver
  assert_line "dybatpho::semver_valid"
  refute_line "dybatpho::trim"
  # Everything it listed really does belong to that module.
  local name
  while read -r name; do
    assert_equal "$(dybatpho::provides "${name}")" "semver"
  done <<< "${output}"
}

@test "dybatpho::function_list rejects a module that is not loaded" {
  run --separate-stderr ! dybatpho::function_list not_a_loaded_module
  assert_stderr --partial "is not loaded"
}

@test "dybatpho::expect_ref accepts a caller's own variable name" {
  dybatpho::expect_ref my_array
  dybatpho::expect_ref _private
  dybatpho::expect_ref name2
}

@test "dybatpho::expect_ref rejects the library's reserved prefix" {
  # Binding a nameref to one of the library's own locals makes every write land
  # somewhere the caller never looks, and Bash does not always say so.
  run --separate-stderr dybatpho::expect_ref __dybatpho_array_sort_values
  assert_failure
  assert_stderr --partial "is reserved"
  assert_stderr --partial "Rename the variable in the caller"

  run --separate-stderr dybatpho::expect_ref __dybatpho
  assert_failure
  assert_stderr --partial "is reserved"
}

@test "dybatpho::expect_ref rejects a name that is not an identifier" {
  run --separate-stderr dybatpho::expect_ref "not a name"
  assert_failure
  assert_stderr --partial "Invalid variable name"

  run --separate-stderr dybatpho::expect_ref "2leading"
  assert_failure
  assert_stderr --partial "Invalid variable name"

  run --separate-stderr dybatpho::expect_ref ""
  assert_failure
  assert_stderr --partial "Invalid variable name"
}

@test "a reserved name is refused by the helpers that bind it" {
  # The guard exists because this used to succeed and sort nothing.
  __dybatpho_array_sort_values=(c a b)
  run --separate-stderr dybatpho::array_sort __dybatpho_array_sort_values
  assert_failure
  assert_stderr --partial "is reserved"

  # An ordinary name still works.
  local -a mine=(c a b)
  dybatpho::array_sort mine
  assert_equal "${mine[*]}" "a b c"
}

@test "the exported checks agree with the shared expressions" {
  # `dybatpho::is` and the name checks spell their expressions out so a child
  # shell can run them; these constants are what every other module reads.
  local value
  for value in 0 7 -7 +7 007 08 1.5 .5 5. 1e3 abc "'a" 0x1F "" " 1"; do
    if [[ "${value}" =~ ${__DYBATPHO_HELPERS_RE_INT} ]]; then
      dybatpho::is int "${value}"
    else
      run_traced -1 dybatpho::is int "${value}"
    fi
    if [[ "${value}" =~ ${__DYBATPHO_HELPERS_RE_NUMBER} ]]; then
      dybatpho::is number "${value}"
    else
      run_traced -1 dybatpho::is number "${value}"
    fi
  done
  assert_equal "${__DYBATPHO_VALIDATE_RE_IDENTIFIER}" "${__DYBATPHO_HELPERS_RE_IDENTIFIER}"
}

@test "the exported checks run in a shell that never sourced the library" {
  # A function handed down with `export -f` reaches the child without the
  # module's variables; a check reading one would stop under `set -u`.
  export -f dybatpho::is dybatpho::expect_ref
  local script="${BATS_TEST_TMPDIR}/detached.sh"
  {
    printf 'set -euo pipefail\n'
    printf 'dybatpho::is int 42\n'
    printf 'dybatpho::is number 1.5\n'
    printf 'name=x; dybatpho::expect_ref name\n'
    printf 'printf ok\n'
  } > "${script}"
  run_traced -0 bash "${script}"
  assert_output "ok"
}

@test "__dybatpho_helpers_sort orders through the comparator and keeps ties in place" {
  by_first_letter() { [[ "${1:0:1}" < "${2:0:1}" ]]; }
  local values=(b1 a1 c1 b2 a2 $'a\nline' b3)
  __dybatpho_helpers_sort values by_first_letter
  assert_equal "${#values[@]}" 7
  assert_equal "${values[0]} ${values[1]}" "a1 a2"
  assert_equal "${values[2]}" $'a\nline'
  assert_equal "${values[3]} ${values[4]} ${values[5]} ${values[6]}" "b1 b2 b3 c1"
}

@test "__dybatpho_helpers_sort passes extra arguments and handles short lists" {
  by_length() { if [[ "$3" == desc ]]; then ((${#1} > ${#2})); else ((${#1} < ${#2})); fi; }
  local words=(ccc a bb dddd)
  __dybatpho_helpers_sort words by_length desc
  assert_equal "${words[*]}" "dddd ccc bb a"

  local empty=() one=(x)
  __dybatpho_helpers_sort empty by_length
  assert_equal "${#empty[@]}" 0
  __dybatpho_helpers_sort one by_length
  assert_equal "${one[*]}" "x"
}

@test "__dybatpho_helpers_sort orders indexes by integer keys inline" {
  local -a keys=(30 -5 30 0 12) order=(0 1 2 3 4)
  __dybatpho_helpers_sort order @int-key keys
  assert_equal "${order[*]}" "1 3 4 0 2"
}

@test "the option reader sets flags, values and arrays, and keeps positionals" {
  local force=false mode=plain count=""
  local -a positional=() info=() extra=() options=() events=()
  __dybatpho_helpers_options_into positional info \
    '-f|--force=force -m=mode=null -c=count:number -a|--arg=extra+: -o=options+ -e=events++:' \
    '' '-*' 'unknown {option}' 'missing {option} {noun}' \
    -- one -f -m -c 3 two -a x -o -e y -- -z three
  assert_equal "${force}|${mode}|${count}" "true|null|3"
  assert_equal "${extra[*]}|${options[*]}|${events[*]}" "x|-o|-e y"
  assert_equal "${positional[*]}" "one two -z three"
  assert_equal "${info[*]}" "14 2"
}

@test "the option reader stops at the first argument in leading mode" {
  local timeout="" fast=false
  local -a info=()
  __dybatpho_helpers_options_into - info '--fast=fast --timeout=timeout:' leading,attached '--?*' \
    'unknown {option}' 'missing {option}' -- --fast --timeout=5 item --later
  assert_equal "${fast}|${timeout}|${info[0]}" "true|5|2"

  __dybatpho_helpers_options_into - info '--times=timeout:' leading,keep-dashes '' '' 'missing' -- -- cmd
  assert_equal "${info[0]}" "0"
}

@test "the option reader keeps an empty argument as a positional" {
  local force=false
  local -a positional=() info=()
  __dybatpho_helpers_options_into positional info '-f|--force=force' '' '-*' u m -- a "" -f b
  assert_equal "${force}|${#positional[@]}|${positional[1]}|${positional[2]}" "true|3||b"
  assert_equal "${info[*]}" "4 -1"
}

@test "the option reader refuses unknown options and missing values" {
  run --separate-stderr __dybatpho_helpers_options_into - - '-f=force' '' '-*' \
    'caller: unknown option: {option}' '' -- -q
  assert_failure
  assert_stderr --partial "caller: unknown option: -q"

  run --separate-stderr __dybatpho_helpers_options_into - - '-c=count:number' '' '-*' \
    '' 'caller: {option} needs a {noun}' -- -c
  assert_failure
  assert_stderr --partial "caller: -c needs a number"

  run --separate-stderr __dybatpho_helpers_options_into - - '-f=force' strict '' \
    'caller: unknown option: {option}' '' -- --
  assert_failure
  assert_stderr --partial "caller: unknown option: --"
}

@test "code evaluated by assert or the breakpoint debugger sees the caller's variables" {
  # Both evaluate the caller's code in their own scope, where their locals hid
  # the caller's variables of the same names, and the debugger read each line
  # into a global `line`.
  local condition="caller" message="caller" source_file="caller" line="caller"
  dybatpho::assert '[[ "${condition} ${message}" == "caller caller" ]]'
  local seen="${BATS_TEST_TMPDIR}/seen"
  export DYBATPHO_REPL_HISTORY_FILE="${BATS_TEST_TMPDIR}/history"
  # The debugger restores strict mode on the way out.
  dybatpho::breakpoint 2> /dev/null <<< "d"'printf "%s %s" "${source_file}" "${line}" > '"${seen}"$'\nexit\nq'
  set +eu
  assert_equal "$(cat "${seen}")" "caller caller"
  assert_equal "${line}" "caller"
}

@test "dybatpho::retry and retry_until refuse a budget that is not a number" {
  run --separate-stderr dybatpho::retry many true
  assert_failure
  assert_stderr --partial "Number of retries must be a whole number, got 'many'"
  run --separate-stderr dybatpho::retry_until 'a[$(touch "${BATS_TEST_TMPDIR}/ran")]' 0 true
  assert_failure
  assert_file_not_exist "${BATS_TEST_TMPDIR}/ran"
  # A zero-padded budget is read in base ten.
  run_traced dybatpho::retry 08 true
  assert_success
}

@test "dybatpho::retry_until refuses a delay that is not a number" {
  local delay
  for delay in two "" 1m30 -1; do
    run --separate-stderr dybatpho::retry_until 1 "${delay}" false
    assert_failure
    assert_stderr --partial "Delay must be a number of seconds, got '${delay}'"
  done
  run_traced dybatpho::retry_until 1 0.01 true
  assert_success
}

@test "dybatpho::retry refuses a delay setting that is not a whole number" {
  # These reached `local -i`, so `0.5` ended the script with a bare arithmetic
  # error and an array subscript ran the command inside it.
  DYBATPHO_RETRY_BASE_DELAY=0.5 run --separate-stderr dybatpho::retry 1 false
  assert_failure
  assert_stderr --partial "DYBATPHO_RETRY_BASE_DELAY must be a whole number of seconds, got '0.5'"
  DYBATPHO_RETRY_MAX_DELAY='a[$(touch "${BATS_TEST_TMPDIR}/ran")]' run --separate-stderr dybatpho::retry 1 false
  assert_failure
  assert_stderr --partial "DYBATPHO_RETRY_MAX_DELAY must be a whole number of seconds"
  assert_file_not_exist "${BATS_TEST_TMPDIR}/ran"
  # A zero-padded delay is read in base ten.
  local sleep_args_file="${BATS_TEST_TMPDIR}/sleep-args"
  count=0
  stub_repeated sleep ": echo \"\$*\" >> ${sleep_args_file}"
  DYBATPHO_RETRY_BASE_DELAY=08 DYBATPHO_RETRY_MAX_DELAY=09 run_traced dybatpho::retry 2 _test_retry
  unstub sleep
  assert_success
  assert_equal "$(tr '\n' ' ' < "${sleep_args_file}")" '8 9 '
}

@test "dybatpho::is command and function print nothing, whatever the answer" {
  run_traced dybatpho::is function dybatpho::is
  assert_success
  refute_output
  run_traced dybatpho::is function no_such_function_here
  assert_failure
  refute_output
}

@test "dybatpho::require loads the semver module on demand for a version range" {
  # `semver` is a soft dependency of the core: a script that loaded nothing
  # else still has its range checked rather than stopped.
  local script="${BATS_TEST_TMPDIR}/narrow.sh"
  {
    printf '%s\n' 'while read -r __fn; do unset -f "${__fn}"; done < <(compgen -A function "dybatpho::" || true)'
    printf '. %q\n' "${DYBATPHO_DIR}/init.sh"
    printf '%s\n' 'dybatpho::module_loaded semver || echo "semver not loaded"'
    printf '%s\n' 'dybatpho::require bash ">=4.3" && echo "bash is new enough"'
    printf '%s\n' 'dybatpho::module_loaded semver && echo "semver loaded on demand"'
  } > "${script}"
  run env -u DYBATPHO_MODULES -u DYBATPHO_LOADED_MODULES bash "${script}"
  assert_success
  assert_line --index 0 "semver not loaded"
  assert_line --index 1 "bash is new enough"
  assert_line --index 2 "semver loaded on demand"
}

@test "__dybatpho_helpers_load_soft loads a registered module that is not loaded" {
  # Forget `lock` in this shell, so the call has something to load. Its
  # read-only constants survive, which is what re-sourcing has to tolerate.
  local saved="${DYBATPHO_LOADED_MODULES}"
  DYBATPHO_LOADED_MODULES=" ${DYBATPHO_LOADED_MODULES} "
  DYBATPHO_LOADED_MODULES="${DYBATPHO_LOADED_MODULES/ lock / }"
  unset -f __dybatpho_lock_try
  run_traced -0 __dybatpho_helpers_load_soft lock __dybatpho_lock_try caller
  declare -F __dybatpho_lock_try > /dev/null
  assert_regex " ${DYBATPHO_LOADED_MODULES} " " lock "
  DYBATPHO_LOADED_MODULES="${saved}"
}

@test "__dybatpho_helpers_load_soft answers no for a module it cannot provide" {
  run_traced -1 __dybatpho_helpers_load_soft nosuch __dybatpho_nosuch_marker caller
  # Loaded, yet the marker is not there: a wrong marker is not papered over.
  run_traced -1 __dybatpho_helpers_load_soft json __dybatpho_json_no_such_marker caller
}

@test "__dybatpho_helpers_need_module names the caller and the module it could not load" {
  run -1 __dybatpho_helpers_need_module nosuch __dybatpho_nosuch_marker my_caller
  assert_output --partial "my_caller needs the nosuch module, load it with: dybatpho::load nosuch"
  run -1 __dybatpho_helpers_need_module json __dybatpho_json_no_such_marker my_caller
  assert_output --partial "my_caller needs the json module, loading it on demand failed"
  run -4 __dybatpho_helpers_need_module json __dybatpho_json_no_such_marker my_caller 4
}

@test "a soft dependency whose file is missing stops with a clear error" {
  # A copy of the library that lost `src/json.sh`: `csv` still loads, and the
  # first conversion stops naming both the module and the missing file.
  local copy="${BATS_TEST_TMPDIR}/lib"
  mkdir -p "${copy}"
  cp -R "${DYBATPHO_DIR}/init.sh" "${DYBATPHO_DIR}/VERSION" "${DYBATPHO_DIR}/src" "${copy}/"
  rm "${copy}/src/json.sh"
  local script="${BATS_TEST_TMPDIR}/broken.sh"
  {
    printf '%s\n' 'while read -r __fn; do unset -f "${__fn}"; done < <(compgen -A function "dybatpho::" || true)'
    printf '. %q --modules csv\n' "${copy}/init.sh"
    printf '%s\n' 'echo "csv loaded"'
    printf '%s\n' "dybatpho::csv_to_json \$'a\\n1'"
  } > "${script}"
  run env -u DYBATPHO_MODULES -u DYBATPHO_LOADED_MODULES -u DYBATPHO_DIR bash "${script}"
  assert_failure
  assert_line --index 0 "csv loaded"
  assert_output --partial "module 'json' is registered but"
  assert_output --partial "dybatpho::csv_to_json needs the json module, loading it on demand failed"
}

@test "__dybatpho_helpers_sort orders indexes by string keys in byte order" {
  local -a keys=(beta Alpha alpha "" beta) order=(0 1 2 3 4)
  __dybatpho_helpers_sort order @bytes-key keys
  assert_equal "${order[*]}" "3 1 2 0 4"
}

@test "a module loaded on demand is exported again once the script opted in" {
  # A child process loads what this shell has loaded, so a module that came in
  # on demand has to reach the exported set as well.
  local __dybatpho_export_enabled=true
  DYBATPHO_EXPORT_MODULES=""
  # The module is loaded already, so the load succeeds; the marker is missing,
  # which is what the answer reports.
  run_traced -1 __dybatpho_helpers_load_soft semver __dybatpho_semver_no_such_marker my_caller
  assert_equal "${BASH_ENV}" "${DYBATPHO_DIR}/init.sh"
  assert_equal "${DYBATPHO_EXPORT_MODULES}" "${DYBATPHO_LOADED_MODULES}"
}

@test "a bundle without the module loader is pointed at --with-soft-deps" {
  # A bundle carries no module loader, so nothing can be loaded on demand.
  unset -f __dybatpho_load_module
  run -1 __dybatpho_helpers_need_module json __dybatpho_json_no_such_marker my_caller
  assert_output --partial "my_caller needs the json module, this bundle does not carry it"
  assert_output --partial "scripts/bundle.sh --with-soft-deps"
}

@test "__dybatpho_helpers_public_caller_into names the nearest public function" {
  local who=""
  __helper() { __dybatpho_helpers_public_caller_into who; }
  __inner() { __helper; }
  dybatpho::outer_for_test() { __inner; }
  dybatpho::outer_for_test
  assert_equal "${who}" "dybatpho::outer_for_test"
  # With no public frame above, the helper's caller is reported.
  __inner
  assert_equal "${who}" "__inner"
}

@test "__dybatpho_helpers_ipv4_octets splits an address and rejects a bad one" {
  local -a octets=()
  __dybatpho_helpers_ipv4_octets 192.168.0.10 octets
  assert_equal "${octets[*]}" "192 168 0 10"
  __dybatpho_helpers_ipv4_octets 10.0.0.1 -
  run_traced -1 __dybatpho_helpers_ipv4_octets 10.0.0 -
  run_traced -1 __dybatpho_helpers_ipv4_octets 10.01.0.1 -
  run_traced -1 __dybatpho_helpers_ipv4_octets 10.0.0.256 -
}

@test "__dybatpho_helpers_ipv6_groups writes out every form of an address" {
  local -a groups=()
  __dybatpho_helpers_ipv6_groups 2001:db8:0:0:0:0:0:1 groups
  assert_equal "${groups[*]}" "8193 3512 0 0 0 0 0 1"
  __dybatpho_helpers_ipv6_groups 2001:db8::1 groups
  assert_equal "${groups[*]}" "8193 3512 0 0 0 0 0 1"
  __dybatpho_helpers_ipv6_groups :: groups
  assert_equal "${groups[*]}" "0 0 0 0 0 0 0 0"
  # A dotted tail after `::`, and one ending an address written in full.
  __dybatpho_helpers_ipv6_groups ::ffff:192.0.2.1 groups
  assert_equal "${groups[*]}" "0 0 0 0 0 65535 49152 513"
  __dybatpho_helpers_ipv6_groups 0:0:0:0:0:ffff:192.0.2.1 groups
  assert_equal "${groups[*]}" "0 0 0 0 0 65535 49152 513"
}

@test "__dybatpho_helpers_ipv6_groups rejects what is not an IPv6 address" {
  local bad
  for bad in fe80::1%eth0 192.0.2.1 1:2:3:4:5:6:7:8: :1:2:3:4:5:6:7:8 1::2::3 \
    ::ffff:192.0.2.256 1:2:3:4:5:6:1.2.3.999 12345::1 1::xyz 1:2:3:4:5:6:7:8::9 1:2:3; do
    run_traced -1 __dybatpho_helpers_ipv6_groups "${bad}" -
  done
}

@test "__dybatpho_helpers_ipv6_groups refuses a dotted part that is not the last" {
  # The embedded IPv4 is the last 32 bits; a `::` after it used to be accepted.
  local bad
  for bad in 1.2.3.4:: 1:2:1.2.3.4:: 1.2.3.4::1; do
    run_traced -1 __dybatpho_helpers_ipv6_groups "${bad}" -
  done
  __dybatpho_helpers_ipv6_groups ::1.2.3.4 -
}

@test "__dybatpho_helpers_parse_cidr splits a block and checks its prefix length" {
  local address prefix version
  __dybatpho_helpers_parse_cidr 10.0.0.0/8 address prefix version
  assert_equal "${address}|${prefix}|${version}" "10.0.0.0|8|4"
  __dybatpho_helpers_parse_cidr 2001:db8::/32 address prefix version
  assert_equal "${address}|${prefix}|${version}" "2001:db8::|32|6"
  __dybatpho_helpers_parse_cidr 0.0.0.0/0 - - -
  local bad
  for bad in 10.0.0.0 10.0.0.0/x 10.0.0.0/08 nothing/8 10.0.0.0/33 ::/129; do
    run_traced -1 __dybatpho_helpers_parse_cidr "${bad}" - - -
  done
}

@test "dybatpho::describe names a function defined outside the library by its file" {
  local file="${BATS_TEST_TMPDIR}/own.sh"
  printf '%s\n' '# Says hello.' 'function dybatpho::own_hello { :; }' > "${file}"
  # shellcheck source=/dev/null
  . "${file}"
  run_traced -0 dybatpho::describe own_hello
  assert_line --index 0 "dybatpho::own_hello  (${file}:2)"
  assert_line --index 2 "Says hello."
}

@test "the option reader names an unknown option holding an ampersand as given" {
  # Bash 5.2 reads an unquoted `&` in a replacement as the matched text, so
  # the message said `-a{option}b` for the option `-a&b`.
  run --separate-stderr __dybatpho_helpers_options_into - - '-f=force' '' '-*' \
    'caller: unknown option: {option}' '' -- '-a&b'
  assert_failure
  assert_stderr --partial "caller: unknown option: -a&b"
}

@test "dybatpho::has_version answers for a command alone, with no range" {
  require_fake_tool faketool "faketool 1.7.1"
  run_traced -0 dybatpho::has_version faketool
  run_traced -1 dybatpho::has_version no-such-tool-here
  assert_output ""
}

@test "dybatpho::has_version answers a range, without stopping the script" {
  require_fake_tool faketool "faketool 1.7.1"
  run_traced -0 dybatpho::has_version 'faketool>=1.6'
  run_traced -0 dybatpho::has_version 'faketool^1'
  run_traced -1 dybatpho::has_version 'faketool>=2'
  assert_output ""
}

@test "dybatpho::has_version takes alternatives separated by |, as the doctor registry does" {
  require_fake_tool faketool "faketool 1.7.1"
  run_traced -0 dybatpho::has_version 'no-such-tool-here|faketool>=1.6'
  run_traced -1 dybatpho::has_version 'no-such-tool-here|faketool>=2'
}

@test "dybatpho::has_version reads a glob character in a range as text, whatever the shell options" {
  require_fake_tool faketool "faketool 5.2.1"
  shopt -s nullglob
  run_traced -0 dybatpho::has_version 'faketool>=5.*'
  shopt -u nullglob
  shopt -s failglob
  run_traced -0 dybatpho::has_version 'no-such-tool-here|faketool>=5.*'
  shopt -u failglob
}

@test "dybatpho::has_version counts a version it cannot read as not satisfying a range" {
  require_fake_tool faketool ""
  run_traced -0 dybatpho::has_version faketool
  run_traced -1 dybatpho::has_version 'faketool>=1'
}
