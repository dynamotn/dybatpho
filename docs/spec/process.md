# Feature Specification: Process Lifecycle, Traps, Cleanup, Dry Run, Timeouts, Background Jobs, and PID Files

**Feature Branch**: `[reverse-spec-process]`
**Status**: Implemented
**Input**: Existing source analysis: `src/process.sh`, `docs/process.md`, `test/process.bats`, and `example/process_ops.sh`

## Problem Statement *(mandatory)*

Operational shell scripts need predictable exit behavior, signal handling, composable traps, deferred cleanup, and safe dry-run execution. Without a shared module, these concerns are typically reimplemented poorly and inconsistently.

They also need to bound how long a command may run, to start and supervise several long-running commands at once, and to record which process is serving so a second copy is not started. Until now the library only bounded a curl request, so every script that needed a general time limit reached for the `timeout` binary — which is absent on a stock macOS and cannot run a shell function — and hand-rolled its own process bookkeeping.

## Business Value *(mandatory)*

- Make destructive or long-running scripts safer to run.
- Standardize error and signal handling across dybatpho-based scripts.
- Allow scripts to preview side effects before execution.

## User Scenarios & Testing *(mandatory)*

### User Story 1 - Handle errors and signals consistently (Priority: P1)

As a script author, I want one-line registration of common handlers so that errors and interrupts are surfaced consistently without custom trap code.

**Why this priority**: Signal and error handling affect script safety and user trust.

**Independent Test**: Register common handlers, trigger a command failure or signal, and verify structured termination behavior.

**Acceptance Scenarios**:

1. **Given** a script opts into the common handlers, **When** a command fails under the ERR trap, **Then** the error handler reports the failure and exits non-zero
2. **Given** a script receives SIGINT or SIGTERM, **When** the signal handler
   runs, **Then** the script reports the interruption and exits with the
   signal-specific status

---

### User Story 2 - Clean up temporary resources automatically (Priority: P1)

As an operator, I want files and directories removed on shell exit so that temporary workspaces do not leak after the script finishes or aborts.

**Why this priority**: Deferred cleanup is a core safety feature used by the file module and many automation flows.

**Independent Test**: Register temporary paths for cleanup, exit the shell, and verify the paths are removed.

**Acceptance Scenarios**:

1. **Given** a script registers a temporary file for cleanup, **When** the shell exits normally, **Then** the temporary path is removed automatically
2. **Given** multiple cleanup actions already exist on a signal or exit trap, **When** a new cleanup action is added, **Then** existing trap behavior is preserved instead of overwritten

---

### User Story 3 - Bound how long a command may run (Priority: P1)

As a script author, I want any command to be ended once it overruns a time
limit so that an automation run cannot hang forever on a wedged network call,
build, or deploy.

**Why this priority**: An unbounded command is the usual cause of a CI job that
has to be cancelled by hand, and of a cron run that overlaps the next one.

**Independent Test**: Run a command that sleeps past its limit and verify it is
ended and reported as a timeout, while a command that finishes in time keeps
its own exit code.

**Acceptance Scenarios**:

1. **Given** a command that outlives its limit, **When** it is run under the
   time limit, **Then** it is ended and the caller sees exit code 124
2. **Given** a command that finishes in time, **When** it is run under the time
   limit, **Then** the caller sees the command's own exit code and output
3. **Given** the `timeout` binary is missing or unusable, **When** a command is
   run under a time limit, **Then** the behaviour is unchanged
4. **Given** a shell function rather than a program, **When** it is run under a
   time limit, **Then** it runs and is bounded like any other command

---

### User Story 4 - Run and supervise several background jobs (Priority: P2)

As a script author, I want to start long-running commands under a name, wait
for all of them, and learn which one failed, so that a script can run a server
and a worker side by side without losing either job's exit code.

**Why this priority**: `wait` on its own reports only one status, so a script
that starts several jobs cannot say which of them failed.

**Independent Test**: Start one succeeding and one failing job, wait for both,
and verify each job's exit code is reported under its own name.

**Acceptance Scenarios**:

1. **Given** several named background jobs, **When** they are all waited for,
   **Then** each job's exit code is available under its name and the wait fails
   when any job failed
