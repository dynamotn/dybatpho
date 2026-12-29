# shellcheck shell=bash
# This file is sourced by `init.sh` and never run, so it carries no executable
# bit; it lets its internal helpers take their arguments positionally, rather
# than adding a `dybatpho::expect_args` call to paths written to avoid one; it
# shares some variables with the caller or across calls on purpose, which is
# what `local` would break; it uses `eval`, which is how the spec engine builds
# a parser.
# dyshellint disable=BSG050,BSG011,BSG040
# A `$(...)` inside an argument passes a value on, the way this code calls the library; the inner command prints its
# own diagnostic when it fails, so a separate assignment for each would only add lines.
# shellcheck disable=SC2312 # values are passed on through $(...)
# @file process.sh
# @brief Utilities for process handling
# @namespace dybatpho
# @description
#   This module contains helpers for script termination, signal handling, trap
#   composition, deferred cleanup, and dry-run execution, and
#   `dybatpho::try` catches a command's failure -- a `dybatpho::die` or an
#   `exit` included -- so the script can recover from it. It also bounds how
#   long a command may run, in all or without output, supervises named background jobs, and reads and
#   writes PID files.
#
# @see
#   - `example/process_ops.sh`
: "${DYBATPHO_DIR:?DYBATPHO_DIR must be set. Please source dybatpho/init.sh before other scripts from dybatpho.}"

# @env DYBATPHO_USED_ERR_HANDLER bool Internal flag set after `dybatpho::register_err_handler`
DYBATPHO_USED_ERR_HANDLER=false
# @env DYBATPHO_USED_KILLED_HANDLER bool Internal flag set after `dybatpho::register_killed_handler`
DYBATPHO_USED_KILLED_HANDLER=false
# @env DYBATPHO_DRY_RUN string When true-like, `dybatpho::dry_run` and every module that honors dry-run mode print
#   commands instead of executing them. Falls back to `DRY_RUN` when unset or empty; neither is assigned or exported
#   by the library
# @env DYBATPHO_CLEANUP_PATHS array Paths registered by `dybatpho::cleanup_file_on_exit`, each as `<pid>:<path>`
declare -ga DYBATPHO_CLEANUP_PATHS=()
# Shell that already owns the cleanup trap, so it is installed exactly once.
__dybatpho_cleanup_trap_pid=""
# @env DYBATPHO_TIMEOUT_KILL_AFTER number Seconds between SIGTERM and SIGKILL when a timed or background job is ended,
#   default is `5`
DYBATPHO_TIMEOUT_KILL_AFTER="${DYBATPHO_TIMEOUT_KILL_AFTER:-5}"
# @env DYBATPHO_BACKGROUND_NAMES array Names of the background jobs started by `dybatpho::background_run`, in submission
#   order
declare -ga DYBATPHO_BACKGROUND_NAMES=()
# @env DYBATPHO_BACKGROUND_PIDS array Process ID of each background job, keyed by job name
declare -gA DYBATPHO_BACKGROUND_PIDS=()
# @env DYBATPHO_BACKGROUND_STATUS array Exit code of each background job that `dybatpho::wait_all` has reaped, keyed by
#   job
#   name
declare -gA DYBATPHO_BACKGROUND_STATUS=()
# Whether each background job leads its own process group, so `kill_children`
# never signals the caller's own group by mistake.
declare -gA DYBATPHO_BACKGROUND_GROUPS=()
# Cached answer of the one-off probe for a usable `timeout` binary.
__dybatpho_process_timeout_probe=""

#######################################
# @description Log a fatal message and stop the current script or process.
# @arg $1 string Message
# @arg $2 number [default: 1] Exit code
# @exitcode $2 Exit the current shell with the requested code
#######################################
function dybatpho::die {
  # kcov(disabled) - always terminates the shell, so it only runs in subshells
  local message exit_code
  dybatpho::expect_args message -- "$@"
  exit_code=${2:-1}
  dybatpho::fatal "${message}" 1
  exit "${exit_code}"
  # kcov(enabled)
}

#######################################
# @description Register the ERR trap handler used by dybatpho scripts.
# @set DYBATPHO_USED_ERR_HANDLER
# @noargs
#######################################
function dybatpho::register_err_handler {
  set -E
  # shellcheck disable=SC2034 # read by the handlers that `dybatpho::breakpoint` re-installs
  DYBATPHO_USED_ERR_HANDLER=true
  dybatpho::trap 'dybatpho::run_err_handler $?' ERR
}

#######################################
# @description Register handlers for SIGINT and SIGTERM.
# @set DYBATPHO_USED_KILLED_HANDLER
# @noargs
#######################################
function dybatpho::register_killed_handler {
  # shellcheck disable=SC2034 # read by the handlers that `dybatpho::breakpoint` re-installs
  DYBATPHO_USED_KILLED_HANDLER=true
  dybatpho::trap 'dybatpho::killed_process_handler SIGINT' SIGINT
  dybatpho::trap 'dybatpho::killed_process_handler SIGTERM' SIGTERM
}

#######################################
# @description Register both error and signal handlers.
# @noargs
# @tip This is the usual one-line setup at the top of scripts that want both error and signal handling
#######################################
function dybatpho::register_common_handlers {
  dybatpho::register_err_handler
  dybatpho::register_killed_handler
}

#######################################
# @description Handle a command failure captured by `dybatpho::register_err_handler`.
# @arg $1 number Exit code of last command
#######################################
function dybatpho::run_err_handler {
  # kcov(disabled) - always terminates the shell, so it only runs in subshells
  local exit_code
  dybatpho::expect_args exit_code -- "$@"
  local i=0
  printf -- '%s\n' "Aborting on error ${exit_code}:" "--------------------" >&2
  while caller "${i}" >&2; do
    i=$((i + 1))
  done
  exit "${exit_code}"
  # kcov(enabled)
}

#######################################
# @description Handle SIGINT or SIGTERM received by the current process.
#   It exits with 130 or 143, and the EXIT handlers registered through
#   `dybatpho::trap` still run on the way out.
# @arg $1 string Signal
#######################################
function dybatpho::killed_process_handler {
  # kcov(disabled) - always terminates the shell, so it only runs in subshells
  local signal
  dybatpho::expect_args signal -- "$@"

  # EXIT stays armed: exiting below runs it, which is how the handlers composed
  # through `dybatpho::trap` -- temporary-file cleanup, giving the terminal
  # back, releasing an escalation -- still run after Ctrl-C or a TERM.
  trap - SIGINT SIGTERM
  case ${signal} in
    SIGINT)
      dybatpho::error 'Interrupt by CTRL+C'
      exit 130
      ;;
    SIGTERM)
      dybatpho::error 'Terminated'
      exit 143
      ;;
    *)
      exit 1
      ;;
  esac
  # kcov(enabled)
}

#######################################
# @description Read the command currently registered for a signal.
#   `trap -p` prints the handler as shell words, `trap -- '<command>' <signal>`,
#   with any quote inside the command escaped, so the command is the third word
#   once the shell has parsed them back. Cutting the text at its first and last
#   quote instead left those escapes in place, and a handler holding a quote
#   came back as a different command.
# @arg $1 string Name of the variable receiving the command
# @arg $2 string Signal name
# @set The named variable, empty when nothing is registered
# @internal
#######################################
function __dybatpho_process_trap_command_into {
  local -n __dybatpho_process_trap_ref="$1"
  local __dybatpho_process_trap_listing
  __dybatpho_process_trap_listing="$(trap -p "$2")"
  __dybatpho_process_trap_ref=""
  [[ -n "${__dybatpho_process_trap_listing}" ]] || return 0
  # `trap -p` quotes everything it prints, so parsing it runs nothing.
  # dyshellint disable=BSG080 # the text is `trap -p` output, which Bash quotes itself for `eval`
  eval "set -- ${__dybatpho_process_trap_listing}"
  __dybatpho_process_trap_ref="${3-}"
}

#######################################
# @description Save the handlers of some signals, for
#   `__dybatpho_process_traps_restore` to put back. A function that adds a
#   handler for its own duration takes it out again this way, rather than
#   leaving one more handler behind on every call.
# @arg $1 string Name of the variable receiving the saved handlers
# @arg $@ string Signals to save
# @set The named variable, as the shell code that reinstates the handlers
# @internal
#######################################
function __dybatpho_process_traps_save_into {
  local -n __dybatpho_process_saved_ref="$1"
  shift
  local __dybatpho_process_saved_signal
  __dybatpho_process_saved_ref=""
  # Inside a subshell, only the handlers live there are saved: those listed
  # from the parent came back to life when the saved text was run.
  __dybatpho_process_trap_forget_inherited
  for __dybatpho_process_saved_signal in "$@"; do
    __dybatpho_process_saved_ref+="$(trap -p "${__dybatpho_process_saved_signal}")"$'\n'
  done
}

#######################################
# @description Tell whether handlers `__dybatpho_process_traps_save_into` saved
#   had a signal ignored.
# @arg $1 string The saved handlers
# @arg $2 string Signal name, with or without `SIG`
# @exitcode 0 The signal was ignored
# @exitcode 1 It had a handler, or none
# @internal
#######################################
function __dybatpho_process_traps_ignored {
  [[ $'\n'"$1" == *$'\n'"trap -- '' SIG${2#SIG}"$'\n'* ]]
}

