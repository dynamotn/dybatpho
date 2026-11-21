setup() {
  load test_helper
}

@test "dybatpho::show_file cat content file" {
  local temp_file="${BATS_TEST_TMPDIR}/file_has_content"
  local content="Toi la ai day la dau"
  echo "${content}" >> "${temp_file}"
  alias bat="cat -n"
  # Called directly first, then through `run` to assert what it printed.
  dybatpho::show_file "${temp_file}"
  # show_file writes to stderr, so the capturing form of `run` is required here.
  run dybatpho::show_file "${temp_file}"
  assert_success
  assert_output --partial "${content}"
}

@test "dybatpho::show_file hands the file to bat when it is installed" {
  local shown="${BATS_TEST_TMPDIR}/shown"
  : > "${shown}"
  dybatpho::mock_command_script bat 'printf "bat:%s\n" "$2"'
  run_traced -0 --separate-stderr dybatpho::show_file "${shown}"
  assert_stderr "bat:${shown}"
}

@test "dybatpho::show_file with non-existent file" {
  run_traced --separate-stderr dybatpho::show_file "/non/existent/file.txt"
  assert_failure
}

@test "dybatpho::path_dirname returns directory component" {
  assert_equal "$(dybatpho::path_dirname "/tmp/demo/file.txt")" "/tmp/demo"
}

@test "dybatpho::path_dirname handles root and relative file" {
  assert_equal "$(dybatpho::path_dirname "/")" "/"

  assert_equal "$(dybatpho::path_dirname "file.txt")" "."
}

@test "dybatpho::path_basename returns basename component" {
  assert_equal "$(dybatpho::path_basename "/tmp/demo/file.txt")" "file.txt"
}

@test "dybatpho::path_basename strips suffix and trailing slash" {
  assert_equal "$(dybatpho::path_basename "/tmp/demo/archive.tar.gz/" ".gz")" "archive.tar"
}

@test "dybatpho::path_extname returns final extension" {
  assert_equal "$(dybatpho::path_extname "/tmp/demo/archive.tar.gz")" ".gz"
}

@test "dybatpho::path_extname handles hidden file and extensionless file" {
  assert_equal "$(dybatpho::path_extname ".bashrc")" ""

  assert_equal "$(dybatpho::path_extname ".config.json")" ".json"

  assert_equal "$(dybatpho::path_extname "README")" ""
}

@test "dybatpho::path_stem strips final extension only" {
  assert_equal "$(dybatpho::path_stem "/tmp/demo/archive.tar.gz")" "archive.tar"
}

@test "dybatpho::path_stem keeps hidden file unchanged" {
  assert_equal "$(dybatpho::path_stem ".bashrc")" ".bashrc"

  assert_equal "$(dybatpho::path_stem ".config.json")" ".config"
}

@test "dybatpho::path_join joins relative and absolute segments cleanly" {
  assert_equal "$(dybatpho::path_join "/tmp/" "/demo/" "archive.tar.gz")" "/tmp/demo/archive.tar.gz"

  assert_equal "$(dybatpho::path_join "var" "log" "dybatpho")" "var/log/dybatpho"
}

@test "dybatpho::path_join ignores empty segments and preserves root" {
  assert_equal "$(dybatpho::path_join "" "/" "" "tmp" "" "cache/")" "/tmp/cache"

  assert_equal "$(dybatpho::path_join "/" "" "")" "/"
}

@test "dybatpho::path_normalize resolves dots and duplicate separators" {
  assert_equal "$(dybatpho::path_normalize "/tmp//demo/./cache/../data.json")" "/tmp/demo/data.json"

  assert_equal "$(dybatpho::path_normalize "var//log/../tmp/./app/")" "var/tmp/app"
}

@test "dybatpho::path_normalize preserves relative parent traversal and clamps root" {
  assert_equal "$(dybatpho::path_normalize "../../foo/../bar")" "../../bar"

  assert_equal "$(dybatpho::path_normalize "/../../tmp")" "/tmp"

  assert_equal "$(dybatpho::path_normalize "")" "."
}

@test "dybatpho::path_is_abs and dybatpho::path_has_ext inspect paths" {
  dybatpho::path_is_abs "/tmp/demo"
  run_traced ! dybatpho::path_is_abs "tmp/demo"
  dybatpho::path_has_ext "archive.tar.gz"
  dybatpho::path_has_ext "archive.tar.gz" ".gz"
  run_traced ! dybatpho::path_has_ext "archive.tar.gz" "zip"
  run_traced ! dybatpho::path_has_ext "plainfile"

  run_traced dybatpho::path_is_abs "tmp/demo"
  assert_failure

  run_traced dybatpho::path_has_ext "archive.tar.gz" "zip"
  assert_failure
}

@test "dybatpho::path_change_ext rewrites and removes final extensions" {
  assert_equal "$(dybatpho::path_change_ext "/tmp/demo/archive.tar.gz" ".zip")" "/tmp/demo/archive.tar.zip"

  assert_equal "$(dybatpho::path_change_ext "README.md" "")" "README"
}

@test "dybatpho::path_resolve follows every link and applies .. after it" {
  local base real
  base="$(cd "${BATS_TEST_TMPDIR}" && pwd -P)"
  mkdir -p "${base}/a/b" "${base}/c/d"
  printf 'x\n' > "${base}/c/d/file"
  ln -s ../c/d "${base}/a/link"
  dybatpho::path_resolve real "${base}/a/link/file"
  assert_equal "${real}" "${base}/c/d/file"
  # `link/..` is the parent of where the link leads, not `a`.
  dybatpho::path_resolve real "${base}/a/link/.."
  assert_equal "${real}" "${base}/c"
  ln -s "${base}/a/link" "${base}/chain"
  dybatpho::path_resolve real "${base}/chain/file"
  assert_equal "${real}" "${base}/c/d/file"
  (
    cd "${base}/a"
    dybatpho::path_resolve real "link/./file"
    assert_equal "${real}" "${base}/c/d/file"
  )
  run_traced -1 dybatpho::path_resolve real "${base}/a/missing/file"
  dybatpho::path_resolve --missing-ok real "${base}/a/link/new/../other"
  assert_equal "${real}" "${base}/c/d/other"
}

@test "dybatpho::path_resolve answers 1 for what the kernel cannot resolve, and refuses a bad call" {
  local base real
  base="$(cd "${BATS_TEST_TMPDIR}" && pwd -P)"
  ln -s loop2 "${base}/loop1"
  ln -s loop1 "${base}/loop2"
  run_traced -1 dybatpho::path_resolve real "${base}/loop1/x"
  run_traced -1 dybatpho::path_resolve --missing-ok real "${base}/loop1/x"
  printf 'x\n' > "${base}/file"
  mkdir "${base}/safe"
  run_traced -1 dybatpho::path_resolve real "${base}/file/../safe"
  run_traced -1 dybatpho::path_resolve --missing-ok real "${base}/file/new"
  run -1 dybatpho::path_resolve real ""
  run -1 dybatpho::path_resolve __dybatpho_real "${base}"
}

@test "dybatpho::path_is_inside judges the physical path, on a separator boundary" {
  local base
  base="$(cd "${BATS_TEST_TMPDIR}" && pwd -P)"
  mkdir -p "${base}/root/sub" "${base}/root-evil" "${base}/outside"
  ln -s "${base}/outside" "${base}/root/escape"
  ln -s "${base}/root" "${base}/rootlink"
  run_traced -0 dybatpho::path_is_inside "${base}/root/sub/file" "${base}/root"
  run_traced -0 dybatpho::path_is_inside "${base}/root/new/dir/file" "${base}/root"
  run_traced -0 dybatpho::path_is_inside "${base}/root" "${base}/root"
  run_traced -1 dybatpho::path_is_inside --strict "${base}/root" "${base}/root"
  run_traced -1 dybatpho::path_is_inside "${base}/root/escape/file" "${base}/root"
  run_traced -1 dybatpho::path_is_inside "${base}/root/sub/../../outside" "${base}/root"
  run_traced -1 dybatpho::path_is_inside "${base}/root-evil/file" "${base}/root"
  run_traced -0 dybatpho::path_is_inside "${base}/root/sub" "${base}/rootlink"
  run_traced -1 dybatpho::path_is_inside "${base}/root/sub" "${base}/missing-root"
  run_traced -0 dybatpho::path_is_inside "${base}/anything" /
  run -1 dybatpho::path_is_inside "" "${base}/root"
}

@test "dybatpho::path_is_inside is not fooled by a link target ending in a newline" {
  # `$(readlink ...)` dropped the newline, so `link` was followed to `safe`,
  # inside the root, while the kernel follows it to `safe<newline>`, outside.
  local base
  base="$(cd "${BATS_TEST_TMPDIR}" && pwd -P)"
  mkdir -p "${base}/root/safe" "${base}/outside"
  ln -s "${base}/outside" "${base}/root/safe"$'\n'
  ln -s "safe"$'\n' "${base}/root/link"
  run_traced -1 dybatpho::path_is_inside "${base}/root/link/pwn" "${base}/root"
  local real
  dybatpho::path_resolve real "${base}/root/link"
  assert_equal "${real}" "${base}/outside"
}

@test "dybatpho::path_is_inside checks links again after a missing part and .." {
  # Once a part was missing, every later part was joined as text, so `..`
  # stepped back on disk and a link out of the root went unfollowed.
  local base
  base="$(cd "${BATS_TEST_TMPDIR}" && pwd -P)"
  mkdir -p "${base}/root" "${base}/outside"
  ln -s "${base}/outside" "${base}/root/escape"
  run_traced -1 dybatpho::path_is_inside "${base}/root/missing/../escape/pwn" "${base}/root"
  run_traced -0 dybatpho::path_is_inside "${base}/root/missing/../new/file" "${base}/root"
}

@test "dybatpho::path_is_inside refuses a path through a directory it cannot search" {
  # In a directory it cannot search, `-e` and `-L` both fail, and the part read
  # as missing let a link below it go unchecked: once the directory opens up,
  # or for a more privileged writer, the path leads out of the root.
  [[ "$(id -u)" != 0 ]] || skip "root searches every directory"
  local base
  base="$(cd "${BATS_TEST_TMPDIR}" && pwd -P)"
  mkdir -p "${base}/root/locked" "${base}/outside"
  ln -s "${base}/outside" "${base}/root/locked/escape"
  chmod 000 "${base}/root/locked"
  local status_code=0
  dybatpho::path_is_inside "${base}/root/locked/escape/x" "${base}/root" || status_code=$?
  chmod 755 "${base}/root/locked"
  assert_equal "${status_code}" 1
}

