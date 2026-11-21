# shellcheck shell=bash
# This file lets its internal helpers take their arguments positionally, rather
# than adding a `dybatpho::expect_args` call to paths written to avoid one.
# dyshellint disable=BSG050
# @file json.sh
# @brief Utilities for working with JSON and YAML data
# @namespace dybatpho
# @description
#   This module contains helpers for querying, validating, formatting, editing,
#   and converting JSON and YAML documents. Every filter a caller writes is a
#   `jq` filter and runs through `jq`, whatever else is installed, so a script
#   prints the same result on every machine.
#
#   `jq` is required by the module. The Go `yq` v4 is needed only to read YAML
#   (or TOML, chosen by the file extension) into JSON before `jq` sees it, to
#   write YAML back out, and to edit a YAML file in place, which it does so the
#   file's comments and layout survive. A YAML helper refuses the unrelated
#   Python `yq` by name rather than misreading its output.
#
#   Use `jq` 1.7 or newer. `jq` 1.6, still the packaged one on Debian 12 and
#   Ubuntu 22.04, reads every number as a binary double: `0.50` comes back as
#   `0.5`, and an integer past 2^53 loses its last digits. The module works with
#   it, but numbers are then not kept as written, and `dybatpho::doctor` reports
#   it as outdated.
#
# @tip Write filters in `jq`'s language: `keys` is sorted, `?`, `add`, `def`, `@json` and `ascii_downcase` all work
# @tip A filter written for `yq` (`eval`, `strenv(...)`, `tag`, `downcase`, `ireduce`) no longer works and must be
#   rewritten for `jq`
#
# @see
#   - `example/json_ops.sh`
: "${DYBATPHO_DIR:?DYBATPHO_DIR must be set. Please source dybatpho/init.sh before other scripts from dybatpho.}"

#######################################
# @description Quote text as a JSON string, into a named variable.
#   Escaping a string is the one JSON operation that needs no parser, and
#   forking `yq` or `jq` for it cost ~12ms a call -- enough to dominate any
#   loop that builds a request body or a structured log line. The result
#   carries its own surrounding quotes.
#
#   The escaping itself is the core `__dybatpho_log_json_escape_into`, the
#   library's one JSON string escaper: bytes below 0x20 with no short escape go
#   out as `\u00XX`, as does `DEL`, which is what `jq` emits for it, and UTF-8
#   text passes through verbatim.
# @arg $1 string Name of the variable receiving the quoted string
# @arg $2 string Text to encode
# @set The named variable
# @internal
#######################################
function __dybatpho_json_escape_into {
  local -n __dybatpho_json_escape_out="$1"
  local __dybatpho_json_escape_body
  __dybatpho_log_json_escape_into __dybatpho_json_escape_body "${2-}"
  __dybatpho_json_escape_out="\"${__dybatpho_json_escape_body}\""
}

#######################################
# @description Query a JSON document with a `jq` filter.
# @example
#   dybatpho::json_query package.json '.version'
#
# @example
#   dybatpho::json_query data.json '.items[] | select(.name == $n)' --arg n api
#
# @arg $1 string JSON file path or `-` for stdin
# @arg $2 string `jq` filter
# @arg $@ string Extra arguments forwarded to `jq`, such as `--arg name value`
# @stdout Result of the query, as `jq` prints it
# @exitcode 0 Query succeeded
# @exitcode other `jq`'s own exit code when the document or the filter is invalid
# @exitcode 127 `jq` is not installed
#######################################
function dybatpho::json_query {
  local input filter
  dybatpho::expect_args input filter -- "$@"
  shift 2
  __dybatpho_json_need_jq
  __dybatpho_json_guard_paths input
  jq "${filter}" "${input}" "$@"
}

#######################################
# @description Return success when a JSON document satisfies a `jq` filter.
#   The filter succeeds when its last output is neither `false` nor `null`;
#   a filter that produces nothing at all fails the same way.
# @example
#   dybatpho::json_has --optional "${HOME}/.config/app.json" '.debug == true' && enable_debug
#
# @arg $1 string? `--optional` to answer 1, quietly, for a file that does not exist
# @arg $2 string JSON file path or `-` for stdin
# @arg $3 string `jq` filter
# @exitcode 0 The filter succeeds
# @exitcode 1 The filter's last output is `false` or `null`, or it has none; or, with `--optional`, the file is missing
# @exitcode other `jq`'s own exit code when the document or the filter is invalid
# @exitcode 127 `jq` is not installed
#######################################
function dybatpho::json_has {
  local optional=false
  if [[ "${1-}" == "--optional" ]]; then
    optional=true
    shift
  fi
  local input filter
  dybatpho::expect_args input filter -- "$@"
  if [[ "${optional}" == true && "${input}" != "-" && ! -e "${input}" ]]; then
    return 1
  fi
  __dybatpho_json_need_jq
  __dybatpho_json_guard_paths input
  __dybatpho_json_test jq -e "${filter}" "${input}"
}

#######################################
# @description Pretty-print a JSON document.
# @arg $1 string JSON file path or `-` for stdin
# @arg $2 string? Output file path, which may be the input file
# @stdout Pretty JSON when no output file is provided
# @exitcode 0 Formatting succeeded
# @exitcode other `jq`'s own exit code when the document is invalid
# @exitcode 127 `jq` is not installed
#######################################
function dybatpho::json_pretty {
  local input
  dybatpho::expect_args input -- "$@"
  __dybatpho_json_need_jq
  __dybatpho_json_guard_paths input
  __dybatpho_json_emit "${2-}" jq '.' "${input}"
}

#######################################
# @description Convert a JSON document to YAML.
# @arg $1 string JSON file path or `-` for stdin
# @arg $2 string? Output file path, which may be the input file
# @stdout YAML output when no output file is provided
# @exitcode 0 Conversion succeeded
# @exitcode other `yq`'s own exit code when the document is invalid
# @exitcode 127 The Go `yq` v4 is not installed
#######################################
function dybatpho::json_to_yaml {
  local input
  dybatpho::expect_args input -- "$@"
  __dybatpho_json_need_yq
  __dybatpho_json_guard_paths input
  __dybatpho_json_emit "${2-}" yq -p=json -o=yaml -P '.' "${input}"
}

#######################################
# @description Convert a JSON object to TOML.
#   The encoder is a `jq` program, not `yq`'s TOML writer, which drops the
#   quotes a key needs and puts a new top-level key inside the last table. Each
#   table lists its plain keys first, then its tables, then its arrays of
#   tables; a key is quoted when it is not bare; an array that mixes objects
#   with other values is written inline. The result is read back with `yq` and
#   compared with the input, so a document that would not round-trip is
#   refused rather than written.
# @example
#   dybatpho::json_to_toml settings.json settings.toml
#
# @arg $1 string JSON file path or `-` for stdin
# @arg $2 string? Output file path, which may be the input file
# @stdout TOML when no output file is provided
# @exitcode 0 Conversion succeeded
# @exitcode other `jq`'s exit code when the document is invalid, is not an object, or holds a `null`,
#   which TOML has no way to write; 1 when the result would read back differently
# @exitcode 127 `jq` or the Go `yq` v4 is not installed
#######################################
function dybatpho::json_to_toml {
  local input
  dybatpho::expect_args input -- "$@"
  __dybatpho_json_need_jq
  __dybatpho_json_need_yq
  __dybatpho_json_guard_paths input
  # The document is held in variables below: it must not reach a `set -x` trace.
  local __dybatpho_json_trace __dybatpho_json_status=0 __dybatpho_json_document
  __dybatpho_json_trace_off __dybatpho_json_trace
  __dybatpho_json_document="$(jq -c . "${input}")" \
    && __dybatpho_json_emit "${2-}" __dybatpho_json_encode_toml "${__dybatpho_json_document}" "${FUNCNAME[0]}" \
    || __dybatpho_json_status=$?
  __dybatpho_json_trace_on "${__dybatpho_json_trace}"
  return "${__dybatpho_json_status}"
}

