# process.sh

Utilities for process handling

> 🧭 Source: [src/process.sh](../src/process.sh)
>
> Jump to: [Overview](#overview) · [See also](#see-also) · [Tips](#tips) · [Reference](#reference)

<a id="overview"></a>

## ✨ Overview

This module contains helpers for script termination, signal handling, trap
composition, deferred cleanup, and dry-run execution, and
`dybatpho::try` catches a command's failure -- a `dybatpho::die` or an
`exit` included -- so the script can recover from it. It also bounds how
long a command may run, in all or without output, supervises named background jobs, and reads and
writes PID files.

### 🌍 Environment

| Variable | Type | Description |
| --- | --- | --- |
| **`DYBATPHO_USED_ERR_HANDLER`** | bool | Internal flag set after `dybatpho::register_err_handler` |
| **`DYBATPHO_USED_KILLED_HANDLER`** | bool | Internal flag set after `dybatpho::register_killed_handler` |
| **`DYBATPHO_DRY_RUN`** | string | When true-like, `dybatpho::dry_run` and every module that honors dry-run mode print commands instead of executing them. Falls back to `DRY_RUN` when unset or empty; neither is assigned or exported by the library |
| **`DYBATPHO_CLEANUP_PATHS`** | array | Paths registered by `dybatpho::cleanup_file_on_exit`, each as `<pid>:<path>` |
| **`DYBATPHO_TIMEOUT_KILL_AFTER`** | number | Seconds between SIGTERM and SIGKILL when a timed or background job is ended, default is `5` |
| **`DYBATPHO_BACKGROUND_NAMES`** | array | Names of the background jobs started by `dybatpho::background_run`, in submission order |
| **`DYBATPHO_BACKGROUND_PIDS`** | array | Process ID of each background job, keyed by job name |
| **`DYBATPHO_BACKGROUND_STATUS`** | array | Exit code of each background job that `dybatpho::wait_all` has reaped, keyed by job name |

### 🚀 Highlights

- [`dybatpho::die`](#dybatphodie) — Log a fatal message and stop the current script or process.
- [`dybatpho::register_err_handler`](#dybatphoregister_err_handler) — Register the ERR trap handler used by dybatpho scripts.
- [`dybatpho::register_killed_handler`](#dybatphoregister_killed_handler) — Register handlers for SIGINT and SIGTERM.
- [`dybatpho::register_common_handlers`](#dybatphoregister_common_handlers) — Register both error and signal handlers.
- [`dybatpho::run_err_handler`](#dybatphorun_err_handler) — Handle a command failure captured by `dybatpho::register_err_handler`.
- [`dybatpho::killed_process_handler`](#dybatphokilled_process_handler) — Handle SIGINT or SIGTERM received by the current process. It exits with 130 or 143, and the EXIT handlers registered through `dybatpho::trap` still run on the way out.
- [`dybatpho::trap`](#dybatphotrap) — Append a command to one or more trap handlers without discarding existing traps.
- [`dybatpho::signals_capture`](#dybatphosignals_capture) — Take over some signals for the length of a block of code: save the handlers they have now, and install one alone that records which signal arrived and then runs an optional handler. Put the saved handlers back with `dybatpho::signals_restore`, then, if a signal arrived, raise it again with `dybatpho::signals_raise` so the caller's handlers run once, after the cleanup -- or the shell ends, as it would have without the block. Appending a handler with `dybatpho::trap` puts it after the caller's, and a caller handler that exits ends the shell before the cleanup runs; this is the way to run the cleanup first.
- [`dybatpho::signals_restore`](#dybatphosignals_restore) — Put back the signal handlers `dybatpho::signals_capture` saved, exactly as they were: a signal that had no handler has none again, and one that was ignored is ignored again.
- [`dybatpho::signals_raise`](#dybatphosignals_raise) — Raise a signal again in the current shell, so the handlers now in place answer it. Nothing happens when the signal is empty, which is what `dybatpho::signals_capture` leaves when none arrived.
- [`dybatpho::cleanup_file_on_exit`](#dybatphocleanup_file_on_exit) — Register a file or directory to be removed when the current shell exits.
- [`dybatpho::dry_run`](#dybatphodry_run) — Print a command instead of executing it when dry-run mode is enabled.
- [`dybatpho::try`](#dybatphotry) — Run a command and catch its failure, including a `dybatpho::die` or an `exit`, instead of letting it end the script. The command runs in a subshell of the calling shell, so it can call any function the caller has defined, read its variables and its standard input, and nothing it changes -- variables, the working directory, traps -- leaks back. Its standard output and standard error are captured into the two named variables, with trailing newlines removed as `$(...)` would, so the message a `dybatpho::die` printed is in the error variable rather than on the terminal. The status of the command is the status of this call. Give an empty name to discard one of the streams. As with any command run inside `if`, `||`, or `&&`, Bash suspends `errexit` for the command, and calling `dybatpho::try` outside such a condition under `set -e` ends the script when the command fails. Test its status, or collect it with `|| status=$?`.
- [`dybatpho::run_with_timeout`](#dybatphorun_with_timeout) — Run a command and end it if it takes too long. The system `timeout` is used when it is available and usable, and a pure-Bash watchdog takes over when it is not, which is the common case on macOS, where coreutils is not installed by default. A shell function always takes the Bash path, because `timeout` executes a program and cannot see the caller's functions. The command is ended with SIGTERM first and SIGKILL afterwards, so a job that traps SIGTERM still gets to clean up before it is removed, and one that ignores it is still removed. A HUP, INT or TERM the script receives while the command runs, such as Ctrl-C, is passed on to the command and whatever it started, and raised again in the script once the command has ended, so the script stops -- or its own handler runs -- as it would without a time limit. A signal the script ignores stays ignored, for the command as well. `--idle` adds a second limit, on how long the command may go without producing anything: the files named with `--watch` keeping their size, or, without one, the command writing no output. In that second case its output goes through temporary files, so the command does not see a terminal, and its standard output and standard error are passed on moments later, each in order but not in order with each other.
- [`dybatpho::run_capture`](#dybatphorun_capture) — Run a command and keep at most so many bytes of what it prints. Its standard output goes to a temporary file rather than through a pipe, so a process the command leaves behind cannot hold this call open, as it would `$(...)`. Standard error is left to the caller. The command runs in a subshell of the caller, so a shell function works but cannot change the caller's variables. A signal is passed on to it as `dybatpho::run_with_timeout` does.
- [`dybatpho::background_run`](#dybatphobackground_run) — Start a command in the background under a name. The name is how every other helper in this group refers to the job, because a process ID is both unreadable in a script and unusable once the job has been reaped. Starting a second job under a name whose job is still running is refused rather than silently forgetting the first one. The job runs in a subshell of the calling shell, so it can call any function the caller has defined, and it leads its own process group, so `dybatpho::kill_children` can end its children along with it.
- [`dybatpho::background_detach`](#dybatphobackground_detach) — Start a command that outlives the script: in its own process group, with standard input from `/dev/null`, its output appended to a log, the descriptors named closed, and removed from the shell's job table. Unlike `dybatpho::background_run`, the job is not tracked: `dybatpho::wait_all` and `dybatpho::kill_children` leave it alone.
- [`dybatpho::background_pid`](#dybatphobackground_pid) — Print the process ID of a background job.
- [`dybatpho::background_status`](#dybatphobackground_status) — Print the exit code of a background job that has finished. The code is only known once the job has been waited for, which is what `dybatpho::wait_all` does; before that the job has no exit code to report.
- [`dybatpho::wait_all`](#dybatphowait_all) — Wait for every background job started by `dybatpho::background_run`. Each job's exit code is recorded under its name instead of being collapsed into one status, because `wait` on its own reports only the last job and a script that started three of them needs to know which one failed.
- [`dybatpho::kill_children`](#dybatphokill_children) — End every background job started by `dybatpho::background_run`, together with the processes those jobs started. Each job is signalled with SIGTERM and then, if it is still there, SIGKILL, and is waited for afterwards so it does not linger as a zombie. The registry is emptied, so the same names can be started again.
- [`dybatpho::process_stop`](#dybatphoprocess_stop) — Stop a process politely: SIGTERM, a grace period, then SIGKILL if it is still there. With `--group`, a process that leads its own process group is stopped together with everything in that group, so a build or a server does not leave its children running. It is the same stop `dybatpho::kill_children` gives the jobs of `dybatpho::background_run`, for any process ID.
- [`dybatpho::process_start_time`](#dybatphoprocess_start_time) — Read when a process started, as a fingerprint that tells it apart from a later process given the same ID. A PID alone proves nothing once the process has exited: the system hands the number out again. Record the fingerprint with the PID, and check both with `dybatpho::process_is_same`.
- [`dybatpho::process_is_same`](#dybatphoprocess_is_same) — Tell whether a process ID still belongs to the process a fingerprint from `dybatpho::process_start_time` was taken from.
- [`dybatpho::pid_file_write`](#dybatphopid_file_write) — Write a process ID to a PID file. The file is written to a neighbouring temporary file and moved into place, so a reader never sees a half-written or empty PID file, the state that makes a supervisor believe a healthy service is dead.
- [`dybatpho::pid_file_is_running`](#dybatphopid_file_is_running) — Report whether the process recorded in a PID file is still alive. A missing file, an empty one, one holding something other than a number, and one holding a process that has since exited all answer the same way: nothing is running. That is what callers act on, and separating "no PID file" from "stale PID file" only moves the decision up one level.
- [`dybatpho::pid_file_remove`](#dybatphopid_file_remove) — Remove a PID file, but only when it records the given process. The guard is the point: a service that exits after a replacement has already written its own PID file would otherwise delete the live one on its way out, and the supervisor would then start a second copy.

<a id="see-also"></a>

## 🔗 See also

- [example/process_ops.sh](../example/process_ops.sh)

<a id="tips"></a>

## 💡 Tips

**[`dybatpho::register_common_handlers`](#dybatphoregister_common_handlers)**

- This is the usual one-line setup at the top of scripts that want both error and signal handling

**[`dybatpho::signals_capture`](#dybatphosignals_capture)**

- A loop can watch the second variable to stop early once a signal arrived
- The command runs when the signal arrives, so a function that reads its state then sees values set after this call
- A signal the shell ignores stays ignored: it is not taken over, recorded, or raised

**[`dybatpho::cleanup_file_on_exit`](#dybatphocleanup_file_on_exit)**

- `dybatpho::create_temp` already uses this internally, so call it directly only for custom temporary paths

**[`dybatpho::dry_run`](#dybatphodry_run)**

- Lead with `--`. Without it, a single argument is a shell command string and runs through `eval`, which parses any value interpolated into it as code; that form is deprecated and kept only for compatibility. Several arguments without `--` already run as a command and its arguments.

**[`dybatpho::try`](#dybatphotry)**

- A die inside `$(...)` ends only that subshell and leaves the caller with an empty value and no error; this is the way to call a function that may die and still learn that it did.

**[`dybatpho::run_with_timeout`](#dybatphorun_with_timeout)**

- Compare the exit code against 124 to tell a timeout apart from a command that failed on its own

**[`dybatpho::run_capture`](#dybatphorun_capture)**

- The cap is on what is kept: a command that prints more still runs to its end and fills the temporary file, and the last character kept may be cut

**[`dybatpho::background_detach`](#dybatphobackground_detach)**

- The command runs in a subshell of the caller, so a shell function works; record its start time with `dybatpho::process_start_time` to stop it safely later with `dybatpho::process_stop --group`

**[`dybatpho::wait_all`](#dybatphowait_all)**

- Call `dybatpho::background_status <name>` afterwards to see which job failed and how

**[`dybatpho::kill_children`](#dybatphokill_children)**

- Register it on a trap (`dybatpho::trap dybatpho::kill_children EXIT INT TERM`) so an interrupted script leaves nothing behind

**[`dybatpho::process_stop`](#dybatphoprocess_stop)**

- A process that is a child of this shell is also reaped, so it does not linger as a zombie

**[`dybatpho::process_start_time`](#dybatphoprocess_start_time)**

- Compare fingerprints only on the machine that took them: the two sources differ

<a id="reference"></a>

## 📚 Reference

### `dybatpho::die`

Log a fatal message and stop the current script or process.

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | yes |  | Message |
| `$2` | number | no | `1` | Exit code |

**🚦 Exit codes**

- `$2`: Exit the current shell with the requested code

---

### `dybatpho::register_err_handler`

Register the ERR trap handler used by dybatpho scripts.

_Function has no arguments._

**🧩 Variable sets**

- DYBATPHO_USED_ERR_HANDLER

---

### `dybatpho::register_killed_handler`

Register handlers for SIGINT and SIGTERM.

_Function has no arguments._

**🧩 Variable sets**

- DYBATPHO_USED_KILLED_HANDLER

---

### `dybatpho::register_common_handlers`

Register both error and signal handlers.

_Function has no arguments._

---

### `dybatpho::run_err_handler`

Handle a command failure captured by `dybatpho::register_err_handler`.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | number | Exit code of last command |

---

### `dybatpho::killed_process_handler`

Handle SIGINT or SIGTERM received by the current process.
It exits with 130 or 143, and the EXIT handlers registered through
`dybatpho::trap` still run on the way out.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Signal |

---

### `dybatpho::trap`

Append a command to one or more trap handlers without discarding existing traps.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Command to run when the signal is trapped |
| `$@` | string | Signals to trap |

---

### `dybatpho::signals_capture`

Take over some signals for the length of a block of code: save
the handlers they have now, and install one alone that records which signal
arrived and then runs an optional handler. Put the saved handlers back with
`dybatpho::signals_restore`, then, if a signal arrived, raise it again with
`dybatpho::signals_raise` so the caller's handlers run once, after the
cleanup -- or the shell ends, as it would have without the block.

Appending a handler with `dybatpho::trap` puts it after the caller's, and a
caller handler that exits ends the shell before the cleanup runs; this is
the way to run the cleanup first.

**🧪 Example**

```bash
local traps caught=""
dybatpho::signals_capture traps caught INT TERM -- stop_worker
wait_for_worker
dybatpho::signals_restore traps
dybatpho::signals_raise "${caught}"
```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Name of the variable receiving the saved handlers; pass it to `dybatpho::signals_restore` |
| `$2` | string | Name of the variable set to the signal that arrived, such as `TERM`; set to empty first |
| `$@` | string | Signals to take over, with or without `SIG`; then, optionally, `--` and a command to run when one arrives, with the signal's name appended |

**🧩 Variable sets**

- **`The`** (two): named variables

**📝 Notes**

- `EXIT`, `ERR`, `DEBUG` and `RETURN` are not signals and cannot be raised again, so they are refused

---

### `dybatpho::signals_restore`

Put back the signal handlers `dybatpho::signals_capture` saved,
exactly as they were: a signal that had no handler has none again, and one
that was ignored is ignored again.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Name of the variable `dybatpho::signals_capture` filled |

---

### `dybatpho::signals_raise`

Raise a signal again in the current shell, so the handlers
now in place answer it. Nothing happens when the signal is empty, which is
what `dybatpho::signals_capture` leaves when none arrived.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Signal name, with or without `SIG`, or empty |

**🚦 Exit codes**

- `0`: No signal was given, or the shell is still running after it was raised

---

### `dybatpho::cleanup_file_on_exit`

Register a file or directory to be removed when the current shell exits.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | File or directory path |

**📝 Notes**

- Paths are collected in `DYBATPHO_CLEANUP_PATHS` and removed by a single trap installed on first use, rather than one trap command per path: a script that creates many temporary files would otherwise build a trap string that grows with every one of them.

---

### `dybatpho::dry_run`

Print a command instead of executing it when dry-run mode is enabled.

**🧪 Examples**

```bash
DYBATPHO_DRY_RUN=true
dybatpho::dry_run -- rm -rf -- ./build

```

```bash
dybatpho::dry_run -- ssh "${host}" 'systemctl restart app'

```

```bash
dybatpho::dry_run "rm -rf ./build"   # deprecated: a single shell string runs through `eval`

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$@` | string | `--` followed by a command and its arguments; or (deprecated) a single shell command string |

**🌍 Environment variables**

| Variable | Type | Description |
| --- | --- | --- |
| **`DYBATPHO_DRY_RUN`** | string | Set to `true`, `yes`, `on`, or `0` to print commands instead of executing them; falls back to `DRY_RUN` |

**📤 Output on stdout**

- Show the command instead of executing it when dry-run mode is on

---

### `dybatpho::try`

Run a command and catch its failure, including a
`dybatpho::die` or an `exit`, instead of letting it end the script.
The command runs in a subshell of the calling shell, so it can call any
function the caller has defined, read its variables and its standard input,
and nothing it changes -- variables, the working directory, traps -- leaks
back. Its standard output and standard error are captured into the two named
variables, with trailing newlines removed as `$(...)` would, so the message a
`dybatpho::die` printed is in the error variable rather than on the
terminal. The status of the command is the status of this call.

Give an empty name to discard one of the streams.

As with any command run inside `if`, `||`, or `&&`, Bash suspends `errexit`
for the command, and calling `dybatpho::try` outside such a condition under
`set -e` ends the script when the command fails. Test its status, or
collect it with `|| status=$?`.

**🧪 Examples**

```bash
if dybatpho::try version error -- dybatpho::semver_bump "${input}" minor; then
  dybatpho::info "Next version: ${version}"
else
  dybatpho::warn "Can't bump '${input}': ${error}"
fi

```

```bash
status=0
dybatpho::try '' log -- ./deploy.sh --dry-run || status=$?

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Name of the variable receiving the standard output, or empty to discard it |
| `$2` | string | Name of the variable receiving the standard error, or empty to discard it |
| `$3` | string | Literal `--` separating the variable names from the command |
| `$@` | string | Command and arguments to run |

**🧩 Variable sets**

- **`The`** (two): named variables

**🚦 Exit codes**

- `0`: The command succeeded
- `*`: The command's own exit status, including the one `dybatpho::die` or `exit` gave
- `1`: Stop the script when the arguments are malformed or a variable name is invalid

---

### `dybatpho::run_with_timeout`

Run a command and end it if it takes too long.
The system `timeout` is used when it is available and usable, and a
pure-Bash watchdog takes over when it is not, which is the common case on
macOS, where coreutils is not installed by default. A shell function always
takes the Bash path, because `timeout` executes a program and cannot see the
caller's functions.

The command is ended with SIGTERM first and SIGKILL afterwards, so a job
that traps SIGTERM still gets to clean up before it is removed, and one that
ignores it is still removed.

A HUP, INT or TERM the script receives while the command runs, such as
Ctrl-C, is passed on to the command and whatever it started, and raised
again in the script once the command has ended, so the script stops -- or
its own handler runs -- as it would without a time limit. A signal the
script ignores stays ignored, for the command as well.

`--idle` adds a second limit, on how long the command may go without
producing anything: the files named with `--watch` keeping their size, or,
without one, the command writing no output. In that second case its output
goes through temporary files, so the command does not see a terminal, and
its standard output and standard error are passed on moments later, each in
order but not in order with each other.

**🧪 Examples**

```bash
dybatpho::run_with_timeout 30 curl -fsSL https://example.com

```

```bash
# A shell function works too, unlike with the `timeout` binary.
dybatpho::run_with_timeout 5 my_slow_function argument

```

```bash
dybatpho::run_with_timeout 30 ./deploy.sh || {
  (($? == 124)) && dybatpho::die "Deploy did not finish in 30s"
}

```

```bash
# An hour at most, and no more than a minute without a word.
dybatpho::run_with_timeout --idle 60 --why reason 3600 ./import.sh \
  || dybatpho::die "Import stopped: ${reason:-failed}"

```

**🎛️ Options**

| Option | Description |
| --- | --- |
| **--idle \<seconds\>** | End the command once nothing it is watched for has changed for this long; like the total limit then, it ends the command up to two seconds late, never early |
| **--watch \<file\>** | With `--idle`, watch the size of this file instead of the command's output; repeatable, and the file need not exist yet |
| **--stdin-null** | Give the command `/dev/null` as standard input instead of the caller's |
| **--foreground** | Keep the command in the script's process group, for one that needs the terminal; a limit then ends the command alone, not what it started, and `--idle` needs `--watch` |
| **--on-start \<function\>** | Call this in the caller's shell with the command's process ID once it has started; a failure of it ends the command, and its status is returned |
| **--why \<variable\>** | Set to the limit that ended the command, `total` or `idle`, or to nothing |

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | Options, before the seconds |
| `$2` | number | yes |  | Seconds to allow, or `0` to run without a total limit |
| `$@` | string | yes |  | Command and arguments |

**🌍 Environment variables**

| Variable | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| **`DYBATPHO_TIMEOUT_KILL_AFTER`** | number | no | `5` | Seconds between SIGTERM and SIGKILL |

**🧩 Variable sets**

- **`The`** (variable): named with `--why`

**🚦 Exit codes**

- `124`: The command was still running when the limit elapsed
- `*`: Exit code of the command

---

### `dybatpho::run_capture`

Run a command and keep at most so many bytes of what it prints.
Its standard output goes to a temporary file rather than through a pipe, so
a process the command leaves behind cannot hold this call open, as it would
`$(...)`. Standard error is left to the caller.

The command runs in a subshell of the caller, so a shell function works but
cannot change the caller's variables. A signal is passed on to it as
`dybatpho::run_with_timeout` does.

**🧪 Example**

```bash
dybatpho::run_capture --max-bytes 65536 --timeout 20 body -- ./render.sh "${page}" \
  || dybatpho::die "Rendering failed"

```

**🎛️ Options**

| Option | Description |
| --- | --- |
| **--max-bytes \<n\>** | Keep the first `n` bytes; everything by default |
| **--timeout \<seconds\>** | [default: 0] Seconds to allow, or `0` for no limit |
| **--stdin-null** | Give the command `/dev/null` as standard input instead of the caller's |

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | Options, before the variable |
| `$2` | string | yes |  | Name of the variable receiving the output |
| `$3` | string | yes |  | Literal `--` separating the variable from the command |
| `$@` | string | yes |  | Command and arguments |

**🌍 Environment variables**

| Variable | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| **`DYBATPHO_TIMEOUT_KILL_AFTER`** | number | no | `5` | Seconds between SIGTERM and SIGKILL |

**🧩 Variable sets**

- **`The`** (named): variable, without trailing newlines and NUL bytes, as `$(...)` would, even when the command fails

**🚦 Exit codes**

- `124`: The command was still running when the limit elapsed
- `*`: Exit code of the command
- `1`: Stop the script when an option, the variable name or the command is missing or not usable

---

### `dybatpho::background_run`

Start a command in the background under a name.
The name is how every other helper in this group refers to the job, because
a process ID is both unreadable in a script and unusable once the job has
been reaped. Starting a second job under a name whose job is still running
is refused rather than silently forgetting the first one.

The job runs in a subshell of the calling shell, so it can call any function
the caller has defined, and it leads its own process group, so
`dybatpho::kill_children` can end its children along with it.

**🧪 Example**

```bash
dybatpho::background_run api ./serve.sh --port 8080
dybatpho::background_run worker ./worker.sh
dybatpho::wait_all || dybatpho::die "A background job failed"

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Name for the job |
| `$@` | string | Command and arguments |

**🧩 Variable sets**

- DYBATPHO_BACKGROUND_PIDS
- DYBATPHO_BACKGROUND_NAMES

**🚦 Exit codes**

- `0`: The job was started
- `1`: Stop the script when the name is invalid, already running, or no command was given

---

### `dybatpho::background_detach`

Start a command that outlives the script: in its own process
group, with standard input from `/dev/null`, its output appended to a log,
the descriptors named closed, and removed from the shell's job table. Unlike
`dybatpho::background_run`, the job is not tracked: `dybatpho::wait_all`
and `dybatpho::kill_children` leave it alone.

**🧪 Example**

```bash
local fd pid
dybatpho::flock_acquire fd "${state}/queue.lock"
# The worker must not keep holding the lock this script releases.
dybatpho::background_detach pid --log "${state}/worker.log" --close-fd "${fd}" -- run_worker
dybatpho::flock_release "${fd}"

```

**🎛️ Options**

| Option | Description |
| --- | --- |
| **--log \<file\>** | Append the command's output and errors here; `/dev/null` by default |
| **--close-fd \<n\>** | Close this descriptor in the command, such as one holding a lock; repeatable |

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Name of the variable receiving the process ID |
| `$@` | string | Options, then `--` and the command with its arguments |

**🧩 Variable sets**

- **`The`** (named): variable

**🚦 Exit codes**

- `0`: The command was started
- `1`: Stop the script when the log cannot be written

---

### `dybatpho::background_pid`

Print the process ID of a background job.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Job name |

**📤 Output on stdout**

- Process ID of the job

**🚦 Exit codes**

- `0`: The job is known
- `1`: No job was started under that name

---

### `dybatpho::background_status`

Print the exit code of a background job that has finished.
The code is only known once the job has been waited for, which is what
`dybatpho::wait_all` does; before that the job has no exit code to report.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Job name |

**📤 Output on stdout**

- Exit code of the job

**🚦 Exit codes**

- `0`: The job has finished and its exit code was printed
- `1`: The job is unknown, or has not been waited for yet

---

### `dybatpho::wait_all`

Wait for every background job started by `dybatpho::background_run`.
Each job's exit code is recorded under its name instead of being collapsed
into one status, because `wait` on its own reports only the last job and a
script that started three of them needs to know which one failed.

_Function has no arguments._

**🧩 Variable sets**

- DYBATPHO_BACKGROUND_STATUS

**🚦 Exit codes**

- `0`: Every job succeeded, or there were none
- `1`: At least one job failed

---

### `dybatpho::kill_children`

End every background job started by `dybatpho::background_run`,
together with the processes those jobs started.
Each job is signalled with SIGTERM and then, if it is still there, SIGKILL,
and is waited for afterwards so it does not linger as a zombie. The registry
is emptied, so the same names can be started again.

_Function has no arguments._

**🌍 Environment variables**

| Variable | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| **`DYBATPHO_TIMEOUT_KILL_AFTER`** | number | no | `5` | Seconds between SIGTERM and SIGKILL |

**🧩 Variable sets**

- DYBATPHO_BACKGROUND_PIDS
- DYBATPHO_BACKGROUND_NAMES

**🚦 Exit codes**

- `0`: Always, so a job that had already exited cannot fail the caller

---

### `dybatpho::process_stop`

Stop a process politely: SIGTERM, a grace period, then SIGKILL
if it is still there. With `--group`, a process that leads its own process
group is stopped together with everything in that group, so a build or a
server does not leave its children running. It is the same stop
`dybatpho::kill_children` gives the jobs of `dybatpho::background_run`, for
any process ID.

**🧪 Example**

```bash
dybatpho::process_stop --group "$(< "${pid_file}")" 10 || dybatpho::info "It was not running"
```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | `--group` to stop the process group the process leads |
| `$2` | number | yes |  | Process ID |
| `$3` | number | no | `${DYBATPHO_TIMEOUT_KILL_AFTER:-5}` | Seconds between SIGTERM and SIGKILL |

**📝 Notes**

- The process ID is not proof of identity: a process that exited may have given its ID to an unrelated one. Stop only an ID this script started or read from a file it trusts.

**🚦 Exit codes**

- `0`: The process was running and has been stopped
- `1`: The process was not running
- `2`: The process is running, but this user is not permitted to signal it

---

### `dybatpho::process_start_time`

Read when a process started, as a fingerprint that tells it
apart from a later process given the same ID. A PID alone proves nothing
once the process has exited: the system hands the number out again. Record
the fingerprint with the PID, and check both with `dybatpho::process_is_same`.

**🧪 Example**

```bash
worker &
local pid=$! start
dybatpho::process_start_time start "${pid}"
printf '%s %s\n' "${pid}" "${start}" > "${state_file}"

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Name of the variable receiving the fingerprint |
| `$2` | number | Process ID |

**🧩 Variable sets**

- **`The`** (named): variable: the start time in clock ticks since boot from `/proc` on Linux, or what `ps -o lstart=` prints elsewhere

**🚦 Exit codes**

- `0`: The process is running and its start time was read
- `1`: The process is not running, or its start time cannot be read

---

### `dybatpho::process_is_same`

Tell whether a process ID still belongs to the process a
fingerprint from `dybatpho::process_start_time` was taken from.

**🧪 Example**

```bash
read -r pid start < "${state_file}"
dybatpho::process_is_same "${pid}" "${start}" || dybatpho::info "The worker is gone"

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | number | Process ID |
| `$2` | string | Fingerprint recorded with it |

**🚦 Exit codes**

- `0`: A process with this ID is running and started at that time
- `1`: No process has this ID, or it is another process that reused it

---

### `dybatpho::pid_file_write`

Write a process ID to a PID file.
The file is written to a neighbouring temporary file and moved into place,
so a reader never sees a half-written or empty PID file, the state that
makes a supervisor believe a healthy service is dead.

**🧪 Example**

```bash
dybatpho::pid_file_write /var/run/app.pid
dybatpho::trap 'dybatpho::pid_file_remove /var/run/app.pid' EXIT

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | yes |  | Path of the PID file |
| `$2` | number | no |  | Process ID to record, default is the current script's `$$` |

**📝 Notes**

- The process's start fingerprint, from `dybatpho::process_start_time`, is written to `<path>.start` with the ID; the PID file itself keeps the ID alone, so `kill $(cat <path>)` is not affected
- `$$` is the script's own process ID and stays the same inside a subshell, which is what a PID file is expected to hold. Pass `${BASHPID}` explicitly to record a subshell instead.

**🚦 Exit codes**

- `0`: The PID file was written
- `1`: Stop the script when the process ID is not a number or the file cannot be written

---

### `dybatpho::pid_file_is_running`

Report whether the process recorded in a PID file is still alive.
A missing file, an empty one, one holding something other than a number, and
one holding a process that has since exited all answer the same way: nothing
is running. That is what callers act on, and separating "no PID file" from
"stale PID file" only moves the decision up one level.

**🧪 Example**

```bash
if dybatpho::pid_file_is_running /var/run/app.pid; then
  dybatpho::die "Already running"
fi

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Path of the PID file |

**📝 Notes**

- A file written by `dybatpho::pid_file_write` carries the process's start fingerprint, so a later process given the same ID is told apart. A file holding the ID alone, as another tool writes it, cannot tell them apart.

**🚦 Exit codes**

- `0`: The recorded process is running
- `1`: There is no readable PID file, its contents are not a process ID, that process has exited, or another process now has its ID

---

### `dybatpho::pid_file_remove`

Remove a PID file, but only when it records the given process.
The guard is the point: a service that exits after a replacement has already
written its own PID file would otherwise delete the live one on its way out,
and the supervisor would then start a second copy.

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | yes |  | Path of the PID file |
| `$2` | number | no |  | Process ID the file must record, default is the current script's `$$` |

**🚦 Exit codes**

- `0`: The file was removed, or was already gone
- `1`: The file records a different process and was left alone