2. **Given** a background job that started processes of its own, **When** the
   jobs are ended, **Then** those processes are ended with it rather than
   orphaned
3. **Given** a name whose job is still running, **When** the same name is
   started again, **Then** the request is refused instead of losing the first
   job

---

### User Story 5 - Record and check a PID file (Priority: P2)

As an operator, I want a script to record its process ID and to check whether a
recorded process is still alive, so that a service is not started twice and a
PID file left behind by a crash does not block a restart.

**Why this priority**: A half-written or stale PID file is what makes a
supervisor either start a second copy or refuse to start at all.

**Independent Test**: Write a PID file, verify it reads as running, replace it
with a process ID that has exited, and verify it reads as not running.

**Acceptance Scenarios**:

1. **Given** a PID file recording a live process, **When** it is checked,
   **Then** it reads as running
2. **Given** a PID file that is missing, empty, malformed, or records a process
   that has exited, **When** it is checked, **Then** it reads as not running
3. **Given** a PID file that records another process, **When** removal is
   requested for this process, **Then** the file is left alone

---

### User Story 6 - Recover from a failing command (Priority: P2)

As a script author, I want to call a function that may `dybatpho::die` or
`exit` and get its status and its message back, so that one failed step can be
reported or retried without ending the whole script.

**Why this priority**: `dybatpho::die` ends the shell it runs in, and the
substitution `$(...)` that would contain it hides the failure, so without a
helper a script cannot both survive a die and learn that it happened.

**Independent Test**: Run a function that prints and then dies through the
helper, and verify the caller keeps running with the output, the message, and
the status.

**Acceptance Scenarios**:

1. **Given** a function that dies with status 3, **When** it runs through
   `dybatpho::try out err --`, **Then** the call returns 3, `out` holds what it
   printed, `err` holds the die message, and the caller carries on
2. **Given** a command that succeeds, **When** it runs through the helper,
   **Then** the call returns 0 and both streams are captured without their
   trailing newlines
3. **Given** a script with the ERR handler and `set -e`, **When** the captured
   command fails inside a condition, **Then** neither the handler nor errexit
   ends the script

---

### User Story 7 - Take over signals for a block of code (Priority: P2)

As a script author, I want to stop a worker or roll back a half-done change
when the script is interrupted, before the handlers my script already has run,
and then hand the signal back to them, so that cleanup always happens and the
script still ends the way it would have.

**Why this priority**: Appending a handler with `dybatpho::trap` puts it after
the caller's, and a caller handler that exits ends the shell before the cleanup
runs. The library did this correctly for its own commands only, so callers
reached for its internal helpers.

**Independent Test**: Install a caller handler for TERM, take TERM over with a
handler of its own, send TERM, put the handlers back and raise the signal, and
check the order in which the two handlers ran.

**Acceptance Scenarios**:

1. **Given** a caller handler for TERM, **When** a script takes TERM over with
   `dybatpho::signals_capture traps caught TERM -- stop_worker` and receives
   TERM, **Then** only `stop_worker` runs, with `TERM` as its last argument,
   and `caught` holds `TERM`
2. **Given** a signal arrived while taken over, **When** the script calls
   `dybatpho::signals_restore traps` and `dybatpho::signals_raise "${caught}"`,
   **Then** the caller's handler runs once, after the cleanup
3. **Given** a signal the script ignores, **When** it is taken over and
   received, **Then** no handler runs, `caught` stays empty, and the signal is
   still ignored after the restore

---

### Example Workflow

