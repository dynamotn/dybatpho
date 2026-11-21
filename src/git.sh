# shellcheck shell=bash
# This file lets its internal helpers take their arguments positionally, rather
# than adding a `dybatpho::expect_args` call to paths written to avoid one.
# dyshellint disable=BSG050
# A `$(...)` inside an argument passes a value on, the way this code calls the library; the inner command prints its
# own diagnostic when it fails, so a separate assignment for each would only add lines.
# shellcheck disable=SC2312 # values are passed on through $(...)
# @file git.sh
# @brief Utilities for Git repositories
# @namespace dybatpho
# @description
#   Helpers for common Git metadata and history lookups: locating the
#   repository root, reading the current branch, resolving the default branch,
#   inspecting commits, checking whether the worktree is clean, reading remote
#   information, listing changed files, and querying commit/tag relationships.
: "${DYBATPHO_DIR:?DYBATPHO_DIR must be set. Please source dybatpho/init.sh before other scripts from dybatpho.}"

#######################################
# @description Run `git` in a repository, ignoring ambient Git environment variables.
# @arg $1 string Repository path
# @arg $@ any Arguments passed to `git`
# @stdout Output of the `git` command
# @tip Git hooks (e.g. `pre-commit`) export `GIT_DIR`/`GIT_INDEX_FILE`, which
#   otherwise override `git -C` and point every call at the hook's repository
# @internal
#######################################
function __dybatpho_git {
  local repo_path
  dybatpho::expect_args repo_path -- "$@"
  shift
  (
    unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE GIT_OBJECT_DIRECTORY \
      GIT_ALTERNATE_OBJECT_DIRECTORIES GIT_COMMON_DIR GIT_NAMESPACE GIT_PREFIX \
      GIT_CEILING_DIRECTORIES
    git -C "${repo_path}" "$@"
  )
}

#######################################
# @description Stop the script unless a path is inside a Git worktree.
#   It runs in the caller's shell: checked inside `$(...)`, the refusal ended
#   only the subshell, and a predicate such as `dybatpho::git_is_clean` read a
#   path that is not a repository as a plain "no".
# @arg $1 string Repository path
# @exitcode 0 The path is inside a worktree
# @exitcode 1 Stop the script when it is not
# @internal
#######################################
function __dybatpho_git_expect_repo {
  local repo_path
  dybatpho::expect_args repo_path -- "$@"
  dybatpho::require git
  __dybatpho_git "${repo_path}" rev-parse --is-inside-work-tree &> /dev/null \
    || dybatpho::die "Not a git repository: ${repo_path}"
}

#######################################
# @description Resolve a commit-ish to a full SHA.
# @arg $1 string Repository path
# @arg $2 string Commit-ish to resolve
# @stdout Full commit SHA
# @internal
#######################################
function __dybatpho_git_resolve_commit {
  local repo_path commitish
  dybatpho::expect_args repo_path commitish -- "$@"
  # A revision from a caller is never read as an option: `--output=<file>`
  # given to a later `git diff` would write that file. `--end-of-options`
  # would say the same, but `rev-parse` takes it only from Git 2.30.
  [[ "${commitish}" != -* ]] || dybatpho::die "Unknown git commit: ${commitish}"
  __dybatpho_git "${repo_path}" rev-parse --verify --quiet "${commitish}^{commit}" 2> /dev/null \
    || dybatpho::die "Unknown git commit: ${commitish}"
}

#######################################
# @description Return the top-level directory of a Git repository.
# @arg $1 string [default: .] Repository path
# @stdout Absolute path to the repository root
#######################################
function dybatpho::git_root {
  local repo_path
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  __dybatpho_git "${repo_path}" rev-parse --show-toplevel
}