#######################################
# @description Put back the handlers `__dybatpho_process_traps_save_into` saved,
#   clearing whatever the signals have now. A signal that had no handler is
#   left with none, and one that was ignored is ignored again without being
#   reset first: in a shell started with INT ignored, `trap - INT` makes Bash
#   catch INT itself, and no later `trap '' INT` ignores it again, so Ctrl-C
#   would end a script that had been started to ignore it.
# @arg $1 string The saved handlers
# @arg $@ string Signals they were saved for
# @internal
#######################################
function __dybatpho_process_traps_restore {
  local __dybatpho_process_saved="$1"
  shift
  local __dybatpho_process_restore_signal
  local -a __dybatpho_process_restore_reset=()
  for __dybatpho_process_restore_signal in "$@"; do
    __dybatpho_process_traps_ignored "${__dybatpho_process_saved}" "${__dybatpho_process_restore_signal}" \
      || __dybatpho_process_restore_reset+=("${__dybatpho_process_restore_signal}")
  done
  # dyshellint disable=BSG049 # never empty (checked above); Bash 4.3 joins the guarded form if IFS is empty
  ((${#__dybatpho_process_restore_reset[@]} == 0)) || trap - "${__dybatpho_process_restore_reset[@]}"
  # `trap -p` prints the commands that reinstate the handlers, so running them
  # is how they come back; there is no other form to build here.
  # dyshellint disable=BSG040
  eval "${__dybatpho_process_saved}"
}

#######################################
# @description Make a command the only handler of one or more signals, for the
#   length of a call.
#   A function that holds something for the length of a call -- a lock, a pool
#   of jobs -- has to let go of it before anything else answers the signal.
#   Appending its handler with `dybatpho::trap` put it after the caller's, and
#   a caller handler that exits (`dybatpho::killed_process_handler`, or a plain
#   `trap 'exit 1' TERM`) ended the shell before the cleanup ran. So the
#   function saves the handlers with `__dybatpho_process_traps_save_into`,
#   installs its own alone with this, puts the saved ones back with
#   `__dybatpho_process_traps_restore` when it is done, and raises the signal
#   again if one arrived, so the caller's handlers run once and after the
#   cleanup -- or the shell ends, as it would have with no handler at all.
# @arg $1 string Command to run when the signal is trapped
# @arg $@ string Signals to trap
# @internal
#######################################
function __dybatpho_process_trap_only {
  local __dybatpho_process_only_command="$1"
  shift
  # shellcheck disable=SC2064 # the text is meant to expand now; the caller chose the quoting
  trap "${__dybatpho_process_only_command}" "$@"
}

#######################################
# @description Append a command to one or more trap handlers without discarding existing traps.
# @arg $1 string Command to run when the signal is trapped
# @arg $@ string Signals to trap
#######################################
function dybatpho::trap {
  local command
  dybatpho::expect_args command -- "$@"
  shift

  __dybatpho_process_trap_forget_inherited
  local signal finalize_command
  for signal in "$@"; do
    __dybatpho_process_trap_command_into finalize_command "${signal}"
    finalize_command="${finalize_command}${finalize_command:+; }${command}"
    # shellcheck disable=SC2064 # the text is meant to expand now; the caller chose the quoting
    trap "${finalize_command}" "${signal}"
  done
}

#######################################
# @description Check the name of a variable a `signals_*` caller chose.
# @arg $1 string Function name, for the message
# @arg $2 string What the variable holds, for the message
# @arg $3 string Variable name
# @internal
#######################################
function __dybatpho_process_signals_check_name {
  [[ "$3" =~ ^[A-Za-z_][A-Za-z0-9_]*$ && "$3" != __dybatpho* ]] \
    || dybatpho::die "$1: Invalid name for the $2 variable: '$3'"
}

#######################################
# @description Take over some signals for the length of a block of code: save
#   the handlers they have now, and install one alone that records which signal
#   arrived and then runs an optional handler. Put the saved handlers back with
#   `dybatpho::signals_restore`, then, if a signal arrived, raise it again with
#   `dybatpho::signals_raise` so the caller's handlers run once, after the
#   cleanup -- or the shell ends, as it would have without the block.
#
#   Appending a handler with `dybatpho::trap` puts it after the caller's, and a
#   caller handler that exits ends the shell before the cleanup runs; this is
#   the way to run the cleanup first.
# @example
#   local traps caught=""
#   dybatpho::signals_capture traps caught INT TERM -- stop_worker
#   wait_for_worker
#   dybatpho::signals_restore traps
#   dybatpho::signals_raise "${caught}"
# @arg $1 string Name of the variable receiving the saved handlers; pass it to `dybatpho::signals_restore`
# @arg $2 string Name of the variable set to the signal that arrived, such as `TERM`; set to empty first
# @arg $@ string Signals to take over, with or without `SIG`; then, optionally,
#   `--` and a command to run when one arrives, with the signal's name appended
# @set The two named variables
# @tip A loop can watch the second variable to stop early once a signal arrived
# @tip The command runs when the signal arrives, so a function that reads its state then sees values set after this call
# @tip A signal the shell ignores stays ignored: it is not taken over, recorded, or raised
# @note `EXIT`, `ERR`, `DEBUG` and `RETURN` are not signals and cannot be raised again, so they are refused
#######################################
function dybatpho::signals_capture {
  (($# >= 3)) || dybatpho::die "${FUNCNAME[0]}: Expected: state caught signal... [-- command [args...]]"
  local __dybatpho_process_signals_state="$1" __dybatpho_process_signals_caught="$2"
  shift 2
  __dybatpho_process_signals_check_name "${FUNCNAME[0]}" state "${__dybatpho_process_signals_state}"
  __dybatpho_process_signals_check_name "${FUNCNAME[0]}" caught "${__dybatpho_process_signals_caught}"
  [[ "${__dybatpho_process_signals_state}" != "${__dybatpho_process_signals_caught}" ]] \
    || dybatpho::die "${FUNCNAME[0]}: The state and caught variables must differ"

  local -a __dybatpho_process_signals_list=()
  local __dybatpho_process_signals_name
  while (($# > 0)) && [[ "$1" != "--" ]]; do
    __dybatpho_process_signals_name="${1#SIG}"
    shift
    [[ "${__dybatpho_process_signals_name}" =~ ^[A-Z][A-Z0-9+-]*$ ]] \
      && kill -l "${__dybatpho_process_signals_name}" &> /dev/null \
      && [[ ! "${__dybatpho_process_signals_name}" =~ ^(EXIT|ERR|DEBUG|RETURN|KILL|STOP)$ ]] \
      || dybatpho::die "${FUNCNAME[0]}: Not a signal that can be caught and raised again: \
'${__dybatpho_process_signals_name}'"
    __dybatpho_process_signals_list+=("${__dybatpho_process_signals_name}")
  done
  ((${#__dybatpho_process_signals_list[@]} > 0)) || dybatpho::die "${FUNCNAME[0]}: Expected at least one signal"

  local __dybatpho_process_signals_command=""
  if (($# > 0)); then
    shift
    (($# > 0)) || dybatpho::die "${FUNCNAME[0]}: Expected a command after --"
    local __dybatpho_process_signals_word __dybatpho_process_signals_quoted
    for __dybatpho_process_signals_word in "$@"; do
      printf -v __dybatpho_process_signals_quoted '%q' "${__dybatpho_process_signals_word}"
      __dybatpho_process_signals_command+=" ${__dybatpho_process_signals_quoted}"
    done
  fi

  local -n __dybatpho_process_signals_state_ref="${__dybatpho_process_signals_state}"
  local -n __dybatpho_process_signals_caught_ref="${__dybatpho_process_signals_caught}"
  local __dybatpho_process_signals_saved
  # dyshellint disable=BSG049 # never empty (checked above); Bash 4.3 joins the guarded form if IFS is empty
  __dybatpho_process_traps_save_into __dybatpho_process_signals_saved \
    "${__dybatpho_process_signals_list[@]}"
  # The first line names the signals and the second the caught variable, so
  # restoring needs nothing else. Joined with spaces by `printf`, not `[*]`,
  # which joins on the caller's `IFS`.
  local __dybatpho_process_signals_names
  # dyshellint disable=BSG049 # never empty (checked above); Bash 4.3 joins the guarded form if IFS is empty
  printf -v __dybatpho_process_signals_names '%s ' \
    "${__dybatpho_process_signals_list[@]}"
  __dybatpho_process_signals_state_ref="${__dybatpho_process_signals_names% }"$'\n'
  __dybatpho_process_signals_state_ref+="${__dybatpho_process_signals_caught}"$'\n'
  __dybatpho_process_signals_state_ref+="${__dybatpho_process_signals_saved}"
  __dybatpho_process_signals_caught_ref=""
  # dyshellint disable=BSG049 # never empty (checked above); Bash 4.3 joins the guarded form if IFS is empty
  __dybatpho_process_signals_install "${__dybatpho_process_signals_caught}" "${__dybatpho_process_signals_saved}" \
    "${__dybatpho_process_signals_command}" \
    "${__dybatpho_process_signals_list[@]}"
}

#######################################
# @description Install the handlers of `dybatpho::signals_capture`: each
#   records the first signal that arrives, then runs the optional command.
#   The handler runs in whatever function is running when the signal comes; a
#   `local` of the caught name there would swallow it, so the signal is also
#   kept in a global of the library's own, which `signals_restore` copies back.
# @arg $1 string Name of the caught variable
# @arg $2 string The saved handlers, to leave an ignored signal ignored
# @arg $3 string The quoted command, or empty
# @arg $@ string Signals
# @internal
#######################################
function __dybatpho_process_signals_install {
  local __dybatpho_process_install_caught="$1" __dybatpho_process_install_saved="$2"
  local __dybatpho_process_install_command="$3" __dybatpho_process_install_name __dybatpho_process_install_handler
  shift 3
  local __dybatpho_process_install_global="__dybatpho_process_signals_got_${__dybatpho_process_install_caught}"
  unset "${__dybatpho_process_install_global}"
  for __dybatpho_process_install_name in "$@"; do
    ! __dybatpho_process_traps_ignored "${__dybatpho_process_install_saved}" "${__dybatpho_process_install_name}" \
      || continue
    # The first signal is the one kept: a second, while the block runs, does not replace it.
    # shellcheck disable=SC2016 # the `${...}` are expanded by the handler, when the signal comes
    printf -v __dybatpho_process_install_handler '[[ -n "${%s-}" ]] || %s=%s; [[ -n "${%s-}" ]] || %s=%s' \
      "${__dybatpho_process_install_global}" "${__dybatpho_process_install_global}" \
      "${__dybatpho_process_install_name}" "${__dybatpho_process_install_caught}" \
      "${__dybatpho_process_install_caught}" "${__dybatpho_process_install_name}"
    [[ -z "${__dybatpho_process_install_command}" ]] \
      || __dybatpho_process_install_handler+=";${__dybatpho_process_install_command} ${__dybatpho_process_install_name}"
    __dybatpho_process_trap_only "${__dybatpho_process_install_handler}" "${__dybatpho_process_install_name}"
  done
}

#######################################
# @description Put back the signal handlers `dybatpho::signals_capture` saved,
#   exactly as they were: a signal that had no handler has none again, and one
#   that was ignored is ignored again.
# @arg $1 string Name of the variable `dybatpho::signals_capture` filled
#######################################
function dybatpho::signals_restore {
  local __dybatpho_process_signals_state
  dybatpho::expect_args __dybatpho_process_signals_state -- "$@"
  __dybatpho_process_signals_check_name "${FUNCNAME[0]}" state "${__dybatpho_process_signals_state}"
  local -n __dybatpho_process_signals_state_ref="${__dybatpho_process_signals_state}"
  local __dybatpho_process_signals_names="${__dybatpho_process_signals_state_ref%%$'\n'*}"
  [[ -n "${__dybatpho_process_signals_names}" && "${__dybatpho_process_signals_names}" =~ ^[A-Z0-9+\ -]+$ ]] \
    || dybatpho::die "${FUNCNAME[0]}: '${__dybatpho_process_signals_state}' holds no handlers saved by capture"
  local __dybatpho_process_signals_rest="${__dybatpho_process_signals_state_ref#*$'\n'}"
  local __dybatpho_process_signals_caught="${__dybatpho_process_signals_rest%%$'\n'*}"
  __dybatpho_process_signals_check_name "${FUNCNAME[0]}" caught "${__dybatpho_process_signals_caught}"
  # Split on the spaces `signals_capture` joined them with, whatever the caller set `IFS` to.
  local -a __dybatpho_process_signals_list=()
  IFS=' ' read -r -a __dybatpho_process_signals_list <<< "${__dybatpho_process_signals_names}"
  # dyshellint disable=BSG049 # never empty (checked above); Bash 4.3 joins the guarded form if IFS is empty
  __dybatpho_process_traps_restore "${__dybatpho_process_signals_rest#*$'\n'}" \
    "${__dybatpho_process_signals_list[@]}"
  # The signal kept in the library's global reaches the caller's variable here,
  # where the nameref resolves in the caller's scope.
  local __dybatpho_process_signals_global="__dybatpho_process_signals_got_${__dybatpho_process_signals_caught}"
  if [[ -n "${!__dybatpho_process_signals_global-}" ]]; then
    local -n __dybatpho_process_signals_caught_ref="${__dybatpho_process_signals_caught}"
    __dybatpho_process_signals_caught_ref="${!__dybatpho_process_signals_global}"
    unset "${__dybatpho_process_signals_global}"
  fi
}

#######################################
# @description Raise a signal again in the current shell, so the handlers
#   now in place answer it. Nothing happens when the signal is empty, which is
#   what `dybatpho::signals_capture` leaves when none arrived.
# @arg $1 string Signal name, with or without `SIG`, or empty
# @exitcode 0 No signal was given, or the shell is still running after it was raised
#######################################
function dybatpho::signals_raise {
  local __dybatpho_process_signals_name="${1-}"
  [[ -n "${__dybatpho_process_signals_name}" ]] || return 0
  __dybatpho_process_signals_name="${__dybatpho_process_signals_name#SIG}"
  if [[ ! "${__dybatpho_process_signals_name}" =~ ^[A-Z][A-Z0-9+-]*$ ]] \
    || ! kill -l "${__dybatpho_process_signals_name}" &> /dev/null; then
    dybatpho::die "${FUNCNAME[0]}: Not a signal: '${__dybatpho_process_signals_name}'"
  fi
  kill -s "${__dybatpho_process_signals_name}" "${BASHPID}"
}

#######################################
# @description Stop a subshell listing the handlers it inherited.
#   A subshell still reports its parent's handlers through `trap -p` until it
#   sets one of its own, although an inherited `EXIT` or signal handler never
#   fires there. Appending to that text made it live: a temporary file created
#   inside `$(...)` ran the parent's `EXIT` cleanup in the subshell, deleting
#   what the parent still used. Resetting a signal that has no handler is how
#   Bash is told to drop that listing; the handlers that are live -- set in this
#   shell, `ERR` under `set -E`, an ignored signal -- are kept. A signal the
#   shell started with ignored is listed too, so the real-time signals back up
#   the five spares a launcher could have ignored all together.
# @noargs
# @internal
#######################################
function __dybatpho_process_trap_forget_inherited {
  # The main shell inherited nothing.
  [[ "${BASHPID}" != "$$" ]] || return 0
  local spare
  # Last come signals whose default is already to be ignored, and the BSD and
  # Linux extras, so macOS, which has no real-time signals, still finds one.
  for spare in SYS XCPU XFSZ VTALRM PROF RTMIN RTMIN+{1..15} RTMAX-{14..1} RTMAX \
    URG WINCH INFO EMT PWR STKFLT; do
    # A system without real-time signals rejects their names.
    [[ -z "$(trap -p "${spare}" 2> /dev/null)" ]] || continue
    trap - "${spare}" 2> /dev/null || continue
    return 0
  done
  dybatpho::die "trap: no spare signal left to drop the handlers this subshell inherited"
}

#######################################
# @description Remove every path registered by `dybatpho::cleanup_file_on_exit`
#   from the current shell. Paths registered by another shell are left alone, so
#   a subshell exiting does not delete the temporary files its parent still
#   needs.
# @noargs
# @exitcode 0 Always, so a failed removal cannot change the shell's exit status
# @internal
#######################################
function __dybatpho_cleanup_run {
  local entry pid path
  local -a remaining=()
  for entry in ${DYBATPHO_CLEANUP_PATHS[@]+"${DYBATPHO_CLEANUP_PATHS[@]}"}; do
    pid="${entry%%:*}"
    path="${entry#*:}"
    if [[ "${pid}" == "${BASHPID}" ]]; then
      [[ -e "${path}" ]] && rm -rf -- "${path}" &> /dev/null
    else
      remaining+=("${entry}")
    fi
  done
  DYBATPHO_CLEANUP_PATHS=(${remaining[@]+"${remaining[@]}"})
  return 0
}

#######################################
# @description Register a file or directory to be removed when the current shell exits.
# @arg $1 string File or directory path
# @tip `dybatpho::create_temp` already uses this internally, so call it directly only for custom temporary paths
# @note Paths are collected in `DYBATPHO_CLEANUP_PATHS` and removed by a single
#   trap installed on first use, rather than one trap command per path: a script
#   that creates many temporary files would otherwise build a trap string that
#   grows with every one of them.
#######################################
function dybatpho::cleanup_file_on_exit {
  local filepath
  dybatpho::expect_args filepath -- "$@"

  DYBATPHO_CLEANUP_PATHS+=("${BASHPID}:${filepath}")

  # One trap per shell. A subshell inherits the registry but not ownership of
  # the trap, so it installs its own and removes only what it registered.
  #
  # `EXIT` alone: Bash runs it when a HUP, INT or TERM ends the shell too, and
  # the shell still ends with the signal's status. Trapping the signals
  # themselves replaced what they do, so the script carried on after Ctrl-C or
  # a `kill`, and a worker pool that raised its signal again kept running.
  [[ "${__dybatpho_cleanup_trap_pid}" == "${BASHPID}" ]] && return 0
  __dybatpho_cleanup_trap_pid="${BASHPID}"

  local running_under_bats_test=false source_file
  for source_file in "${BASH_SOURCE[@]}"; do
    if [[ "${source_file}" == *.bats ]] || [[ "${source_file}" == */bats-core/* ]]; then
      running_under_bats_test=true
      break
    fi
  done

  if [[ "${running_under_bats_test}" == true ]]; then
    # `BASHPID` still equals `$$` only in the Bats test shell itself; every
    # subshell gets its own. The two need opposite treatment.
    if [[ "${BASHPID}" == "$$" ]]; then
      # The test shell's EXIT trap is how Bats reports the result. Taking it
      # over does not merely lose cleanup: a *passing* test still looks normal,
      # because Bats re-arms its trap after the body, while a *failing* one
      # disappears from the report entirely — the run ends with "Executed N-1
      # instead of N tests" and never names the test, so an intermittent
      # failure reads as a dead worker rather than as a failure. Nothing is
      # lost by staying out of the way here, because `dybatpho::create_temp`
      # already places test temporaries inside the directory Bats removes
      # itself.
      return 0
    fi
    # A subshell is the opposite case: its exit is the only chance to remove
    # what it registered, and nothing of Bats' is at stake. Replacing rather
    # than composing is deliberate — `trap -p` reports the inherited text even
    # though the trap will not fire here, so composing would append Bats'
    # teardown and report a test result once per subshell.
    trap '__dybatpho_cleanup_run' EXIT
    return 0
  fi
  dybatpho::trap '__dybatpho_cleanup_run' EXIT # kcov(skip) - tests always run under bats
}

#######################################
# @description Print a command instead of executing it when dry-run mode is enabled.
# @example
#   DYBATPHO_DRY_RUN=true
#   dybatpho::dry_run -- rm -rf -- ./build
#
# @example
#   dybatpho::dry_run -- ssh "${host}" 'systemctl restart app'
#
# @example
#   dybatpho::dry_run "rm -rf ./build"   # deprecated: a single shell string runs through `eval`
#
# @arg $@ string `--` followed by a command and its arguments; or (deprecated) a single shell command string
# @env DYBATPHO_DRY_RUN string Set to `true`, `yes`, `on`, or `0` to print commands instead of executing them; falls
#   back to `DRY_RUN`
# @stdout Show the command instead of executing it when dry-run mode is on
# @tip Lead with `--`. Without it, a single argument is a shell command string
#   and runs through `eval`, which parses any value interpolated into it as
#   code; that form is deprecated and kept only for compatibility. Several
#   arguments without `--` already run as a command and its arguments.
#######################################
function dybatpho::dry_run {
  local __dybatpho_dry_run_argv=false
  if [[ "${1-}" == "--" ]]; then
    __dybatpho_dry_run_argv=true
    shift
  fi
  (($#)) || dybatpho::die "${FUNCNAME[0]}: Expected a command"
  if dybatpho::is true "${DYBATPHO_DRY_RUN:-${DRY_RUN:-}}"; then
    printf '🧪 DRY RUN:'
    printf ' %q' "$@"
    printf '\n'
  else
    if [[ "${__dybatpho_dry_run_argv}" == false ]] && (($# == 1)); then
      eval "$1"
    else
      "$@"
    fi
  fi
}

#######################################
# @description Run a command and catch its failure, including a
#   `dybatpho::die` or an `exit`, instead of letting it end the script.
#   The command runs in a subshell of the calling shell, so it can call any
#   function the caller has defined, read its variables and its standard input,
#   and nothing it changes -- variables, the working directory, traps -- leaks
#   back. Its standard output and standard error are captured into the two named
#   variables, with trailing newlines removed as `$(...)` would, so the message a
#   `dybatpho::die` printed is in the error variable rather than on the
#   terminal. The status of the command is the status of this call.
#
#   Give an empty name to discard one of the streams.
#
#   As with any command run inside `if`, `||`, or `&&`, Bash suspends `errexit`
#   for the command, and calling `dybatpho::try` outside such a condition under
#   `set -e` ends the script when the command fails. Test its status, or
#   collect it with `|| status=$?`.
# @example
#   if dybatpho::try version error -- dybatpho::semver_bump "${input}" minor; then
#     dybatpho::info "Next version: ${version}"
#   else
#     dybatpho::warn "Can't bump '${input}': ${error}"
#   fi
#
# @example
#   status=0
#   dybatpho::try '' log -- ./deploy.sh --dry-run || status=$?
#
# @arg $1 string Name of the variable receiving the standard output, or empty to discard it
# @arg $2 string Name of the variable receiving the standard error, or empty to discard it
# @arg $3 string Literal `--` separating the variable names from the command
# @arg $@ string Command and arguments to run
# @set The two named variables
# @exitcode 0 The command succeeded
# @exitcode * The command's own exit status, including the one `dybatpho::die` or `exit` gave
# @exitcode 1 Stop the script when the arguments are malformed or a variable name is invalid
# @tip A die inside `$(...)` ends only that subshell and leaves the caller with an empty value and no error; this is
#   the way to call a function that may die and still learn that it did.
#######################################
function dybatpho::try {
  local __dybatpho_try_out_name __dybatpho_try_err_name __dybatpho_try_separator
  dybatpho::expect_args __dybatpho_try_out_name __dybatpho_try_err_name __dybatpho_try_separator -- "$@"
  shift 3
  [[ "${__dybatpho_try_separator}" == "--" ]] \
    || dybatpho::die "${FUNCNAME[0]}: Expected: out_var err_var -- command [args...]"
  (($#)) || dybatpho::die "${FUNCNAME[0]}: Expected a command to run after --"
  [[ -z "${__dybatpho_try_out_name}" ]] || dybatpho::expect_ref "${__dybatpho_try_out_name}"
  [[ -z "${__dybatpho_try_err_name}" ]] || dybatpho::expect_ref "${__dybatpho_try_err_name}"

  local __dybatpho_try_out_file __dybatpho_try_err_file __dybatpho_try_status=0
  __dybatpho_create_temp_into __dybatpho_try_out_file ".out" "try"
  __dybatpho_create_temp_into __dybatpho_try_err_file ".err" "try"
  # The subshell is what absorbs an `exit`; the `||` keeps a failure from
  # setting off the caller's `errexit` or ERR handler here.
  ("$@") > "${__dybatpho_try_out_file}" 2> "${__dybatpho_try_err_file}" || __dybatpho_try_status=$?

  if [[ -n "${__dybatpho_try_out_name}" ]]; then
    local -n __dybatpho_try_out_ref="${__dybatpho_try_out_name}"
    __dybatpho_try_out_ref="$(< "${__dybatpho_try_out_file}")"
  fi
  if [[ -n "${__dybatpho_try_err_name}" ]]; then
    local -n __dybatpho_try_err_ref="${__dybatpho_try_err_name}"
    __dybatpho_try_err_ref="$(< "${__dybatpho_try_err_file}")"
  fi
  rm -f -- "${__dybatpho_try_out_file}" "${__dybatpho_try_err_file}" &> /dev/null || true
  __dybatpho_process_forget_cleanup "${__dybatpho_try_out_file}"
  __dybatpho_process_forget_cleanup "${__dybatpho_try_err_file}"
  return "${__dybatpho_try_status}"
}

#######################################
# @description Drop a path from the deferred-cleanup registry.
#   A temporary file that a function removes itself leaves its registration
#   behind, and a script that times hundreds of commands would carry one dead
#   entry per call to the end of the run.
# @arg $1 string Path to forget
# @set DYBATPHO_CLEANUP_PATHS
# @internal
#######################################
function __dybatpho_process_forget_cleanup {
  local path
  dybatpho::expect_args path -- "$@"
  local entry
  local -a remaining=()
  for entry in ${DYBATPHO_CLEANUP_PATHS[@]+"${DYBATPHO_CLEANUP_PATHS[@]}"}; do
    if [[ "${entry#*:}" != "${path}" ]]; then
      remaining+=("${entry}")
    fi
  done
  DYBATPHO_CLEANUP_PATHS=(${remaining[@]+"${remaining[@]}"})
}

#######################################
# @description Report whether the system `timeout` is a coreutils one.
#   Only GNU and uutils coreutils are trusted: BusyBox `timeout` accepts `-k`
#   but reports a timeout as 143 rather than 124, which would break the exit
#   code this helper promises. The probe runs once and its answer is cached,
#   because the alternative is spawning a process on every timed command.
# @noargs
# @exitcode 0 A coreutils `timeout -k` is usable
# @exitcode 1 There is no `timeout`, or it is not a coreutils one
# @internal
#######################################
function __dybatpho_process_has_timeout {
  if [[ -z "${__dybatpho_process_timeout_probe}" ]]; then
    if command -v timeout &> /dev/null \
      && [[ "$(timeout --version 2> /dev/null)" == *coreutils* ]] \
      && timeout -k 1 1 true &> /dev/null; then
      __dybatpho_process_timeout_probe=yes
    else
      __dybatpho_process_timeout_probe=no
    fi
  fi
  [[ "${__dybatpho_process_timeout_probe}" == yes ]]
}

#######################################
# @description Report whether a background job, or anything in its process
#   group, is still running.
#   The leader alone is not the answer for a job that leads its own group: it
#   may exit on SIGTERM while a child it started ignores the signal, and that
#   child keeps the group alive. Asking only about the leader ended the wait
#   there and never sent the SIGKILL that child needed.
# @arg $1 number Process ID of the job, which is also its process group ID
# @arg $2 bool Whether the job leads its own process group
# @exitcode 0 The job or a member of its group is running
# @exitcode 1 Nothing of the job is left
# @internal
#######################################
function __dybatpho_process_job_alive {
  kill -0 "$1" 2> /dev/null && return 0
  [[ "$2" == true ]] || return 1
  __dybatpho_process_group_alive "$1"
}

#######################################
# @description Tell whether a process group still has a process that runs.
#   `kill -0` on a group succeeds as long as any member is left, and that
#   includes a zombie. A member whose parent died first is handed to PID 1, and
#   in a container whose PID 1 never reaps -- a CI job's `tail -f /dev/null`, or
#   any `docker run` without `--init` -- it stays a zombie for good, so a group
#   that was ended long ago would still answer, and every job ended there cost
#   the whole `DYBATPHO_TIMEOUT_KILL_AFTER`. Where `/proc` exists, a group with
#   nothing but zombies left counts as ended.
#
#   The process table is read with one `cat` and matched once, rather than
#   walked a process at a time: the callers ask every tenth of a second, and a
#   loop over hundreds of entries under a tracing shell -- kcov, or a Bats
#   `DEBUG` trap -- took a second per question.
# @arg $1 number Process group ID
# @exitcode 0 A member of the group is still running
# @exitcode 1 The group is empty, or holds only zombies
# @internal
#######################################
function __dybatpho_process_group_alive {
  local group="$1" table
  kill -0 -- -"${group}" 2> /dev/null || return 1
  [[ -r /proc/self/stat ]] || return 0 # kcov(skip) - needs a host without /proc
  # A process that ends between the listing and the read is skipped by `cat`.
  table="$(cat /proc/[0-9]*/stat 2> /dev/null)" || true
  [[ -n "${table}" ]] || return 0 # kcov(skip) - needs a /proc that lists nothing
  # Each entry reads `pid (command) state parent group ...`, so a member that
  # runs is a state other than zombie or dead, two fields before the group.
  local member="\) [^ZX] [0-9]+ ${group} "
  [[ "${table}" =~ ${member} ]]
}

#######################################
# @description End a background job, and whatever it started, with SIGTERM and
#   then SIGKILL.
#   A job launched under job control leads its own process group, so the group
#   is signalled first: ending the job alone would orphan its children, which is
#   the usual way a "killed" build leaves a compiler running. The group kill is
#   only attempted for a job that does lead its own group, never as a blind
#   fallback, because a job that shares the caller's process group would take
#   the calling script down with it.
# @arg $1 number Process ID of the job, which is also its process group ID
# @arg $2 bool Whether the job leads its own process group
# @arg $3 number Seconds to wait after SIGTERM before sending SIGKILL
# @exitcode 0 Always, so a job that already exited cannot fail the caller
# @internal
#######################################
function __dybatpho_process_end_job {
  local pid own_group kill_after
  dybatpho::expect_args pid own_group kill_after -- "$@"

  __dybatpho_process_job_alive "${pid}" "${own_group}" || return 0
  if [[ "${own_group}" == true ]]; then
    kill -TERM -- "-${pid}" 2> /dev/null || kill -TERM "${pid}" 2> /dev/null || true
  else
    kill -TERM "${pid}" 2> /dev/null || true
  fi

  # Looked at every tenth of a second: a job nearly always ends within moments
  # of SIGTERM, and a whole second per look made `dybatpho::kill_children`
  # take a second for every job it ended.
  local tick=0
  while ((tick < kill_after * 10)); do
    __dybatpho_process_job_alive "${pid}" "${own_group}" || return 0
    sleep 0.1
    tick=$((tick + 1))
  done

  __dybatpho_process_job_alive "${pid}" "${own_group}" || return 0
  if [[ "${own_group}" == true ]]; then
    kill -KILL -- "-${pid}" 2> /dev/null || kill -KILL "${pid}" 2> /dev/null || true
  else
    kill -KILL "${pid}" 2> /dev/null || true
  fi
  return 0
}

#######################################
# @description End a timed command once its limit has elapsed, recording that
#   it did. `__dybatpho_process_timeout_fallback` runs it in the background
#   beside the command.
# @arg $1 number Process ID of the command, the leader of its process group
# @arg $2 number Seconds to allow
# @arg $3 number Seconds between SIGTERM and SIGKILL
# @arg $4 string Marker file, which receives the limit that elapsed, `total` or `idle`
# @arg $5 bool Whether the command leads a process group of its own
# @arg $6 number Seconds the files may stay unchanged, or empty without an idle limit
# @arg $@ string Files whose growth counts as activity
# @internal
#######################################
function __dybatpho_process_timeout_watch {
  local reason=total
  # Ending the watchdog's group can end its `sleep` before the watchdog itself,
  # and that failure must not set off an `errexit` or an ERR handler here.
  if [[ -z "$6" ]]; then
    sleep "$2" || return 0
  else
    __dybatpho_process_timeout_watch_idle reason "$1" "$2" "${@:6}" || return 0
  fi
  kill -0 "$1" 2> /dev/null || return 0
  printf '%s\n' "${reason}" > "$4"
  __dybatpho_process_end_job "$1" "$5" "$3"
}

#######################################
# @description Wait until a timed command has run for too long, or its files
#   have kept their size for too long. Any change of size is activity, a file
#   that appears, shrinks or goes away included, so rotating a log does not end
#   the command. `SECONDS` counts whole seconds and may tick at once, so a limit
#   counts as passed only once more seconds than it have gone by.
# @arg $1 string Name of the variable receiving the limit that elapsed, `total` or `idle`
# @arg $2 number Process ID of the command
# @arg $3 number Seconds to allow in all, or `0` for no such limit
# @arg $4 number Seconds to allow without activity
# @arg $@ string Files to watch
# @exitcode 0 A limit elapsed
# @exitcode 1 The command ended first
# @set The named variable
# @internal
#######################################
function __dybatpho_process_timeout_watch_idle {
  local -n __dybatpho_process_idle_reason="$1"
  local pid="$2" total="$3" idle="$4" start="${SECONDS}" active="${SECONDS}" sizes="" now
  shift 4
  while kill -0 "${pid}" 2> /dev/null; do
    now="$(__dybatpho_file_stat_each '%s' '%z' "$@" 2> /dev/null)" || true
    if [[ "${now}" != "${sizes}" ]]; then
      sizes="${now}"
      active="${SECONDS}"
    fi
    if ((total > 0 && SECONDS - start > total)); then
      __dybatpho_process_idle_reason=total
      return 0
    elif ((SECONDS - active > idle)); then
      __dybatpho_process_idle_reason=idle
      return 0
    fi
    sleep 0.5 || return 1
  done
  return 1
}

#######################################
# @description Pass on what a timed command writes to its two output files, to
#   standard output and standard error, until the marker is gone, and then what
#   is left. Only the bytes the files held when they were measured are copied,
#   so a process left behind that keeps writing cannot keep this one going.
# @arg $1 string Marker file, removed once the command has ended
# @arg $2 string File the command's standard output goes to
# @arg $3 string File the command's standard error goes to
# @stdout The command's standard output
# @stderr The command's standard error
# @internal
#######################################
function __dybatpho_process_timeout_relay {
  local out_sent=0 err_sent=0 last=false
  local -a sizes
  while :; do
    [[ -e "$1" ]] || last=true
    mapfile -t sizes < <(__dybatpho_file_stat_each '%s' '%z' "$2" "$3" 2> /dev/null)
    if ((${sizes[0]:-0} > out_sent)); then
      { tail -c "+$((out_sent + 1))" "$2" | head -c "$((sizes[0] - out_sent))"; } 2> /dev/null || true
      out_sent="${sizes[0]}"
    fi
    if ((${sizes[1]:-0} > err_sent)); then
      { tail -c "+$((err_sent + 1))" "$3" | head -c "$((sizes[1] - err_sent))" >&2; } || true
      err_sent="${sizes[1]}"
    fi
    [[ "${last}" == false ]] || return 0
    sleep 0.2 || true
  done
}

#######################################
# @description Give a timed command its standard streams and signals, then run
#   it. Runs in the background job, so nothing here reaches the caller; it reads
#   the settings of `dybatpho::run_with_timeout` and declares nothing, so the
#   command sees the caller's variables.
# @arg $@ string Command and arguments
# @exitcode * Exit code of the command
# @internal
#######################################
function __dybatpho_process_timeout_command {
  if [[ "${__dybatpho_process_timeout_foreground}" == true ]]; then
    # Without job control a background job starts with INT and QUIT ignored.
    # dyshellint disable=BSG055 this runs in the background job, so the caller keeps its handler
    __dybatpho_process_traps_ignored "${__dybatpho_process_timeout_traps}" INT || trap - INT
    # dyshellint disable=BSG055 this runs in the background job, so the caller keeps its handler
    __dybatpho_process_traps_ignored "${__dybatpho_process_timeout_traps}" QUIT || trap - QUIT
  fi
  [[ "${__dybatpho_process_timeout_stdin_null}" == false ]] || exec < /dev/null
  [[ -z "${__dybatpho_process_timeout_out}" ]] || exec >> "${__dybatpho_process_timeout_out}"
  [[ -z "${__dybatpho_process_timeout_err}" ]] || exec 2>> "${__dybatpho_process_timeout_err}"
  "$@"
}

#######################################
# @description Send a signal to a timed command: to its whole process group,
#   which it leads, or to the command alone while it has not made the group
#   yet. Nothing is sent before there is a signal and a command.
# @arg $1 string Signal name, or empty
# @arg $2 number Process ID of the command, or empty
# @internal
#######################################
function __dybatpho_process_signal_job {
  [[ -n "${1-}" && -n "${2-}" ]] || return 0
  # The terminal sends its Ctrl-C to a command in the foreground itself; a
  # second INT would read as the user insisting.
  [[ "${__dybatpho_process_timeout_foreground-}" != true || "$1" != INT ]] || return 0
  kill -s "$1" -- "-$2" 2> /dev/null || kill -s "$1" "$2" 2> /dev/null || true
}

#######################################
# @description Wait for a background job to end and set a variable to its exit
#   code. A trapped signal ends `wait` early, while the job it was passed on to
#   is still ending, so after a handler has run the job is waited for again
#   until it has been reaped. A stopped job ends the wait with its status, as
#   it always did.
# @arg $1 string Name of the variable receiving the exit code
# @arg $2 number Process ID of the job
# @set The named variable
# @internal
#######################################
function __dybatpho_process_wait_job_into {
  local -n __dybatpho_process_wait_ref="$1"
  local __dybatpho_process_wait_fired
  while :; do
    # Counted by the handlers of `dybatpho::run_with_timeout`, the only caller.
    __dybatpho_process_wait_fired="${__dybatpho_process_timeout_fired-0}"
    __dybatpho_process_wait_ref=0
    # Under job control Bash 4.3 to 5.1 report the job, `Done`, `Exit 3` or
    # `Terminated`, on the shell's stderr as `wait` reaps it; the command's own
    # stderr was fixed when it started, so only that report is silenced.
    wait "$2" 2> /dev/null || __dybatpho_process_wait_ref=$?
    # Waited for again only after a handler ran: under job control a stopped
    # job also ends `wait` at once, and looping on that spun until it went on.
    ((${__dybatpho_process_timeout_fired-0} != __dybatpho_process_wait_fired)) || return 0
    # Asked of the shell's own job table, not `kill -0`: once the job is reaped
    # it is gone from there, whatever process its pid names by then.
    local __dybatpho_process_wait_jobs
    __dybatpho_process_wait_jobs="$(jobs -p)"
    [[ $'\n'"${__dybatpho_process_wait_jobs}"$'\n' == *$'\n'"$2"$'\n'* ]] || return 0
  done
}

#######################################
# @description Start the command of the timeout fallback, and leave job control
#   on for the processes that watch it.
# @arg $@ string Command and arguments
# @set __dybatpho_process_timeout_pid
# @internal
#######################################
function __dybatpho_process_timeout_start {
  set -m
  [[ "${__dybatpho_process_timeout_foreground}" == false ]] || set +m

  # On Bash 5.1 a function ending with `return` in a background job that set an
  # EXIT trap, as a temporary file does, reported 0 whatever it returned; a
  # subshell of its own keeps the status there. Elsewhere it is started bare: in
  # that subshell an ERR trap fires on the function's own failure, and on Bash
  # 4.3 that replaced its status.
  if ((BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] == 1)); then
    (__dybatpho_process_timeout_command "$@") <&0 &
  else
    __dybatpho_process_timeout_command "$@" <&0 &
  fi
  # Signals the caller's handler in `dybatpho::run_with_timeout` passes on.
  __dybatpho_process_timeout_pid=$!
  set -m
  __dybatpho_process_signal_job "${__dybatpho_process_timeout_caught-}" "${__dybatpho_process_timeout_pid}"
}

#######################################
# @description Call the `--on-start` function of a timed command, if there is
#   one, and end the command when it fails. It runs in the caller's shell, with
#   job control as the caller had it, and sees no variable of the library that
#   is not prefixed.
# @noargs
# @exitcode 0 The function succeeded, or there is none
# @exitcode * The status of the function
# @internal
#######################################
function __dybatpho_process_timeout_hook {
  [[ -n "${__dybatpho_process_timeout_on_start}" ]] || return 0
  local __dybatpho_process_hook_status=0
  [[ "${__dybatpho_process_fallback_monitor}" == "on" ]] || set +m
  "${__dybatpho_process_timeout_on_start}" "${__dybatpho_process_timeout_pid}" || __dybatpho_process_hook_status=$?
  set -m
  ((__dybatpho_process_hook_status == 0)) \
    || __dybatpho_process_end_job "${__dybatpho_process_timeout_pid}" "${__dybatpho_process_fallback_own_group}" \
      "${__dybatpho_process_fallback_kill_after}"
  return "${__dybatpho_process_hook_status}"
}

#######################################
# @description End the watchdog of a command that finished in time.
#   The watchdog is still sleeping on every run that did not time out. It
#   leads its own process group where job control gives it one, and the
#   whole group is ended, so its `sleep` does not linger for the rest of the
#   limit; inside `$(...)` there is no group of its own, and the subshell
#   alone is signalled.
#
#   With SIGKILL, not SIGTERM: a command that returns at once has the
#   watchdog ended moments after it was forked, and a Bash subshell that
#   SIGTERM reaches that early still runs the EXIT trap it inherited, so the
#   caller's own cleanup ran a second time, in the watchdog, while the caller
#   went on. The watchdog has nothing to clean up, and SIGKILL runs no trap.
#
#   Disowned first: a shell with job control reports a job that SIGKILL ends
#   as `Killed: 9` on the caller's stderr, which macOS Bash did. Bash still
#   reaps it, so no zombie is left.
# @arg $1 number Process ID of the watchdog
# @internal
#######################################
function __dybatpho_process_timeout_unwatch {
  disown "$1" 2> /dev/null || true
  kill -KILL -- "-$1" 2> /dev/null || kill -KILL "$1" 2> /dev/null || true
}

#######################################
# @description Wait for the relay to pass on what is left of the command's
#   output, now that the marker is gone, and remove the files it read.
# @arg $1 number Process ID of the relay
# @internal
#######################################
function __dybatpho_process_timeout_end_relay {
  # shellcheck disable=SC2034 # only the wait matters
  local relayed
  __dybatpho_process_wait_job_into relayed "$1"
  rm -f -- "${__dybatpho_process_timeout_out}" "${__dybatpho_process_timeout_err}" &> /dev/null || true
  __dybatpho_process_forget_cleanup "${__dybatpho_process_timeout_out}"
  __dybatpho_process_forget_cleanup "${__dybatpho_process_timeout_err}"
}

#######################################
# @description Start the watchdog of a timed command when it has a limit, and
#   the relay when its output is watched. Both read and set the variables of
#   the timeout fallback.
# @noargs
# @set __dybatpho_process_fallback_watchdog
# @set __dybatpho_process_fallback_relay
# @internal
#######################################
function __dybatpho_process_timeout_guard {
  # The watchdog writes nothing, and holds none of the caller's streams: its
  # `sleep` can outlive it, and one holding the caller's output open kept
  # `$(dybatpho::run_with_timeout 30 fn)`, or a pipe out of it, waiting for the
  # whole limit however soon `fn` returned.
  if ((__dybatpho_process_fallback_seconds > 0)) || [[ -n "${__dybatpho_process_timeout_idle}" ]]; then
    __dybatpho_process_timeout_watch "${__dybatpho_process_timeout_pid}" "${__dybatpho_process_fallback_seconds}" \
      "${__dybatpho_process_fallback_kill_after}" "${__dybatpho_process_fallback_marker}" \
      "${__dybatpho_process_fallback_own_group}" "${__dybatpho_process_timeout_idle}" \
      ${__dybatpho_process_fallback_files[@]+"${__dybatpho_process_fallback_files[@]}"} < /dev/null &> /dev/null &
    __dybatpho_process_fallback_watchdog=$!
  fi
  if [[ -n "${__dybatpho_process_fallback_relay}" ]]; then
    __dybatpho_process_timeout_relay "${__dybatpho_process_fallback_marker}" \
      "${__dybatpho_process_timeout_out}" "${__dybatpho_process_timeout_err}" < /dev/null &
    __dybatpho_process_fallback_relay=$!
  fi
}

#######################################
# @description Run a command under a time limit without the `timeout` binary.
#   The command runs under job control so it leads its own process group, and a
#   watchdog subshell ends that group once the limit elapses. The watchdog
#   records that it fired by creating a marker file, rather than leaving the
#   answer to the exit status: a command killed by SIGTERM and a command that
#   chose to exit 143 are indistinguishable otherwise, and only the first is a
#   timeout.
# @arg $1 number Seconds to allow
# @arg $2 number Seconds between SIGTERM and SIGKILL
# @arg $@ string Command and arguments
# @exitcode 124 The command was still running when the limit elapsed
# @exitcode * Exit code of the command
# @internal
#######################################
function __dybatpho_process_timeout_fallback {
  local __dybatpho_process_fallback_seconds __dybatpho_process_fallback_kill_after
  dybatpho::expect_args __dybatpho_process_fallback_seconds __dybatpho_process_fallback_kill_after -- "$@"
  shift 2

  local __dybatpho_process_fallback_marker
  __dybatpho_create_temp_into __dybatpho_process_fallback_marker ".timeout"
  # `dybatpho::create_temp` creates the file; the watchdog signals a timeout by
  # putting something in it, so an empty marker means the command finished in
  # time.

  # Without files to watch, the idle limit watches the command's own output:
  # it goes to two files, and a relay passes them on. A pipe instead would stay
  # open for as long as any process the command left behind held it.
  local __dybatpho_process_fallback_relay=""
  local -a __dybatpho_process_fallback_files=(
    ${__dybatpho_process_timeout_watched[@]+"${__dybatpho_process_timeout_watched[@]}"})
  if [[ -n "${__dybatpho_process_timeout_idle}" ]] && ((${#__dybatpho_process_fallback_files[@]} == 0)); then
    __dybatpho_create_temp_into __dybatpho_process_timeout_out ".out" "timeout"
    __dybatpho_create_temp_into __dybatpho_process_timeout_err ".err" "timeout"
    __dybatpho_process_fallback_files=("${__dybatpho_process_timeout_out}" "${__dybatpho_process_timeout_err}")
    __dybatpho_process_fallback_relay=wanted
  fi

  # Job control is what gives the command its own process group; it is restored
  # afterwards so the caller's shell is left as it was found. A command for the
  # foreground stays in the caller's group, the one the terminal listens to.
  local __dybatpho_process_fallback_monitor="off" __dybatpho_process_fallback_own_group=true
  [[ "${__dybatpho_process_timeout_foreground}" == false ]] || __dybatpho_process_fallback_own_group=false
  case "$-" in
    *m*) __dybatpho_process_fallback_monitor="on" ;;
    *) ;; # kcov(skip) - a case arm with no command has nothing for the trap to fire on
  esac
  __dybatpho_process_timeout_start "$@"

  local __dybatpho_process_fallback_watchdog=""
  __dybatpho_process_timeout_guard

  local __dybatpho_process_fallback_hook=0
  __dybatpho_process_timeout_hook || __dybatpho_process_fallback_hook=$?

  local __dybatpho_process_fallback_status
  __dybatpho_process_wait_job_into __dybatpho_process_fallback_status "${__dybatpho_process_timeout_pid}"

  if [[ -s "${__dybatpho_process_fallback_marker}" ]]; then
    # The watchdog fired and is ending the command's group; it is left to
    # finish, SIGKILL included, rather than cut off half way.
    wait "${__dybatpho_process_fallback_watchdog}" 2> /dev/null || true
  elif [[ -n "${__dybatpho_process_fallback_watchdog}" ]]; then
    __dybatpho_process_timeout_unwatch "${__dybatpho_process_fallback_watchdog}"
  fi

  local __dybatpho_process_fallback_reason=""
  read -r __dybatpho_process_fallback_reason 2> /dev/null < "${__dybatpho_process_fallback_marker}" || true
  rm -f -- "${__dybatpho_process_fallback_marker}" &> /dev/null || true
  __dybatpho_process_forget_cleanup "${__dybatpho_process_fallback_marker}"
  if [[ -n "${__dybatpho_process_fallback_relay}" ]]; then
    __dybatpho_process_timeout_end_relay "${__dybatpho_process_fallback_relay}"
  fi
  [[ "${__dybatpho_process_fallback_monitor}" == "on" ]] || set +m

  ((__dybatpho_process_fallback_hook == 0)) || return "${__dybatpho_process_fallback_hook}"
  if [[ -n "${__dybatpho_process_fallback_reason}" ]]; then
    __dybatpho_process_timeout_reason="${__dybatpho_process_fallback_reason}"
    return 124
  fi
  return "${__dybatpho_process_fallback_status}"
}

#######################################
# @description Run a command and end it if it takes too long.
#   The system `timeout` is used when it is available and usable, and a
#   pure-Bash watchdog takes over when it is not, which is the common case on
#   macOS, where coreutils is not installed by default. A shell function always
#   takes the Bash path, because `timeout` executes a program and cannot see the
#   caller's functions.
#
#   The command is ended with SIGTERM first and SIGKILL afterwards, so a job
#   that traps SIGTERM still gets to clean up before it is removed, and one that
#   ignores it is still removed.
#
#   A HUP, INT or TERM the script receives while the command runs, such as
#   Ctrl-C, is passed on to the command and whatever it started, and raised
#   again in the script once the command has ended, so the script stops -- or
#   its own handler runs -- as it would without a time limit. A signal the
#   script ignores stays ignored, for the command as well.
#
#   `--idle` adds a second limit, on how long the command may go without
#   producing anything: the files named with `--watch` keeping their size, or,
#   without one, the command writing no output. In that second case its output
#   goes through temporary files, so the command does not see a terminal, and
#   its standard output and standard error are passed on moments later, each in
#   order but not in order with each other.
# @example
#   dybatpho::run_with_timeout 30 curl -fsSL https://example.com
#
# @example
#   # A shell function works too, unlike with the `timeout` binary.
#   dybatpho::run_with_timeout 5 my_slow_function argument
#
# @example
#   dybatpho::run_with_timeout 30 ./deploy.sh || {
#     (($? == 124)) && dybatpho::die "Deploy did not finish in 30s"
#   }
#
# @example
#   # An hour at most, and no more than a minute without a word.
#   dybatpho::run_with_timeout --idle 60 --why reason 3600 ./import.sh \
#     || dybatpho::die "Import stopped: ${reason:-failed}"
#
# @arg $1 string? Options, before the seconds
# @arg $2 number Seconds to allow, or `0` to run without a total limit
# @arg $@ string Command and arguments
# @option --idle <seconds> End the command once nothing it is watched for has changed for this long; like the total
#   limit then, it ends the command up to two seconds late, never early
# @option --watch <file> With `--idle`, watch the size of this file instead of the command's output; repeatable, and
#   the file need not exist yet
# @option --stdin-null Give the command `/dev/null` as standard input instead of the caller's
# @option --foreground Keep the command in the script's process group, for one that needs the terminal; a limit then
#   ends the command alone, not what it started, and `--idle` needs `--watch`
# @option --on-start <function> Call this in the caller's shell with the command's process ID once it has started; a
#   failure of it ends the command, and its status is returned
# @option --why <variable> Set to the limit that ended the command, `total` or `idle`, or to nothing
# @set The variable named with `--why`
# @env DYBATPHO_TIMEOUT_KILL_AFTER number [default: 5] Seconds between SIGTERM and SIGKILL
# @exitcode 124 The command was still running when the limit elapsed
# @exitcode * Exit code of the command
# @tip Compare the exit code against 124 to tell a timeout apart from a command that failed on its own
#######################################
function dybatpho::run_with_timeout {
  local __dybatpho_process_timeout_idle="" __dybatpho_process_timeout_stdin_null=false
  local __dybatpho_process_timeout_foreground=false __dybatpho_process_timeout_on_start=""
  local __dybatpho_process_timeout_why="" __dybatpho_process_timeout_reason=""
  # Files the command's output goes to, or empty for the caller's streams.
  local __dybatpho_process_timeout_out="" __dybatpho_process_timeout_err=""
  local -a __dybatpho_process_timeout_watched=() __dybatpho_process_timeout_parsed=()
  __dybatpho_helpers_options_into - __dybatpho_process_timeout_parsed \
    '--idle=__dybatpho_process_timeout_idle:number --watch=__dybatpho_process_timeout_watched+:file
      --stdin-null=__dybatpho_process_timeout_stdin_null --foreground=__dybatpho_process_timeout_foreground
      --on-start=__dybatpho_process_timeout_on_start:function --why=__dybatpho_process_timeout_why:variable' \
    leading '--?*' "${FUNCNAME[0]}: Unknown option '{option}'" "${FUNCNAME[0]}: {option} needs a {noun}" -- "$@"
  shift "${__dybatpho_process_timeout_parsed[0]}"

  local __dybatpho_process_timeout_seconds
  dybatpho::expect_args __dybatpho_process_timeout_seconds -- "$@"
  shift
  (($#)) || dybatpho::die "${FUNCNAME[0]}: Expected: seconds command [args...]"
  __dybatpho_process_timeout_check "${FUNCNAME[0]}"
  __dybatpho_process_timeout_run "${FUNCNAME[0]}" "$@"
}

#######################################
# @description Check the options of `dybatpho::run_with_timeout`, read from its
#   variables.
# @arg $1 string Public function the refusal is reported for
# @exitcode 1 Stop the script on an option that cannot be used
# @internal
#######################################
function __dybatpho_process_timeout_check {
  [[ -z "${__dybatpho_process_timeout_why}" ]] || dybatpho::expect_ref "${__dybatpho_process_timeout_why}"
  [[ -z "${__dybatpho_process_timeout_on_start}" ]] || dybatpho::is command "${__dybatpho_process_timeout_on_start}" \
    || dybatpho::die "$1: --on-start names no function or command: '${__dybatpho_process_timeout_on_start}'"
  if [[ -z "${__dybatpho_process_timeout_idle}" ]]; then
    ((${#__dybatpho_process_timeout_watched[@]} == 0)) || dybatpho::die "$1: --watch needs --idle"
    return 0
  fi
  [[ "${__dybatpho_process_timeout_idle}" =~ ^0*[1-9][0-9]{0,8}$ ]] \
    || dybatpho::die "$1: --idle must be whole seconds above 0, got '${__dybatpho_process_timeout_idle}'"
  __dybatpho_process_timeout_idle=$((10#${__dybatpho_process_timeout_idle}))
  [[ "${__dybatpho_process_timeout_foreground}" == false ]] || ((${#__dybatpho_process_timeout_watched[@]} > 0)) \
    || dybatpho::die "$1: --foreground with --idle needs --watch, as its output stays on the terminal"
}

#######################################
# @description Run a program under the system `timeout`.
# @arg $@ string Program and arguments
# @set __dybatpho_process_timeout_pid
# @set __dybatpho_process_timeout_status
# @internal
#######################################
function __dybatpho_process_timeout_program {
  # `timeout -k 0` never sends SIGKILL, where zero here means at once, as it
  # does on the Bash path.
  ((__dybatpho_process_timeout_kill_after > 0)) || __dybatpho_process_timeout_kill_after=0.01
  # In the background, so the handlers run while it does; a background job
  # starts with INT and QUIT ignored, which `timeout` would hand its command,
  # and with standard input from /dev/null rather than the caller's.
  (
    __dybatpho_process_traps_ignored "${__dybatpho_process_timeout_traps}" INT || trap - INT
    __dybatpho_process_traps_ignored "${__dybatpho_process_timeout_traps}" QUIT || trap - QUIT
    [[ "${__dybatpho_process_timeout_stdin_null}" == false ]] || exec < /dev/null
    exec timeout -k "${__dybatpho_process_timeout_kill_after}" "${__dybatpho_process_timeout_seconds}" "$@"
  ) <&0 &
  __dybatpho_process_timeout_pid=$!
  __dybatpho_process_signal_job "${__dybatpho_process_timeout_caught}" "${__dybatpho_process_timeout_pid}"
  __dybatpho_process_wait_job_into __dybatpho_process_timeout_status "${__dybatpho_process_timeout_pid}"
}

#######################################
# @description Run a command under the limits held in the variables of
#   `dybatpho::run_with_timeout`.
# @arg $1 string Public function a refusal is reported for
# @arg $@ string Command and arguments
# @exitcode 124 A limit elapsed
# @exitcode * Exit code of the command, or of the `--on-start` function when it failed
# @set The variable named with `--why`
# @internal
#######################################
function __dybatpho_process_timeout_run {
  local __dybatpho_process_timeout_caller="$1"
  shift
  [[ "${__dybatpho_process_timeout_seconds}" =~ ^[0-9]{1,18}$ ]] \
    || dybatpho::die "${__dybatpho_process_timeout_caller}: Timeout must be a non-negative integer, got \
'${__dybatpho_process_timeout_seconds}'"

  local __dybatpho_process_timeout_kill_after="${DYBATPHO_TIMEOUT_KILL_AFTER:-5}"
  [[ "${__dybatpho_process_timeout_kill_after}" =~ ^[0-9]{1,18}$ ]] \
    || dybatpho::die "${__dybatpho_process_timeout_caller}: DYBATPHO_TIMEOUT_KILL_AFTER must be a non-negative \
integer, got '${__dybatpho_process_timeout_kill_after}'"
  __dybatpho_process_timeout_seconds=$((10#${__dybatpho_process_timeout_seconds}))
  __dybatpho_process_timeout_kill_after=$((10#${__dybatpho_process_timeout_kill_after}))

  # These need the command's own process ID, or to know what ended it: `timeout`
  # hides the first, and its 124 can be the command's own.
  local __dybatpho_process_timeout_job=false
  [[ -z "${__dybatpho_process_timeout_foreground#false}${__dybatpho_process_timeout_out}\
${__dybatpho_process_timeout_idle}${__dybatpho_process_timeout_on_start}${__dybatpho_process_timeout_why}" ]] \
    || __dybatpho_process_timeout_job=true

  # Zero is "no limit", the same meaning `timeout` gives it.
  if [[ "${__dybatpho_process_timeout_job}" == false ]] && ((__dybatpho_process_timeout_seconds == 0)); then
    if [[ "${__dybatpho_process_timeout_stdin_null}" == true ]]; then
      "$@" < /dev/null
    else
      "$@"
    fi
    return $?
  fi

  # Either way the command leads a process group of its own -- `timeout` makes
  # one, the fallback runs it under job control -- where the terminal's Ctrl-C
  # does not reach it: the script ended and orphaned it, or, seeing `timeout`
  # carry on, carried on itself. So HUP, INT and TERM are handled alone while it
  # runs, passed on to its group, and raised again once the caller's handlers
  # are back, so the script stops as it would have, or the caller's handler runs.
  local __dybatpho_process_timeout_traps __dybatpho_process_timeout_caught="" __dybatpho_process_timeout_pid=""
  local __dybatpho_process_timeout_signal __dybatpho_process_timeout_status=0 __dybatpho_process_timeout_fired=0
  # QUIT is saved only to tell whether the caller ignores it.
  __dybatpho_process_traps_save_into __dybatpho_process_timeout_traps HUP INT TERM QUIT
  for __dybatpho_process_timeout_signal in HUP INT TERM; do
    # A signal the caller ignores stays ignored, for the command too.
    ! __dybatpho_process_traps_ignored "${__dybatpho_process_timeout_traps}" "${__dybatpho_process_timeout_signal}" \
      || continue
    # shellcheck disable=SC2016 # the pid is read when the signal arrives
    __dybatpho_process_trap_only "__dybatpho_process_timeout_caught=${__dybatpho_process_timeout_signal}; \
__dybatpho_process_timeout_fired=\$((__dybatpho_process_timeout_fired + 1)); \
__dybatpho_process_signal_job ${__dybatpho_process_timeout_signal} \"\${__dybatpho_process_timeout_pid}\"" \
      "${__dybatpho_process_timeout_signal}"
  done

  if [[ "${__dybatpho_process_timeout_job}" == false ]] && ! dybatpho::is function "$1" &> /dev/null \
    && __dybatpho_process_has_timeout; then
    __dybatpho_process_timeout_program "$@"
  else
    __dybatpho_process_timeout_fallback "${__dybatpho_process_timeout_seconds}" \
      "${__dybatpho_process_timeout_kill_after}" "$@" || __dybatpho_process_timeout_status=$?
  fi

  if [[ -n "${__dybatpho_process_timeout_why}" ]]; then
    printf -v "${__dybatpho_process_timeout_why}" '%s' "${__dybatpho_process_timeout_reason}"
  fi
  __dybatpho_process_traps_restore "${__dybatpho_process_timeout_traps}" HUP INT TERM QUIT
  if [[ -n "${__dybatpho_process_timeout_caught}" ]]; then
    kill -s "${__dybatpho_process_timeout_caught}" "${BASHPID}"
  fi
  return "${__dybatpho_process_timeout_status}"
}

#######################################
# @description Run a command and keep at most so many bytes of what it prints.
#   Its standard output goes to a temporary file rather than through a pipe, so
#   a process the command leaves behind cannot hold this call open, as it would
#   `$(...)`. Standard error is left to the caller.
#
#   The command runs in a subshell of the caller, so a shell function works but
#   cannot change the caller's variables. A signal is passed on to it as
#   `dybatpho::run_with_timeout` does.
# @example
#   dybatpho::run_capture --max-bytes 65536 --timeout 20 body -- ./render.sh "${page}" \
#     || dybatpho::die "Rendering failed"
#
# @arg $1 string? Options, before the variable
# @arg $2 string Name of the variable receiving the output
# @arg $3 string Literal `--` separating the variable from the command
# @arg $@ string Command and arguments
# @option --max-bytes <n> Keep the first `n` bytes; everything by default
# @option --timeout <seconds> [default: 0] Seconds to allow, or `0` for no limit
# @option --stdin-null Give the command `/dev/null` as standard input instead of the caller's
# @set The named variable, without trailing newlines and NUL bytes, as `$(...)` would, even when the command fails
# @env DYBATPHO_TIMEOUT_KILL_AFTER number [default: 5] Seconds between SIGTERM and SIGKILL
# @exitcode 124 The command was still running when the limit elapsed
# @exitcode * Exit code of the command
# @exitcode 1 Stop the script when an option, the variable name or the command is missing or not usable
# @tip The cap is on what is kept: a command that prints more still runs to its end and fills the temporary file, and
#   the last character kept may be cut
#######################################
function dybatpho::run_capture {
  local __dybatpho_process_timeout_idle="" __dybatpho_process_timeout_stdin_null=false
  local __dybatpho_process_timeout_foreground=false __dybatpho_process_timeout_on_start=""
  local __dybatpho_process_timeout_why="" __dybatpho_process_timeout_reason=""
  local __dybatpho_process_timeout_out="" __dybatpho_process_timeout_err=""
  local __dybatpho_process_timeout_seconds=0 __dybatpho_process_capture_bytes=""
  local -a __dybatpho_process_timeout_watched=() __dybatpho_process_capture_parsed=()
  __dybatpho_helpers_options_into - __dybatpho_process_capture_parsed \
    '--max-bytes=__dybatpho_process_capture_bytes:number --timeout=__dybatpho_process_timeout_seconds:number
      --stdin-null=__dybatpho_process_timeout_stdin_null' \
    leading '--?*' "${FUNCNAME[0]}: Unknown option '{option}'" "${FUNCNAME[0]}: {option} needs a {noun}" -- "$@"
  shift "${__dybatpho_process_capture_parsed[0]}"
  [[ $# -ge 3 && "$2" == "--" ]] || dybatpho::die "${FUNCNAME[0]}: Expected: [options] variable -- command [args...]"
  dybatpho::expect_ref "$1"
  [[ -z "${__dybatpho_process_capture_bytes}" || "${__dybatpho_process_capture_bytes}" =~ ^[0-9]{1,18}$ ]] \
    || dybatpho::die "${FUNCNAME[0]}: --max-bytes must be a whole number, got '${__dybatpho_process_capture_bytes}'"
  local -n __dybatpho_process_capture_ref="$1"
  shift 2

  local __dybatpho_process_capture_status=0
  __dybatpho_create_temp_into __dybatpho_process_timeout_out ".out" "capture"
  __dybatpho_process_timeout_run "${FUNCNAME[0]}" "$@" || __dybatpho_process_capture_status=$?
  if [[ "${__dybatpho_process_capture_bytes}" =~ ^0+$ ]]; then
    # BSD `head` refuses a count of 0.
    __dybatpho_process_capture_ref=""
  elif [[ -n "${__dybatpho_process_capture_bytes}" ]]; then
    # shellcheck disable=SC2034 # the reference sets the caller's variable
    __dybatpho_process_capture_ref="$(head -c "$((10#${__dybatpho_process_capture_bytes}))" \
      < "${__dybatpho_process_timeout_out}" | LC_ALL=C tr -d '\000')"
  else
    __dybatpho_process_capture_ref="$(LC_ALL=C tr -d '\000' < "${__dybatpho_process_timeout_out}")"
  fi
  rm -f -- "${__dybatpho_process_timeout_out}" &> /dev/null || true
  __dybatpho_process_forget_cleanup "${__dybatpho_process_timeout_out}"
  return "${__dybatpho_process_capture_status}"
}

#######################################
# @description Start a command in the background under a name.
#   The name is how every other helper in this group refers to the job, because
#   a process ID is both unreadable in a script and unusable once the job has
#   been reaped. Starting a second job under a name whose job is still running
#   is refused rather than silently forgetting the first one.
#
#   The job runs in a subshell of the calling shell, so it can call any function
#   the caller has defined, and it leads its own process group, so
#   `dybatpho::kill_children` can end its children along with it.
# @example
#   dybatpho::background_run api ./serve.sh --port 8080
#   dybatpho::background_run worker ./worker.sh
#   dybatpho::wait_all || dybatpho::die "A background job failed"
#
# @arg $1 string Name for the job
# @arg $@ string Command and arguments
# @set DYBATPHO_BACKGROUND_PIDS
# @set DYBATPHO_BACKGROUND_NAMES
# @exitcode 0 The job was started
# @exitcode 1 Stop the script when the name is invalid, already running, or no command was given
#######################################
function dybatpho::background_run {
  local __dybatpho_process_bg_name
  dybatpho::expect_args __dybatpho_process_bg_name -- "$@"
  shift
  (($#)) || dybatpho::die "${FUNCNAME[0]}: Expected: name command [args...]"
  [[ "${__dybatpho_process_bg_name}" =~ ^[a-zA-Z_][a-zA-Z0-9_-]*$ ]] \
    || dybatpho::die "${FUNCNAME[0]}: Invalid job name: ${__dybatpho_process_bg_name}"
  # A job `dybatpho::wait_all` reaped is over, whatever now holds its PID.
  if [[ -n "${DYBATPHO_BACKGROUND_PIDS[${__dybatpho_process_bg_name}]+set}" ]] \
    && [[ -z "${DYBATPHO_BACKGROUND_STATUS[${__dybatpho_process_bg_name}]+set}" ]] \
    && kill -0 "${DYBATPHO_BACKGROUND_PIDS[${__dybatpho_process_bg_name}]}" 2> /dev/null; then
    dybatpho::die "${FUNCNAME[0]}: Job '${__dybatpho_process_bg_name}' is already running"
  fi

  local __dybatpho_process_bg_monitor="off"
  case "$-" in
    *m*) __dybatpho_process_bg_monitor="on" ;;
    *) ;; # kcov(skip) - a case arm with no command has nothing for the trap to fire on
  esac
  set -m
  # Started as the timeout fallback starts its command, for the same reason.
  if ((BASH_VERSINFO[0] == 5 && BASH_VERSINFO[1] == 1)); then
    ("$@") &
  else
    "$@" &
  fi
  local __dybatpho_process_bg_pid=$!
  [[ "${__dybatpho_process_bg_monitor}" == "on" ]] || set +m

  # A name started again after its previous job was reaped keeps its original
  # place in the order, so the order stays the submission order.
  [[ -n "${DYBATPHO_BACKGROUND_PIDS[${__dybatpho_process_bg_name}]+set}" ]] \
    || DYBATPHO_BACKGROUND_NAMES+=("${__dybatpho_process_bg_name}")
  DYBATPHO_BACKGROUND_PIDS["${__dybatpho_process_bg_name}"]="${__dybatpho_process_bg_pid}"
  DYBATPHO_BACKGROUND_GROUPS["${__dybatpho_process_bg_name}"]=true
  unset -v 'DYBATPHO_BACKGROUND_STATUS[$__dybatpho_process_bg_name]'
  dybatpho::debug "Started background job '${__dybatpho_process_bg_name}' as pid ${__dybatpho_process_bg_pid}"
}

#######################################
# @description Start a command that outlives the script: in its own process
#   group, with standard input from `/dev/null`, its output appended to a log,
#   the descriptors named closed, and removed from the shell's job table. Unlike
#   `dybatpho::background_run`, the job is not tracked: `dybatpho::wait_all`
#   and `dybatpho::kill_children` leave it alone.
# @example
#   local fd pid
#   dybatpho::flock_acquire fd "${state}/queue.lock"
#   # The worker must not keep holding the lock this script releases.
#   dybatpho::background_detach pid --log "${state}/worker.log" --close-fd "${fd}" -- run_worker
#   dybatpho::flock_release "${fd}"
#
# @arg $1 string Name of the variable receiving the process ID
# @arg $@ string Options, then `--` and the command with its arguments
# @option --log <file> Append the command's output and errors here; `/dev/null` by default
# @option --close-fd <n> Close this descriptor in the command, such as one holding a lock; repeatable
# @set The named variable
# @exitcode 0 The command was started
# @exitcode 1 Stop the script when the log cannot be written
# @tip The command runs in a subshell of the caller, so a shell function works; record its start time with
#   `dybatpho::process_start_time` to stop it safely later with `dybatpho::process_stop --group`
#######################################
function dybatpho::background_detach {
  (($# >= 1)) || dybatpho::die "${FUNCNAME[0]}: Expected: pid-var [options] -- command [args...]"
  local __dybatpho_process_detach_var="$1" __dybatpho_process_detach_log=/dev/null
  shift
  dybatpho::expect_ref "${__dybatpho_process_detach_var}"
  [[ "${__dybatpho_process_detach_var}" != __dybatpho* ]] \
    || dybatpho::die "${FUNCNAME[0]}: Invalid name for the result variable: '${__dybatpho_process_detach_var}'"
  local -a __dybatpho_process_detach_fds=()
  while (($#)) && [[ "$1" != "--" ]]; do
    (($# >= 2)) || dybatpho::die "${FUNCNAME[0]}: $1 expects a value"
    case "$1" in
      --log) __dybatpho_process_detach_log="$2" ;;
      --close-fd)
        if [[ ! "$2" =~ ^[0-9]{1,4}$ ]] || ((10#$2 <= 2)); then
          dybatpho::die "${FUNCNAME[0]}: --close-fd expects a descriptor above 2, got '$2'"
        fi
        __dybatpho_process_detach_fds+=("$((10#$2))")
        ;;
      *) dybatpho::die "${FUNCNAME[0]}: Unknown option '$1'" ;;
    esac
    shift 2
  done
  (($# > 1)) || dybatpho::die "${FUNCNAME[0]}: Expected -- and a command"
  shift
  [[ -n "${__dybatpho_process_detach_log}" ]] || dybatpho::die "${FUNCNAME[0]}: --log must name a file"
  # Opened here, not only in the job: a log that cannot be written would end the
  # job at once, while this call still answered with its process ID.
  { : >> "${__dybatpho_process_detach_log}"; } 2> /dev/null \
    || dybatpho::die "${FUNCNAME[0]}: Cannot write the log: ${__dybatpho_process_detach_log}"

  local __dybatpho_process_detach_monitor=off __dybatpho_process_detach_pid __dybatpho_process_detach_fd
  [[ "$-" != *m* ]] || __dybatpho_process_detach_monitor=on
  # Its own process group, so a Ctrl-C meant for the script does not reach it.
  set -m
  (
    for __dybatpho_process_detach_fd in ${__dybatpho_process_detach_fds[@]+"${__dybatpho_process_detach_fds[@]}"}; do
      exec {__dybatpho_process_detach_fd}>&-
    done
    exec < /dev/null &>> "${__dybatpho_process_detach_log}"
    "$@"
  ) &
  __dybatpho_process_detach_pid=$!
  [[ "${__dybatpho_process_detach_monitor}" == on ]] || set +m
  disown "${__dybatpho_process_detach_pid}" 2> /dev/null || true
  local -n __dybatpho_process_detach_ref="${__dybatpho_process_detach_var}"
  __dybatpho_process_detach_ref="${__dybatpho_process_detach_pid}"
}

#######################################
# @description Print the process ID of a background job.
# @arg $1 string Job name
# @stdout Process ID of the job
# @exitcode 0 The job is known
# @exitcode 1 No job was started under that name
#######################################
function dybatpho::background_pid {
  local name
  dybatpho::expect_args name -- "$@"
  [[ -n "${DYBATPHO_BACKGROUND_PIDS[${name}]+set}" ]] || return 1
  printf '%s\n' "${DYBATPHO_BACKGROUND_PIDS[${name}]}"
}

#######################################
# @description Print the exit code of a background job that has finished.
#   The code is only known once the job has been waited for, which is what
#   `dybatpho::wait_all` does; before that the job has no exit code to report.
# @arg $1 string Job name
# @stdout Exit code of the job
# @exitcode 0 The job has finished and its exit code was printed
# @exitcode 1 The job is unknown, or has not been waited for yet
#######################################
function dybatpho::background_status {
  local name
  dybatpho::expect_args name -- "$@"
  [[ -n "${DYBATPHO_BACKGROUND_STATUS[${name}]+set}" ]] || return 1
  printf '%s\n' "${DYBATPHO_BACKGROUND_STATUS[${name}]}"
}

#######################################
# @description Wait for every background job started by `dybatpho::background_run`.
#   Each job's exit code is recorded under its name instead of being collapsed
#   into one status, because `wait` on its own reports only the last job and a
#   script that started three of them needs to know which one failed.
# @noargs
# @set DYBATPHO_BACKGROUND_STATUS
# @exitcode 0 Every job succeeded, or there were none
# @exitcode 1 At least one job failed
# @tip Call `dybatpho::background_status <name>` afterwards to see which job failed and how
#######################################
function dybatpho::wait_all {
  local name pid status failed=0
  for name in ${DYBATPHO_BACKGROUND_NAMES[@]+"${DYBATPHO_BACKGROUND_NAMES[@]}"}; do
    pid="${DYBATPHO_BACKGROUND_PIDS[${name}]-}"
    [[ -n "${pid}" ]] || continue
    status=0
    wait "${pid}" 2> /dev/null || status=$?
    DYBATPHO_BACKGROUND_STATUS["${name}"]="${status}"
    ((status == 0)) || failed=$((failed + 1))
  done
  ((failed == 0))
}

#######################################
# @description End every background job started by `dybatpho::background_run`,
#   together with the processes those jobs started.
#   Each job is signalled with SIGTERM and then, if it is still there, SIGKILL,
#   and is waited for afterwards so it does not linger as a zombie. The registry
#   is emptied, so the same names can be started again.
# @noargs
# @env DYBATPHO_TIMEOUT_KILL_AFTER number [default: 5] Seconds between SIGTERM and SIGKILL
# @set DYBATPHO_BACKGROUND_PIDS
# @set DYBATPHO_BACKGROUND_NAMES
# @exitcode 0 Always, so a job that had already exited cannot fail the caller
# @tip Register it on a trap (`dybatpho::trap dybatpho::kill_children EXIT INT TERM`) so an interrupted script leaves
#   nothing behind
#######################################
function dybatpho::kill_children {
  local kill_after="${DYBATPHO_TIMEOUT_KILL_AFTER:-5}"
  [[ "${kill_after}" =~ ^[0-9]+$ ]] || kill_after=5

  local name pid
  for name in ${DYBATPHO_BACKGROUND_NAMES[@]+"${DYBATPHO_BACKGROUND_NAMES[@]}"}; do
    pid="${DYBATPHO_BACKGROUND_PIDS[${name}]-}"
    # A reaped job's PID may since belong to an unrelated process.
    [[ -n "${pid}" && -z "${DYBATPHO_BACKGROUND_STATUS[${name}]+set}" ]] || continue
    __dybatpho_process_end_job "${pid}" "${DYBATPHO_BACKGROUND_GROUPS[${name}]-false}" "${kill_after}"
    wait "${pid}" 2> /dev/null || true
  done

  DYBATPHO_BACKGROUND_NAMES=()
  DYBATPHO_BACKGROUND_PIDS=()
  DYBATPHO_BACKGROUND_GROUPS=()
  DYBATPHO_BACKGROUND_STATUS=()
  return 0
}

#######################################
# @description Stop a process politely: SIGTERM, a grace period, then SIGKILL
#   if it is still there. With `--group`, a process that leads its own process
#   group is stopped together with everything in that group, so a build or a
#   server does not leave its children running. It is the same stop
#   `dybatpho::kill_children` gives the jobs of `dybatpho::background_run`, for
#   any process ID.
# @example
#   dybatpho::process_stop --group "$(< "${pid_file}")" 10 || dybatpho::info "It was not running"
# @arg $1 string? `--group` to stop the process group the process leads
# @arg $2 number Process ID
# @arg $3 number [default: ${DYBATPHO_TIMEOUT_KILL_AFTER:-5}] Seconds between SIGTERM and SIGKILL
# @exitcode 0 The process was running and has been stopped
# @exitcode 1 The process was not running
# @exitcode 2 The process is running, but this user is not permitted to signal it
# @tip A process that is a child of this shell is also reaped, so it does not linger as a zombie
# @note The process ID is not proof of identity: a process that exited may have
#   given its ID to an unrelated one. Stop only an ID this script started or read
#   from a file it trusts.
#######################################
function dybatpho::process_stop {
  local group=false
  if [[ "${1-}" == "--group" ]]; then
    group=true
    shift
  fi
  local pid="${1-}" grace="${2-${DYBATPHO_TIMEOUT_KILL_AFTER:-5}}"
  if [[ ! "${pid}" =~ ^[0-9]{1,10}$ ]] || ((10#${pid} <= 1)); then
    dybatpho::die "${FUNCNAME[0]}: Expected a process ID above 1, got '${pid}'"
  fi
  pid=$((10#${pid}))
  [[ "${grace}" =~ ^[0-9]{1,6}$ ]] || dybatpho::die "${FUNCNAME[0]}: Expected a grace period in seconds, got '${grace}'"
  grace=$((10#${grace}))
  [[ "${pid}" != "$$" && "${pid}" != "${BASHPID}" ]] \
    || dybatpho::die "${FUNCNAME[0]}: Refusing to stop this shell (${pid})"

  if [[ "${group}" == true ]]; then
    # Ending a group this shell belongs to would end the script with it, so a
    # group this shell cannot place itself against is not stopped at all.
    local own_group
    __dybatpho_process_group_of_into own_group "${BASHPID}" \
      || dybatpho::die "${FUNCNAME[0]}: Cannot tell which process group this shell is in; refusing --group"
    [[ "${own_group}" != "${pid}" ]] \
      || dybatpho::die "${FUNCNAME[0]}: Refusing to stop process group ${pid}, which holds this shell"
    # Only a process that leads a group has one to stop.
    kill -0 -- "-${pid}" 2> /dev/null || group=false
  fi

  if ! __dybatpho_process_job_alive "${pid}" "${group}"; then
    # `kill -0` fails alike for a process that is gone and one this user may not
    # signal; only the first is "not running".
    __dybatpho_process_exists "${pid}" || return 1
    dybatpho::error "${FUNCNAME[0]}: Not permitted to signal process ${pid}"
    return 2
  fi
  __dybatpho_process_end_job "${pid}" "${group}" "${grace}"
  local status=0 name
  wait "${pid}" 2> /dev/null || status=$?
  # A job of `background_run` is now reaped: record it, so `kill_children`
  # never signals the ID once the system hands it to another process.
  for name in ${DYBATPHO_BACKGROUND_NAMES[@]+"${DYBATPHO_BACKGROUND_NAMES[@]}"}; do
    [[ "${DYBATPHO_BACKGROUND_PIDS[${name}]-}" == "${pid}" && -z "${DYBATPHO_BACKGROUND_STATUS[${name}]+set}" ]] \
      || continue
    DYBATPHO_BACKGROUND_STATUS["${name}"]="${status}"
  done
  return 0
}

#######################################
# @description Read when a process started, as a fingerprint that tells it
#   apart from a later process given the same ID. A PID alone proves nothing
#   once the process has exited: the system hands the number out again. Record
#   the fingerprint with the PID, and check both with `dybatpho::process_is_same`.
# @example
#   worker &
#   local pid=$! start
#   dybatpho::process_start_time start "${pid}"
#   printf '%s %s\n' "${pid}" "${start}" > "${state_file}"
#
# @arg $1 string Name of the variable receiving the fingerprint
# @arg $2 number Process ID
# @set The named variable: the start time in clock ticks since boot from
#   `/proc` on Linux, or what `ps -o lstart=` prints elsewhere
# @exitcode 0 The process is running and its start time was read
# @exitcode 1 The process is not running, or its start time cannot be read
# @tip Compare fingerprints only on the machine that took them: the two sources differ
#######################################
function dybatpho::process_start_time {
  local __dybatpho_process_start_var __dybatpho_process_start_pid
  dybatpho::expect_args __dybatpho_process_start_var __dybatpho_process_start_pid -- "$@"
  dybatpho::expect_ref "${__dybatpho_process_start_var}"
  [[ "${__dybatpho_process_start_var}" != __dybatpho* ]] \
    || dybatpho::die "${FUNCNAME[0]}: Invalid name for the result variable: '${__dybatpho_process_start_var}'"
  __dybatpho_process_check_pid "${FUNCNAME[0]}" "${__dybatpho_process_start_pid}"
  local __dybatpho_process_start_value
  __dybatpho_process_start_into __dybatpho_process_start_value "${__dybatpho_process_start_pid}" || return 1
  local -n __dybatpho_process_start_ref="${__dybatpho_process_start_var}"
  __dybatpho_process_start_ref="${__dybatpho_process_start_value}"
}

#######################################
# @description Tell whether a process ID still belongs to the process a
#   fingerprint from `dybatpho::process_start_time` was taken from.
# @example
#   read -r pid start < "${state_file}"
#   dybatpho::process_is_same "${pid}" "${start}" || dybatpho::info "The worker is gone"
#
# @arg $1 number Process ID
# @arg $2 string Fingerprint recorded with it
# @exitcode 0 A process with this ID is running and started at that time
# @exitcode 1 No process has this ID, or it is another process that reused it
#######################################
function dybatpho::process_is_same {
  local pid start current
  dybatpho::expect_args pid start -- "$@"
  __dybatpho_process_check_pid "${FUNCNAME[0]}" "${pid}"
  [[ -n "${start}" ]] || return 1
  __dybatpho_process_start_into current "${pid}" || return 1
  [[ "${current}" == "${start}" ]]
}

#######################################
# @description Tell whether a process exists, whoever owns it: `/proc` where it
#   exists, `ps` otherwise. Unlike `kill -0`, it does not need permission to
#   signal the process.
# @arg $1 number Process ID
# @exitcode 0 The process exists
# @exitcode 1 It does not
# @internal
#######################################
function __dybatpho_process_exists {
  if [[ -r /proc/self/stat ]]; then
    [[ -e "/proc/$1" ]]
    return
  fi
  # kcov(disabled) - a host without /proc; the macOS jobs run it
  local __dybatpho_process_exists_out
  __dybatpho_process_exists_out="$(ps -o pid= -p "$1" 2> /dev/null)" || return 1
  [[ "${__dybatpho_process_exists_out}" == *[0-9]* ]]
  # kcov(enabled)
}

#######################################
# @description Check a process ID a caller passed.
# @arg $1 string Public function the refusal is reported for
# @arg $2 string Process ID
# @exitcode 1 Stop the script when it is not a number above 0
# @internal
#######################################
function __dybatpho_process_check_pid {
  if [[ ! "$2" =~ ^[0-9]{1,10}$ ]] || ((10#$2 < 1)); then
    dybatpho::die "$1: Expected a process ID, got '$2'"
  fi
}

#######################################
# @description Read the start fingerprint of a process: field 22 of
#   `/proc/<pid>/stat` where it exists, `ps -o lstart=` otherwise.
# @arg $1 string Name of the variable receiving the fingerprint
# @arg $2 number Process ID
# @set The named variable
# @exitcode 1 The process is not running or neither source answered
# @internal
#######################################
function __dybatpho_process_start_into {
  local -n __dybatpho_process_start_into_ref="$1"
  local __dybatpho_process_start_stat
  local -a __dybatpho_process_start_fields=()
  __dybatpho_process_start_into_ref=""
  if [[ -r /proc/self/stat ]]; then
    # A process that is gone has no entry; the redirection must not print that.
    { IFS= read -r __dybatpho_process_start_stat < "/proc/$((10#$2))/stat"; } 2> /dev/null || return 1
    # After `pid (command) `, the fields start at the third; the start time is the 22nd.
    IFS=' ' read -r -a __dybatpho_process_start_fields <<< "${__dybatpho_process_start_stat##*) }"
    __dybatpho_process_start_into_ref="${__dybatpho_process_start_fields[19]-}"
    [[ "${__dybatpho_process_start_into_ref}" =~ ^[0-9]+$ ]]
    return
  fi
  # kcov(disabled) - a host without /proc; the macOS jobs run it
  # `lstart` is local time: in UTC, a fingerprint taken under another `TZ` still matches.
  __dybatpho_process_start_into_ref="$(LC_ALL=C TZ=UTC0 ps -o lstart= -p "$((10#$2))" 2> /dev/null)" || return 1
  [[ "${__dybatpho_process_start_into_ref}" =~ ^[[:space:]]*(.*[^[:space:]]) ]] || return 1
  __dybatpho_process_start_into_ref="${BASH_REMATCH[1]}"
  # kcov(enabled)
}

#######################################
# @description Read the process group of a process: from `/proc` where it
#   exists, otherwise from `ps`, which BusyBox builds may lack `-p` for.
# @arg $1 string Name of the variable receiving the process group ID
# @arg $2 number Process ID
# @set The named variable
# @exitcode 1 Neither source answered
# @internal
#######################################
function __dybatpho_process_group_of_into {
  local -n __dybatpho_process_group_ref="$1"
  local __dybatpho_process_group_stat __dybatpho_process_group_state __dybatpho_process_group_parent
  __dybatpho_process_group_ref=""
  if [[ -r "/proc/$2/stat" ]]; then
    { IFS= read -r __dybatpho_process_group_stat < "/proc/$2/stat"; } 2> /dev/null || __dybatpho_process_group_stat=""
    # `pid (command) state parent group ...`; the command may hold spaces and `)`.
    IFS=' ' read -r __dybatpho_process_group_state __dybatpho_process_group_parent __dybatpho_process_group_ref _ \
      <<< "${__dybatpho_process_group_stat##*) }"
  fi
  [[ "${__dybatpho_process_group_ref}" =~ ^[0-9]+$ ]] && return 0
  # kcov(disabled) - a host without /proc; the macOS jobs run it
  __dybatpho_process_group_ref="$(ps -o pgid= -p "$2" 2> /dev/null)" || __dybatpho_process_group_ref=""
  __dybatpho_process_group_ref="${__dybatpho_process_group_ref//[[:space:]]/}"
  [[ "${__dybatpho_process_group_ref}" =~ ^[0-9]+$ ]]
  # kcov(enabled)
}

#######################################
# @description Write a process ID to a PID file.
#   The file is written to a neighbouring temporary file and moved into place,
#   so a reader never sees a half-written or empty PID file, the state that
#   makes a supervisor believe a healthy service is dead.
# @example
#   dybatpho::pid_file_write /var/run/app.pid
#   dybatpho::trap 'dybatpho::pid_file_remove /var/run/app.pid' EXIT
#
# @arg $1 string Path of the PID file
# @arg $2 number? Process ID to record, default is the current script's `$$`
# @note The process's start fingerprint, from `dybatpho::process_start_time`, is written to `<path>.start` with the ID;
#   the PID file itself keeps the ID alone, so `kill $(cat <path>)` is not affected
# @exitcode 0 The PID file was written
# @exitcode 1 Stop the script when the process ID is not a number or the file cannot be written
# @note `$$` is the script's own process ID and stays the same inside a subshell, which is what a PID file is expected
#   to
#   hold. Pass `${BASHPID}` explicitly to record a subshell instead.
#######################################
function dybatpho::pid_file_write {
  local path
  dybatpho::expect_args path -- "$@"
  local pid="${2:-$$}"
  [[ "${pid}" =~ ^[1-9][0-9]*$ ]] \
    || dybatpho::die "${FUNCNAME[0]}: Process ID must be a positive integer, got '${pid}'"

  # An empty path, or one naming a directory, has no file to write; staging
  # for it would leave `.<pid>.tmp` in the working directory, or in the
  # directory, with nothing to move it onto.
  [[ -n "${path}" && "${path}" != */ && ! -d "${path}" ]] \
    || dybatpho::die "${FUNCNAME[0]}: Not a file path: '${path}'"

  local directory="${path%/*}"
  [[ "${directory}" == "${path}" ]] && directory="."
  [[ -d "${directory}" ]] || mkdir -p -- "${directory}" \
    || dybatpho::die "${FUNCNAME[0]}: Cannot create directory ${directory}"

  # The process's start fingerprint goes to `<path>.start`, with the ID, so
  # `pid_file_is_running` can tell the process from a later one given the same
  # ID. Not a second line here: `kill $(cat app.pid)` would read it as more IDs.
  # Written first, so a reader never pairs a new ID with an old start.
  local start=""
  __dybatpho_process_start_into start "${pid}" || start=""
  __dybatpho_process_pid_start_write "${path}.start" "${pid}" "${start}" \
    || dybatpho::die "${FUNCNAME[0]}: Cannot write ${path}.start"
  # Created with noclobber, so a file or link already at the staging name is
  # refused rather than written through.
  local staged="${path}.${BASHPID}.tmp"
  (set -C && printf '%s\n' "${pid}" > "${staged}") 2> /dev/null \
    || dybatpho::die "${FUNCNAME[0]}: Cannot write ${path}"
  if ! mv -f -- "${staged}" "${path}"; then
    # The branch dies, so "dybatpho::pid_file_write stops and cleans up when the
    # file cannot be moved into place" runs it under `run`, unseen by kcov.
    rm -f -- "${staged}"                                             # kcov(skip)
    dybatpho::die "${FUNCNAME[0]}: Cannot move ${staged} to ${path}" # kcov(skip)
  fi
  dybatpho::debug "Wrote pid ${pid} to ${path}"
}

#######################################
# @description Report whether the process recorded in a PID file is still alive.
#   A missing file, an empty one, one holding something other than a number, and
#   one holding a process that has since exited all answer the same way: nothing
#   is running. That is what callers act on, and separating "no PID file" from
#   "stale PID file" only moves the decision up one level.
# @example
#   if dybatpho::pid_file_is_running /var/run/app.pid; then
#     dybatpho::die "Already running"
#   fi
#
# @arg $1 string Path of the PID file
# @exitcode 0 The recorded process is running
# @exitcode 1 There is no readable PID file, its contents are not a process ID, that process has exited, or another
#   process now has its ID
# @note A file written by `dybatpho::pid_file_write` carries the process's start fingerprint, so a later process given
#   the same ID is told apart. A file holding the ID alone, as another tool writes it, cannot tell them apart.
#######################################
function dybatpho::pid_file_is_running {
  local path
  dybatpho::expect_args path -- "$@"
  [[ -r "${path}" ]] || return 1

  local pid="" recorded="" start="" current
  IFS= read -r pid < "${path}" 2> /dev/null || true
  # A PID file written by another tool can carry surrounding whitespace.
  pid="${pid//[[:space:]]/}"
  [[ "${pid}" =~ ^[1-9][0-9]*$ ]] || return 1
  # `kill -0` is refused for a process of another user, which is not the same
  # as the process being gone: a daemon running as root, checked by its
  # unprivileged status script, was reported as not running.
  kill -0 "${pid}" 2> /dev/null || [[ -d "/proc/${pid}" ]] || ps -p "${pid}" &> /dev/null || return 1
  # The start recorded beside it counts only for this same ID: another tool may
  # have rewritten the PID file and left an old `.start` behind.
  IFS= read -r recorded < "${path}.start" 2> /dev/null || true
  [[ "${recorded%% *}" == "${pid}" ]] || return 0
  start="${recorded#* }"
  # A carriage return or trailing blanks, as an editor may leave, are not part of it.
  start="${start%$'\r'}"
  start="${start%"${start##*[![:space:]]}"}"
  # A recorded start that no longer matches: another process got the ID. One
  # that cannot be read now is not proof of either, so the answer stays alive.
  [[ -n "${start}" && "${start}" != "${recorded}" ]] || return 0
  __dybatpho_process_start_into current "${pid}" || return 0
  [[ "${current}" == "${start}" ]]
}

#######################################
# @description Write the ID and start fingerprint of `pid_file_write` beside
#   the PID file, atomically, or remove an older one when the start is unknown.
# @arg $1 string Path of the `.start` file
# @arg $2 number Process ID
# @arg $3 string Start fingerprint, or empty
# @exitcode 1 It cannot be written
# @internal
#######################################
function __dybatpho_process_pid_start_write {
  if [[ -z "$3" ]]; then
    rm -f -- "$1"
    return
  fi
  local staged="$1.${BASHPID}.tmp"
  (set -C && printf '%s %s\n' "$2" "$3" > "${staged}") 2> /dev/null || return 1
  mv -f -- "${staged}" "$1" || {
    rm -f -- "${staged}"
    return 1
  }
}

#######################################
# @description Remove a PID file, but only when it records the given process.
#   The guard is the point: a service that exits after a replacement has already
#   written its own PID file would otherwise delete the live one on its way out,
#   and the supervisor would then start a second copy.
# @arg $1 string Path of the PID file
# @arg $2 number? Process ID the file must record, default is the current script's `$$`
# @exitcode 0 The file was removed, or was already gone
# @exitcode 1 The file records a different process and was left alone
#######################################
function dybatpho::pid_file_remove {
  local path
  dybatpho::expect_args path -- "$@"
  local pid="${2:-$$}"
  [[ -e "${path}" ]] || return 0

  local recorded=""
  IFS= read -r recorded < "${path}" 2> /dev/null || true
  recorded="${recorded//[[:space:]]/}"
  if [[ -n "${recorded}" && "${recorded}" != "${pid}" ]]; then
    dybatpho::debug "Left ${path} alone: it records pid ${recorded}, not ${pid}"
    return 1
  fi
  # The start `pid_file_write` recorded beside it goes too.
  rm -f -- "${path}" "${path}.start"
}