```bash
# Install the ERR/INT/TERM handlers once, at the top of the script.
dybatpho::register_common_handlers

dybatpho::create_temp workdir "/" "build"
dybatpho::cleanup_file_on_exit "${workdir}"
dybatpho::trap 'dybatpho::warn "Interrupted, rolling back"; ./rollback.sh' INT TERM

# DYBATPHO_DRY_RUN=true prints the command instead of running it.
dybatpho::dry_run -- rsync -a "${workdir}/" /srv/app/

[[ -f "${workdir}/manifest" ]] || dybatpho::die "Build produced no manifest" 2

# Nothing may hang the run: 120 seconds, then SIGTERM and SIGKILL.
dybatpho::run_with_timeout 120 ./integration-tests.sh \
  || (($? == 124)) && dybatpho::die "Integration tests did not finish in 120s"

# Two long-running jobs, each reported under its own name.
dybatpho::trap dybatpho::kill_children EXIT INT TERM
dybatpho::background_run api ./serve.sh --port 8080
dybatpho::background_run worker ./worker.sh
dybatpho::wait_all \
  || dybatpho::die "worker exited $(dybatpho::background_status worker)"

# A step that may die is caught, reported, and the run goes on.
if ! dybatpho::try notes error -- ./generate-notes.sh; then
  dybatpho::warn "No release notes: ${error}"
fi

# One copy at a time.
dybatpho::pid_file_is_running /var/run/app.pid && dybatpho::die "Already running"
dybatpho::pid_file_write /var/run/app.pid
dybatpho::trap 'dybatpho::pid_file_remove /var/run/app.pid' EXIT
```

## Edge Cases

- A script already has an EXIT or signal trap when dybatpho trap composition is requested.
- `DYBATPHO_DRY_RUN` is unset, true-like, or false-like, alone or beside a
  bare `DRY_RUN` that says the opposite.
- A dry-run command is supplied after `--`, as one shell string (evaluated,
  deprecated) or as multiple arguments (executed directly).
- Cleanup registration runs under normal scripts and Bats test environments.
- An existing trap must be preserved when cleanup or another handler is added.
- The `timeout` binary is absent, or present but rejects `-k`.
- A timed command is a shell function, which no external program can execute.
- A timed command exits with 143 of its own accord, which is indistinguishable
  from being killed by SIGTERM unless the timeout is recorded separately.
- A timed or background command started processes of its own, which must not be
  orphaned when it is ended.
- A timed or background command ignores SIGTERM and has to be sent SIGKILL.
- A background job exits while a process it started, which ignores SIGTERM,
  is still running in its group.
- A time limit of `0` means no limit.
- A background job name is started again after its previous job was reaped, or
  while that job is still running.
- `dybatpho::wait_all` and `dybatpho::kill_children` are called when no job was
  ever started.
- A PID file is missing, unreadable, empty, malformed, padded with whitespace by
  another tool, or records a process that has exited.
- A PID file is removed by a process other than the one it records.
- A PID file records a live process owned by another user, which `kill -0`
  refuses to signal.
- Several background jobs that all end on SIGTERM are ended together.
- A timed command is called inside `$(...)` or a pipeline and returns long before its limit.
- A timed command started a process that ignores SIGTERM and outlives the command.
- An ended job leaves orphans that a container's PID 1 never reaps, so its process group holds only zombies.
- An existing trap handler contains a quote, which `trap -p` prints escaped.
- A script with EXIT handlers composed through `dybatpho::trap` (temporary-file
  cleanup, terminal restore, privilege release) is ended by SIGINT or SIGTERM.
- A command run through `dybatpho::try` calls `exit` or `dybatpho::die`, reads
  standard input, changes a caller variable, or fails under the caller's ERR
  handler.
- `dybatpho::try` is given an empty name for a stream the caller does not want.
- A recorded process ID now belongs to an unrelated process that the system
  gave the same number.
- A process to stop was not started by `dybatpho::background_run`, has already
  exited, leads its own process group, shares this shell's group, or ignores
  SIGTERM.
- A block takes over a signal the script ignores, receives it, and hands the
  handlers back.
- A handler for a taken-over signal reads a variable that was set after the
  takeover, such as the PID of a worker started inside the block.
- `dybatpho::signals_capture` is given `EXIT`, `ERR`, an unknown signal, a
  variable name that is not an identifier or starts with `__dybatpho`, or the
  same name for both variables.
- A job reaped by `dybatpho::wait_all` keeps its recorded PID, which the system may hand to an unrelated process: `dybatpho::kill_children` never signals it, and `dybatpho::background_run` may start the name again.

## Requirements *(mandatory)*

### Functional Requirements