@test "dybatpho::path_resolve refuses a file followed by a slash" {
  local base real
  base="$(cd "${BATS_TEST_TMPDIR}" && pwd -P)"
  printf 'x\n' > "${base}/file"
  run_traced -1 dybatpho::path_resolve real "${base}/file/"
  dybatpho::path_resolve real "${base}/file"
  assert_equal "${real}" "${base}/file"
}

@test "dybatpho::path_is_inside refuses a path through an empty link target" {
  local base
  base="$(cd "${BATS_TEST_TMPDIR}" && pwd -P)"
  mkdir -p "${base}/root"
  # Linux refuses to create an empty link; macOS and BSD allow one.
  ln -s "" "${base}/root/empty" 2> /dev/null || skip "this system cannot create an empty symbolic link"
  run_traced -1 dybatpho::path_is_inside "${base}/root/empty/x" "${base}/root"
}

@test "dybatpho::path_relative computes textual relative paths" {
  assert_equal "$(dybatpho::path_relative "/tmp/demo/cache/data.json" "/tmp/demo")" "cache/data.json"

  assert_equal "$(dybatpho::path_relative "/tmp/demo/cache" "/tmp/demo/cache")" "."

  assert_equal "$(dybatpho::path_relative "src/lib/file.sh" "src/test")" "../lib/file.sh"
}

@test "dybatpho::create_temp with empty variable name" {
  run_traced ! dybatpho::create_temp "" ".txt"
  run_traced dybatpho::create_temp "" ".txt"
  assert_failure
  refute_output
}

@test "dybatpho::create_temp with undefined variable name" {
  run_traced dybatpho::create_temp temp_file ".txt"
  assert_success
  refute_output
}

@test "dybatpho::create_temp create temp file" {
  _create() {
    local temp_file
    dybatpho::create_temp temp_file ".txt"
    [[ -f ${temp_file} ]] && [[ -n "${temp_file}" ]]
  }
  run_traced _create
  assert_success
  refute_output
}

@test "dybatpho::create_temp fills a caller variable named like its locals" {
  # The path is returned through a name the caller chose, so a caller variable
  # sharing a name with one of the function's own locals must still be filled.
  local name path_var extension parent_folder pid temp_path prefix
  for name in path_var extension parent_folder pid temp_path prefix; do
    printf -v "${name}" '%s' ""
    dybatpho::create_temp "${name}" ".txt"
    [[ -n "${!name}" && -f "${!name}" ]] || {
      printf 'create_temp left %s empty\n' "${name}" >&2
      return 1
    }
  done

  dybatpho::create_temp_dir path_var
  assert_dir_exist "${path_var}"
}

@test "dybatpho::create_temp create temp folder" {
  _create() {
    local temp_folder
    dybatpho::create_temp temp_folder "${1:-}"
    [[ -d ${temp_folder} ]] && [[ -n "${temp_folder}" ]]
  }
  run_traced _create "/"
  assert_success
  refute_output

  run_traced _create ""
  assert_success
  refute_output
}

@test "dybatpho::create_temp create file with prefix" {
  _create() {
    local temp_file
    dybatpho::create_temp temp_file ".sh" "prefix1"
    [[ -f ${temp_file} ]] && [[ -n "${temp_file}" ]] && [[ ${temp_file} =~ .*prefix1.* ]]
  }
  run_traced _create
  assert_success
  refute_output
}

@test "dybatpho::create_temp stays safe on the path taken without mktemp" {
  # Without `mktemp` the name used to be the prefix and the pid, and the file
  # was created with `touch`. Both halves were wrong: the name is guessable,
  # and `touch` follows a symbolic link someone else planted at it, so a write
  # meant for a temporary file landed on the link's target instead.
  local sandbox="${BATS_TEST_TMPDIR}/no-mktemp"
  local tools="${sandbox}/bin"
  mkdir -p "${tools}"
  local tool source
  for tool in cat chmod date find grep ln mkdir rm sed stat touch tr wc; do
    source="$(command -v "${tool}" 2> /dev/null)" || continue
    ln -s "${source}" "${tools}/${tool}"
  done

  local victim="${sandbox}/victim"
  printf 'untouched\n' > "${victim}"
  ln -s "${victim}" "${sandbox}/dybatpho_probe_${BASHPID}.txt"

  local first second directory
  local saved_path="${PATH}"
  PATH="${tools}"
  hash -r
  dybatpho::create_temp first ".txt" probe "${sandbox}"
  dybatpho::create_temp second ".txt" probe "${sandbox}"
  dybatpho::create_temp directory "" probe "${sandbox}"
  PATH="${saved_path}"
  hash -r

  assert_equal "$(cat "${victim}")" "untouched"
  [[ -f "${first}" && ! -L "${first}" ]]
  [[ -d "${directory}" ]]
  # Two calls in the same process must not land on the same name.
  refute_equal() { [[ "$1" != "$2" ]]; }
  refute_equal "${first}" "${second}"
  assert_equal "$(stat -c '%a' "${first}" 2> /dev/null \
    || stat -f '%Lp' "${first}")" "600"
}

@test "dybatpho::create_temp refuses a directory planted at the extended name" {
  # The file is renamed onto its name with the extension, and a plain `mv`
  # onto a link to a directory moves it inside; the link was handed back.
  local sandbox="${BATS_TEST_TMPDIR}/planted" elsewhere="${BATS_TEST_TMPDIR}/elsewhere"
  mkdir -p "${sandbox}" "${elsewhere}"
  _create() {
    mv() {
      ln -s "${elsewhere}" "${*: -1}"
      command mv "$@"
    }
    local path
    dybatpho::create_temp path ".txt" probe "${sandbox}"
    printf '%s\n' "${path}"
  }
  # `run`, not `run_traced`: the refusal stops the shell it runs in.
  run --separate-stderr _create
  assert_failure
  assert_stderr --partial "Something else took"
}

@test "dybatpho::create_temp create temp file in not existed folder" {
  _create() {
    local temp_file
    dybatpho::create_temp temp_file ".txt" "" "/not-existed-folder"
    [[ -f ${temp_file} ]] && [[ -n "${temp_file}" ]]
  }
  run --separate-stderr _create
  assert_failure
  refute_output
  assert_stderr --partial "is not existed"
}

@test "dybatpho::create_temp create temp file in existed folder, different with TMPDIR" {
  _create() {
    local temp_file
    dybatpho::create_temp temp_file ".txt" "" "${BATS_TEST_TMPDIR}"
    [[ -f ${temp_file} ]] && [[ -n "${temp_file}" ]]
  }
  run_traced _create
  assert_success
  refute_output
}