#######################################
# @description Read a TOML document into compact JSON, into a named variable.
#   An empty document is `{}`: `yq` reads it as `null`. A value JSON cannot
#   hold -- a date or time, `inf` or `nan` -- is refused, naming its path,
#   since writing the document back from JSON would turn a date into a string
#   and cannot write `inf` at all. Only the types JSON keeps are let through.
# @arg $1 string Name of the variable receiving the JSON
# @arg $2 string TOML file path or `-` for stdin
# @arg $3 string Public function name, for the message
# @set The named variable
# @exitcode 0 The document was read
# @exitcode 1 It holds a value JSON cannot keep
# @exitcode other `yq`'s own exit code when it cannot be read
# @internal
#######################################
function __dybatpho_json_read_toml_into {
  local -n __dybatpho_json_toml_out="$1"
  local __dybatpho_json_toml_in="$2" __dybatpho_json_toml_text __dybatpho_json_toml_lossy
  __dybatpho_json_guard_paths __dybatpho_json_toml_in
  # Read once, so standard input can be looked at twice.
  __dybatpho_json_toml_text="$(cat -- "${__dybatpho_json_toml_in}")" || return
  local __dybatpho_json_toml_check='[.. | select((tag | test("^!!(str|int|bool|map|seq|null)$") | not)
    and (tag != "!!float" or ((. | to_string) | test("(?i)^[+-]?\.?(inf|nan)$")))) | path | join(".")] | join(", ")'
  __dybatpho_json_toml_lossy="$(yq -p toml -o json -I 0 "${__dybatpho_json_toml_check}" \
    <<< "${__dybatpho_json_toml_text}")" || return
  if [[ "${__dybatpho_json_toml_lossy}" != '""' ]]; then
    dybatpho::error "$3: Cannot rewrite a TOML document holding a date, a time, inf or nan, which JSON \
cannot keep, at: ${__dybatpho_json_toml_lossy//\"/}"
    return 1
  fi
  __dybatpho_json_toml_out="$(yq -p toml -o json -I 0 '. // {}' <<< "${__dybatpho_json_toml_text}")"
}

#######################################
# @description Write a JSON object as TOML and check it reads back the same.
#   Numbers are compared by value, so `1.0` and `1` are the same number.
# @arg $1 string Compact JSON object
# @arg $2 string? Public function name, for the message
# @stdout The TOML document
# @exitcode 0 Written
# @exitcode 1 The TOML would read back differently
# @exitcode other `jq`'s exit code for a value TOML cannot hold
# @internal
#######################################
function __dybatpho_json_encode_toml {
  # kcov(disabled) - a jq program spread over many lines: data, not Bash commands
  # shellcheck disable=SC2016 # `$path`, `$k` and the rest are jq variables
  local program='
    def tkey: if test("^[A-Za-z0-9_-]+$") then . else tojson end;
    def tname($path): $path | map(tostring) | join(".");
    def isaot: type == "array" and length > 0 and all(.[]; type == "object");
    def tval($path):
      if type == "string" then tojson | gsub("\u007f"; "\\u007f")
      elif type == "number" or type == "boolean" then tojson
      elif type == "null" then error("TOML has no null, at \(tname($path))")
      elif type == "array" then
        . as $a | "[" + ([range(length) as $i | $a[$i] | tval($path + [$i])] | join(", ")) + "]"
      elif length == 0 then "{}"
      else "{ " + ([to_entries[] | .key as $k | "\($k | tkey) = \(.value | tval($path + [$k]))"] | join(", ")) + " }"
      end;
    def header($path): $path | map(tkey) | join(".");
    def body($path):
      to_entries as $e
      | ($e[] | select((.value | type) != "object" and (.value | isaot | not))
          | .key as $k | "\($k | tkey) = \(.value | tval($path + [$k]))"),
        ($e[] | select(.value | type == "object")
          | .key as $k | "", "[\(header($path + [$k]))]", (.value | body($path + [$k]))),
        ($e[] | select(.value | isaot)
          | .key as $k | .value[] | "", "[[\(header($path + [$k]))]]", body($path + [$k]));
    if type != "object" then error("TOML needs an object at the top, got \(type)")
    else [body([])] | join("\n") | ltrimstr("\n") end'
  # kcov(enabled)
  local toml want got
  toml="$(jq -r "${program}" <<< "$1")" || return
  # Read back and compared by value: what does not round-trip is refused, not written.
  local normalize='walk(if type == "number" then . + 0 else . end)'
  want="$(jq -S -c "${normalize}" <<< "$1")" || return
  # A TOML `yq` cannot read back is a mismatch too: `got` stays empty.
  got="$(yq -p toml -o json -I 0 '. // {}' <<< "${toml}")" || got=""
  [[ -z "${got}" ]] || got="$(jq -S -c "${normalize}" <<< "${got}")" || got=""
  if [[ "${got}" != "${want}" ]]; then
    dybatpho::error "${2:-${FUNCNAME[1]}}: The TOML written would read back differently, so it is not written"
    return 1
  fi
  [[ -z "${toml}" ]] || printf '%s\n' "${toml}"
}

#######################################
# @description Query a YAML document with a `jq` filter.
#   The document is read into JSON by `yq` and the filter runs in `jq`, so it is
#   written exactly as it would be for `dybatpho::json_query`. Each result is
#   printed back as YAML: a scalar on its own line without quotes, a mapping or
#   a sequence in block style.
# @example
#   dybatpho::yaml_query compose.yaml '.services | keys[]'
#
# @arg $1 string YAML file path or `-` for stdin; a `.toml` or `.json` file is read in its own format
# @arg $2 string `jq` filter
# @arg $@ string Extra arguments forwarded to `jq`, such as `--arg name value`
# @stdout Every result of the filter, as YAML
# @exitcode 0 Query succeeded
# @exitcode other The exit code of `yq` or `jq` when the document or the filter is invalid
# @exitcode 127 `jq` or the Go `yq` v4 is not installed
#######################################
function dybatpho::yaml_query {
  local input filter
  dybatpho::expect_args input filter -- "$@"
  shift 2
  __dybatpho_json_need_jq
  __dybatpho_json_need_yq
  local document results
  __dybatpho_json_read_yaml_into document "${input}" || return
  # Every result is gathered into one array and spelled back one per line, the
  # way a query printed them before: `yq` would separate a stream of documents
  # with `---`. The line breaks keep a trailing `#` comment in the filter from
  # swallowing the closing brackets.
  local program=$'[inputs | (\n'"${filter}"$'\n)]'
  results=$(jq -c -n "${program}" "$@" <<< "${document}") || return
  yq -p=json -o=yaml -P '.[]' <<< "${results}"
}

#######################################
# @description Return success when a YAML document satisfies a `jq` filter.
# @arg $1 string YAML file path or `-` for stdin
# @arg $2 string `jq` filter
# @exitcode 0 The filter succeeds
# @exitcode 1 The filter's last output is `false` or `null`, or it has none
# @exitcode other The exit code of `yq` or `jq` when the document or the filter is invalid
# @exitcode 127 `jq` or the Go `yq` v4 is not installed
#######################################
function dybatpho::yaml_has {
  local input filter
  dybatpho::expect_args input filter -- "$@"
  __dybatpho_json_need_jq
  __dybatpho_json_need_yq
  local document
  __dybatpho_json_read_yaml_into document "${input}" || return
  __dybatpho_json_test jq -e "${filter}" <<< "${document}"
}

#######################################
# @description Pretty-print a YAML document.
# @arg $1 string YAML file path or `-` for stdin
# @arg $2 string? Output file path, which may be the input file
# @stdout Pretty YAML when no output file is provided
# @exitcode 0 Formatting succeeded
# @exitcode other `yq`'s own exit code when the document is invalid
# @exitcode 127 The Go `yq` v4 is not installed
#######################################
function dybatpho::yaml_pretty {
  local input
  dybatpho::expect_args input -- "$@"
  __dybatpho_json_need_yq
  __dybatpho_json_guard_paths input
  __dybatpho_json_emit "${2-}" yq -P '.' "${input}"
}

#######################################
# @description Convert a YAML document to JSON.
#   The JSON is printed by `jq`, so it is laid out exactly as
#   `dybatpho::json_pretty` lays out the same data.
# @arg $1 string YAML file path or `-` for stdin
# @arg $2 string? Output file path, which may be the input file
# @stdout JSON output when no output file is provided
# @exitcode 0 Conversion succeeded
# @exitcode other `yq`'s own exit code when the document is invalid
# @exitcode 127 `jq` or the Go `yq` v4 is not installed
#######################################
function dybatpho::yaml_to_json {
  local input
  dybatpho::expect_args input -- "$@"
  __dybatpho_json_need_jq
  __dybatpho_json_need_yq
  local document
  __dybatpho_json_read_yaml_into document "${input}" || return
  __dybatpho_json_emit "${2-}" jq '.' <<< "${document}"
}