- **FR-001**: The module MUST provide a fatal exit helper with configurable exit code.
- **FR-002**: The module MUST provide helpers to register ERR and signal handlers, individually and together.
- **FR-003**: The module MUST provide a trap-composition helper that preserves existing trap commands.
- **FR-004**: The module MUST provide deferred cleanup registration for files and directories on shell exit.
- **FR-005**: The module MUST provide a dry-run helper that prints commands instead of executing them when dry-run mode is enabled.
- **FR-006**: Cleanup registration MUST be suitable for temporary resources created during script execution.
- **FR-007**: Dry-run mode MUST be read from `DYBATPHO_DRY_RUN` and, when that
  is unset or empty, from the bare `DRY_RUN`; it MUST treat `0`, `true`, `yes`,
  and `on` as enabled values and execute commands otherwise, including when
  neither is set. The library MUST NOT assign or export either name.
- **FR-008**: `dry_run` MUST evaluate a single command string and execute
  multiple arguments directly when dry-run mode is disabled; the single-string
  form is deprecated in favour of `--`.
- **FR-009**: Signal handlers MUST return 130 for SIGINT and 143 for SIGTERM.
- **FR-010**: Cleanup registration MUST append to existing traps and remove
  registered files or directories on EXIT, HUP, INT, or TERM.
- **FR-011**: The module MUST provide a general time limit for any command,
  reporting exit code 124 when the limit elapses and the command's own exit
  code otherwise.
- **FR-012**: The time limit MUST work without the `timeout` binary, and MUST
  accept a shell function as the command.
- **FR-013**: A timed command MUST be sent SIGTERM first and SIGKILL after
  `DYBATPHO_TIMEOUT_KILL_AFTER` seconds, and the processes it started MUST be
  ended with it.
- **FR-014**: A time limit of `0` MUST run the command without a limit, and a
  limit that is not a non-negative integer MUST stop the script.
- **FR-015**: The module MUST provide named background jobs, recording each
  job's process ID and refusing to start a name whose job is still running.
- **FR-016**: Waiting for the background jobs MUST record each job's exit code
  under its name and MUST fail when any job failed.
- **FR-017**: Ending the background jobs MUST also end the processes those jobs
  started, MUST reap them, and MUST empty the registry so the names can be
  reused. It MUST wait on the job's whole process group, not on the job alone,
  so a process that outlives the job and ignores SIGTERM is still sent SIGKILL.
- **FR-018**: PID file writes MUST be atomic, MUST default to the current
  script's `$$`, and MUST create the directory the file lives in.
- **FR-019**: A PID file check MUST report "not running" for a missing,
  unreadable, empty, or malformed file and for a process that has exited.
- **FR-020**: PID file removal MUST leave a file that records a different
  process alone, and MUST succeed when the file is already gone.
- **FR-021**: The SIGINT and SIGTERM handlers MUST leave the EXIT trap armed,
  so the EXIT handlers composed through `dybatpho::trap` still run when the
  script is interrupted.
- **FR-022**: Trap composition MUST put back an existing handler exactly as it
  was registered, quotes included, and MUST NOT change any variable of the
  caller.
- **FR-023**: `pid_file_write` MUST refuse an empty path or one naming a directory before staging anything, MUST create its staging file without following a file or link already at that name, and MUST remove the staging file when the move fails.
- **FR-024**: A handler installed for the length of a call MUST run alone while the call holds what it cleans up, and the caller's handlers MUST be restored and the signal raised again afterwards, so they run once and after the cleanup.
- **FR-025**: A function run by `run_with_timeout` MUST see the caller's variables: the timeout and its fallback MUST keep their state in prefixed locals.
- **FR-026**: A function run by `run_with_timeout` MUST see the caller's variables: the timeout and its fallback MUST keep their state in prefixed locals.
- **FR-027**: A command started by `background_run` MUST see the caller's variables: the starter MUST keep its state in prefixed locals.
- **FR-028**: The error handler MUST print every frame of the stack and exit with the status of the command that failed.
- **FR-029**: `dybatpho::dry_run` MUST run its arguments as a command when the first one is `--`, never through `eval`, whatever their number; without `--` a single argument remains a shell string.
- **FR-038**: Every module that honors dry-run mode MUST read it the same way
  as `dybatpho::dry_run`, so `DYBATPHO_DRY_RUN=false` turns off an inherited
  `DRY_RUN=true` for the whole library.