@test "dybatpho::create_temp uses TMPDIR by default" {
  _create() {
    local temp_file
    export TMPDIR="${BATS_TEST_TMPDIR}"
    dybatpho::create_temp temp_file ".txt"
    [[ -f ${temp_file} ]] && [[ ${temp_file} == "${BATS_TEST_TMPDIR}"/* ]]
  }
  run_traced _create
  assert_success
  refute_output
}

@test "dybatpho::create_temp with different extensions" {
  _create() {
    local temp_file1 temp_file2
    dybatpho::create_temp temp_file1 ".json"
    dybatpho::create_temp temp_file2 ".yaml"
    [[ -f ${temp_file1} ]] && [[ ${temp_file1} =~ .*\.json$ ]] \
      && [[ -f ${temp_file2} ]] && [[ ${temp_file2} =~ .*\.yaml$ ]]
  }
  run_traced _create
  assert_success
  refute_output
}

@test "dybatpho::create_temp sanitizes extension suffix" {
  _create() {
    local temp_file
    dybatpho::create_temp temp_file ".txt/../../ignored"
    [[ -f ${temp_file} ]] && [[ ${temp_file} =~ \.txt$ ]] && [[ ${temp_file} != *ignored* ]]
  }
  run_traced _create
  assert_success
  refute_output
}

@test "dybatpho::create_temp cleans up temp files and folders on shell exit" {
  local cleanup_script="${BATS_TEST_TMPDIR}/cleanup-check.sh"
  local temp_path_file="${BATS_TEST_TMPDIR}/created-path.txt"
  cat > "${cleanup_script}" << EOF
#!/usr/bin/env bash
set -euo pipefail
. "${BATS_TEST_DIRNAME}/../init.sh"
dybatpho::register_common_handlers
temp_file=""
temp_dir=""
dybatpho::create_temp temp_file ".txt"
  dybatpho::create_temp temp_dir "/"
  printf '%s\n%s\n' "\${temp_file}" "\${temp_dir}" > "${temp_path_file}"
EOF
  chmod +x "${cleanup_script}"
  env -i PATH="${PATH}" HOME="${HOME}" TMPDIR="${BATS_TEST_TMPDIR}" bash "${cleanup_script}"
  local created_file created_dir
  mapfile -t created_paths < "${temp_path_file}"
  created_file="${created_paths[0]}"
  created_dir="${created_paths[1]}"
  [[ ! -e "${created_file}" ]]
  [[ ! -e "${created_dir}" ]]
}

@test "path helpers handle trailing slashes, roots, and dotted names" {
  assert_equal "$(dybatpho::path_dirname "/tmp/demo/")" "/tmp"
  assert_equal "$(dybatpho::path_basename "/")" "/"
  assert_equal "$(dybatpho::path_basename "/tmp/demo/")" "demo"
  assert_equal "$(dybatpho::path_extname "archive.")" ""
  assert_equal "$(dybatpho::path_extname "/")" ""
  assert_equal "$(dybatpho::path_extname ".bashrc")" ""
  assert_equal "$(dybatpho::path_extname "plain")" ""
}

@test "dybatpho::path_normalize resolves to the current directory" {
  assert_equal "$(dybatpho::path_normalize "demo/..")" "."
  assert_equal "$(dybatpho::path_normalize "demo/../var/log")" "var/log"
}

@test "dybatpho::path_change_ext accepts an extension without a leading dot" {
  assert_equal "$(dybatpho::path_change_ext "notes.txt" "md")" "notes.md"
}

@test "dybatpho::path_relative handles mixed roots and identical paths" {
  assert_equal "$(dybatpho::path_relative "/var/log" "relative/base")" "/var/log"
  assert_equal "$(dybatpho::path_relative "/var/log" "/var/log")" "."
  assert_equal "$(dybatpho::path_relative "/var/log/app" "/var/cache")" "../log/app"
}

@test "dybatpho::path_relative resolves a base that climbs above the working directory" {
  # A leading `..` was counted as a directory to climb out of: `a` from `../b`
  # came out as `../../a`, and from `..` as `../a`.
  mkdir -p "${BATS_TEST_TMPDIR}/top/here"
  cd "${BATS_TEST_TMPDIR}/top/here"
  assert_equal "$(dybatpho::path_relative a ../b)" "../here/a"
  assert_equal "$(dybatpho::path_relative a ..)" "here/a"
  assert_equal "$(dybatpho::path_relative ../a ../../x)" "../top/a"
  assert_equal "$(dybatpho::path_relative ../a b)" "../../a"
  assert_equal "$(dybatpho::path_relative ../a ../b)" "../a"
}

@test "dybatpho::file_write_if_changed writes new content and leaves the same content untouched" {
  local file="${BATS_TEST_TMPDIR}/conf" before
  printf 'a=1\n' | dybatpho::file_write_if_changed "${file}"
  assert_equal "$(< "${file}")" "a=1"

  touch -t 200001010000 "${file}"
  before="$(dybatpho::file_mtime "${file}")"
  local status=0
  printf 'a=1\n' | dybatpho::file_write_if_changed "${file}" || status=$?
  assert_equal "${status}" 9
  assert_equal "$(dybatpho::file_mtime "${file}")" "${before}"

  printf 'a=2\n' | dybatpho::file_write_if_changed "${file}"
  assert_equal "$(< "${file}")" "a=2"
  local leftovers=("${BATS_TEST_TMPDIR}"/.dybatpho_staging_*)
  [[ ! -e "${leftovers[0]}" ]]
}

@test "dybatpho::file_write_if_changed creates the directory only with --mkdir" {
  local file="${BATS_TEST_TMPDIR}/new/dir/conf" script="${BATS_TEST_TMPDIR}/write.sh"
  printf '%s\n' '. "$1/init.sh"' 'printf x | dybatpho::file_write_if_changed "$2"' > "${script}"
  run -1 bash "${script}" "${DYBATPHO_DIR}" "${file}"
  assert_output --partial "Directory doesn't exist"
  printf 'x\n' | dybatpho::file_write_if_changed --mkdir "${file}"
  assert_equal "$(< "${file}")" "x"
}

@test "dybatpho::file_write_if_changed reports instead of writing in dry-run mode" {
  local file="${BATS_TEST_TMPDIR}/dry"
  printf 'x' | DYBATPHO_DRY_RUN=true dybatpho::file_write_if_changed "${file}"
  assert_file_not_exist "${file}"
}

@test "dybatpho::file_write_if_changed answers a dry run as the real run would" {
  local file="${BATS_TEST_TMPDIR}/same" missing="${BATS_TEST_TMPDIR}/nodir/f"
  printf 'x' > "${file}"
  # The same content: 9, as a real run.
  local status=0
  printf 'x' | DYBATPHO_DRY_RUN=true dybatpho::file_write_if_changed "${file}" || status=$?
  assert_equal "${status}" 9
  status=0
  printf 'y' | DYBATPHO_DRY_RUN=true dybatpho::file_write_if_changed "${file}" || status=$?
  assert_equal "${status}" 0
  assert_equal "$(cat "${file}")" x
  # A missing directory without --mkdir fails in a dry run too; with it, nothing is created.
  _write_dry() { printf x | DYBATPHO_DRY_RUN=true dybatpho::file_write_if_changed "$1"; }
  run _write_dry "${missing}"
  assert_failure
  assert_output --partial "Directory doesn't exist"
  printf 'x' | DYBATPHO_DRY_RUN=true dybatpho::file_write_if_changed --mkdir "${missing}"
  assert_file_not_exist "${BATS_TEST_TMPDIR}/nodir"
}

@test "dybatpho::file_write_if_changed writes through a symlink and refuses a directory" {
  local real="${BATS_TEST_TMPDIR}/real.conf" link="${BATS_TEST_TMPDIR}/link.conf"
  printf 'old\n' > "${real}"
  ln -s "${real}" "${link}"
  printf 'new\n' | dybatpho::file_write_if_changed "${link}"
  # The link is kept, and the file it points to holds the new content.
  [[ -L "${link}" ]]
  assert_equal "$(cat "${real}")" new
  mkdir "${BATS_TEST_TMPDIR}/adir"
  _write_x() { printf x | dybatpho::file_write_if_changed "$1"; }
  run _write_x "${BATS_TEST_TMPDIR}/adir"
  assert_failure
  assert_output --partial "Not a file"
}

@test "dybatpho::file_write_atomic writes stdin and keeps the destination mode" {
  local target="${BATS_TEST_TMPDIR}/atomic.conf"
  printf 'old\n' > "${target}"
  chmod 640 "${target}"
  printf 'new line\nsecond\n' | dybatpho::file_write_atomic "${target}"
  assert_equal "$(cat "${target}")" "$(printf 'new line\nsecond')"
  assert_equal "$(stat -c %a "${target}" 2> /dev/null || stat -f %Lp "${target}")" "640"
}

@test "dybatpho::file_write_atomic stages new contents where only the owner can read them" {
  local target="${BATS_TEST_TMPDIR}/secret.env"
  printf 'old\n' > "${target}"
  chmod 600 "${target}"
  # Report the staging file's mode while the new contents are being written.
  _producer() {
    stat -c %a "$1" 2> /dev/null || stat -f %Lp "$1"
    printf 'new\n' > "$1"
  }
  run_traced -0 __dybatpho_file_rewrite test "${target}" failed _producer
  assert_output "600"
  assert_equal "$(stat -c %a "${target}" 2> /dev/null || stat -f %Lp "${target}")" "600"
  # A new file still gets the mode the umask gives it.
  (umask 022 && printf 'x\n' | dybatpho::file_write_atomic "${BATS_TEST_TMPDIR}/fresh")
  assert_equal "$(stat -c %a "${BATS_TEST_TMPDIR}/fresh" 2> /dev/null || stat -f %Lp "${BATS_TEST_TMPDIR}/fresh")" "644"
}

@test "dybatpho::file_write_atomic replaces the file by rename, not by truncation" {
  local target="${BATS_TEST_TMPDIR}/rename.conf"
  printf 'old\n' > "${target}"
  local before after
  before="$(stat -c %i "${target}" 2> /dev/null || stat -f %i "${target}")"
  printf 'new\n' | dybatpho::file_write_atomic "${target}"
  after="$(stat -c %i "${target}" 2> /dev/null || stat -f %i "${target}")"
  refute [ "${before}" = "${after}" ]
  run_traced find "${BATS_TEST_TMPDIR}" -name '.dybatpho_staging_*'
  assert_output ""
}

@test "the file writers accept a relative path that begins with a dash" {
  # The writers carry the destination mode over with chmod and rewrite with
  # sed. Neither accepts `--` on BSD, so the path is guarded instead; a name
  # that reads as an option is what proves the guard works.
  cd "${BATS_TEST_TMPDIR}"
  printf 'old value\n' > ./-dashed.conf
  chmod 640 ./-dashed.conf

  printf 'keep me\n' | dybatpho::file_write_atomic -dashed.conf
  assert_equal "$(cat ./-dashed.conf)" "keep me"
  assert_equal "$(stat -c %a ./-dashed.conf 2> /dev/null || stat -f %Lp ./-dashed.conf)" "640"

  dybatpho::file_replace -dashed.conf "keep" "kept"
  assert_equal "$(cat ./-dashed.conf)" "kept me"
}

@test "dybatpho::file_write_atomic creates a new file and rejects a missing directory" {
  local target="${BATS_TEST_TMPDIR}/created.txt"
  printf 'fresh\n' | dybatpho::file_write_atomic "${target}"
  assert_equal "$(cat "${target}")" "fresh"
  run ! dybatpho::file_write_atomic "${BATS_TEST_TMPDIR}/missing/dir/file"
}

@test "dybatpho::file_replace substitutes every match in place" {
  local target="${BATS_TEST_TMPDIR}/replace.conf"
  printf 'debug = true\nport = 8080\ndebug = true\n' > "${target}"
  dybatpho::file_replace "${target}" '^debug = true$' 'debug = false'
  assert_equal "$(grep -c 'debug = false' "${target}")" "2"
  refute grep -q 'debug = true' "${target}"
}

@test "dybatpho::file_replace picks a delimiter that the arguments do not contain" {
  local target="${BATS_TEST_TMPDIR}/paths.conf"
  printf 'prefix=/usr/local\n' > "${target}"
  dybatpho::file_replace "${target}" '/usr/local' '/opt/tools'
  assert_equal "$(cat "${target}")" "prefix=/opt/tools"
}

@test "dybatpho::file_replace supports back references" {
  local target="${BATS_TEST_TMPDIR}/backref.conf"
  printf 'version 1.2\n' > "${target}"
  dybatpho::file_replace "${target}" 'version \([0-9.]*\)' 'v\1'
  assert_equal "$(cat "${target}")" "v1.2"
}

@test "dybatpho::file_replace leaves the file untouched when sed fails" {
  local target="${BATS_TEST_TMPDIR}/broken.conf"
  printf 'original\n' > "${target}"
  run ! dybatpho::file_replace "${target}" '[unclosed' 'x'
  assert_equal "$(cat "${target}")" "original"
  run find "${BATS_TEST_TMPDIR}" -name '.dybatpho_staging_*'
  assert_output ""
}

@test "dybatpho::file_replace rejects a missing file" {
  run ! dybatpho::file_replace "${BATS_TEST_TMPDIR}/absent" 'a' 'b'
}

@test "file_write_atomic and file_ensure_line create a missing directory only with --mkdir" {
  local atomic="${BATS_TEST_TMPDIR}/a/b/atomic.conf" line="${BATS_TEST_TMPDIR}/c/d/lines.conf"
  _write_atomic() { printf 'x\n' | dybatpho::file_write_atomic "$@"; }
  run -1 _write_atomic "${atomic}"
  assert_output --partial "Directory doesn't exist"
  run -1 dybatpho::file_ensure_line "${line}" 'export A=1'
  assert_output --partial "Directory doesn't exist"
  # A dry run reports the directory, and creates neither it nor the file.
  DYBATPHO_DRY_RUN=true _write_atomic --mkdir "${atomic}"
  DYBATPHO_DRY_RUN=true dybatpho::file_ensure_line --mkdir "${line}" 'export A=1'
  assert_file_not_exist "${BATS_TEST_TMPDIR}/a"
  assert_file_not_exist "${BATS_TEST_TMPDIR}/c"
  _write_atomic --mkdir "${atomic}"
  assert_equal "$(cat "${atomic}")" x
  dybatpho::file_ensure_line --mkdir "${line}" 'export A=1'
  assert_equal "$(cat "${line}")" 'export A=1'
}

@test "dybatpho::file_ensure_line appends once and stays idempotent" {
  local target="${BATS_TEST_TMPDIR}/rc"
  printf 'first\n' > "${target}"
  dybatpho::file_ensure_line "${target}" 'export EDITOR=nvim'
  dybatpho::file_ensure_line "${target}" 'export EDITOR=nvim'
  assert_equal "$(grep -cxF 'export EDITOR=nvim' "${target}")" "1"
  assert_equal "$(head -1 "${target}")" "first"
}

@test "dybatpho::file_ensure_line matches whole lines only" {
  local target="${BATS_TEST_TMPDIR}/whole"
  printf 'export EDITOR=nvim --extra\n' > "${target}"
  dybatpho::file_ensure_line "${target}" 'export EDITOR=nvim'
  assert_equal "$(wc -l < "${target}" | tr -d ' ')" "2"
}

@test "dybatpho::file_ensure_line keeps a missing final newline from joining lines" {
  local target="${BATS_TEST_TMPDIR}/nonewline"
  printf 'no trailing newline' > "${target}"
  dybatpho::file_ensure_line "${target}" 'appended'
  assert_equal "$(sed -n '1p' "${target}")" "no trailing newline"
  assert_equal "$(sed -n '2p' "${target}")" "appended"
}

@test "dybatpho::file_ensure_line creates the file and rejects a missing directory" {
  local target="${BATS_TEST_TMPDIR}/made.rc"
  dybatpho::file_ensure_line "${target}" 'only line'
  assert_equal "$(cat "${target}")" "only line"
  run ! dybatpho::file_ensure_line "${BATS_TEST_TMPDIR}/missing/dir/rc" 'x'
}

@test "dybatpho::file_remove_line removes every occurrence and stays idempotent" {
  local target="${BATS_TEST_TMPDIR}/remove"
  printf 'keep\ndrop\nkeep2\ndrop\n' > "${target}"
  dybatpho::file_remove_line "${target}" 'drop'
  dybatpho::file_remove_line "${target}" 'drop'
  assert_equal "$(cat "${target}")" "$(printf 'keep\nkeep2')"
}

@test "dybatpho::file_remove_line accepts emptying the file and a missing file" {
  local target="${BATS_TEST_TMPDIR}/only"
  printf 'only\n' > "${target}"
  dybatpho::file_remove_line "${target}" 'only'
  assert_equal "$(dybatpho::file_size "${target}")" "0"
  dybatpho::file_remove_line "${BATS_TEST_TMPDIR}/never-existed" 'x'
}

@test "dybatpho::file_hash matches the reference checksum for each algorithm" {
  local target="${BATS_TEST_TMPDIR}/payload"
  printf 'hello\n' > "${target}"
  # Checksums of "hello\n", so the assertion does not merely re-run the code.
  assert_equal "$(dybatpho::file_hash "${target}")" \
    "5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
  assert_equal "$(dybatpho::file_hash "${target}" md5)" "b1946ac92492d2347c6235b4d2611184"
  assert_equal "$(dybatpho::file_hash "${target}" sha1)" \
    "f572d396fae9206628714fb2ce00f72e94f2258f"
  local sha512
  sha512="$(dybatpho::file_hash "${target}" sha512)"
  assert_equal "${#sha512}" "128"
}

@test "dybatpho::file_hashes gives each file the checksum file_hash gives it, in one process per batch" {
  local dir="${BATS_TEST_TMPDIR}/many" name algorithm
  mkdir -p "${dir}"
  local -a names=("plain" "with space" "-dash" $'new\nline' 'back\slash')
  for name in "${names[@]}"; do
    printf '%s\n' "${name}" > "${dir}/${name}"
  done
  local -A sums=()
  for algorithm in md5 sha1 sha256 sha512; do
    (
      cd "${dir}" || exit 1
      dybatpho::file_hashes sums --algorithm "${algorithm}" -- "${names[@]}"
      assert_equal "${#sums[@]}" "${#names[@]}"
      for name in "${names[@]}"; do
        assert_equal "${sums[${name}]}" "$(dybatpho::file_hash "${name}" "${algorithm}")"
      done
    )
  done
  # Past one batch of 256: every file still gets its own checksum.
  local -a lots=()
  for ((i = 0; i < 300; i++)); do
    printf '%s\n' "${i}" > "${dir}/n${i}"
    lots+=("${dir}/n${i}")
  done
  dybatpho::file_hashes sums -- "${lots[@]}"
  assert_equal "${#sums[@]}" 300
  local first="${dir}/n0" last="${dir}/n299"
  assert_equal "${sums[${last}]}" "$(dybatpho::file_hash "${last}")"
  assert_equal "${sums[${first}]}" "$(dybatpho::file_hash "${first}")"
  # No file: an empty array.
  sums=([stale]=x)
  dybatpho::file_hashes sums --
  assert_equal "${#sums[@]}" 0
}

@test "dybatpho::file_hashes hashes a file named -- like any other, running nothing else" {
  local dir="${BATS_TEST_TMPDIR}/dashes" marker="${BATS_TEST_TMPDIR}/ran"
  mkdir -p "${dir}"
  # Were `--` to end the list of files, `bash payload` after it would run.
  printf 'touch "%s"\n' "${marker}" > "${dir}/payload"
  printf 'x\n' > "${dir}/--"
  printf 'y\n' > "${dir}/bash"
  local -A sums=()
  local dashes="--"
  cd "${dir}"
  dybatpho::file_hashes sums -- "${dashes}" bash payload
  assert_file_not_exist "${marker}"
  assert_equal "${#sums[@]}" 3
  assert_equal "${sums[${dashes}]}" "$(dybatpho::file_hash "./${dashes}")"
}

@test "dybatpho::file_hashes refuses a missing file, an unknown algorithm and a bad name" {
  local -A sums=()
  run -1 dybatpho::file_hashes sums -- "${BATS_TEST_TMPDIR}/missing"
  assert_output --partial "Cannot read"
  run -1 dybatpho::file_hashes sums --algorithm sha3 -- "${BATS_TEST_TMPDIR}"
  assert_output --partial "Unknown algorithm"
  run -1 dybatpho::file_hashes __dybatpho_sums -- "${BATS_TEST_TMPDIR}"
  # shellcheck disable=SC2016 # a name that would run a command if expanded
  run -1 dybatpho::file_hashes 'x[$(id)]' -- "${BATS_TEST_TMPDIR}"
}

@test "dybatpho::file_hash accepts an uppercase algorithm and rejects an unknown one" {
  local target="${BATS_TEST_TMPDIR}/payload2"
  printf 'hello\n' > "${target}"
  assert_equal "$(dybatpho::file_hash "${target}" MD5)" "b1946ac92492d2347c6235b4d2611184"
  run ! dybatpho::file_hash "${target}" crc32
  run ! dybatpho::file_hash "${BATS_TEST_TMPDIR}/absent"
}

@test "dybatpho::file_hash falls back to md5, shasum and then openssl" {
  local target="${BATS_TEST_TMPDIR}/payload3"
  printf 'hello\n' > "${target}"
  dybatpho::mock_command md5 0 "md5-digest"
  dybatpho::mock_command shasum 0 "shasum-digest  -"
  # The mocks go first: the directories `path_without` mirrors may hold the
  # real tools, such as macOS's own `md5` beside an `md5sum`.
  local mocks="${DYBATPHO_TEST_MOCK_DIR}" openssl_dir="${BATS_TEST_TMPDIR}/openssl-only"

  PATH="${mocks}:$(path_without md5sum)" run_traced -0 dybatpho::file_hash "${target}" md5
  assert_output "md5-digest"
  PATH="${mocks}:$(path_without sha1sum)" run_traced -0 dybatpho::file_hash "${target}" sha1
  assert_output "shasum-digest"
  assert_equal "$(dybatpho::mock_calls shasum)" "-a 1"
  # The `shasum` mock is hidden with the real one, so `openssl` gets its own
  # directory in front.
  mkdir -p "${openssl_dir}"
  printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" > "${0}.args"\necho "SHA2-256(stdin)= openssl-digest"\n' \
    > "${openssl_dir}/openssl"
  chmod +x "${openssl_dir}/openssl"
  PATH="${openssl_dir}:$(PATH="$(path_without sha256sum)" path_without shasum)" \
    run_traced -0 dybatpho::file_hash "${target}" sha256
  assert_output "openssl-digest"
  assert_equal "$(cat "${openssl_dir}/openssl.args")" "dgst -sha256"
}

@test "dybatpho::file_hash reads a name the checksum tools would quote" {
  # `sha256sum -- <path>` quotes a name holding a newline or a backslash: the
  # line comes back as `\\<digest>  <escaped name>`, so taking the first field
  # yielded a digest with a `\\` glued to its front and every comparison
  # against it failed. The file goes in on standard input instead.
  local expected="5891b5b522d5df086d0ff0b110fbd9d21bb4fc7163af34d08286a2e846f6be03"
  local newline_name="${BATS_TEST_TMPDIR}/$(printf 'two\nlines')"
  printf 'hello\n' > "${newline_name}"
  assert_equal "$(dybatpho::file_hash "${newline_name}")" "${expected}"

  local backslash_name="${BATS_TEST_TMPDIR}/back\\slash"
  printf 'hello\n' > "${backslash_name}"
  assert_equal "$(dybatpho::file_hash "${backslash_name}")" "${expected}"
  assert_equal "$(dybatpho::file_hash "${backslash_name}" md5)" \
    "b1946ac92492d2347c6235b4d2611184"
}

@test "dybatpho::file_size reports the byte count" {
  local target="${BATS_TEST_TMPDIR}/sized"
  printf '12345' > "${target}"
  assert_equal "$(dybatpho::file_size "${target}")" "5"
  : > "${target}"
  assert_equal "$(dybatpho::file_size "${target}")" "0"
  run ! dybatpho::file_size "${BATS_TEST_TMPDIR}/absent"
}

@test "dybatpho::file_age_seconds grows with the modification time" {
  local target="${BATS_TEST_TMPDIR}/aged"
  printf 'x' > "${target}"
  # A freshly written file is new, but asserting exactly 0 makes the test flaky:
  # under a parallel run the clock can tick between the write and the read.
  assert [ "$(dybatpho::file_age_seconds "${target}")" -lt 5 ]
  touch -t 200001010000 "${target}"
  assert [ "$(dybatpho::file_age_seconds "${target}")" -gt 100000 ]
  run ! dybatpho::file_age_seconds "${BATS_TEST_TMPDIR}/absent"
}

@test "dybatpho::file_age_seconds reports zero for a file modified in the future" {
  local target="${BATS_TEST_TMPDIR}/future"
  printf 'x' > "${target}"
  # `touch -d '+1 hour'` is GNU and `touch -A` is BSD; BusyBox has neither.
  # `-t CCYYMMDDhhmm` is the one spelling all three accept. Two days ahead, so
  # the file stays in the future whatever the offset between the timestamp's
  # timezone and the one `touch` reads it in.
  touch -t "$(dybatpho::date_format "$(($(dybatpho::date_now) + 172800))" '%Y%m%d%H%M')" "${target}"
  assert_equal "$(dybatpho::file_age_seconds "${target}")" "0"
}

@test "dybatpho::file_backup copies the file and prints the copy path" {
  local target="${BATS_TEST_TMPDIR}/backed"
  printf 'content\n' > "${target}"
  chmod 640 "${target}"
  local backup
  backup="$(dybatpho::file_backup "${target}")"
  assert [ -f "${backup}" ]
  assert_equal "$(cat "${backup}")" "content"
  assert_equal "$(stat -c %a "${backup}" 2> /dev/null || stat -f %Lp "${backup}")" "640"
  run ! dybatpho::file_backup "${BATS_TEST_TMPDIR}/absent"
}

@test "dybatpho::file_backup never overwrites an existing backup" {
  local target="${BATS_TEST_TMPDIR}/twice"
  printf 'content\n' > "${target}"
  local first second
  first="$(dybatpho::file_backup "${target}")"
  second="$(dybatpho::file_backup "${target}")"
  refute [ "${first}" = "${second}" ]
  assert [ -f "${first}" ]
  assert [ -f "${second}" ]
}

@test "the file writers report their work without touching anything under DRY_RUN" {
  local target="${BATS_TEST_TMPDIR}/dry.conf"
  printf 'keep = 1\n' > "${target}"
  local backup
  export DRY_RUN=true
  printf 'clobbered\n' | dybatpho::file_write_atomic "${target}"
  dybatpho::file_replace "${target}" 'keep' 'gone'
  dybatpho::file_ensure_line "${target}" 'added'
  dybatpho::file_remove_line "${target}" 'keep = 1'
  backup="$(dybatpho::file_backup "${target}" | tail -1)"
  unset DRY_RUN
  assert_equal "$(cat "${target}")" "keep = 1"
  refute [ -e "${backup}" ]
  run_traced find "${BATS_TEST_TMPDIR}" -name '.dybatpho_staging_*'
  assert_output ""
}

@test "the file writers write through a symlink instead of replacing it" {
  local repo="${BATS_TEST_TMPDIR}/repo"
  mkdir -p "${repo}"
  printf 'tracked\n' > "${repo}/bashrc"
  local link="${BATS_TEST_TMPDIR}/.bashrc"
  ln -s "${repo}/bashrc" "${link}"

  printf 'rewritten\n' | dybatpho::file_write_atomic "${link}"
  assert [ -L "${link}" ]
  assert_equal "$(cat "${repo}/bashrc")" "rewritten"

  dybatpho::file_ensure_line "${link}" 'added'
  dybatpho::file_replace "${link}" 'rewritten' 'edited'
  dybatpho::file_remove_line "${link}" 'added'
  assert [ -L "${link}" ]
  assert_equal "$(cat "${repo}/bashrc")" "edited"
}

@test "the file writers follow a chain of symlinks" {
  local target="${BATS_TEST_TMPDIR}/target"
  printf 'first\n' > "${target}"
  ln -s "${target}" "${BATS_TEST_TMPDIR}/middle"
  ln -s "${BATS_TEST_TMPDIR}/middle" "${BATS_TEST_TMPDIR}/outer"
  printf 'second\n' | dybatpho::file_write_atomic "${BATS_TEST_TMPDIR}/outer"
  assert [ -L "${BATS_TEST_TMPDIR}/outer" ]
  assert_equal "$(cat "${target}")" "second"
}

@test "the file writers follow a relative symlink" {
  mkdir -p "${BATS_TEST_TMPDIR}/nested"
  printf 'original\n' > "${BATS_TEST_TMPDIR}/nested/real"
  ln -s "nested/real" "${BATS_TEST_TMPDIR}/relative"
  printf 'through\n' | dybatpho::file_write_atomic "${BATS_TEST_TMPDIR}/relative"
  assert_equal "$(cat "${BATS_TEST_TMPDIR}/nested/real")" "through"
}

@test "the file writers rewrite a file whose name is near the length limit" {
  # The staging name carried the whole name plus about 34 bytes, past the
  # 255-byte limit, so such a file could not be written at all.
  local name
  printf -v name 'x%.0s' {1..230}
  printf 'old\n' > "${BATS_TEST_TMPDIR}/${name}"
  printf 'new\n' | dybatpho::file_write_atomic "${BATS_TEST_TMPDIR}/${name}"
  assert_equal "$(cat "${BATS_TEST_TMPDIR}/${name}")" "new"
}

@test "the file writers resolve a relative symlink below a symlinked directory" {
  # `../t` from a link reached through `alias -> deep/b` is `deep/t`; folding
  # `alias/..` away as text wrote a new `t` beside `alias` instead.
  local work="${BATS_TEST_TMPDIR}/physical"
  mkdir -p "${work}/deep/b"
  printf 'original\n' > "${work}/deep/t"
  ln -s "deep/b" "${work}/alias"
  ln -s "../t" "${work}/deep/b/link"
  printf 'through\n' | dybatpho::file_write_atomic "${work}/alias/link"
  assert_equal "$(cat "${work}/deep/t")" "through"
  refute [ -e "${work}/t" ]
  assert [ -L "${work}/deep/b/link" ]
}

@test "DYBATPHO_FILE_FOLLOW_SYMLINKS=false replaces the symlink instead" {
  local repo="${BATS_TEST_TMPDIR}/repo2"
  mkdir -p "${repo}"
  printf 'tracked\n' > "${repo}/rc"
  local link="${BATS_TEST_TMPDIR}/rc-link"
  ln -s "${repo}/rc" "${link}"
  DYBATPHO_FILE_FOLLOW_SYMLINKS=false
  printf 'detached\n' | dybatpho::file_write_atomic "${link}"
  DYBATPHO_FILE_FOLLOW_SYMLINKS=true
  refute [ -L "${link}" ]
  assert_equal "$(cat "${link}")" "detached"
  assert_equal "$(cat "${repo}/rc")" "tracked"
}

@test "a symlink loop is reported instead of hanging" {
  ln -s "${BATS_TEST_TMPDIR}/loop_b" "${BATS_TEST_TMPDIR}/loop_a"
  ln -s "${BATS_TEST_TMPDIR}/loop_a" "${BATS_TEST_TMPDIR}/loop_b"
  run ! dybatpho::file_ensure_line "${BATS_TEST_TMPDIR}/loop_a" 'x'
  assert_output --partial "Too many levels of symbolic links"
}

@test "the file writers refuse a directory as their destination" {
  # The rename that commits a rewrite moves the staging file inside a directory
  # it is pointed at, so writing to a directory succeeded and left a stray
  # `.dybatpho_staging_*` file in it.
  local target="${BATS_TEST_TMPDIR}/a directory"
  mkdir -p "${target}"
  run --separate-stderr dybatpho::file_write_atomic "${target}" <<< "x"
  assert_failure
  assert_stderr --partial "dybatpho::file_write_atomic: Not a file: ${target}"
  run --separate-stderr dybatpho::file_ensure_line "${target}" "line"
  assert_failure
  assert_stderr --partial "dybatpho::file_ensure_line: Not a file: ${target}"
  assert_equal "$(ls -A "${target}")" ""
}

@test "a symlink loop stops a rewrite before it stages anything" {
  # The loop was refused inside a command substitution, so the writer carried
  # on with an empty path wherever errexit was suspended -- under `if`, `||` or
  # bats' `run` -- and staged a file in the working directory, which a parallel
  # test then saw as a stray file in the repository.
  local work="${BATS_TEST_TMPDIR}/loop work"
  mkdir -p "${work}"
  ln -s "${work}/loop_b" "${work}/loop_a"
  ln -s "${work}/loop_a" "${work}/loop_b"
  local script="${BATS_TEST_TMPDIR}/loop.sh"
  printf '%s\n' \
    "cd $(printf '%q' "${work}")" \
    ". $(printf '%q' "${DYBATPHO_DIR}")/init.sh" \
    "if ! dybatpho::file_ensure_line $(printf '%q' "${work}/loop_a") x; then :; fi" \
    "printf 'carried on\n'" > "${script}"

  run --separate-stderr bash "${script}"
  assert_stderr --partial "dybatpho::file_ensure_line: Too many levels of symbolic links"
  refute_stderr --partial "Cannot write"
  refute_output --partial "carried on"
  assert_equal "$(ls -A "${work}" | tr '\n' ' ')" "loop_a loop_b "
}

@test "file metadata describes the target of a symlink, not the link" {
  local target="${BATS_TEST_TMPDIR}/sized_target"
  printf '0123456789\n' > "${target}"
  local link="${BATS_TEST_TMPDIR}/sized_link"
  ln -s "${target}" "${link}"
  assert_equal "$(dybatpho::file_size "${link}")" "$(dybatpho::file_size "${target}")"
  assert_equal "$(dybatpho::file_size "${link}")" "11"
  touch -t 200001010000 "${target}"
  assert [ "$(dybatpho::file_age_seconds "${link}")" -gt 100000 ]
}

@test "dybatpho::find_up finds an entry in the starting directory and above it" {
  mkdir -p "${BATS_TEST_TMPDIR}/proj/a/b"
  : > "${BATS_TEST_TMPDIR}/proj/.marker"
  assert_equal "$(dybatpho::find_up ".marker" "${BATS_TEST_TMPDIR}/proj/a/b")" \
    "${BATS_TEST_TMPDIR}/proj/.marker"
  assert_equal "$(dybatpho::find_up ".marker" "${BATS_TEST_TMPDIR}/proj")" \
    "${BATS_TEST_TMPDIR}/proj/.marker"
}

@test "dybatpho::find_up matches a directory as well as a file" {
  mkdir -p "${BATS_TEST_TMPDIR}/repo3/.git" "${BATS_TEST_TMPDIR}/repo3/src"
  assert_equal "$(dybatpho::find_up ".git" "${BATS_TEST_TMPDIR}/repo3/src")" \
    "${BATS_TEST_TMPDIR}/repo3/.git"
}

@test "dybatpho::find_up defaults to the current directory" {
  mkdir -p "${BATS_TEST_TMPDIR}/cwd_proj/sub"
  : > "${BATS_TEST_TMPDIR}/cwd_proj/.here"
  cd "${BATS_TEST_TMPDIR}/cwd_proj/sub"
  assert_equal "$(dybatpho::find_up ".here")" "${BATS_TEST_TMPDIR}/cwd_proj/.here"
}

@test "dybatpho::find_up reports failure without output when nothing matches" {
  run_traced -1 dybatpho::find_up "dybatpho-no-such-marker-xyz" "${BATS_TEST_TMPDIR}"
  assert_output ""
}

@test "dybatpho::find_up rejects a start directory that does not exist" {
  run ! dybatpho::find_up ".marker" "${BATS_TEST_TMPDIR}/missing"
}

@test "dybatpho::ensure_dir creates nested directories and prints the path" {
  local target="${BATS_TEST_TMPDIR}/deep/nested/dir"
  assert_equal "$(dybatpho::ensure_dir "${target}")" "${target}"
  assert [ -d "${target}" ]
}

@test "dybatpho::ensure_dir --quiet creates the directory and prints nothing" {
  local dir="${BATS_TEST_TMPDIR}/quiet/nested"
  run_traced dybatpho::ensure_dir --quiet "${dir}" 700
  assert_success
  refute_output
  assert_dir_exist "${dir}"
  assert_equal "$(__dybatpho_file_stat mode "${dir}")" 700
}

@test "dybatpho::ensure_dir is idempotent and applies the requested mode" {
  local target="${BATS_TEST_TMPDIR}/moded"
  dybatpho::ensure_dir "${target}" 700 > /dev/null
  assert_equal "$(stat -c %a "${target}" 2> /dev/null || stat -f %Lp "${target}")" "700"
  # An existing directory is brought to the requested mode as well, so the
  # result does not depend on whether the script ran before.
  dybatpho::ensure_dir "${target}" 755 > /dev/null
  assert [ -d "${target}" ]
  assert_equal "$(stat -c %a "${target}" 2> /dev/null || stat -f %Lp "${target}")" "755"
}

@test "dybatpho::ensure_dir rejects a path that exists as a file" {
  local target="${BATS_TEST_TMPDIR}/not_a_dir"
  printf 'x' > "${target}"
  run ! dybatpho::ensure_dir "${target}"
}

@test "dybatpho::ensure_dir creates nothing under DRY_RUN but still prints the path" {
  local target="${BATS_TEST_TMPDIR}/dry_dir"
  export DRY_RUN=true
  local printed
  printed="$(dybatpho::ensure_dir "${target}" 700 | tail -1)"
  unset DRY_RUN
  assert_equal "${printed}" "${target}"
  refute [ -d "${target}" ]
}

@test "the file helpers reject an empty path instead of writing into the current directory" {
  cd "${BATS_TEST_TMPDIR}"
  run ! dybatpho::file_write_atomic ""
  run ! dybatpho::file_replace "" 'a' 'b'
  run ! dybatpho::file_ensure_line "" 'x'
  run ! dybatpho::file_remove_line "" 'x'
  run ! dybatpho::ensure_dir ""
  run find "${BATS_TEST_TMPDIR}" -name '.dybatpho_staging_*'
  assert_output ""
}

@test "the file writers never write through a link planted at a staging name" {
  # The staging name used to be `.dybatpho_staging_<name>.<pid>`, and a process
  # id is easy to guess. Anyone who could write to the directory could plant a
  # link at it and have the rewrite land in the file the link pointed at. The
  # stub plays that attacker at the moment the name is being worked out: it
  # plants a link named after its own process and after its parent, which is
  # the subshell that computed the old name. Reading the parent needs `/proc`.
  [[ -r "/proc/${BASHPID}/stat" ]] || skip "needs /proc to find the parent process"
  local dir="${BATS_TEST_TMPDIR}/planted dir" victim="${BATS_TEST_TMPDIR}/victim"
  mkdir -p "${dir}"
  printf 'untouched\n' > "${victim}"
  printf 'old\n' > "${dir}/app.conf"
  eval "__test_path_basename() $(declare -f dybatpho::path_basename | tail -n +2)"
  dybatpho::path_basename() {
    local pid parent _
    read -r _ _ _ parent _ < "/proc/${BASHPID}/stat"
    for pid in "${BASHPID}" "${parent}"; do
      ln -s "${victim}" "${dir}/.dybatpho_staging_app.conf.${pid}" 2> /dev/null || true
    done
    __test_path_basename "$@"
  }

  printf 'new\n' | dybatpho::file_write_atomic "${dir}/app.conf"
  dybatpho::file_replace "${dir}/app.conf" 'new' 'replaced'
  dybatpho::file_ensure_line "${dir}/app.conf" 'added'
  dybatpho::file_remove_line "${dir}/app.conf" 'added'

  assert_equal "$(cat "${victim}")" "untouched"
  [[ -f "${dir}/app.conf" && ! -L "${dir}/app.conf" ]]
  assert_equal "$(cat "${dir}/app.conf")" "replaced"
  # Nothing but the planted links is left over.
  run_traced find "${dir}" -name '.dybatpho_staging_*' ! -type l
  assert_output ""
}

@test "__dybatpho_file_stat reads the BSD form when stat has no -c" {
  local inspected="${BATS_TEST_TMPDIR}/bsd"
  : > "${inspected}"
  dybatpho::mock_command_script stat 'case "$2" in -c) exit 1 ;; *) echo 0644 ;; esac'
  run_traced -0 __dybatpho_file_stat mode "${inspected}"
  assert_output "644"
}

@test "__dybatpho_file_staging_into gives up when every name it draws is taken by a link" {
  # `noclobber` still opens an existing link to a device, so each such name is
  # created "successfully" and has to be passed over. The names are drawn from
  # `RANDOM`, which a seed makes repeatable.
  local dir="${BATS_TEST_TMPDIR}/staging" staged="" index
  mkdir -p "${dir}"
  RANDOM=42
  for ((index = 0; index < 20; index++)); do
    ln -s /dev/null "${dir}/.dybatpho_staging_f.${BASHPID}.${RANDOM}${RANDOM}"
  done
  RANDOM=42
  run_traced -1 __dybatpho_file_staging_into staged "${dir}/f"
  assert_equal "${staged}" ""
}

@test "a rewrite whose rename fails reports it and leaves no staging file behind" {
  local target="${BATS_TEST_TMPDIR}/kept" script="${BATS_TEST_TMPDIR}/failing_mv.sh"
  printf 'original\n' > "${target}"
  # A child shell, since the failure ends it; from a file, not `bash -c`.
  cat > "${script}" << 'SCRIPT'
. "${1}/init.sh" --modules file
mv() { return 1; }
printf 'new\n' | dybatpho::file_write_atomic "${2}"
SCRIPT
  run_traced -1 --separate-stderr bash "${script}" "${DYBATPHO_DIR}" "${target}"
  assert_stderr --partial "Cannot write ${target}"
  assert_equal "$(cat "${target}")" "original"
  run_traced find "${BATS_TEST_TMPDIR}" -name '.dybatpho_staging_*'
  assert_output ""
}

@test "__dybatpho_file_sed_delimiter fails when every candidate is taken" {
  run_traced -1 __dybatpho_file_sed_delimiter '/|,#%^!@+=:;~' 'x'
  assert_output ""
}

@test "a rewrite that cannot be committed leaves no staging file behind" {
  local dir="${BATS_TEST_TMPDIR}/readonly"
  mkdir -p "${dir}"
  printf 'original\n' > "${dir}/f"
  chmod 500 "${dir}"
  run ! dybatpho::file_write_atomic "${dir}/f"
  chmod 700 "${dir}"
  assert_equal "$(cat "${dir}/f")" "original"
  run find "${dir}" -name '.dybatpho_staging_*'
  assert_output ""
}

@test "the XDG helpers follow the specification's defaults" {
  local home="${BATS_TEST_TMPDIR}/home"
  # A `bash -c` shell has an empty `BASH_SOURCE`, which the kcov hook expands on
  # every command and `set -u` then turns into a failure that shows up only
  # under `scripts/test.sh --coverage`. Spawn from a script file instead.
  local script="${BATS_TEST_TMPDIR}/xdg_defaults.sh"
  cat > "${script}" << 'SCRIPT'
. "${1}/init.sh"
printf "%s\n%s\n%s\n%s\n" "$(dybatpho::xdg_config_dir)" "$(dybatpho::xdg_cache_dir)" \
  "$(dybatpho::xdg_data_dir)" "$(dybatpho::xdg_state_dir)"
SCRIPT
  run_traced -0 env -u XDG_CONFIG_HOME -u XDG_CACHE_HOME -u XDG_DATA_HOME -u XDG_STATE_HOME \
    HOME="${home}" bash "${script}" "${DYBATPHO_DIR}"
  assert_line --index 0 "${home}/.config"
  assert_line --index 1 "${home}/.cache"
  assert_line --index 2 "${home}/.local/share"
  assert_line --index 3 "${home}/.local/state"
}

@test "the XDG helpers honor the environment and scope to an application" {
  # Set on their own lines: a `VAR=value command` prefix would not reach the
  # command substitution, which the shell expands before running the command.
  local XDG_CONFIG_HOME="${BATS_TEST_TMPDIR}/cfg"
  local XDG_CACHE_HOME="${BATS_TEST_TMPDIR}/cache"
  local XDG_DATA_HOME="${BATS_TEST_TMPDIR}/data"
  local XDG_STATE_HOME="${BATS_TEST_TMPDIR}/state"
  assert_equal "$(dybatpho::xdg_config_dir myapp)" "${BATS_TEST_TMPDIR}/cfg/myapp"
  assert_equal "$(dybatpho::xdg_cache_dir)" "${BATS_TEST_TMPDIR}/cache"
  assert_equal "$(dybatpho::xdg_data_dir myapp)" "${BATS_TEST_TMPDIR}/data/myapp"
  assert_equal "$(dybatpho::xdg_state_dir myapp)" "${BATS_TEST_TMPDIR}/state/myapp"
}

@test "the XDG helpers ignore a relative value, as the specification requires" {
  local home="${BATS_TEST_TMPDIR}/home2"
  local script="${BATS_TEST_TMPDIR}/xdg_relative.sh"
  cat > "${script}" << 'SCRIPT'
. "${1}/init.sh"
dybatpho::xdg_cache_dir myapp
SCRIPT
  run_traced -0 env XDG_CACHE_HOME="relative/path" HOME="${home}" bash "${script}" "${DYBATPHO_DIR}"
  assert_output "${home}/.cache/myapp"
}

@test "the XDG helpers report when there is no home to fall back to" {
  local script="${BATS_TEST_TMPDIR}/xdg_no_home.sh"
  cat > "${script}" << 'SCRIPT'
. "${1}/init.sh"
dybatpho::xdg_config_dir
SCRIPT
  run_traced ! env -u XDG_CONFIG_HOME -u HOME bash "${script}" "${DYBATPHO_DIR}"
}

@test "dybatpho::xdg_runtime_dir reads XDG_RUNTIME_DIR and fails without it" {
  local XDG_RUNTIME_DIR="${BATS_TEST_TMPDIR}/run/"
  run_traced dybatpho::xdg_runtime_dir
  assert_success
  assert_output "${BATS_TEST_TMPDIR}/run"
  run_traced dybatpho::xdg_runtime_dir myapp "/unused"
  assert_output "${BATS_TEST_TMPDIR}/run/myapp"

  XDG_RUNTIME_DIR="relative/run"
  run_traced -1 --separate-stderr dybatpho::xdg_runtime_dir myapp
  assert_output ""
  assert_stderr --partial "XDG_RUNTIME_DIR is not set to an absolute path"
  unset XDG_RUNTIME_DIR
  run_traced -1 --separate-stderr dybatpho::xdg_runtime_dir
  assert_stderr --partial "no fallback was given"
}

@test "dybatpho::xdg_runtime_dir falls back to an absolute directory the caller names" {
  local XDG_RUNTIME_DIR=""
  run_traced dybatpho::xdg_runtime_dir myapp "${BATS_TEST_TMPDIR}/fallback dir"
  assert_success
  assert_output "${BATS_TEST_TMPDIR}/fallback dir/myapp"
  run_traced dybatpho::xdg_runtime_dir "" "${BATS_TEST_TMPDIR}/fallback/"
  assert_output "${BATS_TEST_TMPDIR}/fallback"
  run_traced dybatpho::xdg_runtime_dir "" /
  assert_output "/"
  run_traced -1 --separate-stderr dybatpho::xdg_runtime_dir myapp "relative"
  assert_output ""
  assert_stderr --partial "Fallback must be an absolute path: relative"
  refute [ -e "${BATS_TEST_TMPDIR}/fallback dir" ]
}

@test "the XDG helpers only build a path, leaving creation to the caller" {
  local target
  local XDG_STATE_HOME="${BATS_TEST_TMPDIR}/xdg-state"
  target="$(dybatpho::xdg_state_dir myapp)"
  refute [ -d "${target}" ]
  assert_equal "$(dybatpho::ensure_dir "${target}")" "${target}"
  assert [ -d "${target}" ]
}

@test "dybatpho::file_mtime reports the modification time as a timestamp" {
  local target="${BATS_TEST_TMPDIR}/timed"
  printf 'x' > "${target}"
  touch -t 202001020304 "${target}"
  # Cross-checked against the age helper, which derives from the same clock.
  local mtime
  mtime="$(dybatpho::file_mtime "${target}")"
  assert_equal "${mtime}" "$(date -r "${target}" +%s 2> /dev/null || stat -c %Y "${target}")"
  # The two readings straddle the clock, so a tick between them is expected.
  local age drift
  age="$(dybatpho::file_age_seconds "${target}")"
  drift="$(($(date +%s) - mtime - age))"
  assert [ "${drift}" -ge 0 ]
  assert [ "${drift}" -le 1 ]
  run ! dybatpho::file_mtime "${BATS_TEST_TMPDIR}/absent"
}

@test "dybatpho::file_mtime follows a symlink to its target" {
  local target="${BATS_TEST_TMPDIR}/mtime_target"
  printf 'x' > "${target}"
  touch -t 202001020304 "${target}"
  ln -s "${target}" "${BATS_TEST_TMPDIR}/mtime_link"
  assert_equal "$(dybatpho::file_mtime "${BATS_TEST_TMPDIR}/mtime_link")" \
    "$(dybatpho::file_mtime "${target}")"
}

@test "dybatpho::dir_hash changes with content, names and link targets, not with modification times" {
  local tree="${BATS_TEST_TMPDIR}/tree" first second
  mkdir -p "${tree}/sub"
  printf 'one\n' > "${tree}/a"
  printf 'two\n' > "${tree}/sub/b"
  ln -s a "${tree}/link"

  dybatpho::dir_hash first "${tree}"
  [[ "${first}" =~ ^[0-9a-f]{64}$ ]]
  touch -t 200001010000 "${tree}/a"
  dybatpho::dir_hash second "${tree}"
  assert_equal "${second}" "${first}"

  printf 'changed\n' > "${tree}/sub/b"
  dybatpho::dir_hash second "${tree}"
  [[ "${second}" != "${first}" ]]
  printf 'two\n' > "${tree}/sub/b"

  mv "${tree}/a" "${tree}/c"
  dybatpho::dir_hash second "${tree}"
  [[ "${second}" != "${first}" ]]
  mv "${tree}/c" "${tree}/a"

  rm "${tree}/link"
  ln -s sub/b "${tree}/link"
  dybatpho::dir_hash second "${tree}"
  [[ "${second}" != "${first}" ]]
  rm "${tree}/link"
  ln -s a "${tree}/link"
  dybatpho::dir_hash second "${tree}"
  assert_equal "${second}" "${first}"

  dybatpho::dir_hash second "${tree}" sha512
  [[ "${second}" =~ ^[0-9a-f]{128}$ ]]
}

@test "dybatpho::dir_hash keeps the record format backup snapshots were verified with" {
  # Measured with the fingerprint of release 7.2.1, before it became public: a
  # change of record format would stop every existing snapshot from verifying.
  local tree="${BATS_TEST_TMPDIR}/tree" sum
  mkdir -p "${tree}/sub dir"
  printf 'one\n' > "${tree}/a"
  printf 'two\n' > "${tree}/sub dir/b"
  printf 'odd\n' > "${tree}/sub dir/new"$'\n'"line"
  ln -s a "${tree}/link"
  dybatpho::dir_hash sum "${tree}"
  assert_equal "${sum}" 77485783a9831dd2095d74377c0a1354240503f16194a296531c0e8110294c03
}

@test "dybatpho::dir_hash stops on a file it cannot read, and tells link targets apart exactly" {
  local a="${BATS_TEST_TMPDIR}/a" b="${BATS_TEST_TMPDIR}/b" one two
  mkdir -p "${a}" "${b}"
  # A target ending in a newline is another target than the one without it.
  ln -s $'x\n' "${a}/l"
  ln -s x "${b}/l"
  dybatpho::dir_hash one "${a}"
  dybatpho::dir_hash two "${b}"
  [[ "${one}" != "${two}" ]]
  [[ "$(id -u)" != 0 ]] || skip "root reads every file"
  printf 'secret\n' > "${a}/f"
  chmod 000 "${a}/f"
  run dybatpho::dir_hash one "${a}"
  chmod 644 "${a}/f"
  assert_failure
  assert_output --partial "Cannot read ${a}/f"
}

@test "dybatpho::dir_hash refuses a missing directory and a bad variable name" {
  run -1 dybatpho::dir_hash sum "${BATS_TEST_TMPDIR}/missing"
  assert_output --partial "Directory doesn't exist"
  run -1 dybatpho::dir_hash __dybatpho_sum "${BATS_TEST_TMPDIR}"
  run -1 dybatpho::dir_hash sum "${BATS_TEST_TMPDIR}" sha3
  assert_output --partial "Unknown algorithm"
  # shellcheck disable=SC2016 # a name that would run a command if expanded
  run dybatpho::dir_hash 'x[$(id)]' "${BATS_TEST_TMPDIR}"
  assert_failure
}

@test "dybatpho::dir_size totals the regular files in the tree" {
  local tree="${BATS_TEST_TMPDIR}/tree"
  mkdir -p "${tree}/sub"
  head -c 1000 /dev/zero > "${tree}/a"
  head -c 2500 /dev/zero > "${tree}/sub/b"
  assert_equal "$(dybatpho::dir_size "${tree}")" "3500"
}

@test "dybatpho::dir_size reports zero for a directory with no files" {
  mkdir -p "${BATS_TEST_TMPDIR}/empty/nested"
  assert_equal "$(dybatpho::dir_size "${BATS_TEST_TMPDIR}/empty")" "0"
  run ! dybatpho::dir_size "${BATS_TEST_TMPDIR}/absent-dir"
}

@test "dybatpho::dir_size leaves symlinks out, so a target cannot count twice" {
  local tree="${BATS_TEST_TMPDIR}/linked"
  mkdir -p "${tree}"
  head -c 1000 /dev/zero > "${tree}/a"
  ln -s "${tree}/a" "${tree}/link"
  assert_equal "$(dybatpho::dir_size "${tree}")" "1000"
}

@test "dybatpho::dir_size measures the directory a symlink argument names" {
  # `dybatpho::is dir` follows the link, so `find` must follow it too, or the
  # tree behind it reads as empty.
  local tree="${BATS_TEST_TMPDIR}/real"
  mkdir -p "${tree}"
  head -c 1000 /dev/zero > "${tree}/a"
  ln -s "${tree}" "${BATS_TEST_TMPDIR}/alias"
  assert_equal "$(dybatpho::dir_size "${BATS_TEST_TMPDIR}/alias")" "1000"
}

@test "dybatpho::dir_size reports a tree it could not read in full" {
  # A subdirectory it could not enter was left out of the total, and the size
  # came back as a success; the fallback for BSD `stat` also walked the tree a
  # second time whenever `find` reported such an error.
  [[ "$(id -u)" != 0 ]] || skip "root reads every directory"
  local tree="${BATS_TEST_TMPDIR}/partly locked"
  mkdir -p "${tree}/open" "${tree}/locked"
  printf '1234' > "${tree}/open/a"
  printf '123456' > "${tree}/locked/b"
  chmod 000 "${tree}/locked"

  run --separate-stderr dybatpho::dir_size "${tree}"
  chmod 700 "${tree}/locked"
  assert_failure
  assert_output "4"
  assert_stderr --partial "could not be read"
}

@test "dybatpho::file_is_binary stops on a file it cannot read" {
  # Reading nothing counted as a block with no NUL byte, so an unreadable
  # binary file was reported as text.
  [[ "$(id -u)" != 0 ]] || skip "root reads every file"
  local path="${BATS_TEST_TMPDIR}/locked.bin"
  printf 'a\0b' > "${path}"
  chmod 000 "${path}"

  run --separate-stderr dybatpho::file_is_binary "${path}"
  chmod 600 "${path}"
  assert_failure
  assert_stderr --partial "Cannot read file"
}

@test "dybatpho::file_is_binary tells a binary from text" {
  printf 'plain text\n' > "${BATS_TEST_TMPDIR}/text"
  printf 'abc\000def' > "${BATS_TEST_TMPDIR}/binary"
  : > "${BATS_TEST_TMPDIR}/blank"
  run ! dybatpho::file_is_binary "${BATS_TEST_TMPDIR}/text"
  dybatpho::file_is_binary "${BATS_TEST_TMPDIR}/binary"
  # An empty file has no NUL byte, so it reads as text.
  run ! dybatpho::file_is_binary "${BATS_TEST_TMPDIR}/blank"
  run ! dybatpho::file_is_binary "${BATS_TEST_TMPDIR}/absent"
}

@test "dybatpho::file_is_binary only samples the first block" {
  local target="${BATS_TEST_TMPDIR}/late_nul"
  head -c 20000 /dev/zero | tr '\000' 'a' > "${target}"
  printf '\000' >> "${target}"
  # The NUL is past the sampled block, so the file reads as text. This is the
  # same trade-off `grep` makes, and it keeps the check to one read.
  run_traced ! dybatpho::file_is_binary "${target}"
}

@test "dybatpho::create_temp_dir creates a directory and cleans it up" {
  local workdir
  dybatpho::create_temp_dir workdir "spec"
  assert [ -d "${workdir}" ]
  printf 'x\n' > "${workdir}/file"
  assert [ -f "${workdir}/file" ]
  # The name carries the requested prefix, which is what makes it findable.
  case "$(dybatpho::path_basename "${workdir}")" in
    *spec*) ;;
    *) fail "prefix missing from ${workdir}" ;;
  esac
}

@test "dybatpho::create_temp_dir accepts a parent directory" {
  local parent="${BATS_TEST_TMPDIR}/parent"
  mkdir -p "${parent}"
  local workdir
  dybatpho::create_temp_dir workdir "scoped" "${parent}"
  assert_equal "$(dybatpho::path_dirname "${workdir}")" "${parent}"
  assert [ -d "${workdir}" ]
}

@test "the temporary directory of dybatpho::create_temp_dir is removed on exit" {
  local probe
  local script="${BATS_TEST_TMPDIR}/temp_dir_exit.sh"
  cat > "${script}" << 'SCRIPT'
. "${1}/init.sh"
dybatpho::create_temp_dir workdir "gone"
printf "%s\n" "${workdir}"
SCRIPT
  probe="$(bash "${script}" "${DYBATPHO_DIR}")"
  refute [ -d "${probe}" ]
}

@test "dybatpho::create_temp keeps test temporaries out of TMPDIR" {
  # Bats re-arms its own EXIT trap after each test body, which discards the
  # cleanup trap create_temp registers, so anything left in TMPDIR outlives the
  # whole run. Everything therefore goes to the directory Bats cleans up itself.
  local file dir
  dybatpho::create_temp file ".txt" "tmplocation"
  dybatpho::create_temp dir "/" "tmplocation"
  assert_equal "${file##"${BATS_TEST_TMPDIR}"/}" "$(dybatpho::path_basename "${file}")"
  assert_equal "${dir##"${BATS_TEST_TMPDIR}"/}" "$(dybatpho::path_basename "${dir}")"
  assert_file_exist "${file}"
  assert_dir_exist "${dir}"
}

@test "dybatpho::create_temp still honours an explicit parent directory" {
  local parent="${BATS_TEST_TMPDIR}/explicit" file
  mkdir -p "${parent}"
  dybatpho::create_temp file ".txt" "tmplocation" "${parent}"
  assert_equal "$(dybatpho::path_dirname "${file}")" "${parent}"
}

@test "dybatpho::create_temp removes every temporary a script made, not just the last" {
  # Each registration used to overwrite the previous cleanup trap, so all but
  # one temporary file survived the shell that made them.
  local probe
  local script="${BATS_TEST_TMPDIR}/multi_temp.sh"
  cat > "${script}" << 'SCRIPT'
. "${1}/init.sh"
dybatpho::create_temp first ".txt" "multi"
dybatpho::create_temp second ".txt" "multi"
dybatpho::create_temp third ".txt" "multi"
printf "%s\n%s\n%s\n" "${first}" "${second}" "${third}"
SCRIPT
  probe="$(bash "${script}" "${DYBATPHO_DIR}")"
  local leftover
  while IFS= read -r leftover; do
    [[ -n "${leftover}" ]] || continue
    refute [ -e "${leftover}" ]
  done <<< "${probe}"
}

@test "the tree walk lists entries in byte order with their kinds, without following links" {
  local root="${BATS_TEST_TMPDIR}/walk root"
  mkdir -p "${root}/a/b" "${root}/a-c"
  printf 'x' > "${root}/a/b/file"
  printf 'y' > "${root}/new"$'\n'"line"
  ln -s a "${root}/link"
  mkfifo "${root}/pipe"

  local -a paths=() kinds=()
  __dybatpho_file_walk_into paths kinds "${root}"
  local -a listed=()
  local at
  for ((at = 0; at < ${#paths[@]}; at++)); do
    listed+=("${paths[at]}=${kinds[at]}")
  done
  assert_equal "${listed[*]}" \
    "a=directory a-c=directory a/b=directory a/b/file=file link=symlink new"$'\n'"line=file pipe=other"
}

@test "dybatpho::file_ensure_line leaves a file it cannot read untouched" {
  [[ "$(id -u)" != 0 ]] || skip "root reads any file"
  local path="${BATS_TEST_TMPDIR}/locked.conf"
  printf 'keep me\n' > "${path}"
  chmod 200 "${path}"

  run --separate-stderr dybatpho::file_ensure_line "${path}" "new line"
  assert_failure
  chmod 600 "${path}"
  assert_equal "$(cat "${path}")" "keep me"
}

@test "dybatpho::path_normalize handles a path that normalizes to nothing" {
  # An empty part list is expanded on bash 4.3 too, where an empty array under
  # nounset used to be an error.
  run_traced dybatpho::path_normalize "a/.."
  assert_output "."
  run_traced dybatpho::path_normalize "/"
  assert_output "/"
  run_traced dybatpho::path_normalize "."
  assert_output "."
}

@test "__dybatpho_file_stat mode keeps the setgid, setuid and sticky bits" {
  local dir="${BATS_TEST_TMPDIR}/shared" file="${BATS_TEST_TMPDIR}/plain"
  mkdir "${dir}"
  chmod 2755 "${dir}"
  : > "${file}"
  chmod 644 "${file}"
  assert_equal "$(__dybatpho_file_stat mode "${dir}")" "2755"
  assert_equal "$(__dybatpho_file_stat mode "${file}")" "644"
}

@test "dybatpho::path_normalize and path_relative keep a name holding a newline whole" {
  # The split stopped at the first newline, so everything after it was lost and
  # the path came back as a shorter one that names something else.
  assert_equal "$(dybatpho::path_normalize "/a/b"$'\n'"c/./d")" "/a/b"$'\n'"c/d"
  assert_equal "$(dybatpho::path_normalize "x/"$'\n'"/..")" "x"
  # A newline that ends a name is kept; `$(...)` would drop it, hence the dot.
  assert_equal "$(dybatpho::path_normalize "a"$'\n'"/" && printf .)" "a"$'\n'$'\n'"."
  assert_equal "$(dybatpho::path_relative "/r/one"$'\n'"two/f" "/r/one"$'\n'"two")" "f"
  assert_equal "$(dybatpho::path_relative "/r/x" "/r/one"$'\n'"two/y")" "../../x"
}

@test "dybatpho::file_write_atomic writes through a link to a name holding a newline" {
  local target="${BATS_TEST_TMPDIR}/real"$'\n'"name"
  printf 'old\n' > "${target}"
  printf 'old\n' > "${BATS_TEST_TMPDIR}/real"
  ln -s "${target}" "${BATS_TEST_TMPDIR}/link"
  printf 'new\n' | dybatpho::file_write_atomic "${BATS_TEST_TMPDIR}/link"
  assert_equal "$(cat "${target}")" "new"
  assert_equal "$(cat "${BATS_TEST_TMPDIR}/real")" "old"
  [[ -L "${BATS_TEST_TMPDIR}/link" ]]
}

@test "dybatpho::find_up and the tree walk ignore CDPATH and a directory named -" {
  # With CDPATH set, `cd sub` entered a directory of the same name elsewhere and
  # printed it, and `cd -- -` went back to the previous directory.
  mkdir -p "${BATS_TEST_TMPDIR}/cdp/elsewhere/sub" "${BATS_TEST_TMPDIR}/cdp/here/sub" \
    "${BATS_TEST_TMPDIR}/cdp/here/-"
  : > "${BATS_TEST_TMPDIR}/cdp/elsewhere/sub/.marker"
  : > "${BATS_TEST_TMPDIR}/cdp/here/sub/own"
  : > "${BATS_TEST_TMPDIR}/cdp/here/-/dashed"
  cd "${BATS_TEST_TMPDIR}/cdp/here"
  CDPATH="${BATS_TEST_TMPDIR}/cdp/elsewhere" run_traced -1 dybatpho::find_up ".marker" sub
  assert_output ""

  local -a paths=()
  CDPATH="${BATS_TEST_TMPDIR}/cdp/elsewhere" __dybatpho_file_walk_into paths - sub
  assert_equal "${paths[*]}" "own"
  __dybatpho_file_walk_into paths - -
  assert_equal "${paths[*]}" "dashed"
  assert_equal "$(dybatpho::find_up dashed -)" "${BATS_TEST_TMPDIR}/cdp/here/-/dashed"
}

@test "dybatpho::dir_size measures a directory whose name begins with a dash" {
  # `find -d` read the name as an option and measured the working directory.
  mkdir -p "${BATS_TEST_TMPDIR}/dashcwd/-d"
  printf '123' > "${BATS_TEST_TMPDIR}/dashcwd/-d/f"
  head -c 5000 /dev/zero > "${BATS_TEST_TMPDIR}/dashcwd/outside"
  cd "${BATS_TEST_TMPDIR}/dashcwd"
  assert_equal "$(dybatpho::dir_size -d)" "3"
}

@test "dybatpho::dir_size totals a tree past 2 GiB exactly" {
  # mawk and BusyBox awk cap `%d` at 2147483647. Sparse files keep this cheap
  # where the filesystem supports them.
  local tree="${BATS_TEST_TMPDIR}/big"
  mkdir -p "${tree}"
  dd if=/dev/zero of="${tree}/a" bs=1 count=1 seek=2147483647 2> /dev/null || skip "cannot create a sparse file"
  dd if=/dev/zero of="${tree}/b" bs=1 count=1 seek=2147483647 2> /dev/null || skip "cannot create a sparse file"
  assert_equal "$(dybatpho::dir_size "${tree}")" "4294967296"
}