#######################################
# @description Encode a string as a JSON string value, surrounding quotes included.
# Use this instead of wrapping text in quotes by hand: a value containing a
# quotation mark, a backslash, or a newline breaks hand-built JSON and this
# does not.
# @example
#   dybatpho::json_string 'he said "hi"' # "he said \"hi\""
#
# @arg $1 string Text to encode
# @stdout Quoted JSON string
# @exitcode 0 The value was encoded
# @exitcode 1 Missing argument
# @note Quoting is done in the shell, so this is the one JSON helper that does
#   not need `jq`
#######################################
function dybatpho::json_string {
  local text
  dybatpho::expect_args text -- "$@"
  local quoted
  __dybatpho_json_escape_into quoted "${text}"
  printf '%s\n' "${quoted}"
}

#######################################
# @description Build a JSON object from name and value pairs.
# Every value is escaped, so no caller has to think about quoting. A name
# ending in `:json` marks a value that is already a JSON document and is
# inserted as-is, which is how you nest an object or an array.
# @example
#   dybatpho::json_object status ok message 'it "worked"'
#   # {"status":"ok","message":"it \"worked\""}
#
# @example
#   dybatpho::json_object name api ports:json '[80,443]'
#   # {"name":"api","ports":[80,443]}
#
# @arg $@ string Alternating names and values
# @stdout Compact JSON object
# @exitcode 0 The object was built
# @exitcode 1 An odd number of arguments
# @exitcode other `jq`'s own exit code when a nested document is invalid
# @exitcode 127 `jq` is not installed
# @tip Build nested structures from the inside out, passing each finished document through a `:json` name
#######################################
function dybatpho::json_object {
  (($# % 2 == 0)) \
    || dybatpho::die "${FUNCNAME[0]}: Expected an even number of arguments, got $#"
  if (($# == 0)); then
    printf '%s\n' '{}'
    return 0
  fi
  __dybatpho_json_need_jq

  # Every pair is assigned in a single `jq` invocation. Building the object one
  # key at a time would fork once per field, which is the difference between a
  # handful of processes per request and several dozen.
  #
  # The pairs reach `jq` on stdin as one stream of NUL-terminated
  # `name, value, is_json` fields, never as arguments: one argument holds
  # 128 KiB at most, and arguments are world-readable in `/proc/<pid>/cmdline`.
  # A value cannot hold a NUL, so the framing is unambiguous; quoting in the
  # shell instead slows down quadratically on a value full of quotes. The
  # stream costs one descriptor and one fork, however many pairs there are.
  local trace
  __dybatpho_json_trace_off trace
  local status=0
  local -a fields=()
  while (($# >= 2)); do
    if [[ "$1" == *:json ]]; then
      fields+=("${1%:json}" "$2" 1)
    else
      fields+=("$1" "$2" 0)
    fi
    shift 2
  done
  # shellcheck disable=SC2016 # `$f` and `$i` are jq variables
  jq -c -R -s 'split("\u0000") as $f | reduce range(0; ($f | length) - 1; 3) as $i ({};
    .[$f[$i]] = if $f[$i + 2] == "1"
      then ($f[$i + 1] | try fromjson catch error("The value of \($f[$i]) is not valid JSON"))
      else $f[$i + 1] end)' < <(printf '%s\0' ${fields[@]+"${fields[@]}"}) || status=$?
  __dybatpho_json_trace_on "${trace}"
  return "${status}"
}

#######################################
# @description Evaluate a `jq` filter against a JSON document held in a variable.
# Unlike `dybatpho::json_query`, which reads a file, this works on a document a
# script is still assembling.
# @example
#   local messages='[]'
#   messages=$(dybatpho::json_eval "${messages}" \
#     ". + [$(dybatpho::json_object role user content "${prompt}")]")
#
# @arg $1 string JSON document
# @arg $2 string `jq` filter
# @stdout Compact JSON result
# @exitcode 0 The filter succeeded
# @exitcode other `jq`'s own exit code for an invalid document or filter
# @exitcode 127 `jq` is not installed
# @see dybatpho::json_get
#######################################
function dybatpho::json_eval {
  local document filter
  dybatpho::expect_args document filter -- "$@"
  __dybatpho_json_need_jq
  jq -c "${filter}" <<< "${document}"
}

#######################################
# @description Evaluate a `jq` filter and print the result as a bare scalar.
# Strings come back without surrounding quotes, so the result drops straight
# into a shell variable; an object or an array is printed as pretty JSON.
# @example
#   local text
#   text=$(dybatpho::json_get "${response}" '.choices[0].message.content // ""')
#
# @arg $1 string JSON document
# @arg $2 string `jq` filter
# @stdout Filter result, unquoted for strings
# @exitcode 0 The filter succeeded
# @exitcode other `jq`'s own exit code for an invalid document or filter
# @exitcode 127 `jq` is not installed
# @see dybatpho::json_eval
#######################################
function dybatpho::json_get {
  local document filter
  dybatpho::expect_args document filter -- "$@"
  __dybatpho_json_need_jq
  jq -r "${filter}" <<< "${document}"
}

#######################################
# @description Read several values of a JSON document into variables with one
#   `jq` call, instead of one call per field. Each variable gets its filter's
#   first output: a string as it is, any other value as compact JSON, and
#   nothing at all or `null` as an empty string. Values may hold newlines.
# @example
#   local status node attempts
#   dybatpho::json_read "${state}" status=.status node='.lease.node // ""' attempts='.attempts // 0'
#
# @arg $1 string JSON document
# @arg $@ string `name=filter` pairs: the variable to set and the `jq` filter that gives its value
# @set The named variables
# @exitcode 0 Every variable was set
# @exitcode 1 The text holds no document, as a blank one, or several; no variable is set then
# @exitcode other `jq`'s own exit code for an invalid document or filter; no variable is set then
# @exitcode 127 `jq` is not installed
# @tip A default is plain `jq`: `port='.port // 8080'`
#######################################
function dybatpho::json_read {
  (($# >= 2)) || dybatpho::die "${FUNCNAME[0]}: Expected: document name=filter..."
  local __dybatpho_json_read_doc="$1"
  shift
  __dybatpho_json_need_jq
  local -a __dybatpho_json_read_names=() __dybatpho_json_read_values=()
  local __dybatpho_json_read_spec __dybatpho_json_read_name __dybatpho_json_read_filter __dybatpho_json_read_program=""
  for __dybatpho_json_read_spec in "$@"; do
    __dybatpho_json_read_name="${__dybatpho_json_read_spec%%=*}"
    __dybatpho_json_read_filter="${__dybatpho_json_read_spec#*=}"
    if [[ "${__dybatpho_json_read_spec}" != *=* || -z "${__dybatpho_json_read_filter}" ]] \
      || [[ ! "${__dybatpho_json_read_name}" =~ ^[A-Za-z_][A-Za-z0-9_]*$ ]] \
      || [[ "${__dybatpho_json_read_name}" == __dybatpho* ]]; then
      dybatpho::die "${FUNCNAME[0]}: Expected name=filter with a variable name, got '${__dybatpho_json_read_spec}'"
    fi
    __dybatpho_json_read_names+=("${__dybatpho_json_read_name}")
    # Exactly one value per filter, so the values line up with the names.
    # The newline ends a `#` comment the filter may close with.
    __dybatpho_json_read_program+="${__dybatpho_json_read_program:+, }(first((${__dybatpho_json_read_filter}"
    __dybatpho_json_read_program+=$'\n'"), null)"
    # Each value ends in a NUL `-j` writes as it is: `--raw-output0` would say the
    # same, but only from jq 1.7. A value holding a NUL would split, so it is refused.
    __dybatpho_json_read_program+=' | if . == null then "" elif type == "string" then . else tojson end'
    __dybatpho_json_read_program+=' | if test("\u0000") then error("a value holds a NUL character") else . end'
    __dybatpho_json_read_program+=' | . + "\u0000")'
  done

  # NUL-separated, so a value may hold newlines; the last record carries jq's status.
  local __dybatpho_json_read_value __dybatpho_json_read_rc
  while IFS= read -r -d '' __dybatpho_json_read_value; do
    __dybatpho_json_read_values+=("${__dybatpho_json_read_value}")
  done < <(
    # Caught, not left to errexit: a failing jq would end the substitution before its status is sent.
    __dybatpho_json_read_rc=0
    # shellcheck disable=SC2312 # the status is caught on this line and sent as the last record
    jq -j "${__dybatpho_json_read_program}" <<< "${__dybatpho_json_read_doc}" || __dybatpho_json_read_rc=$?
    printf 'rc:%s\0' "${__dybatpho_json_read_rc}"
  )
  ((${#__dybatpho_json_read_values[@]})) || dybatpho::die "${FUNCNAME[0]}: Cannot read the values jq gave"
  local __dybatpho_json_read_status="${__dybatpho_json_read_values[${#__dybatpho_json_read_values[@]} - 1]#rc:}"
  [[ "${__dybatpho_json_read_status}" =~ ^[0-9]{1,3}$ ]] || dybatpho::die "${FUNCNAME[0]}: Cannot read jq's status"
  __dybatpho_json_read_status=$((10#${__dybatpho_json_read_status}))
  ((__dybatpho_json_read_status == 0)) || return "${__dybatpho_json_read_status}"
  # A blank text holds no document and a stream several: either gives another count.
  ((${#__dybatpho_json_read_values[@]} == ${#__dybatpho_json_read_names[@]} + 1)) || return 1
  local -i __dybatpho_json_read_at __dybatpho_json_read_end=${#__dybatpho_json_read_names[@]}
  for ((__dybatpho_json_read_at = 0; __dybatpho_json_read_at < __dybatpho_json_read_end; __dybatpho_json_read_at++)); do
    printf -v "${__dybatpho_json_read_names[__dybatpho_json_read_at]}" '%s' \
      "${__dybatpho_json_read_values[__dybatpho_json_read_at]}"
  done
}

#######################################
# @description Return success when a JSON document held in a variable is valid.
# @example
#   dybatpho::json_valid "${answer}" || dybatpho::warn "The model did not return JSON"
#
# @arg $1 string Candidate document
# @exitcode 0 The document parses as JSON
# @exitcode 1 The document is not valid JSON
# @exitcode 127 `jq` is not installed
#######################################
function dybatpho::json_valid {
  local document
  dybatpho::expect_args document -- "$@"
  __dybatpho_json_need_jq
  __dybatpho_json_parses jq "${document}"
}

#######################################
# @description Stop unless `jq` is installed.
#   Every filter the module runs, the caller's and its own, goes through `jq`,
#   so this is the one dependency every helper but `dybatpho::json_string`
#   shares. Other modules name this helper when they check that `json` is
#   loaded, which is why it carries no answer of its own to read.
# @noargs
# @exitcode 0 `jq` is installed
# @exitcode 127 Stop the script because it is not
# @internal
#######################################
function __dybatpho_json_need_jq {
  dybatpho::is command jq && return 0
  local caller
  __dybatpho_helpers_public_caller_into caller
  dybatpho::die "${caller}: jq is not installed; the json module runs every filter through jq" 127
}

#######################################
# @description Stop unless the `yq` on `PATH` is the Go `yq`, v4 or newer.
#   Two unrelated programs answer to `yq`: the Go one this module calls, and a
#   Python wrapper around `jq` whose command line is different enough that
#   every call would fail, or worse, succeed with something else. The version
#   line tells them apart -- the Go one says `version v4.x`, the Python one
#   `yq 3.x` -- and the verdict is remembered for as long as `PATH` is
#   unchanged, so the check costs one fork per script rather than one per call.
# @noargs
# @set __DYBATPHO_JSON_YQ_PATH The `PATH` under which the `yq` was accepted
# @exitcode 0 The Go `yq` v4 or newer is installed
# @exitcode 127 Stop the script because it is missing, the Python `yq`, or too old
# @internal
#######################################
function __dybatpho_json_need_yq {
  if [[ "${__DYBATPHO_JSON_YQ_PATH-}" == "${PATH}" ]] && dybatpho::is command yq; then
    return 0
  fi
  local caller version wanted="YAML support needs the Go yq v4 or newer (https://github.com/mikefarah/yq)"
  __dybatpho_helpers_public_caller_into caller
  dybatpho::is command yq || dybatpho::die "${caller}: yq is not installed; ${wanted}" 127
  version=$(command yq --version 2>&1) || version=""
  if [[ "${version}" =~ version\ v?([0-9]+)\. ]]; then
    ((10#${BASH_REMATCH[1]} >= 4)) \
      || dybatpho::die "${caller}: the yq on PATH is too old (${version}); ${wanted}" 127
  elif [[ "${version}" =~ ^yq\ [0-9] ]]; then
    dybatpho::die "${caller}: the yq on PATH is the Python yq (${version}), not the Go one; ${wanted}" 127
  else
    dybatpho::die "${caller}: cannot tell which yq is on PATH (${version:-no version}); ${wanted}" 127
  fi
  __DYBATPHO_JSON_YQ_PATH="${PATH}"
}

#######################################
# @description Read a YAML document into compact JSON, into a named variable.
#   `yq` picks the parser from the file extension, so a `.toml` or `.json`
#   file is read in its own format and anything else, stdin included, as YAML.
#   A stream of several documents becomes one JSON value per line.
# @arg $1 string Name of the variable receiving the JSON
# @arg $2 string YAML file path or `-` for stdin
# @set The named variable
# @exitcode 0 The document was read
# @exitcode other `yq`'s own exit code when it cannot be read
# @internal
#######################################
function __dybatpho_json_read_yaml_into {
  local -n __dybatpho_json_read_out="$1"
  local __dybatpho_json_read_input="$2"
  __dybatpho_json_guard_paths __dybatpho_json_read_input
  __dybatpho_json_read_out=$(yq -o=json -I=0 '.' "${__dybatpho_json_read_input}")
}

#######################################
# @description Suspend `set -x` while a caller's value is handled, so the
#   trace does not print it.
# @arg $1 string Name of the variable receiving `true` when the trace was on
# @set The named variable
# @internal
#######################################
function __dybatpho_json_trace_off {
  local -n __dybatpho_json_trace_state="$1"
  __dybatpho_json_trace_state=false
  if [[ "$-" == *x* ]]; then
    __dybatpho_json_trace_state=true
    { set +x; } 2> /dev/null
  fi
}

#######################################
# @description Resume the trace `__dybatpho_json_trace_off` suspended.
# @arg $1 string The state it handed back
# @internal
#######################################
function __dybatpho_json_trace_on {
  # The test runs while the trace is still off, so kcov cannot see it.
  # dyshellint disable=BSG034 # this resumes the trace the caller already had on
  [[ "${1-}" == true ]] && set -x # kcov(skip)
  return 0
}

#######################################
# @description Prefix `./` to each named input path that starts with `-`.
#   `jq` and `yq` would read a file named `--slurp` as an option, and their
#   handling of `--` differs between versions, so such a name is spelled as a
#   relative path instead. A lone `-`, which means stdin, is left alone.
# @arg $@ string Names of the variables holding input paths
# @set The named variables
# @internal
#######################################
function __dybatpho_json_guard_paths {
  local __dybatpho_json_guard_name
  for __dybatpho_json_guard_name in "$@"; do
    local -n __dybatpho_json_guard_path="${__dybatpho_json_guard_name}"
    [[ "${__dybatpho_json_guard_path}" != -?* ]] \
      || __dybatpho_json_guard_path="./${__dybatpho_json_guard_path}"
    unset -n __dybatpho_json_guard_path
  done
}

#######################################
# @description Run a `jq -e` test and fold its "no output" status into a plain failure.
#   `jq -e` exits 1 when the last output is `false` or `null` and 4 when there
#   is none; both mean the document does not satisfy the filter. Any other
#   status is an error and is returned unchanged.
# @arg $@ string The `jq` command line to run
# @exitcode 0 The filter succeeded
# @exitcode 1 It did not
# @exitcode other `jq`'s own exit code for an invalid document or filter
# @internal
#######################################
function __dybatpho_json_test {
  # The command run is `jq`, an external program that sees no shell locals.
  # dyshellint disable=BSG015 # reviewed in test/scope-leak.allow
  local status=0
  "$@" > /dev/null || status=$?
  ((status != 4)) || status=1
  return "${status}"
}

#######################################
# @description Store one finished path segment, tagged with its kind.
#   A segment of digits only that was written without any escape addresses an
#   array element and is stored as `#<number>`; every other segment is an
#   object key, stored as `:<key>`.
# @arg $1 string Name of the array receiving the segment
# @arg $2 string Segment text
# @arg $3 string `true` when the segment contained an escape
# @set The named array
# @exitcode 0 The segment was stored
# @exitcode 1 The segment is empty, or an index too long to be a number
# @internal
#######################################
function __dybatpho_json_path_push {
  local -n __dybatpho_json_push_out="$1"
  local __dybatpho_json_push_segment="$2"
  [[ -n "${__dybatpho_json_push_segment}" ]] || return 1
  if [[ "$3" != true && "${__dybatpho_json_push_segment}" =~ ^[0-9]+$ ]]; then
    ((${#__dybatpho_json_push_segment} <= 18)) || return 1
    __dybatpho_json_push_out+=("#$((10#${__dybatpho_json_push_segment}))")
  else
    __dybatpho_json_push_out+=(":${__dybatpho_json_push_segment}")
  fi
}

#######################################
# @description Split a path such as `spec.ports.0.name` into tagged segments.
#   Segments are separated by `.`, and one leading `.` is accepted so a path
#   reads the way a filter would write it. A backslash makes the next character
#   literal: `\.` is a dot inside a key, `\\` a backslash, and `\0` the object
#   key `0` rather than the first array element.
# @arg $1 string Name of the array receiving the segments
# @arg $2 string Path to split
# @set The named array
# @exitcode 0 The path is valid
# @exitcode 1 The path is empty, has an empty segment, or ends in a lone `\`
# @internal
#######################################
function __dybatpho_json_path_split {
  local -n __dybatpho_json_split_out="$1"
  local __dybatpho_json_split_path="${2-}"
  __dybatpho_json_split_out=()
  [[ "${__dybatpho_json_split_path}" == .* ]] \
    && __dybatpho_json_split_path="${__dybatpho_json_split_path:1}"
  [[ -n "${__dybatpho_json_split_path}" ]] || return 1

  local __dybatpho_json_split_segment="" __dybatpho_json_split_char
  local __dybatpho_json_split_escaped=false __dybatpho_json_split_literal=false
  local __dybatpho_json_split_index
  for ((__dybatpho_json_split_index = 0;  \
  __dybatpho_json_split_index < ${#__dybatpho_json_split_path};  \
  __dybatpho_json_split_index++)); do
    __dybatpho_json_split_char="${__dybatpho_json_split_path:__dybatpho_json_split_index:1}"
    if [[ "${__dybatpho_json_split_escaped}" == true ]]; then
      __dybatpho_json_split_segment+="${__dybatpho_json_split_char}"
      __dybatpho_json_split_escaped=false
    elif [[ "${__dybatpho_json_split_char}" == $'\\' ]]; then
      __dybatpho_json_split_escaped=true
      __dybatpho_json_split_literal=true
    elif [[ "${__dybatpho_json_split_char}" == '.' ]]; then
      __dybatpho_json_path_push "$1" "${__dybatpho_json_split_segment}" \
        "${__dybatpho_json_split_literal}" || return 1
      __dybatpho_json_split_segment=""
      __dybatpho_json_split_literal=false
    else
      __dybatpho_json_split_segment+="${__dybatpho_json_split_char}"
    fi
  done
  [[ "${__dybatpho_json_split_escaped}" == false ]] || return 1
  __dybatpho_json_path_push "$1" "${__dybatpho_json_split_segment}" \
    "${__dybatpho_json_split_literal}"
}

#######################################
# @description Encode tagged path segments as a JSON array for `jq`.
# @arg $1 string Name of the variable receiving the array, such as `["a",0]`
# @arg $@ string Tagged segments from `__dybatpho_json_path_split`
# @set The named variable
# @internal
#######################################
function __dybatpho_json_path_array_into {
  local -n __dybatpho_json_array_out="$1"
  shift
  local __dybatpho_json_array_text="" __dybatpho_json_array_item __dybatpho_json_array_quoted
  for __dybatpho_json_array_item in "$@"; do
    [[ -n "${__dybatpho_json_array_text}" ]] && __dybatpho_json_array_text+=","
    if [[ "${__dybatpho_json_array_item}" == "#"* ]]; then
      __dybatpho_json_array_text+="${__dybatpho_json_array_item:1}"
    else
      __dybatpho_json_escape_into __dybatpho_json_array_quoted "${__dybatpho_json_array_item:1}"
      __dybatpho_json_array_text+="${__dybatpho_json_array_quoted}"
    fi
  done
  __dybatpho_json_array_out="[${__dybatpho_json_array_text}]"
}

#######################################
# @description Run a command and send its output to stdout or to a file.
#   The output is captured in full before anything is written, so a failing
#   command leaves the destination untouched, and the destination may be the
#   very file the command reads.
# @arg $1 string Destination file, or empty for stdout
# @arg $@ string Command to run
# @stdout The command's output when no destination is given
# @exitcode 0 The command succeeded and its output was delivered
# @exitcode other The command's own exit code
# @internal
#######################################
function __dybatpho_json_emit {
  # The command run is `jq` or `env`, external programs that see no shell locals.
  # dyshellint disable=BSG015 # reviewed in test/scope-leak.allow
  local output="$1"
  shift
  if [[ -z "${output}" ]]; then
    "$@"
    return
  fi
  # The command run is `jq` or `env`, external programs that see no shell locals.
  # dyshellint disable=BSG015 # reviewed in test/scope-leak.allow
  local result
  result=$("$@") || return
  printf '%s\n' "${result}" | dybatpho::file_write_atomic "${output}"
}

#######################################
# @description Return success when text parses as a JSON value.
#   Unlike `jq -e`, this accepts `null` and `false`, which are values a caller
#   may well want to store. Blank text is refused: `jq` and `yq` both read it
#   as an empty stream and would call it valid, but it holds no value. The YAML
#   editors check with `yq`, so a value they store does not need `jq` as well.
# @arg $1 string Command to check with, `yq` or `jq`
# @arg $2 string Candidate JSON text
# @exitcode 0 The text is a JSON value
# @exitcode 1 The text does not parse
# @internal
#######################################
function __dybatpho_json_parses {
  [[ "$2" == *[![:space:]]* ]] || return 1
  if [[ "$1" == yq ]]; then
    yq -o=json -I=0 -p=json '.' <<< "$2" &> /dev/null
  else
    jq empty <<< "$2" &> /dev/null
  fi
}

#######################################
# @description Shared body of `json_set` and `yaml_set`.
# @arg $1 string Public function name, for messages
# @arg $2 string `json` or `yaml`
# @arg $@ string The public function's own arguments
# @internal
#######################################
function __dybatpho_json_set {
  local caller="$1" format="$2"
  shift 2
  local typed=false
  if [[ "${1-}" == "--json" ]]; then
    typed=true
    shift
  fi
  (($# >= 3 && $# <= 4)) \
    || dybatpho::die "${caller}: Expected [--json] <input> <path> <value> [output], got $# arguments"
  local input="$1" path="$2" value="$3" output="${4-}"

  local -a segments=()
  __dybatpho_json_path_split segments "${path}" \
    || dybatpho::die "${caller}: Invalid path: '${path}'"

  local backend=yq
  if [[ "${format}" == json ]]; then
    __dybatpho_json_need_jq
    backend=jq
  else
    __dybatpho_json_need_yq
  fi
  if [[ "${typed}" == true ]]; then
    __dybatpho_json_parses "${backend}" "${value}" \
      || dybatpho::die "${caller}: Value is not valid JSON"
  fi

  local message="Cannot set '${path}': it passes through a value that is not an object or array of the matching kind"
  local -x __dybatpho_json_error="${message}"
  # The value reaches `jq` and `yq` through a here-string on its own
  # descriptor, never as an argument or in the environment: either holds
  # 128 KiB at most, and arguments are world-readable in `/proc/<pid>/cmdline`.
  # The here-string ends in a newline, which the filter takes off again.
  local value_fd status=0
  exec {value_fd}<<< "${value}"
  __dybatpho_json_guard_paths input

  if [[ "${backend}" == jq ]]; then
    local path_array
    __dybatpho_json_path_array_into path_array ${segments[@]+"${segments[@]}"}
    # shellcheck disable=SC2016 # `$value` is jq's, not the shell's
    local stored='$value | rtrimstr("\n")'
    [[ "${typed}" == true ]] && stored+=' | fromjson'
    __dybatpho_json_emit "${output}" jq --argjson path "${path_array}" --rawfile value "/dev/fd/${value_fd}" \
      "try setpath(\$path; ${stored}) catch error(\$ENV.__dybatpho_json_error)" "${input}" || status=$?
    exec {value_fd}<&-
    return "${status}"
  fi

  # A YAML document is edited by `yq` itself rather than through JSON, which is
  # what keeps its comments and layout. The path is not a filter a caller
  # wrote: it is turned into this expression here, segment by segment.
  #
  # Each segment reaches yq through its own environment variable, so nothing
  # the caller wrote is ever parsed as part of the expression. The guards make
  # yq refuse what jq refuses: yq would otherwise ignore an assignment through
  # a scalar, and store a numeric segment as a key of an object.
  #
  # The guards read each parent as `.[a] | .[b]` and match its tag with one
  # regular expression: on a key that is missing, yq answers `!=`, `and` and
  # `or` wrongly, and a chained `.[a][b]` compares differently from a pipe.
  local filter="" parent="." target="" accessor kind index=0 segment
  for segment in ${segments[@]+"${segments[@]}"}; do
    local -x "__dybatpho_json_s${index}=${segment:1}"
    if [[ "${segment}" == "#"* ]]; then
      kind=seq
      accessor="[env(__dybatpho_json_s${index})]"
    else
      kind=map
      accessor="[strenv(__dybatpho_json_s${index})]"
    fi
    filter+="with(select(${parent} | tag | test(\"^!!(${kind}|null)\$\") | not);"
    filter+=" error(strenv(__dybatpho_json_error))) | "
    if [[ "${parent}" == "." ]]; then
      parent=".${accessor}"
    else
      parent+=" | .${accessor}"
    fi
    target+="${accessor}"
    index=$((index + 1))
  done
  parent=".${target}"
  local stored="load_str(\"/dev/fd/${value_fd}\") | sub(\"\\n\$\"; \"\")"
  if [[ "${typed}" == true ]]; then
    filter+="${parent} = (${stored} | from_json)"
  else
    filter+="${parent} = (${stored})"
  fi
  __dybatpho_json_emit "${output}" yq eval "-o=${format}" "${filter}" "${input}" || status=$?
  exec {value_fd}<&-
  return "${status}"
}

#######################################
# @description Shared body of `json_del` and `yaml_del`.
# @arg $1 string Public function name, for messages
# @arg $2 string `json` or `yaml`
# @arg $@ string The public function's own arguments
# @internal
#######################################
function __dybatpho_json_del {
  local caller="$1" format="$2"
  shift 2
  (($# >= 2 && $# <= 3)) \
    || dybatpho::die "${caller}: Expected <input> <path> [output], got $# arguments"
  local input="$1" path="$2" output="${3-}"

  local -a segments=()
  __dybatpho_json_path_split segments "${path}" \
    || dybatpho::die "${caller}: Invalid path: '${path}'"

  local backend=yq
  if [[ "${format}" == json ]]; then
    __dybatpho_json_need_jq
    backend=jq
  else
    __dybatpho_json_need_yq
  fi
  __dybatpho_json_guard_paths input

  if [[ "${backend}" == jq ]]; then
    local path_array
    __dybatpho_json_path_array_into path_array ${segments[@]+"${segments[@]}"}
    # A path that runs through a scalar, or indexes the wrong kind of
    # container, names nothing, and deleting nothing is not an error.
    # shellcheck disable=SC2016 # `$path` and `$document` are jq variables
    __dybatpho_json_emit "${output}" jq --argjson path "${path_array}" \
      '. as $document | try delpaths([$path]) catch $document' "${input}"
    return
  fi

  # Walking `.[] | select(key == ...)` rather than indexing keeps yq from
  # padding an array with nulls up to an index that was never there.
  local -a environment=()
  local selector="" index=0 segment
  for segment in ${segments[@]+"${segments[@]}"}; do
    environment+=("__dybatpho_json_s${index}=${segment:1}")
    [[ -n "${selector}" ]] && selector+=" | "
    if [[ "${segment}" == "#"* ]]; then
      selector+=".[] | select(key == env(__dybatpho_json_s${index}))"
    else
      selector+=".[] | select(key == strenv(__dybatpho_json_s${index}))"
    fi
    index=$((index + 1))
  done
  __dybatpho_json_emit "${output}" env ${environment[@]+"${environment[@]}"} \
    yq eval "-o=${format}" "del(${selector})" "${input}"
}

#######################################
# @description Shared body of `json_merge` and `yaml_merge`.
# @arg $1 string Public function name, for messages
# @arg $2 string `json` or `yaml`
# @arg $@ string The public function's own arguments
# @internal
#######################################
function __dybatpho_json_merge {
  local caller="$1" format="$2"
  shift 2
  (($# >= 2 && $# <= 3)) \
    || dybatpho::die "${caller}: Expected <base> <overlay> [output], got $# arguments"
  local base="$1" overlay="$2" output="${3-}"
  local message="Cannot merge: both documents must be objects"

  local backend=yq
  if [[ "${format}" == json ]]; then
    __dybatpho_json_need_jq
    backend=jq
  else
    __dybatpho_json_need_yq
  fi
  __dybatpho_json_guard_paths base overlay

  if [[ "${backend}" == jq ]]; then
    # kcov(disabled) - a jq program spread over two lines: data, not Bash commands
    # shellcheck disable=SC2016 # `$message` is a jq variable
    local program='if length == 2 and (.[0] | type) == "object" and (.[1] | type) == "object"
       then .[0] * .[1] else error($message) end'
    # kcov(enabled)
    __dybatpho_json_emit "${output}" jq -s --arg message "${message}" "${program}" "${base}" "${overlay}"
    return
  fi

  # kcov(disabled) - a yq program spread over two lines: data, not Bash commands
  local program='[.] | with(select((length == 2 and (.[0] | tag) == "!!map" and (.[1] | tag) == "!!map") | not);
     error(strenv(__dybatpho_json_error))) | .[0] * .[1]'
  # kcov(enabled)
  __dybatpho_json_emit "${output}" env "__dybatpho_json_error=${message}" \
    yq eval-all "-o=${format}" "${program}" "${base}" "${overlay}"
}

#######################################
# @description Set the value at a path in a JSON document.
#   The path is a list of keys separated by `.`, such as `spec.ports.0.name`,
#   where a segment of digits indexes an array. Missing objects and arrays on
#   the way are created. The value is stored as a string unless `--json` says
#   it is a JSON document, which is how a number, a boolean, `null`, an array,
#   or an object is written.
# @example
#   dybatpho::json_set package.json version 2.0.0 package.json
#
# @example
#   dybatpho::json_set --json config.json server.ports '[80,443]'
#
# @arg $1 string? `--json`: parse the value as JSON instead of storing a string
# @arg $2 string JSON file path or `-` for stdin
# @arg $3 string Path to set; `\.` is a dot inside a key, and `\0` the key `0`
# @arg $4 string Value to store
# @arg $5 string? Output file path, which may be the input file
# @stdout Pretty JSON when no output file is provided
# @exitcode 0 The value was set
# @exitcode 1 Invalid arguments, path, or `--json` value
# @exitcode other `jq`'s exit code when the input is invalid or the path runs through a scalar
# @exitcode 127 `jq` is not installed
# @note The path reaches `jq` as an argument and the value through a file
#   descriptor, never as part of the expression, so neither needs escaping and
#   a value may be of any size
# @tip The output file is written atomically after the whole result is known, so a failure leaves it untouched
#######################################
function dybatpho::json_set {
  # The value must not reach a `set -x` trace.
  local __dybatpho_json_trace __dybatpho_json_status=0
  __dybatpho_json_trace_off __dybatpho_json_trace
  __dybatpho_json_set "${FUNCNAME[0]}" json "$@" || __dybatpho_json_status=$?
  __dybatpho_json_trace_on "${__dybatpho_json_trace}"
  return "${__dybatpho_json_status}"
}

#######################################
# @description Edit a JSON file with a `jq` filter, in place, writing only
#   when the document changes. A missing file is read as `{}`; the filter must
#   give exactly one document; and a result equal to what the file holds,
#   keys in any order, leaves the file untouched, modification time included.
#   It is the edit `json_set` cannot express: append to an array if absent,
#   rename a key, drop the entries that match.
# @example
#   dybatpho::json_edit --mkdir "${HOME}/.config/app/servers.json" \
#     '.servers |= ((. // []) + [$name] | unique)' --arg name "${server}"
#
# @arg $1 string? `--mkdir` to create the file's directory when it is missing
# @arg $2 string JSON file path
# @arg $3 string `jq` filter
# @arg $@ string More `jq` options after the filter, such as `--arg name value` or `--argjson name json`
# @exitcode 0 The file was written
# @exitcode 9 The document did not change, and the file was left alone
# @exitcode other `jq`'s own exit code for an invalid document or filter, or a filter giving no or several
#   documents; the file is left alone
# @exitcode 127 `jq` is not installed
# @tip Pass values with `--arg`, never inside the filter: they are then data, not code
#######################################
function dybatpho::json_edit {
  # Values passed with `--arg` must not reach a `set -x` trace, the argument checks included.
  local __dybatpho_json_trace __dybatpho_json_status=0
  __dybatpho_json_trace_off __dybatpho_json_trace
  __dybatpho_json_edit "${FUNCNAME[0]}" "$@" || __dybatpho_json_status=$?
  __dybatpho_json_trace_on "${__dybatpho_json_trace}"
  return "${__dybatpho_json_status}"
}

#######################################
# @description The work of `dybatpho::json_edit`, run with tracing off.
# @arg $1 string Public function name, for messages
# @arg $@ string The public function's own arguments
# @exitcode 0 Written; 9 unchanged; other: `jq`'s status
# @internal
#######################################
function __dybatpho_json_edit {
  local caller="$1" mkdir=false
  shift
  if [[ "${1-}" == "--mkdir" ]]; then
    mkdir=true
    shift
  fi
  (($# >= 2)) || dybatpho::die "${caller}: Expected [--mkdir] <file> <filter> [jq options], got $# arguments"
  local file="$1" filter="$2" current="{}" result
  shift 2
  [[ -n "${file}" && "${file}" != "-" ]] || dybatpho::die "${caller}: Expected a file to edit, got '${file}'"
  __dybatpho_json_need_jq
  __dybatpho_json_guard_paths file
  # An empty file, as one just created with `touch`, is `{}` like a missing one.
  if [[ -s "${file}" ]]; then
    current="$(< "${file}")" || return 1
  fi
  # Exactly one document in, and one out: a filter with none or several would leave
  # the file unreadable. The newline ends a `#` comment the filter may close with.
  local program
  printf -v program '%s[.[0] | %s\n] | if length == 1 then .[0] else error("%s") end' \
    'if length != 1 then error("the file holds \(length) documents") else . end | ' "${filter}" \
    'the filter gave \(length) documents'
  result="$(jq -s "$@" "${program}" <<< "${current}")" || return
  if [[ -s "${file}" ]]; then
    local before after
    before="$(jq -S -c . <<< "${current}")" || return
    after="$(jq -S -c . <<< "${result}")" || return
    [[ "${before}" != "${after}" ]] || return 9
  fi
  local -a options=()
  [[ "${mkdir}" == false ]] || options=(--mkdir)
  local status=0
  printf '%s\n' "${result}" | dybatpho::file_write_if_changed ${options[@]+"${options[@]}"} "${file}" || status=$?
  return "${status}"
}

#######################################
# @description Remove the value at a path from a JSON document.
#   Paths use the same syntax as `dybatpho::json_set`. Deleting a path that does
#   not exist leaves the document unchanged, and deleting an array element
#   shifts the ones after it.
# @example
#   dybatpho::json_del package.json scripts.prepublish package.json
#
# @arg $1 string JSON file path or `-` for stdin
# @arg $2 string Path to remove
# @arg $3 string? Output file path, which may be the input file
# @stdout Pretty JSON when no output file is provided
# @exitcode 0 The path was removed or was already absent
# @exitcode 1 Invalid arguments or path
# @exitcode other `jq`'s exit code when the input is invalid
# @exitcode 127 `jq` is not installed
#######################################
function dybatpho::json_del {
  __dybatpho_json_del "${FUNCNAME[0]}" json "$@"
}

#######################################
# @description Deep-merge two JSON objects, the overlay winning.
#   Objects present in both are merged key by key; any other value, arrays
#   included, is replaced by the overlay's. Both documents must be objects.
# @example
#   dybatpho::json_merge defaults.json local.json > effective.json
#
# @arg $1 string Base JSON file path, or `-` for stdin
# @arg $2 string Overlay JSON file path, or `-` for stdin
# @arg $3 string? Output file path, which may be either input
# @stdout Pretty JSON when no output file is provided
# @exitcode 0 The documents were merged
# @exitcode 1 Invalid arguments
# @exitcode other `jq`'s exit code when a document is not an object or is invalid
# @exitcode 127 `jq` is not installed
#######################################
function dybatpho::json_merge {
  __dybatpho_json_merge "${FUNCNAME[0]}" json "$@"
}

#######################################
# @description Set the value at a path in a YAML document.
#   Paths and `--json` work as in `dybatpho::json_set`. The edit is made by
#   `yq` itself, not through JSON, so comments and the rest of the document's
#   layout are kept as `yq` keeps them; this needs `yq` but not `jq`.
# @example
#   dybatpho::yaml_set compose.yaml services.app.image 'app:2.0' compose.yaml
#
# @example
#   dybatpho::yaml_set --json values.yaml replicas 3
#
# @arg $1 string? `--json`: parse the value as JSON instead of storing a string
# @arg $2 string YAML file path or `-` for stdin
# @arg $3 string Path to set
# @arg $4 string Value to store
# @arg $5 string? Output file path, which may be the input file
# @stdout YAML when no output file is provided
# @exitcode 0 The value was set
# @exitcode 1 Invalid arguments, path, or `--json` value
# @exitcode other `yq`'s exit code when the input is invalid or the path runs through a scalar
# @exitcode 127 The Go `yq` v4 is not installed
#######################################
function dybatpho::yaml_set {
  # The value must not reach a `set -x` trace.
  local __dybatpho_json_trace __dybatpho_json_status=0
  __dybatpho_json_trace_off __dybatpho_json_trace
  __dybatpho_json_set "${FUNCNAME[0]}" yaml "$@" || __dybatpho_json_status=$?
  __dybatpho_json_trace_on "${__dybatpho_json_trace}"
  return "${__dybatpho_json_status}"
}

#######################################
# @description Remove the value at a path from a YAML document.
#   Paths work as in `dybatpho::json_set`, and an absent path is not an error.
# @example
#   dybatpho::yaml_del compose.yaml services.debug compose.yaml
#
# @arg $1 string YAML file path or `-` for stdin
# @arg $2 string Path to remove
# @arg $3 string? Output file path, which may be the input file
# @stdout YAML when no output file is provided
# @exitcode 0 The path was removed or was already absent
# @exitcode 1 Invalid arguments or path
# @exitcode other `yq`'s exit code when the input is invalid
# @exitcode 127 The Go `yq` v4 is not installed
#######################################
function dybatpho::yaml_del {
  __dybatpho_json_del "${FUNCNAME[0]}" yaml "$@"
}

#######################################
# @description Deep-merge two YAML mappings, the overlay winning.
#   Merging follows `dybatpho::json_merge`: mappings merge key by key, and
#   every other value is replaced by the overlay's.
# @example
#   dybatpho::yaml_merge values.yaml values-prod.yaml > rendered.yaml
#
# @arg $1 string Base YAML file path, or `-` for stdin
# @arg $2 string Overlay YAML file path, or `-` for stdin
# @arg $3 string? Output file path, which may be either input
# @stdout YAML when no output file is provided
# @exitcode 0 The documents were merged
# @exitcode 1 Invalid arguments
# @exitcode other `yq`'s exit code when a document is not a mapping or is invalid
# @exitcode 127 The Go `yq` v4 is not installed
#######################################
function dybatpho::yaml_merge {
  __dybatpho_json_merge "${FUNCNAME[0]}" yaml "$@"
}

#######################################
# @description Read a TOML document into JSON, run a JSON editor on it, and
#   write the result back as TOML with `dybatpho::json_to_toml`'s encoder.
#   The editor reads the document on stdin and prints the edited JSON.
# @arg $1 string Public function name, for messages
# @arg $2 string Output file path, or empty for stdout
# @arg $3 string TOML file path or `-` for stdin
# @arg $@ string The editor command
# @stdout TOML when no output file is provided
# @exitcode 0 Edited and written
# @exitcode other The exit code of `yq`, the editor, or the encoder
# @internal
#######################################
function __dybatpho_json_toml_edit {
  local __dybatpho_json_toml_edit_caller="$1" __dybatpho_json_toml_edit_output="$2"
  local __dybatpho_json_toml_edit_doc
  __dybatpho_json_read_toml_into __dybatpho_json_toml_edit_doc "$3" "$1" || return
  shift 3
  __dybatpho_json_toml_edit_doc="$("$@" <<< "${__dybatpho_json_toml_edit_doc}")" || return
  __dybatpho_json_emit "${__dybatpho_json_toml_edit_output}" __dybatpho_json_encode_toml \
    "${__dybatpho_json_toml_edit_doc}" "${__dybatpho_json_toml_edit_caller}"
}

#######################################
# @description Set the value at a path in a TOML document.
#   Paths and `--json` work as in `dybatpho::json_set`. The document goes
#   through JSON and is written back by the encoder of
#   `dybatpho::json_to_toml`: plain keys first, then tables, then arrays of
#   tables, and a key quoted when it needs it.
# @example
#   dybatpho::toml_set Cargo.toml package.version 2.0.0 Cargo.toml
#
# @example
#   dybatpho::toml_set --json pyproject.toml tool.black.line-length 100 pyproject.toml
#
# @arg $1 string? `--json`: parse the value as JSON instead of storing a string
# @arg $2 string TOML file path or `-` for stdin
# @arg $3 string Path to set
# @arg $4 string Value to store
# @arg $5 string? Output file path, which may be the input file
# @stdout TOML when no output file is provided
# @exitcode 0 The value was set
# @exitcode 1 Invalid arguments, path, or `--json` value, or a result that would read back differently
# @exitcode other The exit code of `yq` or `jq` when the input is invalid, the path runs through a scalar,
#   or the value holds a `null`, which TOML cannot write
# @exitcode 127 `jq` or the Go `yq` v4 is not installed
# @warning Comments, key order and the layout of the file are not kept: the document is rewritten from its
#   data. A document holding a date, a time, `inf` or `nan`, which JSON cannot keep, is refused with status 1
#######################################
function dybatpho::toml_set {
  # The value must not reach a `set -x` trace.
  local __dybatpho_json_trace __dybatpho_json_status=0
  __dybatpho_json_trace_off __dybatpho_json_trace
  __dybatpho_json_toml_set "${FUNCNAME[0]}" "$@" || __dybatpho_json_status=$?
  __dybatpho_json_trace_on "${__dybatpho_json_trace}"
  return "${__dybatpho_json_status}"
}

#######################################
# @description The work of `dybatpho::toml_set`, with its arguments checked
#   here, outside the command substitution the JSON edit runs in.
# @arg $1 string Public function name, for messages
# @arg $@ string The public function's own arguments
# @internal
#######################################
function __dybatpho_json_toml_set {
  local caller="$1"
  shift
  local -a flag=()
  if [[ "${1-}" == "--json" ]]; then
    flag=(--json)
    shift
  fi
  (($# >= 3 && $# <= 4)) \
    || dybatpho::die "${caller}: Expected [--json] <input> <path> <value> [output], got $# arguments"
  local -a segments=()
  __dybatpho_json_path_split segments "$2" || dybatpho::die "${caller}: Invalid path: '$2'"
  __dybatpho_json_need_jq
  __dybatpho_json_need_yq
  if ((${#flag[@]})); then
    __dybatpho_json_parses jq "$3" || dybatpho::die "${caller}: Value is not valid JSON"
  fi
  __dybatpho_json_toml_edit "${caller}" "${4-}" "$1" \
    __dybatpho_json_set "${caller}" json ${flag[@]+"${flag[@]}"} - "$2" "$3"
}

#######################################
# @description Remove the value at a path from a TOML document.
#   Paths work as in `dybatpho::json_set`, and an absent path is not an error.
#   The document is rewritten as `dybatpho::toml_set` rewrites it.
# @example
#   dybatpho::toml_del Cargo.toml dependencies.serde Cargo.toml
#
# @arg $1 string TOML file path or `-` for stdin
# @arg $2 string Path to remove
# @arg $3 string? Output file path, which may be the input file
# @stdout TOML when no output file is provided
# @exitcode 0 The path was removed or was already absent
# @exitcode 1 Invalid arguments or path
# @exitcode other The exit code of `yq` or `jq` when the input is invalid
# @exitcode 127 `jq` or the Go `yq` v4 is not installed
# @warning Comments, key order and layout are not kept, as with `dybatpho::toml_set`
#######################################
function dybatpho::toml_del {
  (($# >= 2 && $# <= 3)) \
    || dybatpho::die "${FUNCNAME[0]}: Expected <input> <path> [output], got $# arguments"
  local -a segments=()
  __dybatpho_json_path_split segments "$2" || dybatpho::die "${FUNCNAME[0]}: Invalid path: '$2'"
  __dybatpho_json_need_jq
  __dybatpho_json_need_yq
  __dybatpho_json_untraced __dybatpho_json_toml_edit "${FUNCNAME[0]}" "${3-}" "$1" \
    __dybatpho_json_del "${FUNCNAME[0]}" json - "$2"
}

#######################################
# @description Run a command with `set -x` suspended, so a document held in
#   variables does not reach the trace, and resume it afterwards.
# @arg $@ string The command
# @exitcode other The command's own status
# @internal
#######################################
function __dybatpho_json_untraced {
  local __dybatpho_json_trace __dybatpho_json_status=0
  __dybatpho_json_trace_off __dybatpho_json_trace
  "$@" || __dybatpho_json_status=$?
  __dybatpho_json_trace_on "${__dybatpho_json_trace}"
  return "${__dybatpho_json_status}"
}

#######################################
# @description Deep-merge two TOML documents, the overlay winning.
#   Merging follows `dybatpho::json_merge`: tables merge key by key, and every
#   other value, arrays included, is replaced by the overlay's. The result is
#   written as `dybatpho::toml_set` writes it.
# @example
#   dybatpho::toml_merge config.toml config.local.toml > effective.toml
#
# @arg $1 string Base TOML file path, or `-` for stdin
# @arg $2 string Overlay TOML file path, or `-` for stdin
# @arg $3 string? Output file path, which may be either input
# @stdout TOML when no output file is provided
# @exitcode 0 The documents were merged
# @exitcode 1 Invalid arguments
# @exitcode other The exit code of `yq` when a document is invalid
# @exitcode 127 `jq` or the Go `yq` v4 is not installed
# @warning Comments, key order and layout are not kept, as with `dybatpho::toml_set`
#######################################
function dybatpho::toml_merge {
  (($# >= 2 && $# <= 3)) \
    || dybatpho::die "${FUNCNAME[0]}: Expected <base> <overlay> [output], got $# arguments"
  __dybatpho_json_need_jq
  __dybatpho_json_need_yq
  __dybatpho_json_untraced __dybatpho_json_toml_merge "${FUNCNAME[0]}" "$@"
}

#######################################
# @description The work of `dybatpho::toml_merge`, run with tracing off.
# @arg $1 string Public function name, for messages
# @arg $@ string Base, overlay, and an optional output file
# @internal
#######################################
function __dybatpho_json_toml_merge {
  local caller="$1" base_doc overlay_doc merged
  __dybatpho_json_read_toml_into base_doc "$2" "${caller}" || return
  __dybatpho_json_read_toml_into overlay_doc "$3" "${caller}" || return
  # Both are TOML documents, so both are tables, and their JSON merge cannot fail.
  merged="$(jq -s -c '.[0] * .[1]' <<< "${base_doc}"$'\n'"${overlay_doc}")" || return
  __dybatpho_json_emit "${4-}" __dybatpho_json_encode_toml "${merged}" "${caller}"
}