- **FR-030**: The cleanup that `dybatpho::cleanup_file_on_exit` and `dybatpho::create_temp` register MUST trap `EXIT` only, so HUP, INT and TERM still end the shell with their own status after the paths are removed.
- **FR-031**: A PID file check MUST report a live process as running even when it belongs to another user and `kill -0` is refused, falling back to `/proc` or `ps -p`.
- **FR-032**: Ending a job MUST look again for it at least every tenth of a second after SIGTERM, so a job that ends at once does not hold `dybatpho::kill_children` or a timeout for a whole second.
- **FR-033**: The timeout watchdog MUST hold none of the caller's standard streams, and MUST be ended with its own process group when the command finishes in time, so `$(dybatpho::run_with_timeout <n> fn)` and a pipe out of it return as soon as `fn` does.
- **FR-034**: Once the watchdog has fired it MUST be left to finish, so a process the command started that ignores SIGTERM is still sent SIGKILL after `DYBATPHO_TIMEOUT_KILL_AFTER` seconds.
- **FR-035**: A process group holding nothing but zombies MUST count as ended where `/proc` can tell them apart, so a job ended in a container whose PID 1 never reaps does not cost the whole grace period.
- **FR-036**: `dybatpho::try <out> <err> -- <command>` MUST run the command in a subshell of the caller with the caller's standard input, MUST capture its standard output and standard error into the named variables with trailing newlines removed, and MUST return the command's status, including the status of an `exit` or `dybatpho::die` inside it, without ending the caller.
- **FR-037**: `dybatpho::try` MUST NOT set off the caller's ERR handler or `errexit` when the command fails, MUST discard a stream whose variable name is empty, MUST remove its temporary files, and MUST stop the script when the `--` separator or the command is missing or a variable name is invalid or reserved.
- **FR-039**: `run_with_timeout` MUST pass a HUP, INT or TERM it receives while the command runs on to the command's process group, on both the `timeout` and the fallback path, MUST then raise it again once the caller's handlers are back, MUST leave a signal the caller ignores ignored -- neither passed on nor raised, and still ignored by the command -- and MUST hand the command the caller's standard input; the exit code of a command that ends on its own or times out MUST stay as before.
- **FR-040**: A function that installs handlers for its own duration and puts the caller's back MUST leave a signal that was ignored -- by the script or from its start -- ignored, and MUST NOT reset it to its default on the way, since in a shell started with INT ignored that reset cannot be undone.
- **FR-041**: `dybatpho::signals_capture <state> <caught> <signal>... [-- <command>...]` MUST save the current handlers of the signals into the state variable, set the caught variable to empty, and install for each signal not currently ignored a handler that alone sets the caught variable to the name of the first signal that arrives and then runs the command, if any, with that name appended; the signal MUST also be kept in a global of the library's own, so a `local` of the caught name in the function running when it arrives cannot swallow it, and `signals_restore` MUST copy it into the caller's variable. The command MUST run as the words given, never through `eval` of a caller string, and MUST be looked up when the signal arrives.
- **FR-042**: `dybatpho::signals_restore <state>` MUST put back the handlers `signals_capture` saved, under FR-040, whatever the caller set `IFS` to, and `dybatpho::signals_raise <signal>` MUST send that signal to the current shell, doing nothing when it is empty.
- **FR-044**: `dybatpho::process_stop [--group] <pid> [grace]` MUST send SIGTERM, wait up to the grace period (default `DYBATPHO_TIMEOUT_KILL_AFTER`), then send SIGKILL, return 0 when the process was running, 1 when it was not, and 2 with an error when it is running but this user may not signal it, and reap it when it is a child of the shell. With `--group` it MUST stop the whole process group when the process leads one and only the process otherwise, and it MUST stop the script on a process ID that is not a number above 1, on this shell's own ID, on a group that holds this shell, on `--group` when neither `/proc` nor `ps` tells which group this shell is in, and on a grace period that is not a whole number of seconds. A job of `background_run` it reaps MUST be recorded with its exit code, so `kill_children` never signals that ID again.
- **FR-045**: `dybatpho::process_start_time <var> <pid>` MUST set the variable to a fingerprint of when the process started -- field 22 of `/proc/<pid>/stat` where `/proc` exists, `ps -o lstart=` in UTC otherwise, so the fingerprint does not change with `TZ` -- and return 1 for a process that is not running; `dybatpho::process_is_same <pid> <start>` MUST return 0 only when a process with that ID is running with that fingerprint, so a reused ID is told apart. Both MUST stop the script on an ID that is not a number above 0, and the first on a variable name that is invalid or starts with `__dybatpho`.
- **FR-046**: `dybatpho::background_detach <pid-var> [--log <file>] [--close-fd <n>]... -- <command>` MUST start the command in a subshell that leads its own process group, with standard input from `/dev/null`, its output and errors appended to the log (`/dev/null` by default) and the named descriptors closed, MUST remove it from the shell's job table and leave the registry of `background_run` untouched, MUST restore the caller's job-control setting, and MUST stop the script on a variable name that is invalid or starts with `__dybatpho`, an unknown option, a missing value or command, an empty log or one it cannot write, or a descriptor that is not a number above 2.
- **FR-047**: `dybatpho::pid_file_write` MUST keep the ID alone in the PID file, so `kill $(cat <file>)` reads one ID, and write the ID and the process's start fingerprint, as `process_start_time` gives it, to `<file>.start`, written first and removed when the start cannot be read; `dybatpho::pid_file_is_running` MUST answer 1 when `<file>.start` records the same ID with another start than the process now holding it, ignore a `.start` recorded for another ID, strip a carriage return and trailing blanks from the start, and judge by the ID alone otherwise; `pid_file_remove` MUST remove the `.start` with the PID file.
- **FR-043**: The `signals_*` functions MUST stop the script with status 1 on a variable name that is not an identifier or starts with `__dybatpho`, on equal state and caught names, on a name that is not a signal or is `EXIT`, `ERR`, `DEBUG`, `RETURN`, or `KILL` or `STOP`, which no handler can catch, on `--` with no command after it, and on a state variable `signals_capture` did not fill.
- **FR-048**: `dybatpho::run_with_timeout` MUST take its options before the seconds: `--idle <s>` MUST end the command with status 124 once the size of every `--watch` file, or without one the command's own output, has not changed for that long, never early, and with a total limit of 0 as well; the output it watches MUST reach the caller's streams byte for byte, MUST NOT wait for a process the command left behind, and the watchdog MUST still hold none of the caller's streams; `--why <var>` MUST receive `total` or `idle`, or nothing when no limit ended the command, a status of 124 of its own included.
- **FR-049**: `dybatpho::run_with_timeout --stdin-null` MUST give the command an empty standard input on every path; `--foreground` MUST leave the command in the caller's process group, with INT and QUIT as the caller has them, end only the command at a limit, and MUST NOT pass on an INT the terminal sends it too; `--on-start <function>` MUST be called in the caller's shell with the command's own process ID, and its failure MUST end the command and be the status returned; an option that cannot be used MUST stop the script before the command starts.
- **FR-050**: `dybatpho::run_capture [--max-bytes <n>] [--timeout <s>] [--stdin-null] <var> -- <command>` MUST run the command in a subshell of the caller, with or without a limit, MUST set the variable to at most the first `n` bytes of its standard output, without NUL bytes and trailing newlines, whatever its status, MUST leave its standard error to the caller, MUST return its status, or 124 at the limit, MUST NOT wait for a process it left behind, and MUST remove its temporary file.

