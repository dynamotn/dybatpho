# helpers.sh

Utilities for common shell-script helper patterns.

> 🧭 Source: [src/helpers.sh](../src/helpers.sh)
>
> Jump to: [Overview](#overview) · [Usage](#usage) · [See also](#see-also) · [Tips](#tips) · [Reference](#reference)

<a id="overview"></a>

## ✨ Overview

`src/helpers.sh` groups together the small building blocks that many other
modules rely on:

- validating function arguments
- checking environment and tool dependencies
- testing common conditions
- checking several commands or env vars at once
- choosing the first usable value from fallbacks
- assigning default env values
- retrying flaky commands
- opening an interactive breakpoint
- asking the library about itself

That last one is `dybatpho::provides`, `dybatpho::describe` and
`dybatpho::function_list`. The library documents itself in `docs/`, which
answers the question while you are reading; these answer it from the
running shell, where the question actually comes up. They ask Bash rather
than the filesystem: `declare -F` under `extdebug` reports the file and line
a function was defined at, and the documentation comment is sitting just
above that line in the source that was loaded. They live here, in a core
module, because a helper you have to remember to load is one you will not
reach for at a prompt.

### 🌍 Environment

| Variable | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| **`DYBATPHO_RETRY_BASE_DELAY`** | number | no | `2` | First retry delay in seconds |
| **`DYBATPHO_RETRY_MAX_DELAY`** | number | no | `30` | Longest a single retry waits |
| **`DYBATPHO_RETRY_JITTER`** | bool | no | `false` | Add up to one base delay of random jitter |
| **`DYBATPHO_REPL_HISTORY_FILE`** | string | yes |  | History file used by `dybatpho::breakpoint` |

### 🚀 Highlights

- [`dybatpho::expect_args`](#dybatphoexpect_args) — Validate function arguments and assign them into named local variables.
- [`dybatpho::expect_ref`](#dybatphoexpect_ref) — Check that a caller-supplied variable name can safely be bound to a nameref, and stop the script when it cannot. A function that writes its answer into a variable the caller names does it with `local -n`, and that has a failure mode with no error in it. When the name the caller passes is also the name of one of the function's own local variables, the nameref resolves to *that* local instead of to the caller's variable, and every write lands somewhere the caller will never look. Bash warns about the narrow case where the name collides with the nameref itself — `circular name reference`, after which the writes are dropped — and says nothing at all about the wider case where it collides with any other local. That second case was real: `dybatpho::array_sort __sort_values` used to return successfully and sort nothing. The library closes this by reserving a prefix. Every local in a function that takes a variable name is called `__dybatpho_...`, and this check refuses a caller-supplied name in that namespace. A collision is then either impossible or a loud error, never a silent wrong answer.
- [`dybatpho::still_has_args`](#dybatphostill_has_args) — Check whether at least one more positional argument remains after the current one. This helper is useful while manually parsing a shifting argument list.
- [`dybatpho::expect_envs`](#dybatphoexpect_envs) — Ensure that required environment variables are set.
- [`dybatpho::require`](#dybatphorequire) — Ensure that a required command is installed, and new enough. With a version range, the command is asked what version it is through `dybatpho::command_version`, the answer is normalized by `dybatpho::semver_coerce`, and the result is matched with `dybatpho::semver_satisfies`. The range is written the way that function documents it: `>=1.6`, `^4`, `>=1.2 <2`, `1.2.x`, or alternatives with `||`. The range has to open with one of `>`, `<`, `=`, `^`, or `~`. A bare `4` is a valid range on its own elsewhere, but this argument has meant an exit code since before ranges existed here, and no amount of cleverness makes `require jq 3` mean both things at once. Matching a version needs the optional `semver` module, which is loaded on demand the first time a range is given. Rather than let a range pass unchecked when it cannot be loaded, this stops with a message naming it: a requirement that is silently not enforced is worse than one that was never written. A command whose version cannot be read is also a failure, for the same reason. `dybatpho::doctor` treats that case as a report rather than a failure, because a report is allowed to say "I could not tell".
- [`dybatpho::has_version`](#dybatphohas_version) — Tell whether a command is installed, and new enough, without stopping the script: the question `dybatpho::require` asks, for a caller that wants to take another path rather than stop. The spec is the one the `doctor` registry uses: a command, optionally followed by a range, and alternatives separated by `|`. A command whose version cannot be read does not satisfy a range: a check that passes when it could not tell is the quietly wrong answer this exists to avoid.
- [`dybatpho::command_exists_all`](#dybatphocommand_exists_all) — Return success when all listed commands are available.
- [`dybatpho::is`](#dybatphois) — Check whether a value matches a supported shell-oriented condition. `number` is a plain decimal, optionally signed, with an optional fraction and exponent (`-1.5`, `.5`, `1e3`), the same as `validate_is number`. `int` is an optionally signed decimal integer with no leading zero, since Bash arithmetic reads one as octal. Neither accepts blanks, `0x`, a locale's decimal comma, or the quoted character codes `printf` takes.
- [`dybatpho::coalesce`](#dybatphocoalesce) — Print the first non-empty value from a list of fallbacks.
- [`dybatpho::coalesce_cmd`](#dybatphocoalesce_cmd) — Print the first available command from a list of candidates.
- [`dybatpho::int_or`](#dybatphoint_or) — Read a whole number that is not trusted -- from a config file, the environment, another process -- into a variable, falling back to a default when it is not one. The number is read in base ten, so `08` is 8 rather than an octal error, more than 18 digits fall back rather than wrap past 2^63, and text such as `x[$(cmd)]` never reaches arithmetic. Given a range, the number is clamped into it.
- [`dybatpho::default_env`](#dybatphodefault_env) — Assign and export a default value for an environment variable when it is empty.
- [`dybatpho::require_envs_any`](#dybatphorequire_envs_any) — Ensure that at least one of the listed environment variables is set.
- [`dybatpho::assert`](#dybatphoassert) — Run a check and stop with a message when it fails. The check is given after `--` as a command and its arguments, which run as they are, never parsed as shell. The older form, a single shell condition string, still works but is deprecated: it runs through `eval`, so a value interpolated into it is parsed as code.
- [`dybatpho::retry`](#dybatphoretry) — Retry a command with escalating delays until it succeeds or retries are exhausted. The command is given after `--` as a command and its arguments, which run as they are, never parsed as shell; an optional description goes before the `--`. The older form, a single shell command string followed by an optional description, still works but is deprecated: it runs through `eval`, so a value interpolated into it is parsed as code.
- [`dybatpho::wait_until`](#dybatphowait_until) — Wait until a command succeeds, or a deadline passes. The command is tried, then tried again after each pause, silently: this is a poll ("wait for the socket", "wait for the lease"), not a retry that reports. The pause runs in the background and is waited for, so a signal the script traps is answered at once rather than after the pause.
- [`dybatpho::retry_until`](#dybatphoretry_until) — Retry a command until it succeeds or the retry budget is exhausted, using a fixed delay. The calling forms are those of `dybatpho::retry`: an optional description, then `--` and the command with its arguments. The single shell command string form still works but is deprecated, because it runs through `eval`.
- [`dybatpho::breakpoint`](#dybatphobreakpoint) — Open an interactive breakpoint for debugging a running script.
- [`dybatpho::provides`](#dybatphoprovides) — Print the module that defines a function. The answer comes from where Bash says the function was defined, so it describes the code that is actually loaded rather than what a directory listing suggests. Functions the bootstrap defines report `init`.
- [`dybatpho::describe`](#dybatphodescribe) — Print the documentation comment of a function. The library documents itself in `docs/`, which answers the question when you are reading it. At a prompt, mid-script, the question is what a function takes and what it returns, and the answer is in a browser tab. This reads it out of the source the shell actually loaded, so it describes the code that will run, and it is there whether or not `docs/` was ever generated. The banner rules and any `shellcheck` directive between the comment and the function are dropped, one `#` and the space after it are taken off each line, and the `@description` marker is removed from the prose it introduces. Everything else, `@arg` and `@exitcode` tags included, is printed as the source wrote it.
- [`dybatpho::function_list`](#dybatphofunction_list) — Print the public functions this shell has loaded. Without an argument this is the whole loaded API; with one it is what a single module exports, which is the list to skim when reaching for a module for the first time. Only `dybatpho::` names are listed. The `__dybatpho_` helpers are internal, and `declare -F` is right there for anyone debugging one.

<a id="usage"></a>

## 🚀 Usage

### When to use this module

Use `helpers.sh` when you want to:

- make shell functions fail fast on bad input
- avoid repeating `command -v`, `[[ -f ... ]]`, `[[ -d ... ]]`, and similar checks
- validate that any or all required commands and env vars are present
- choose the first non-empty value from environment, defaults, or arguments
- assign fallback defaults into environment variables
- retry transient commands without rewriting loop logic
- inspect runtime state interactively while debugging a script

### Common patterns

#### Validate function input

```bash
function copy_file() {
  local src dst
  dybatpho::expect_args src dst -- "$@"
  cp "${src}" "${dst}"
}
```

#### Require environment + binary before running

```bash
dybatpho::expect_envs API_TOKEN
dybatpho::require curl
```

#### Guard conditions

```bash
if ! dybatpho::is file "${config_path}"; then
  dybatpho::die "Config file not found: ${config_path}"
fi
```

#### Retry transient network operations

```bash
dybatpho::retry 4 "service health check" -- curl -fsSL "${health_url}"
```

#### Pick the first configured value

```bash
api_host="$(dybatpho::coalesce "${API_HOST:-}" "${FALLBACK_HOST:-}" "http://localhost:8080")"
```

#### Pick the first available command

```bash
json_tool="$(dybatpho::coalesce_cmd jq yq python3)"
```

#### Add an optional breakpoint

```bash
dybatpho::is true "${DEBUG_BREAK:-false}" && dybatpho::breakpoint
```

<a id="see-also"></a>

## 🔗 See also

- [example/process_ops.sh](../example/process_ops.sh)

<a id="tips"></a>

## 💡 Tips

- Combine `dybatpho::expect_envs` and `dybatpho::require` near the top of entrypoint scripts to fail fast on missing configuration or dependencies. The `dybatpho::is` family and the lookups below are questions, not work: a caller tests them, so `set -e` is not meant to reach inside.

**[`dybatpho::expect_args`](#dybatphoexpect_args)**

- Prefer calling this at the top of reusable functions instead of manually unpacking `$@`

**[`dybatpho::require`](#dybatphorequire)**

- Prefer this over repeating inline `command -v ... || exit` checks throughout a script

**[`dybatpho::is`](#dybatphois)**

- Use this helper to keep calling code readable instead of scattering shell test syntax across the script

**[`dybatpho::int_or`](#dybatphoint_or)**

- Falling back is silent, as the point is a usable value; validate with `dybatpho::validate_value` to refuse bad input instead

**[`dybatpho::assert`](#dybatphoassert)**

- `[[ ... ]]` is shell syntax, not a command; the `--` form takes `test` or `[` instead

**[`dybatpho::retry`](#dybatphoretry)**

- A shell function defined by the caller works as the command, and sees the caller's variables
- With `--on`, a code from the list means the retries ran out, and any other code means the command failed for another reason
- Turn on `DYBATPHO_RETRY_JITTER` when several machines retry the same dependency, so they do not all come back at the same instant
- Pass a short description when the raw command is noisy so retry logs stay readable

**[`dybatpho::wait_until`](#dybatphowait_until)**

- The command runs in this shell, so a function sees and may change the caller's variables
- The pause is a background job, so `$!` no longer names a job started before the call; save it first

**[`dybatpho::breakpoint`](#dybatphobreakpoint)**

- This helper is intended for interactive local debugging, not unattended CI or production runs

<a id="reference"></a>

## 📚 Reference

### `dybatpho::expect_args`

Validate function arguments and assign them into named local variables.

**🧪 Example**

```bash
local arg1 arg2 .. argN
dybatpho::expect_args arg1 arg2 .. argN -- "$@"

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$@` | string | Variable names, then `--`, then the arguments to bind |

**🚦 Exit codes**

- `1`: Stop the script if the specification is invalid or required arguments are missing
- `0`: Assign arguments to the requested variable names and return successfully

---

### `dybatpho::expect_ref`

Check that a caller-supplied variable name can safely be bound to
a nameref, and stop the script when it cannot.

A function that writes its answer into a variable the caller names does it
with `local -n`, and that has a failure mode with no error in it. When the
name the caller passes is also the name of one of the function's own local
variables, the nameref resolves to *that* local instead of to the caller's
variable, and every write lands somewhere the caller will never look. Bash
warns about the narrow case where the name collides with the nameref itself
— `circular name reference`, after which the writes are dropped — and says
nothing at all about the wider case where it collides with any other local.
That second case was real: `dybatpho::array_sort __sort_values` used to
return successfully and sort nothing.

The library closes this by reserving a prefix. Every local in a function
that takes a variable name is called `__dybatpho_...`, and this check
refuses a caller-supplied name in that namespace. A collision is then either
impossible or a loud error, never a silent wrong answer.

**🧪 Example**

```bash
function my_helper {
  local target
  dybatpho::expect_args target -- "$@"
  dybatpho::expect_ref "${target}"
  local -n __dybatpho_out="${target}"
  __dybatpho_out="value"
}

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Variable name supplied by the caller |

**🚦 Exit codes**

- `0`: The name is safe to bind
- `1`: Stop the script when the name is not an identifier, or is reserved

---

### `dybatpho::still_has_args`

Check whether at least one more positional argument remains after the current one.
This helper is useful while manually parsing a shifting argument list.

**🧪 Example**

```bash
while dybatpho::still_has_args "$@" && shift; do
  echo "Function has next argument is $1"
done
```

_Function has no arguments._

**🚦 Exit codes**

- `0`: Still has an argument
- `1`: No additional arguments remain

---

### `dybatpho::expect_envs`

Ensure that required environment variables are set.

**🧪 Example**

```bash
dybatpho::expect_envs ENV_VAR1 ENV_VAR2
```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$@` | string | Environment variables to check |

**🚦 Exit codes**

- `1`: Stop the script if any variable is unset or empty, or a name is not a variable name

---

### `dybatpho::require`

Ensure that a required command is installed, and new enough.
With a version range, the command is asked what version it is through
`dybatpho::command_version`, the answer is normalized by
`dybatpho::semver_coerce`, and the result is matched with
`dybatpho::semver_satisfies`. The range is written the way that function
documents it: `>=1.6`, `^4`, `>=1.2 <2`, `1.2.x`, or alternatives with `||`.

The range has to open with one of `>`, `<`, `=`, `^`, or `~`. A bare `4`
is a valid range on its own elsewhere, but this argument has meant an exit
code since before ranges existed here, and no amount of cleverness makes
`require jq 3` mean both things at once.

Matching a version needs the optional `semver` module, which is loaded on
demand the first time a range is given. Rather than let a range pass
unchecked when it cannot be loaded, this stops with a message naming it: a
requirement that is silently not enforced is worse than one that was never
written.

A command whose version cannot be read is also a failure, for the same
reason. `dybatpho::doctor` treats that case as a report rather than a
failure, because a report is allowed to say "I could not tell".

**🧪 Example**

```bash
dybatpho::require git
dybatpho::require jq '>=1.6'
dybatpho::require yq '^4' 3

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | yes |  | Command that must be available |
| `$2` | string | yes |  | Version range opening with an operator, or the exit code |
| `$3` | number | no | `127` | Exit code when a range was given |

**🚦 Exit codes**

- `127`: Stop script if command isn't installed, or is outside the range
- `0`: The command is available and satisfies the range
- `other`: Exit code given as an argument, instead of 127

**🔗 See also**

- [dybatpho::command_version](#dybatphocommand_version)
- [dybatpho::semver_coerce](#dybatphosemver_coerce)
- [dybatpho::semver_satisfies](#dybatphosemver_satisfies)

---

### `dybatpho::has_version`

Tell whether a command is installed, and new enough, without
stopping the script: the question `dybatpho::require` asks, for a caller
that wants to take another path rather than stop. The spec is the one the
`doctor` registry uses: a command, optionally followed by a range, and
alternatives separated by `|`.

A command whose version cannot be read does not satisfy a range: a check
that passes when it could not tell is the quietly wrong answer this exists
to avoid.

**🧪 Examples**

```bash
if dybatpho::has_version 'yq>=4'; then
  yq -i '.a = 1' config.yaml
else
  jq '.a = 1' config.json > config.json.new
fi

```

```bash
dybatpho::has_version 'gawk|mawk>=1.3.4' || dybatpho::warn "Using the slow path"

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Spec: `cmd`, `cmd>=1.2`, `cmd^4`, or alternatives `a\|b>=2` |

**🚦 Exit codes**

- `0`: One alternative is installed and satisfies its range
- `1`: None is

**🔗 See also**

- [dybatpho::require](#dybatphorequire)
- [dybatpho::command_version](#dybatphocommand_version)

---

### `dybatpho::command_exists_all`

Return success when all listed commands are available.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$@` | string | Commands to check |

**🚦 Exit codes**

- `0`: Every command exists
- `1`: At least one command is missing

---

### `dybatpho::is`

Check whether a value matches a supported shell-oriented condition.
`number` is a plain decimal, optionally signed, with an optional fraction
and exponent (`-1.5`, `.5`, `1e3`), the same as `validate_is number`.
`int` is an optionally signed decimal integer with no leading zero, since
Bash arithmetic reads one as octal. Neither accepts blanks, `0x`, a
locale's decimal comma, or the quoted character codes `printf` takes.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Condition (command\|function\|file\|dir\|link\|exist\|readable\|writeable\|executable\|set\|empty\|number\|int\|true\|false) |
| `$2` | string | Value to test |

**🚦 Exit codes**

- `0`: If matched
- `1`: If not matched

---

### `dybatpho::coalesce`

Print the first non-empty value from a list of fallbacks.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$@` | string | Candidate values in priority order |

**📤 Output on stdout**

- First non-empty value

**🚦 Exit codes**

- `0`: A non-empty value is found
- `1`: No values are provided or all values are empty

---

### `dybatpho::coalesce_cmd`

Print the first available command from a list of candidates.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$@` | string | Candidate command names in priority order |

**📤 Output on stdout**

- First available command name

**🚦 Exit codes**

- `0`: An available command is found
- `1`: No commands are available

---

### `dybatpho::int_or`

Read a whole number that is not trusted -- from a config file,
the environment, another process -- into a variable, falling back to a
default when it is not one. The number is read in base ten, so `08` is 8
rather than an octal error, more than 18 digits fall back rather than wrap
past 2^63, and text such as `x[$(cmd)]` never reaches arithmetic. Given a
range, the number is clamped into it.

**🧪 Example**

```bash
local interval
dybatpho::int_or interval "${POLL_INTERVAL-}" 30 5 3600
sleep "${interval}"

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | yes |  | Name of the variable receiving the number |
| `$2` | string | yes |  | Text to read: an optional `-` and up to 18 digits |
| `$3` | number | yes |  | Default, used when the text is not a whole number |
| `$4` | number | no |  | Smallest value allowed |
| `$5` | number | no |  | Largest value allowed |

**🧩 Variable sets**

- **`The`** (named): variable

**🚦 Exit codes**

- `0`: Always, once the arguments the caller wrote are valid

---

### `dybatpho::default_env`

Assign and export a default value for an environment variable when it is empty.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Environment variable name |
| `$2` | string | Default value |

**📤 Output on stdout**

- Effective value after applying the default

---

### `dybatpho::require_envs_any`

Ensure that at least one of the listed environment variables is set.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$@` | string | Environment variables to check |

**🚦 Exit codes**

- `0`: At least one environment variable is set
- `1`: None of the environment variables are set

---

### `dybatpho::assert`

Run a check and stop with a message when it fails.
The check is given after `--` as a command and its arguments, which run as
they are, never parsed as shell. The older form, a single shell condition
string, still works but is deprecated: it runs through `eval`, so a value
interpolated into it is parsed as code.

**🧪 Examples**

```bash
dybatpho::assert "config must exist" -- test -f "${config}"
dybatpho::assert -- dybatpho::is command git

```

```bash
dybatpho::assert '[[ -f "${config}" ]]' "config must exist"   # deprecated string form

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | Failure message, before `--`; or (deprecated) a shell condition string to evaluate |
| `$2` | string | no |  | `--` followed by the command and its arguments; or (deprecated) the failure message |

**🚦 Exit codes**

- `0`: The check succeeds
- `1`: The check fails, and the script stops with the message

---

### `dybatpho::retry`

Retry a command with escalating delays until it succeeds or retries are exhausted.
The command is given after `--` as a command and its arguments, which run
as they are, never parsed as shell; an optional description goes before the
`--`. The older form, a single shell command string followed by an optional
description, still works but is deprecated: it runs through `eval`, so a
value interpolated into it is parsed as code.

**🧪 Examples**

```bash
dybatpho::retry 3 "health check" -- curl -fsSL "${url}"
dybatpho::retry 3 -- _flaky_step "${host}"

```

```bash
dybatpho::retry 3 "curl -fsSL https://example.com/health" "health check"   # deprecated string form

```

```bash
# Retry only a lost race (status 1); any other failure is returned at once.
dybatpho::retry --on 1 5 "claim the lease" -- claim_lease "${id}"

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | `--on` followed by a comma-separated list of exit codes: only those are retried |
| `$1` | number | yes |  | Number of retries |
| `$2` | string | no |  | Short description for retry logs, when a `--` follows it; or (deprecated) a shell command string |
| `$@` | string | yes |  | `--` followed by the command and its arguments; or (deprecated) the description |

**🌍 Environment variables**

| Variable | Type | Description |
| --- | --- | --- |
| **`DYBATPHO_RETRY_BASE_DELAY`** | number | First retry delay in seconds |
| **`DYBATPHO_RETRY_MAX_DELAY`** | number | Longest a single retry waits |
| **`DYBATPHO_RETRY_JITTER`** | bool | Add up to one base delay of random jitter |

**🚦 Exit codes**

- `0`: The command eventually succeeds
- `other`: The command never succeeds; its exit code from the final attempt, or at once the first code that `--on` does not list

---

### `dybatpho::wait_until`

Wait until a command succeeds, or a deadline passes. The
command is tried, then tried again after each pause, silently: this is a
poll ("wait for the socket", "wait for the lease"), not a retry that
reports. The pause runs in the background and is waited for, so a signal
the script traps is answered at once rather than after the pause.

**🧪 Examples**

```bash
dybatpho::wait_until --timeout 30 --interval 0.5 -- test -S "${socket}" \
  || dybatpho::die "The server did not come up within 30 seconds"

```

```bash
# 1, 2, 4, 8, then every 10 seconds, for at most 5 minutes.
dybatpho::wait_until --timeout 300 --interval 1 --max-interval 10 -- lease_is_free "${id}"

```

**🎛️ Options**

| Option | Description |
| --- | --- |
| **--timeout \<seconds\>** | Whole seconds to keep trying; required. The wait ends between this and one second past it, as Bash counts whole seconds, and no pause runs beyond that; `0` tries once |
| **--interval \<seconds\>** | [default: 1] Pause between tries; a fraction is allowed |
| **--max-interval \<seconds\>** | Double the pause after each try, up to this; whole seconds, as is the interval then |
| **--jitter** | With `--max-interval`, add up to one interval of random delay to each pause, as `dybatpho::retry` does, still capped; so many waiters started together do not all try at once |
| **--each \<function\>** | Run after every failed try with the number of tries so far; a failure of it ends the wait with its status |

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$@` | string | Options, then `--` and the command with its arguments |

**🚦 Exit codes**

- `0`: The command succeeded
- `124`: The deadline passed first
- `128+N`: A trapped signal N interrupted a pause, and its handler returned
- `other`: The status of the `--each` function when it failed

---

### `dybatpho::retry_until`

Retry a command until it succeeds or the retry budget is exhausted, using a fixed delay.
The calling forms are those of `dybatpho::retry`: an optional description,
then `--` and the command with its arguments. The single shell command
string form still works but is deprecated, because it runs through `eval`.

**🧪 Examples**

```bash
dybatpho::retry_until 5 2 "wait for the socket" -- test -S "${socket}"

```

```bash
dybatpho::retry_until --quiet 50 0.1 -- test -s "${ready_file}"

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | `--quiet` to print no retry banner and no final warning, for a poll |
| `$1` | number | yes |  | Number of retries |
| `$2` | number | yes |  | Delay in seconds between attempts |
| `$3` | string | no |  | Short description for retry logs, when a `--` follows it; or (deprecated) a shell command string |
| `$@` | string | yes |  | `--` followed by the command and its arguments; or (deprecated) the description |

**🚦 Exit codes**

- `0`: The command eventually succeeds
- `1`: The command never succeeds and returns its final exit code

**🔗 See also**

- [dybatpho::retry](#dybatphoretry)

---

### `dybatpho::breakpoint`

Open an interactive breakpoint for debugging a running script.

_Function has no arguments._

**🌍 Environment variables**

| Variable | Type | Description |
| --- | --- | --- |
| **`DYBATPHO_REPL_HISTORY_FILE`** | string | Override where REPL history is persisted between breakpoint sessions |

---

### `dybatpho::provides`

Print the module that defines a function.
The answer comes from where Bash says the function was defined, so it
describes the code that is actually loaded rather than what a directory
listing suggests. Functions the bootstrap defines report `init`.

**🧪 Example**

```bash
dybatpho::provides semver_valid            # semver
dybatpho::provides dybatpho::cache_run     # cache
dybatpho::provides --path cache_run        # /path/to/src/cache.sh:245

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | `--path` to print `file:line` instead of the module name |
| `$@` | string | Function name, with or without the `dybatpho::` prefix |

**📝 Notes**

- A bundle holds every module in one file, so only `--path` can answer there, and it still points at the right line

**📤 Output on stdout**

- The module name, or `file:line` with `--path`

**🚦 Exit codes**

- `1`: The function is not defined in this shell, or it came from a bundle, where there are no module sources to name

**🔗 See also**

- [dybatpho::describe](#dybatphodescribe)
- [dybatpho::function_list](#dybatphofunction_list)

---

### `dybatpho::describe`

Print the documentation comment of a function.
The library documents itself in `docs/`, which answers the question when you
are reading it. At a prompt, mid-script, the question is what a function
takes and what it returns, and the answer is in a browser tab. This reads it
out of the source the shell actually loaded, so it describes the code that
will run, and it is there whether or not `docs/` was ever generated.

The banner rules and any `shellcheck` directive between the comment and the
function are dropped, one `#` and the space after it are taken off each
line, and the `@description` marker is removed from the prose it introduces.
Everything else, `@arg` and `@exitcode` tags included, is printed as the
source wrote it.

**🧪 Example**

```bash
dybatpho::describe cache_run
dybatpho::describe dybatpho::semver_satisfies

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Function name, with or without the `dybatpho::` prefix |

**📤 Output on stdout**

- A heading naming the function and where it came from, then the comment

**🚦 Exit codes**

- `1`: The function is not defined in this shell, or its source is no longer readable

**🔗 See also**

- [dybatpho::provides](#dybatphoprovides)

---

### `dybatpho::function_list`

Print the public functions this shell has loaded.
Without an argument this is the whole loaded API; with one it is what a
single module exports, which is the list to skim when reaching for a module
for the first time.

Only `dybatpho::` names are listed. The `__dybatpho_` helpers are internal,
and `declare -F` is right there for anyone debugging one.

**🧪 Example**

```bash
dybatpho::function_list              # everything loaded
dybatpho::function_list cache        # just that module
dybatpho::function_list | wc -l

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | Module name to limit the list to |

**📤 Output on stdout**

- One function name per line, in alphabetical order

**🚦 Exit codes**

- `1`: Stop the script when the named module is not loaded, or when the library came from a bundle, where no function can be attributed to a module

**🔗 See also**

- [dybatpho::module_list](#dybatphomodule_list)
- [dybatpho::provides](#dybatphoprovides)