#######################################
# @description Print the absolute path of the Git directory a repository
#   shares between its worktrees.
#   In the main checkout this is its own `.git`; inside a linked worktree it is
#   still the main checkout's `.git`, not the worktree's private directory under
#   `.git/worktrees/`, which is what a script needs to find the main checkout,
#   its hooks, or its shared configuration from anywhere.
# @example
#   local common main_checkout
#   common="$(dybatpho::git_common_dir ".")"
#   main_checkout="$(dybatpho::path_dirname "${common}")"
#
# @arg $1 string [default: .] Repository path
# @stdout Absolute path of the common Git directory
# @exitcode 1 Stop the script when the path is not inside a Git worktree
# @tip For a worktree of a bare repository the common directory is the bare
#   repository itself, so its parent is not a checkout there
#######################################
function dybatpho::git_common_dir {
  local repo_path common_dir
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  common_dir="$(__dybatpho_git "${repo_path}" rev-parse --git-common-dir)"
  # Git answers relative to the directory it ran in when it can, and
  # `--path-format=absolute` needs Git 2.31, so resolve it here instead.
  if [[ "${common_dir}" != /* ]]; then
    common_dir="$(CDPATH='' cd -- "${repo_path/#-/./-}" && CDPATH='' cd -- "${common_dir}" && pwd)"
  fi
  printf '%s\n' "${common_dir}"
}

#######################################
# @description Return success when a local branch exists.
#   Only `refs/heads/<branch>` is consulted, so a tag or a remote-tracking
#   branch of the same name does not count, and nothing is printed.
# @example
#   if ! dybatpho::git_branch_exists "feature/login" "."; then
#     git switch -c "feature/login"
#   fi
#
# @arg $1 string Branch name, without `refs/heads/`
# @arg $2 string [default: .] Repository path
# @exitcode 0 The local branch exists
# @exitcode 1 It does not
# @tip The branch comes first and the repository second, as in
#   `dybatpho::git_has_remote`, so the repository can be left out
#######################################
function dybatpho::git_branch_exists {
  local branch_name repo_path
  dybatpho::expect_args branch_name -- "$@"
  repo_path="${2:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  [[ -n "${branch_name}" ]] || return 1
  __dybatpho_git "${repo_path}" show-ref --verify --quiet "refs/heads/${branch_name}"
}

#######################################
# @description Return the current branch name, or a short SHA in detached HEAD state.
# @arg $1 string [default: .] Repository path
# @stdout Current branch name or short SHA
#######################################
function dybatpho::git_branch {
  local repo_path branch_name
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  branch_name="$(__dybatpho_git "${repo_path}" symbolic-ref --quiet --short HEAD 2> /dev/null || true)"
  if [[ -n "${branch_name}" ]]; then
    printf '%s\n' "${branch_name}"
  else
    __dybatpho_git "${repo_path}" rev-parse --short HEAD
  fi
}

#######################################
# @description Return the default branch of a Git repository.
# @arg $1 string [default: .] Repository path
# @stdout Default branch name
# @tip Prefers `origin/HEAD`, then local `main`/`master`, then current branch
#######################################
function dybatpho::git_default_branch {
  local repo_path remote_head
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  remote_head="$(__dybatpho_git "${repo_path}" symbolic-ref -q --short refs/remotes/origin/HEAD 2> /dev/null || true)"
  if [[ -n "${remote_head}" ]]; then
    printf '%s\n' "${remote_head#origin/}"
    return 0
  fi
  if __dybatpho_git "${repo_path}" show-ref --verify --quiet refs/heads/main; then
    printf 'main\n'
    return 0
  fi
  if __dybatpho_git "${repo_path}" show-ref --verify --quiet refs/heads/master; then
    printf 'master\n'
    return 0
  fi
  local configured_default
  configured_default="$(__dybatpho_git "${repo_path}" config --get init.defaultBranch 2> /dev/null || true)"
  if [[ -n "${configured_default}" ]]; then
    printf '%s\n' "${configured_default}"
    return 0
  fi
  dybatpho::git_branch "${repo_path}"
}

#######################################
# @description Return the full SHA of a commit.
# @arg $1 string [default: .] Repository path
# @arg $2 string [default: ${HEAD}] Commit-ish
# @stdout Full commit SHA
#######################################
function dybatpho::git_commit_hash {
  local repo_path
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  __dybatpho_git_resolve_commit "${repo_path}" "${2:-HEAD}"
}

#######################################
# @description Return the short SHA of a commit.
# @arg $1 string [default: .] Repository path
# @arg $2 string [default: ${HEAD}] Commit-ish
# @stdout Short commit SHA (7 chars)
#######################################
function dybatpho::git_commit_short_hash {
  local repo_path resolved
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  resolved="$(__dybatpho_git_resolve_commit "${repo_path}" "${2:-HEAD}")" || return $?
  __dybatpho_git "${repo_path}" rev-parse --short=7 "${resolved}"
}

#######################################
# @description Return the subject line of a commit message.
# @arg $1 string [default: .] Repository path
# @arg $2 string [default: ${HEAD}] Commit-ish
# @stdout Commit subject line
#######################################
function dybatpho::git_commit_subject {
  local repo_path resolved
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  resolved="$(__dybatpho_git_resolve_commit "${repo_path}" "${2:-HEAD}")" || return $?
  __dybatpho_git "${repo_path}" log -1 --format=%s "${resolved}"
}

#######################################
# @description Return the author name of a commit.
# @arg $1 string [default: .] Repository path
# @arg $2 string [default: ${HEAD}] Commit-ish
# @stdout Commit author name
#######################################
function dybatpho::git_commit_author {
  local repo_path resolved
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  resolved="$(__dybatpho_git_resolve_commit "${repo_path}" "${2:-HEAD}")" || return $?
  __dybatpho_git "${repo_path}" log -1 --format=%aN "${resolved}"
}

#######################################
# @description Return success when a commit exists.
# @arg $1 string [default: .] Repository path
# @arg $2 string [default: ${HEAD}] Commit-ish to verify
# @exitcode 0 Commit exists
# @exitcode 1 Commit does not exist
#######################################
function dybatpho::git_has_commit {
  local repo_path
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  # Never read as an option: see `__dybatpho_git_resolve_commit`.
  [[ "${2:-HEAD}" != -* ]] || return 1
  __dybatpho_git "${repo_path}" rev-parse --verify --quiet "${2:-HEAD}^{commit}" &> /dev/null
}

#######################################
# @description List commits reachable from a head ref but not from a base ref.
# @arg $1 string Repository path
# @arg $2 string Base ref (excluded)
# @arg $3 string [default: ${HEAD}] Head ref
# @stdout One full SHA per line, oldest first
#######################################
function dybatpho::git_commits_between {
  local repo_path base_ref
  dybatpho::expect_args repo_path base_ref -- "$@"
  local head_ref="${3:-HEAD}"
  __dybatpho_git_expect_repo "${repo_path}"
  __dybatpho_git_resolve_commit "${repo_path}" "${base_ref}" > /dev/null
  __dybatpho_git_resolve_commit "${repo_path}" "${head_ref}" > /dev/null
  __dybatpho_git "${repo_path}" rev-list --reverse "${base_ref}..${head_ref}"
}

#######################################
# @description Count commits in a range.
# @example
#   ahead="$(dybatpho::git_commit_count --soft . main "feature/${id}")" || dybatpho::info "No such branch yet"
# @arg $1 string? `--soft` to answer `0` and status 1 for a ref that does not resolve, instead of stopping
# @arg $2 string Repository path
# @arg $3 string Base ref (excluded)
# @arg $4 string [default: ${HEAD}] Head ref
# @stdout Number of commits
# @exitcode 1 With `--soft`, a ref does not resolve to a commit; `0` is printed
#######################################
function dybatpho::git_commit_count {
  local soft=false
  if [[ "${1-}" == "--soft" ]]; then
    soft=true
    shift
  fi
  local repo_path base_ref
  dybatpho::expect_args repo_path base_ref -- "$@"
  local head_ref="${3:-HEAD}"
  __dybatpho_git_expect_repo "${repo_path}"
  if [[ "${soft}" == true ]]; then
    local ref
    for ref in "${base_ref}" "${head_ref}"; do
      [[ "${ref}" == -* ]] \
        || ! __dybatpho_git "${repo_path}" rev-parse --verify --quiet "${ref}^{commit}" &> /dev/null \
        || continue
      printf '0\n'
      return 1
    done
  else
    # Checked once: `--soft` already verified both refs above.
    __dybatpho_git_resolve_commit "${repo_path}" "${base_ref}" > /dev/null
    __dybatpho_git_resolve_commit "${repo_path}" "${head_ref}" > /dev/null
  fi
  __dybatpho_git "${repo_path}" rev-list --count "${base_ref}..${head_ref}"
}

#######################################
# @description Return success when the worktree has no tracked or untracked changes.
# @arg $1 string [default: .] Repository path
# @exitcode 0 Worktree is clean
# @exitcode 1 Worktree has changes
#######################################
function dybatpho::git_is_clean {
  local repo_path status_output
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  status_output="$(__dybatpho_git "${repo_path}" status --porcelain --untracked-files=normal)"
  [[ -z "${status_output}" ]]
}

#######################################
# @description Return the URL for a Git remote.
# @arg $1 string [default: origin] Remote name
# @arg $2 string [default: .] Repository path
# @stdout Remote URL
#######################################
function dybatpho::git_remote_url {
  local remote_name="${1:-origin}"
  local repo_path
  repo_path="${2:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  # No remote name starts with `-`; never read as an option.
  [[ "${remote_name}" != -* ]] || return 1
  __dybatpho_git "${repo_path}" remote get-url "${remote_name}"
}

#######################################
# @description Return success when a named remote exists.
# @arg $1 string [default: origin] Remote name
# @arg $2 string [default: .] Repository path
# @exitcode 0 Remote exists
# @exitcode 1 Remote does not exist
#######################################
function dybatpho::git_has_remote {
  local remote_name="${1:-origin}"
  local repo_path
  repo_path="${2:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  # No remote name starts with `-`; never read as an option.
  [[ "${remote_name}" != -* ]] || return 1
  __dybatpho_git "${repo_path}" remote get-url "${remote_name}" &> /dev/null
}

#######################################
# @description List changed files relative to a base ref, including untracked.
# @arg $1 string [default: .] Repository path
# @arg $2 string [default: ${HEAD}] Base ref
# @stdout One changed file path per line, sorted byte-wise and deduplicated,
#   so the order does not depend on the caller's locale; every name is printed
#   as it is on disk, though one holding a newline spans two lines
# @exitcode 1 Stop the script when the base names no commit, or a Git command fails
#######################################
function dybatpho::git_changed_files {
  local repo_path base_ref tracked untracked
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  base_ref="${2:-HEAD}"
  # Paths come back as they are spelt on disk: by default Git C-quotes a name
  # holding a non-ASCII byte, a control character, `"` or `\`, such as
  # `"caf\303\251.txt"`, which names no file, and `core.quotePath=false` covers
  # only the first. A NUL-terminated list is never quoted; `pipefail` lets a
  # failing Git command fail the pipeline rather than hide behind `tr`.
  # Each half is collected on its own and checked: piped together, a failing
  # `diff` was hidden behind the `ls-files` that ran after it, and a base that
  # named nothing produced a short list rather than an error.
  if [[ "${base_ref}" == HEAD ]] \
    && ! __dybatpho_git "${repo_path}" rev-parse --verify --quiet HEAD &> /dev/null; then
    # Before the first commit there is no HEAD to compare with, so every file
    # in the index is new: the staged list plus anything changed since.
    # shellcheck disable=SC2015 # the `die` is meant to run when either `git diff` fails
    tracked="$(
      set -o pipefail
      __dybatpho_git "${repo_path}" diff --cached --name-only -z -- | tr '\0' '\n'
    )" \
      && tracked+=$'\n'"$(
        set -o pipefail
        __dybatpho_git "${repo_path}" diff --name-only -z -- | tr '\0' '\n'
      )" \
      || dybatpho::die "${FUNCNAME[0]}: git diff failed in ${repo_path}"
  else
    __dybatpho_git_resolve_commit "${repo_path}" "${base_ref}" > /dev/null
    tracked="$(
      set -o pipefail
      __dybatpho_git "${repo_path}" diff --name-only -z "${base_ref}" -- | tr '\0' '\n'
    )" \
      || dybatpho::die "${FUNCNAME[0]}: git diff failed in ${repo_path}"
  fi
  # `diff` names paths from the top of the repository wherever it runs, while
  # `ls-files` names them from, and limits them to, the directory it runs in.
  untracked="$(
    set -o pipefail
    __dybatpho_git "${repo_path}" ls-files --others --exclude-standard \
      --full-name -z -- ':/' | tr '\0' '\n'
  )" \
    || dybatpho::die "${FUNCNAME[0]}: git ls-files failed in ${repo_path}"
  printf '%s\n%s\n' "${tracked}" "${untracked}" | awk 'NF' | LC_ALL=C sort -u
}

#######################################
# @description Print the highest version tag in a repository.
#   Tags are ordered the way versions compare, not the way strings do, so `v10`
#   sorts above `v9` and the newest release is the first line.
# @example
#   if previous="$(dybatpho::git_latest_tag "." "v*")"; then
#     dybatpho::info "Releasing on top of ${previous}"
#   fi
#
# @arg $1 string [default: .] Repository path
# @arg $2 string? Tag glob to match, default is every tag
# @stdout The highest matching tag
# @exitcode 0 A matching tag exists
# @exitcode 1 The repository has no matching tag
#######################################
function dybatpho::git_latest_tag {
  local repo_path pattern tag
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  pattern="${2:-*}"
  # No tag name starts with `-`, and `git tag` would read such a pattern as an option.
  [[ "${pattern}" != -* ]] || return 1
  local git_tags
  # Without a `versionsort.suffix`, `v:refname` ranks `v1.0.0-rc.1` above
  # `v1.0.0`; with `-` as one, a pre-release sorts below its release.
  git_tags=$(__dybatpho_git "${repo_path}" -c versionsort.suffix=- tag --list "${pattern}" --sort=-v:refname)
  tag="${git_tags%%$'\n'*}"
  [[ -n "${tag}" ]] || return 1
  printf '%s\n' "${tag}"
}

#######################################
# @description List tags that contain a commit.
# @arg $1 string [default: .] Repository path
# @arg $2 string [default: ${HEAD}] Commit-ish
# @stdout One tag per line, sorted byte-wise so the order does not depend on the caller's locale
#######################################
function dybatpho::git_tags_containing {
  local repo_path resolved
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  resolved="$(__dybatpho_git_resolve_commit "${repo_path}" "${2:-HEAD}")" || return $?
  # Byte order, as `dybatpho::git_changed_files` uses: a locale-aware `sort`
  # put the same tags in a different order on macOS and on glibc.
  __dybatpho_git "${repo_path}" tag --contains "${resolved}" | LC_ALL=C sort
}

#######################################
# @description Return success when one commit is reachable from another.
#   A release script asks this before acting: whether a tag is on the branch it
#   is about to release, or whether a fix has already landed on the branch a
#   backport is aimed at.
# @example
#   if dybatpho::git_is_ancestor "." "v1.2.0" "HEAD"; then
#     dybatpho::info "v1.2.0 is already on this branch"
#   fi
#
# @arg $1 string Repository path
# @arg $2 string The commit-ish that may be the ancestor
# @arg $3 string The commit-ish that may descend from it
# @exitcode 0 The first commit is an ancestor of the second, or they are the same commit
# @exitcode 1 It is not, or either commit-ish cannot be resolved
# @tip A commit counts as its own ancestor, which is what `git merge-base` reports
#   and what makes "has this landed yet" answer yes for the commit itself
#######################################
function dybatpho::git_is_ancestor {
  local repo_path ancestor descendant resolved_ancestor resolved_descendant
  dybatpho::expect_args repo_path ancestor descendant -- "$@"
  __dybatpho_git_expect_repo "${repo_path}"
  resolved_ancestor="$(__dybatpho_git_resolve_commit "${repo_path}" "${ancestor}")" || return $?
  resolved_descendant="$(__dybatpho_git_resolve_commit "${repo_path}" "${descendant}")" || return $?
  __dybatpho_git "${repo_path}" merge-base --is-ancestor \
    "${resolved_ancestor}" "${resolved_descendant}"
}

#######################################
# @description Print the upstream a branch tracks.
#   A script asks this before it compares with, pulls from, or pushes to the
#   remote branch, and the answer is the short name Git shows, such as
#   `origin/main`.
# @example
#   if upstream="$(dybatpho::git_upstream "." main)"; then
#     dybatpho::info "main tracks ${upstream}"
#   fi
#
# @arg $1 string [default: .] Repository path
# @arg $2 string? Branch name, default is the current branch
# @stdout Short name of the upstream ref
# @exitcode 0 The branch has an upstream
# @exitcode 1 It has none, the branch does not exist, or HEAD is detached
#######################################
function dybatpho::git_upstream {
  local repo_path branch_name
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  branch_name="${2-}"
  # No branch name starts with `-`; never read as an option.
  [[ "${branch_name}" != -* ]] || return 1
  __dybatpho_git "${repo_path}" rev-parse --abbrev-ref --symbolic-full-name \
    "${branch_name}@{upstream}" 2> /dev/null || return 1
}

#######################################
# @description Count the commits a ref is ahead of and behind another.
#   With no base the branch is compared with its upstream, which is the
#   "2 ahead, 1 behind" a prompt or a pre-push check wants.
# @example
#   local counts ahead behind
#   counts="$(dybatpho::git_ahead_behind ".")"
#   read -r ahead behind <<< "${counts}"
#
# @arg $1 string [default: .] Repository path
# @arg $2 string? Base ref, default is the upstream of the head ref
# @arg $3 string [default: ${HEAD}] Head ref
# @stdout `<ahead> <behind>` on one line: commits only on the head ref, then
#   commits only on the base ref
# @exitcode 0 Both refs resolved
# @exitcode 1 There is no base ref and the head has no upstream, or a ref is unknown
#######################################
function dybatpho::git_ahead_behind {
  local repo_path base_ref head_ref counts
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  base_ref="${2-}"
  head_ref="${3:-HEAD}"
  if [[ -z "${base_ref}" ]]; then
    local head_branch=""
    [[ "${head_ref}" == "HEAD" ]] || head_branch="${head_ref}"
    base_ref="$(dybatpho::git_upstream "${repo_path}" "${head_branch}")" \
      || dybatpho::die "No upstream configured for ${head_ref}"
  fi
  __dybatpho_git_resolve_commit "${repo_path}" "${base_ref}" > /dev/null
  __dybatpho_git_resolve_commit "${repo_path}" "${head_ref}" > /dev/null
  counts="$(__dybatpho_git "${repo_path}" rev-list --left-right --count "${head_ref}...${base_ref}")"
  printf '%s %s\n' "${counts%%[[:space:]]*}" "${counts##*[[:space:]]}"
}

#######################################
# @description Name the operation a repository is in the middle of.
#   A script that is about to commit, switch branch, or rebase checks this
#   first, so it does not act on a tree that is half way through a merge.
#   The markers are found through `git rev-parse --git-path`, so the answer is
#   right inside a linked worktree, whose state lives apart from the main one.
# @example
#   local state
#   state="$(dybatpho::git_state ".")"
#   [[ "${state}" == "none" ]] || dybatpho::die "Finish the ${state} first"
#
# @arg $1 string [default: .] Repository path
# @stdout One of `rebase`, `am`, `merge`, `cherry-pick`, `revert`, `bisect`, or `none`
# @tip A rebase is reported ahead of the cherry-pick it performs underneath,
#   because the rebase is what has to be continued or aborted
#######################################
function dybatpho::git_state {
  local repo_path
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  local -a names=(rebase-merge rebase-apply MERGE_HEAD CHERRY_PICK_HEAD REVERT_HEAD BISECT_LOG)
  local -a git_args=(rev-parse)
  local name
  for name in "${names[@]}"; do
    git_args+=(--git-path "${name}")
  done
  # Keyed by the marker's name, with `-` spelled `_` so the subscript does
  # not read as arithmetic.
  local -A marker=()
  local index=0 marker_path marker_paths
  marker_paths="$(__dybatpho_git "${repo_path}" "${git_args[@]}")"
  while IFS= read -r marker_path; do
    # `--git-path` answers relative to the directory Git ran in.
    [[ "${marker_path}" == /* ]] || marker_path="${repo_path}/${marker_path}"
    marker["${names[index]//-/_}"]="${marker_path}"
    index=$((index + 1))
  done <<< "${marker_paths}"

  if [[ -d "${marker[rebase_merge]}" ]]; then
    printf 'rebase\n'
  elif [[ -d "${marker[rebase_apply]}" ]]; then
    if [[ -e "${marker[rebase_apply]}/applying" ]]; then
      printf 'am\n'
    else
      printf 'rebase\n'
    fi
  elif [[ -e "${marker[MERGE_HEAD]}" ]]; then
    printf 'merge\n'
  elif [[ -e "${marker[CHERRY_PICK_HEAD]}" ]]; then
    printf 'cherry-pick\n'
  elif [[ -e "${marker[REVERT_HEAD]}" ]]; then
    printf 'revert\n'
  elif [[ -e "${marker[BISECT_LOG]}" ]]; then
    printf 'bisect\n'
  else
    printf 'none\n'
  fi
}

#######################################
# @description Return success when a repository is a shallow clone.
#   History questions such as a commit count or the latest tag give a
#   truncated answer in a shallow clone, which is what CI checkouts usually are.
# @example
#   if dybatpho::git_is_shallow "."; then
#     git fetch --unshallow
#   fi
#
# @arg $1 string [default: .] Repository path
# @exitcode 0 The repository is shallow
# @exitcode 1 It has its full history
#######################################
function dybatpho::git_is_shallow {
  local repo_path answer
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  answer="$(__dybatpho_git "${repo_path}" rev-parse --is-shallow-repository)"
  [[ "${answer}" == "true" ]]
}

#######################################
# @description Count the entries on the stash.
# @example
#   local stashed
#   stashed="$(dybatpho::git_stash_count ".")"
#   ((stashed == 0)) || dybatpho::warn "${stashed} stash entries left behind"
#
# @arg $1 string [default: .] Repository path
# @stdout Number of stash entries, `0` when there is no stash
#######################################
function dybatpho::git_stash_count {
  local repo_path
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  if ! __dybatpho_git "${repo_path}" rev-parse --verify --quiet refs/stash &> /dev/null; then
    printf '0\n'
    return 0
  fi
  __dybatpho_git "${repo_path}" rev-list --walk-reflogs --count refs/stash
}

#######################################
# @description List the worktrees of a repository with the branch each has checked out.
#   The main worktree comes first, then every linked one, in the order
#   `git worktree list` reports them.
# @example
#   local path branch
#   while IFS=$'\t' read -r path branch; do
#     dybatpho::print "${branch} -> ${path}"
#   done <<< "$(dybatpho::git_worktree_list ".")"
#
# @arg $1 string [default: .] Repository path
# @stdout One `<path>\t<branch>` line per worktree. The branch is its short
#   name, `(detached)` when HEAD is detached, or `(bare)` for a bare repository
# @tip The fields are separated by a tab so that a path with spaces reads back
#   whole with `IFS=$'\t' read -r`
#######################################
function dybatpho::git_worktree_list {
  local repo_path
  repo_path="${1:-.}"
  __dybatpho_git_expect_repo "${repo_path}"
  local listing
  listing="$(__dybatpho_git "${repo_path}" worktree list --porcelain)"
  local line worktree_path="" worktree_branch=""
  while IFS= read -r line || [[ -n "${line}" ]]; do
    case "${line}" in
      "worktree "*)
        worktree_path="${line#worktree }"
        worktree_branch=""
        ;;
      "branch "*) worktree_branch="${line#branch refs/heads/}" ;;
      detached) worktree_branch="(detached)" ;;
      bare) worktree_branch="(bare)" ;;
      "")
        [[ -z "${worktree_path}" ]] \
          || printf '%s\t%s\n' "${worktree_path}" "${worktree_branch}"
        worktree_path=""
        ;;
      *) ;; # kcov(skip) the HEAD, locked and prunable lines carry nothing listed here
    esac
  done <<< "${listing}"
  [[ -z "${worktree_path}" ]] \
    || printf '%s\t%s\n' "${worktree_path}" "${worktree_branch}"
}