### Key Entities *(include if feature involves data)*

- **Registered Trap Action**: A command appended to one or more shell trap handlers.
- **Deferred Cleanup Target**: A file or directory scheduled for removal when the owning shell exits.
- **Dry-Run Command**: A command represented as a shell string or argument
  vector and optionally printed instead of run.
- **Timed Command**: A command with a limit in seconds, ended with SIGTERM and
  then SIGKILL once the limit elapses.
- **Caught Command**: A command run by `dybatpho::try`, whose status, standard
  output, and standard error come back to the caller instead of ending it.
- **Background Job**: A named command running in a subshell of the caller, with
  a process ID while it runs and an exit code once it has been reaped.
- **PID File**: A file holding the process ID of the script that owns a
  resource, used to answer whether that process is still running.

## Success Criteria *(mandatory)*

### Measurable Outcomes

- **SC-001**: Scripts can opt into consistent lifecycle handling with one or two helper calls.
- **SC-002**: Temporary resources do not leak after scripts exit under normal conditions.
- **SC-003**: Operators can preview command execution safely when dry-run mode is enabled.
- **SC-004**: Existing trap behavior is retained when dybatpho handlers and
  cleanup actions are registered.
- **SC-005**: No command run through the module can hang a script for longer
  than its stated limit, on any platform, with or without coreutils.
- **SC-006**: A script that starts several background jobs can name which one
  failed and with what code.
- **SC-007**: An interrupted script leaves behind neither running children nor
  a PID file that belongs to another process.

## Integration Tests *(mandatory)*

- **IT-001**: Register common handlers and verify command failures trigger the shared error path.
- **IT-002**: Register cleanup for a file and directory, exit the shell, and verify both are removed.
- **IT-003**: Set `DYBATPHO_DRY_RUN=true` and verify the dry-run helper prints the command without executing it.
- **IT-004**: Verify false-like dry-run execution, signal-specific statuses,
  and trap composition with pre-existing handlers.
- **IT-005**: Run a command past its limit and verify exit code 124, both with
  the `timeout` binary and with the probe forced off.
- **IT-006**: Run a shell function under a time limit and verify it is bounded,
  and that a command exiting 143 of its own accord is not reported as a
  timeout.
- **IT-007**: Time out a command that started a grandchild and verify the
  grandchild is gone.
- **IT-008**: Start a succeeding and a failing background job, wait for both,
  and verify each exit code and the aggregate failure.
- **IT-009**: End the background jobs and verify the jobs, their children, and
  the registry are all gone.
- **IT-010**: Write, check, and remove a PID file across the live, stale,
  malformed, missing, padded, and foreign-owner cases.
- **IT-011**: End a script that registered the signal handlers and a cleanup
  path with SIGTERM and SIGINT, and verify the exit codes and that the path
  was removed.
- **IT-012**: Compose onto an EXIT handler that contains a quote and verify
  both handlers run as written, and that a caller's `signal` variable is left
  alone.
- **IT-013**: Write a pid file to an empty path, a path ending in `/` and an existing directory from a script in its own directory, refuse all three, and leave that directory as it was.
- **IT-014**: Hold a lock and run a pool under `dybatpho::register_killed_handler`, send TERM, and see each cleanup happen before the shell exits with 143.
- **IT-015**: Run a function under a time limit that reads variables named like the runner's locals, and see the caller's values.
- **IT-016**: Run a function under a time limit that reads variables named like the runner's locals, and see the caller's values.
- **IT-017**: Start a background job that reads variables named like the starter's locals, and see the caller's values.
- **IT-018**: Fail with status 7 three functions deep after `register_err_handler`, and exit 7 with all three frames printed.
- **IT-019**: Start a background job that leaves behind a child ignoring SIGTERM and exits, end the jobs, and see that child killed.
- **IT-020**: Run `dybatpho::dry_run -- 'echo first; echo INJECTED'` and get status 127 with nothing injected; `dry_run -- printf 'plain %s\n' 'a b'` prints `plain a b`.
- **IT-029**: With both names unset run a command through `dry_run` and see it
  executed; set only `DRY_RUN=true` and see it reported; set
  `DYBATPHO_DRY_RUN=true` beside `DRY_RUN=false`, and `DYBATPHO_DRY_RUN=false`
  beside `DRY_RUN=true`, and see the prefixed name decide.
- **IT-021**: Create a temporary file, send the script TERM, and see it exit 143 without running the next line and with the file removed.
- **IT-022**: Check a PID file recording PID 1, and one recording a live process with `kill` refusing every signal, and see both reported as running while a dead process is not.
- **IT-023**: Start four background jobs that end on SIGTERM and see `dybatpho::kill_children` clear them in under three seconds.
- **IT-024**: Time out a function whose child ignores SIGTERM and see that child killed.
- **IT-025**: Run a function that returns at once under a 20-second limit inside `$(...)` and get its output well before the limit.
- **IT-026**: Run a function that prints and dies with 3 through `dybatpho::try`, and a command that calls `exit 5`, and get each status with the output and the die message captured while the test carries on.
- **IT-027**: Capture a succeeding command's two streams, discard one through an empty name, feed standard input through, and see a caller variable the command changed left alone and no temporary file left behind.
- **IT-028**: Fail a command through `dybatpho::try` in a script with the common handlers registered and see the script recover; call it without `--`, without a command, and with a reserved or invalid name and see each refused.
- **IT-030**: Point a reaped job's PID at an unrelated process and verify `dybatpho::kill_children` leaves it running and the name can be started again.
- **IT-031**: Interrupt a script, started in its own session with INT at its default, while `run_with_timeout` runs a function, and again while it runs a program through `timeout`, and see the script exit 130 with the command stopped and the rest of the script not run.
- **IT-032**: Feed a file to `run_with_timeout 5 cat` on both paths and see its contents.
- **IT-033**: Start a script with INT ignored, call `run_with_timeout` on a function and a program, `with_lock` and `parallel_map`, then send itself INT and see it carry on.
- **IT-034**: Interrupt a script that ran `trap '' INT` while `run_with_timeout` runs a function, then a program, and see the command finish and the script carry on with exit code 0.
- **IT-035**: Wait for a reaped job with `kill -0` answering for its pid and see the wait return the job's exit code.
- **IT-036**: Stop a function `run_with_timeout` runs on the fallback path for two seconds and see the wait ask about the job no more than a handful of times.
- **IT-037**: Take TERM over with a handler that reads a variable set after the takeover, send TERM, restore and raise, and see the handler run once with the late value, then the caller's handler once, and the script carry on.
- **IT-038**: Take over a TERM the script ignores, send it, restore and raise, and see no handler run, nothing recorded, and TERM still ignored.
- **IT-039**: Take USR1 and USR2 over and restore them, and see a quoted USR1 handler put back exactly and USR2 left with none; take over a USR2 that is ignored and see it stay ignored.
- **IT-040**: Raise an empty signal and see nothing happen, raise USR1 and see the current handler run, and see every invalid call of the three functions refused with status 1.
- **IT-041**: Stop a running `sleep` with `dybatpho::process_stop` and see it gone and reaped; stop one that already exited and get 1.
- **IT-042**: Start a background job whose child ignores SIGTERM, stop its leader with `--group` and a one-second grace, and see the leader and the child both gone; see the IDs 0, 1, `01`, a non-number, this shell, and this shell's own group refused.
- **IT-043**: Take INT and TERM over and restore them with `IFS` set to a newline and a tab, to nothing, and to a comma, and see both handlers back each time.
- **IT-044**: From a script that shares its process group without leading it, stop that group with `--group` and see it refused as the group holding the shell.
- **IT-045**: Stop a job of `background_run` with `process_stop` and see its exit code recorded, then `kill_children` succeed without touching it.
- **IT-046**: Take the fingerprint of a running `sleep`, see it match, see another fingerprint and an empty one refused, then kill it and see both functions answer 1; see bad IDs and a reserved name refused.
- **IT-048**: Write a PID file and see the ID alone in it and the ID with the start in `.start`; see a running process found, a start with a carriage return and trailing blanks still matched, the same ID with another start refused, a `.start` for another ID ignored, and both files removed by the owner.
- **IT-047**: Detach a function with a log and a descriptor to close, and see it log that it started, that the descriptor is closed and that standard input is empty, see it missing from `jobs` and leading its own group, then stop it; see bad names, options, descriptors and an empty log refused.
- **IT-049**: Run a command that goes quiet, one that keeps writing past the idle limit, and one that outlives the total limit, and see the status, the limit named and the output of each; pass random bytes through; leave a background process behind and see the call return without it; watch a file that appears late and shrinks.
- **IT-050**: Read standard input under `--stdin-null` with and without a limit and on both paths; compare the ID a hook gets with the command's own, and see a failing hook end the command; compare process groups with and without `--foreground`, read from a pseudo-terminal, and interrupt the script; see each unusable option refused.
- **IT-051**: Capture a function that fails, a capped output, a NUL byte, the output before a timeout and one with a background process left behind; see an `exit` and a changed variable stay in the subshell, `--stdin-null` honoured, and a bad cap, limit, name or missing command refused.

## Acceptance Criteria *(mandatory)*

1. The module provides the lifecycle guardrails required by file, network, and example scripts.
2. Trap composition and cleanup remain safe to reuse across multiple script layers.
