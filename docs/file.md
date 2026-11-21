# file.sh

Utilities for file handling

> 🧭 Source: [src/file.sh](../src/file.sh)
>
> Jump to: [Overview](#overview) · [See also](#see-also) · [Tips](#tips) · [Reference](#reference)

<a id="overview"></a>

## ✨ Overview

This module contains helpers for previewing files, splitting, joining,
normalizing, comparing, and rewriting paths, creating temporary files
or directories that are cleaned up automatically on shell exit, and
reading or rewriting the contents of a file.

Every helper that changes a file writes through a staging file in the
destination directory and renames it into place, so a reader never observes
a half-written file and an interrupted run leaves the original intact. The
destination's mode is carried over, and its owner too when the process has
the privilege to set it. These helpers honor `DYBATPHO_DRY_RUN`.

### 🌍 Environment

| Variable | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| **`DYBATPHO_FILE_FOLLOW_SYMLINKS`** | string | no | `true` | When true-like, helpers that rewrite a file write through a symlink instead of replacing it |

### 🚀 Highlights

- [`dybatpho::show_file`](#dybatphoshow_file) — Show the contents of a file with line numbers.
- [`dybatpho::path_dirname`](#dybatphopath_dirname) — Return the directory component of a path.
- [`dybatpho::path_basename`](#dybatphopath_basename) — Return the basename component of a path.
- [`dybatpho::path_extname`](#dybatphopath_extname) — Return the final extension of a path, including the leading dot.
- [`dybatpho::path_stem`](#dybatphopath_stem) — Return the basename of a path without its final extension.
- [`dybatpho::path_join`](#dybatphopath_join) — Join path segments with single `/` separators.
- [`dybatpho::path_normalize`](#dybatphopath_normalize) — Normalize a path by collapsing repeated separators and resolving `.` and `..` textually.
- [`dybatpho::path_is_abs`](#dybatphopath_is_abs) — Return success when a path is absolute.
- [`dybatpho::path_has_ext`](#dybatphopath_has_ext) — Return success when a path has any extension or a matching exact extension.
- [`dybatpho::path_change_ext`](#dybatphopath_change_ext) — Return a path with its final extension replaced.
- [`dybatpho::path_resolve`](#dybatphopath_resolve) — Resolve a path to the physical, absolute path the kernel would reach: every symbolic link along the way is followed, and `..` is applied after the link before it, not folded away as text. This is the path to judge when a decision depends on where a path really leads.
- [`dybatpho::path_is_inside`](#dybatphopath_is_inside) — Tell whether a path really lies inside a directory: both are resolved with `dybatpho::path_resolve` and compared on a separator boundary, so neither a symbolic link out of the root, nor `..`, nor a sibling named like `root-evil` passes. A path that does not exist yet is judged by where it would be created.
- [`dybatpho::path_relative`](#dybatphopath_relative) — Return the relative path from a base path to a target path.
- [`dybatpho::create_temp`](#dybatphocreate_temp) — Create a temporary file or directory and register it for cleanup on shell exit.
- [`dybatpho::file_write_atomic`](#dybatphofile_write_atomic) — Write standard input to a file through a staging file, so that readers see either the previous contents or the complete new contents.
- [`dybatpho::file_write_if_changed`](#dybatphofile_write_if_changed) — Write standard input to a file only when it differs from what the file holds, the way `dybatpho::file_write_atomic` writes. An unchanged file is not touched, so it keeps its modification time and nothing watching it fires, and the caller learns whether anything changed.
- [`dybatpho::file_replace`](#dybatphofile_replace) — Substitute every match of a pattern in a file, in place.
- [`dybatpho::file_ensure_line`](#dybatphofile_ensure_line) — Append a line to a file unless the exact line is already there. Running it again changes nothing, which makes it safe for scripts that maintain a dotfile across repeated runs.
- [`dybatpho::file_remove_line`](#dybatphofile_remove_line) — Remove every occurrence of an exact line from a file. A file that never contained the line, or that does not exist, is left as is and reported as success: the line is absent either way.
- [`dybatpho::file_hash`](#dybatphofile_hash) — Print the checksum of a file.
- [`dybatpho::file_hashes`](#dybatphofile_hashes) — Hash several files with one checksum process instead of one per file, setting each file's checksum in an associative array keyed by the name as given. Each checksum is the one `dybatpho::file_hash` gives.
- [`dybatpho::file_size`](#dybatphofile_size) — Print the size of a file in bytes.
- [`dybatpho::file_age_seconds`](#dybatphofile_age_seconds) — Print how many seconds have passed since a file was last modified.
- [`dybatpho::file_backup`](#dybatphofile_backup) — Copy a file next to itself under a timestamped name and print the copy's path, so that a caller can undo a change it is about to make.
- [`dybatpho::find_up`](#dybatphofind_up) — Search a directory and each of its parents for an entry, and print the first one found. This is how a tool locates the root of the project it was invoked inside, from wherever the caller happened to be.
- [`dybatpho::ensure_dir`](#dybatphoensure_dir) — Create a directory and every missing parent, then print its path. Running it again on an existing directory changes nothing, which lets a script call it before every write instead of guarding each one.
- [`dybatpho::xdg_config_dir`](#dybatphoxdg_config_dir) — Print the directory a program's configuration belongs in.
- [`dybatpho::xdg_cache_dir`](#dybatphoxdg_cache_dir) — Print the directory a program's cache belongs in.
- [`dybatpho::xdg_data_dir`](#dybatphoxdg_data_dir) — Print the directory a program's data belongs in.
- [`dybatpho::xdg_state_dir`](#dybatphoxdg_state_dir) — Print the directory a program's state belongs in. State is what a program wants back on the next run but should not be backed up, such as logs and history, which is what separates it from data.
- [`dybatpho::xdg_runtime_dir`](#dybatphoxdg_runtime_dir) — Print the directory a program's runtime files belong in: its sockets, named pipes, lock files and markers that must not outlive the login session. Unlike the other XDG directories, the specification gives this one no default below HOME, so with `XDG_RUNTIME_DIR` unset or relative the function fails rather than guess, unless the caller names a fallback.
- [`dybatpho::file_mtime`](#dybatphofile_mtime) — Print when a file was last modified, as a Unix timestamp.
- [`dybatpho::dir_hash`](#dybatphodir_hash) — Fingerprint a directory tree: one checksum that changes when an entry is added, removed or renamed, when a file's content changes, or when a link points elsewhere. Every entry is recorded as its kind, its path and what identifies its content -- a file's checksum, a link's target -- in bytewise path order, NUL-separated so a name holding a newline cannot pass for two, and the record is hashed. Modification times and permissions are left out.
- [`dybatpho::dir_size`](#dybatphodir_size) — Print the total size of the regular files in a directory tree. The result is the sum of the files' sizes rather than the disk space they occupy, so it matches `dybatpho::file_size` instead of `du`, whose block accounting and flags differ between platforms.
- [`dybatpho::file_is_binary`](#dybatphofile_is_binary) — Return success when a file looks like binary rather than text. A NUL byte in the first block is the signal `grep` and `git` use, and it is what makes a file unsafe to pass through line-oriented tools.
- [`dybatpho::create_temp_dir`](#dybatphocreate_temp_dir) — Create a temporary directory and register it for cleanup on shell exit. This is `dybatpho::create_temp` with the argument that asks for a directory already supplied, because passing `/` as an extension reads like a mistake.

<a id="see-also"></a>

## 🔗 See also

- [example/file_ops.sh](../example/file_ops.sh)

<a id="tips"></a>

## 💡 Tips

**[`dybatpho::show_file`](#dybatphoshow_file)**

- Uses `bat` when available for richer output, otherwise falls back to `cat -n`

**[`dybatpho::path_resolve`](#dybatphopath_resolve)**

- Plain `readlink` is used one link at a time, so it works where `realpath` and `readlink -f` are missing

**[`dybatpho::create_temp`](#dybatphocreate_temp)**

- Pass `/` or an empty extension to create a directory instead of a file
- The created path is automatically registered for cleanup on script exit

**[`dybatpho::file_write_atomic`](#dybatphofile_write_atomic)**

- The destination keeps its mode, and its owner when the process may set it

**[`dybatpho::file_replace`](#dybatphofile_replace)**

- This avoids `sed -i`, whose argument differs between GNU and BSD, by rewriting through a staging file instead

**[`dybatpho::file_ensure_line`](#dybatphofile_ensure_line)**

- The comparison is an exact whole-line match, not a substring or pattern

**[`dybatpho::file_remove_line`](#dybatphofile_remove_line)**

- The comparison is an exact whole-line match, not a substring or pattern

**[`dybatpho::file_hash`](#dybatphofile_hash)**

- Falls back from the GNU `*sum` tools to `shasum`/`md5` and then `openssl`

**[`dybatpho::file_backup`](#dybatphofile_backup)**

- A second backup in the same second gets a numeric suffix, so an existing backup is never overwritten

**[`dybatpho::find_up`](#dybatphofind_up)**

- Matches files and directories alike, so `.git` is found in a worktree, where it is a file, as well as in a normal clone

**[`dybatpho::ensure_dir`](#dybatphoensure_dir)**

- A mode is applied whether the directory was just created or already existed, so the result does not depend on whether the script ran before

**[`dybatpho::xdg_config_dir`](#dybatphoxdg_config_dir)**

- These helpers only build a path; pair them with `dybatpho::ensure_dir` when the directory has to exist

**[`dybatpho::xdg_runtime_dir`](#dybatphoxdg_runtime_dir)**

- It returns instead of stopping the script, so the failure survives a command substitution; check the status, as the first example does

**[`dybatpho::file_mtime`](#dybatphofile_mtime)**

- `dybatpho::file_age_seconds` answers the same question relative to now

**[`dybatpho::dir_hash`](#dybatphodir_hash)**

- Symbolic links are recorded, never followed, so a link to a file outside the tree changes the checksum only when it is pointed elsewhere

**[`dybatpho::dir_size`](#dybatphodir_size)**

- Symbolic links are not counted at all, the way `du` treats them, so a link to a file inside the same tree cannot count its target twice; only a link given as the directory itself is followed

**[`dybatpho::file_is_binary`](#dybatphofile_is_binary)**

- Check this before a text rewrite, which would otherwise mangle a binary

**[`dybatpho::create_temp_dir`](#dybatphocreate_temp_dir)**

- The directory is removed with its contents when the shell exits

<a id="reference"></a>

## 📚 Reference

### `dybatpho::show_file`

Show the contents of a file with line numbers.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | File path |

**📤 Output on stderr**

- File contents

---

### `dybatpho::path_dirname`

Return the directory component of a path.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Path to inspect |

**📤 Output on stdout**

- Directory component of the path

---

### `dybatpho::path_basename`

Return the basename component of a path.

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | yes |  | Path to inspect |
| `$2` | string | no |  | Suffix to strip from the basename |

**📤 Output on stdout**

- Basename component of the path

---

### `dybatpho::path_extname`

Return the final extension of a path, including the leading dot.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Path to inspect |

**📤 Output on stdout**

- Final extension of the basename, or empty when none exists

---

### `dybatpho::path_stem`

Return the basename of a path without its final extension.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Path to inspect |

**📤 Output on stdout**

- Basename without the final extension

---

### `dybatpho::path_join`

Join path segments with single `/` separators.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$@` | string | Path segments to join |

**📤 Output on stdout**

- Joined path

---

### `dybatpho::path_normalize`

Normalize a path by collapsing repeated separators and resolving `.` and `..` textually.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Path to normalize |

**📤 Output on stdout**

- Normalized path

---

### `dybatpho::path_is_abs`

Return success when a path is absolute.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Path to inspect |

**🚦 Exit codes**

- `0`: The path is absolute
- `1`: The path is relative

---

### `dybatpho::path_has_ext`

Return success when a path has any extension or a matching exact extension.

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | yes |  | Path to inspect |
| `$2` | string | no |  | Extension to compare against |

**🚦 Exit codes**

- `0`: The path has an extension or matches the requested one
- `1`: The path does not have an extension or does not match the requested one

---

### `dybatpho::path_change_ext`

Return a path with its final extension replaced.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Path to rewrite |
| `$2` | string | New extension, with or without leading dot, or empty to remove the extension |

**📤 Output on stdout**

- Path with updated extension

---

### `dybatpho::path_resolve`

Resolve a path to the physical, absolute path the kernel would
reach: every symbolic link along the way is followed, and `..` is applied
after the link before it, not folded away as text. This is the path to
judge when a decision depends on where a path really leads.

**🧪 Example**

```bash
local real
dybatpho::path_resolve real "${HOME}/.config/app" || dybatpho::die "No such path"

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | `--missing-ok` to resolve a path whose last parts do not exist yet |
| `$2` | string | yes |  | Name of the variable receiving the resolved path |
| `$3` | string | yes |  | Path, relative to the physical working directory unless absolute |

**🧩 Variable sets**

- **`The`** (named): variable

**📝 Notes**

- With `--missing-ok`, the parts after the first missing one are joined as text: there is nothing on disk to follow there yet

**🚦 Exit codes**

- `0`: The path was resolved
- `1`: A part of the path does not exist and `--missing-ok` was not given, or the kernel could not resolve it either: more than 40 links, a link that cannot be read or is empty, a file used as a directory

---

### `dybatpho::path_is_inside`

Tell whether a path really lies inside a directory: both are
resolved with `dybatpho::path_resolve` and compared on a separator boundary,
so neither a symbolic link out of the root, nor `..`, nor a sibling named
like `root-evil` passes. A path that does not exist yet is judged by where
it would be created.

> ⚠️ **Warning**
>
> The check and the later use resolve the path separately. The answer only holds while nobody who is not trusted can write inside the root or along the path in between: such a writer can swap a part for a link after the check. Act on the path `dybatpho::path_resolve` returns, not on the text that was checked.

**🧪 Example**

```bash
dybatpho::path_is_inside "${target}" "${workspace}" || dybatpho::die "Refusing to write outside ${workspace}"

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | `--strict` to refuse the root itself |
| `$2` | string | yes |  | Path |
| `$3` | string | yes |  | Root directory |

**🚦 Exit codes**

- `0`: The path is the root, or inside it
- `1`: It is outside, the root does not exist, or the path cannot be resolved (a link loop, a link that cannot be read, a file used as a directory)

---

### `dybatpho::path_relative`

Return the relative path from a base path to a target path.

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Target path |
| `$2` | string | Base path |

**📤 Output on stdout**

- Relative path from base to target

---

### `dybatpho::create_temp`

Create a temporary file or directory and register it for cleanup on shell exit.

**🧪 Examples**

```bash
local TMPFILE
dybatpho::create_temp TMPFILE ".txt"
echo "hello" > "${TMPFILE}"

```

```bash
local TMPDIR_VAR
dybatpho::create_temp TMPDIR_VAR "/"
mkdir -p "${TMPDIR_VAR}/subdir"

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | yes |  | Variable name that receives the created path |
| `$2` | string | yes |  | File extension to append, or `/`/empty to create a directory |
| `$3` | string | no | `temp` | Name prefix |
| `$4` | string | no | `${TMPDIR:-/tmp}` | Parent directory |

**📝 Notes**

- With no explicit parent directory, the path is created under `TMPDIR`, or under the Bats temporary directory when running as a test. Bats re-arms its own `EXIT` trap after each test body, which discards the cleanup trap registered here, so a file left in `TMPDIR` would survive the run; Bats removes its own directory instead.

---

### `dybatpho::file_write_atomic`

Write standard input to a file through a staging file, so that
readers see either the previous contents or the complete new contents.

**🧪 Examples**

```bash
printf 'port = 8080\n' | dybatpho::file_write_atomic "${HOME}/.config/app.ini"

```

```bash
dybatpho::file_write_atomic "./config.json" << 'EOF'
{ "debug": false }
EOF

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | `--mkdir` to create the destination's directory when it is missing |
| `$2` | string | yes |  | Destination file path |

**🌍 Environment variables**

| Variable | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| **`DYBATPHO_DRY_RUN`** | string | yes |  | When true-like, report the write instead of performing it |
| **`DYBATPHO_FILE_FOLLOW_SYMLINKS`** | string | no | `true` | When true-like, write through a symlink rather than replacing it |

**🚦 Exit codes**

- `1`: The destination directory is missing (without `--mkdir`) or the write fails

---

### `dybatpho::file_write_if_changed`

Write standard input to a file only when it differs from what
the file holds, the way `dybatpho::file_write_atomic` writes. An unchanged
file is not touched, so it keeps its modification time and nothing watching
it fires, and the caller learns whether anything changed.

**🧪 Example**

```bash
if render_config | dybatpho::file_write_if_changed --mkdir "${HOME}/.config/app/config.toml"; then
  dybatpho::info "Configuration updated"
fi

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | `--mkdir` to create the destination's directory when it is missing |
| `$2` | string | yes |  | Destination file path |

**🌍 Environment variables**

| Variable | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| **`DYBATPHO_DRY_RUN`** | string | yes |  | When true-like, report the write instead of performing it |
| **`DYBATPHO_FILE_FOLLOW_SYMLINKS`** | string | no | `true` | When true-like, write through a symlink rather than replacing it |

**🚦 Exit codes**

- `0`: The file was written: it was missing or held something else
- `9`: The file already held exactly this content and was left alone
- `1`: Stop script when the directory is missing (without `--mkdir`) or the write fails

---

### `dybatpho::file_replace`

Substitute every match of a pattern in a file, in place.

**🧪 Examples**

```bash
dybatpho::file_replace "./app.conf" "^debug = true$" "debug = false"

```

```bash
dybatpho::file_replace "./Makefile" "v[0-9]\+\.[0-9]\+" "v2.0"

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | File path to rewrite |
| `$2` | string | POSIX basic regular expression to match |
| `$3` | string | Replacement text, where `&` and `\1` refer to the match |

**🌍 Environment variables**

| Variable | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| **`DYBATPHO_DRY_RUN`** | string | yes |  | When true-like, report the rewrite instead of performing it |
| **`DYBATPHO_FILE_FOLLOW_SYMLINKS`** | string | no | `true` | When true-like, write through a symlink rather than replacing it |

**🚦 Exit codes**

- `1`: The file is missing, `sed` fails, or no delimiter can be chosen

---

### `dybatpho::file_ensure_line`

Append a line to a file unless the exact line is already there.
Running it again changes nothing, which makes it safe for scripts that
maintain a dotfile across repeated runs.

**🧪 Example**

```bash
dybatpho::file_ensure_line "${HOME}/.bashrc" 'export EDITOR=nvim'

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | `--mkdir` to create the file's directory when it is missing |
| `$2` | string | yes |  | File path, created when it does not exist |
| `$3` | string | yes |  | Exact line to guarantee |

**🌍 Environment variables**

| Variable | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| **`DYBATPHO_DRY_RUN`** | string | yes |  | When true-like, report the change instead of performing it |
| **`DYBATPHO_FILE_FOLLOW_SYMLINKS`** | string | no | `true` | When true-like, write through a symlink rather than replacing it |

**🚦 Exit codes**

- `1`: The parent directory is missing (without `--mkdir`) or the write fails

---

### `dybatpho::file_remove_line`

Remove every occurrence of an exact line from a file.
A file that never contained the line, or that does not exist, is left as is
and reported as success: the line is absent either way.

**🧪 Example**

```bash
dybatpho::file_remove_line "${HOME}/.bashrc" 'export EDITOR=nvim'

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | File path |
| `$2` | string | Exact line to remove |

**🌍 Environment variables**

| Variable | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| **`DYBATPHO_DRY_RUN`** | string | yes |  | When true-like, report the change instead of performing it |
| **`DYBATPHO_FILE_FOLLOW_SYMLINKS`** | string | no | `true` | When true-like, write through a symlink rather than replacing it |

**🚦 Exit codes**

- `1`: The write fails

---

### `dybatpho::file_hash`

Print the checksum of a file.

**🧪 Example**

```bash
checksum="$(dybatpho::file_hash "./release.tar.gz")"
dybatpho::file_hash "./release.tar.gz" sha512

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | yes |  | File path |
| `$2` | string | no | `sha256` | Algorithm, one of `md5`, `sha1`, `sha256`, or `sha512` |

**📤 Output on stdout**

- Checksum in lowercase hexadecimal, without the file name

**🚦 Exit codes**

- `1`: The file is missing, the algorithm is unknown, or no checksum tool is installed

---

### `dybatpho::file_hashes`

Hash several files with one checksum process instead of one per
file, setting each file's checksum in an associative array keyed by the
name as given. Each checksum is the one `dybatpho::file_hash` gives.

**🧪 Example**

```bash
local -A sums=()
dybatpho::file_hashes sums -- ./dist/*.tar.gz
for name in "${!sums[@]}"; do printf '%s  %s\n' "${sums[${name}]}" "${name}"; done

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Name of the associative array receiving the checksums; it is emptied first |
| `$@` | string | `--algorithm <name>` (`md5`, `sha1`, `sha256` by default, or `sha512`), then `--` and the files |

**🧩 Variable sets**

- **`The`** (named): associative array

**🚦 Exit codes**

- `1`: Stop the script when a file is missing or cannot be read, the algorithm is unknown, or no checksum tool answers

---

### `dybatpho::file_size`

Print the size of a file in bytes.

**🧪 Example**

```bash
bytes="$(dybatpho::file_size "./release.tar.gz")"

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | File path |

**📤 Output on stdout**

- Size in bytes

**🚦 Exit codes**

- `1`: The file is missing

---

### `dybatpho::file_age_seconds`

Print how many seconds have passed since a file was last modified.

**🧪 Example**

```bash
if (($(dybatpho::file_age_seconds "${cache}") > 3600)); then
  dybatpho::info "Cache is stale"
fi

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | File path |

**📤 Output on stdout**

- Age in seconds, or `0` when the modification time is in the future

**🚦 Exit codes**

- `1`: The file is missing or its modification time cannot be read

---

### `dybatpho::file_backup`

Copy a file next to itself under a timestamped name and print
the copy's path, so that a caller can undo a change it is about to make.

**🧪 Example**

```bash
backup="$(dybatpho::file_backup "${HOME}/.bashrc")"
dybatpho::info "Previous version kept at ${backup}"

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | File path to back up |

**🌍 Environment variables**

| Variable | Type | Description |
| --- | --- | --- |
| **`DYBATPHO_DRY_RUN`** | string | When true-like, print the path without copying anything |

**📤 Output on stdout**

- Path of the backup copy

**🚦 Exit codes**

- `1`: The file is missing or the copy fails

---

### `dybatpho::find_up`

Search a directory and each of its parents for an entry, and
print the first one found. This is how a tool locates the root of the
project it was invoked inside, from wherever the caller happened to be.

**🧪 Examples**

```bash
if git_dir="$(dybatpho::find_up ".git")"; then
  root="$(dybatpho::path_dirname "${git_dir}")"
fi

```

```bash
manifest="$(dybatpho::find_up "package.json" "${source_dir}")"

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | yes |  | Entry name to look for in each directory |
| `$2` | string | no |  | Directory to start from, default is the current directory |

**📤 Output on stdout**

- Absolute path of the first matching entry

**🚦 Exit codes**

- `0`: A matching entry was found
- `1`: The filesystem root was reached without a match

---

### `dybatpho::ensure_dir`

Create a directory and every missing parent, then print its
path. Running it again on an existing directory changes nothing, which lets
a script call it before every write instead of guarding each one.

**🧪 Examples**

```bash
cache="$(dybatpho::ensure_dir "${HOME}/.cache/myapp")"
printf 'cached\n' | dybatpho::file_write_atomic "${cache}/last-run"

```

```bash
dybatpho::ensure_dir --quiet "${HOME}/.config/myapp" 700

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | `--quiet` to print nothing |
| `$2` | string | yes |  | Directory path |
| `$3` | string | no |  | Mode applied to the directory, such as `755` |

**🌍 Environment variables**

| Variable | Type | Description |
| --- | --- | --- |
| **`DYBATPHO_DRY_RUN`** | string | When true-like, print the path without creating anything |

**📤 Output on stdout**

- The directory path, unless `--quiet` is given

**🚦 Exit codes**

- `1`: The path exists as something other than a directory, or cannot be created

---

### `dybatpho::xdg_config_dir`

Print the directory a program's configuration belongs in.

**🧪 Example**

```bash
config="$(dybatpho::ensure_dir "$(dybatpho::xdg_config_dir myapp)")"
printf 'theme = dark\n' | dybatpho::file_write_atomic "${config}/settings.ini"

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | Application name appended to the directory |

**🌍 Environment variables**

| Variable | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| **`XDG_CONFIG_HOME`** | string | no | `~/.config` | Base configuration directory |

**📤 Output on stdout**

- The configuration directory

**🚦 Exit codes**

- `1`: Neither `XDG_CONFIG_HOME` nor `HOME` is set

---

### `dybatpho::xdg_cache_dir`

Print the directory a program's cache belongs in.

**🧪 Example**

```bash
cache="$(dybatpho::xdg_cache_dir myapp)"

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | Application name appended to the directory |

**🌍 Environment variables**

| Variable | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| **`XDG_CACHE_HOME`** | string | no | `~/.cache` | Base cache directory |

**📤 Output on stdout**

- The cache directory

**🚦 Exit codes**

- `1`: Neither `XDG_CACHE_HOME` nor `HOME` is set

---

### `dybatpho::xdg_data_dir`

Print the directory a program's data belongs in.

**🧪 Example**

```bash
data="$(dybatpho::xdg_data_dir myapp)"

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | Application name appended to the directory |

**🌍 Environment variables**

| Variable | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| **`XDG_DATA_HOME`** | string | no | `~/.local/share` | Base data directory |

**📤 Output on stdout**

- The data directory

**🚦 Exit codes**

- `1`: Neither `XDG_DATA_HOME` nor `HOME` is set

---

### `dybatpho::xdg_state_dir`

Print the directory a program's state belongs in.
State is what a program wants back on the next run but should not be backed
up, such as logs and history, which is what separates it from data.

**🧪 Example**

```bash
state="$(dybatpho::ensure_dir "$(dybatpho::xdg_state_dir myapp)")"
printf '%s\n' "${run_id}" | dybatpho::file_write_atomic "${state}/last-run"

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | Application name appended to the directory |

**🌍 Environment variables**

| Variable | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| **`XDG_STATE_HOME`** | string | no | `~/.local/state` | Base state directory |

**📤 Output on stdout**

- The state directory

**🚦 Exit codes**

- `1`: Neither `XDG_STATE_HOME` nor `HOME` is set

---

### `dybatpho::xdg_runtime_dir`

Print the directory a program's runtime files belong in: its
sockets, named pipes, lock files and markers that must not outlive the
login session.
Unlike the other XDG directories, the specification gives this one no
default below HOME, so with `XDG_RUNTIME_DIR` unset or relative the
function fails rather than guess, unless the caller names a fallback.

**🧪 Examples**

```bash
local runtime
runtime="$(dybatpho::xdg_runtime_dir myapp)" || exit 1
lock="${runtime}/myapp.lock"

```

```bash
# A per-user directory under /tmp when there is no session to speak of.
marks="$(dybatpho::xdg_runtime_dir myapp "${TMPDIR:-/tmp}/myapp-$(id -u)")"

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | no |  | Application name appended to the directory |
| `$2` | string | no |  | Absolute base directory used when `XDG_RUNTIME_DIR` is unset or relative; the application name is appended to it as well |

**🌍 Environment variables**

| Variable | Type | Description |
| --- | --- | --- |
| **`XDG_RUNTIME_DIR`** | string | Base runtime directory, ignored when relative |

**📤 Output on stdout**

- The runtime directory

**📤 Output on stderr**

- An error naming the cause when there is no directory to print

**🚦 Exit codes**

- `0`: The directory was printed
- `1`: `XDG_RUNTIME_DIR` is unset or relative and no fallback was given, or the fallback is not an absolute path

---

### `dybatpho::file_mtime`

Print when a file was last modified, as a Unix timestamp.

**🧪 Example**

```bash
modified="$(dybatpho::file_mtime "${cache}")"

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | File path |

**📤 Output on stdout**

- Modification time in seconds since the epoch

**🚦 Exit codes**

- `1`: The file is missing or its modification time cannot be read

---

### `dybatpho::dir_hash`

Fingerprint a directory tree: one checksum that changes when an
entry is added, removed or renamed, when a file's content changes, or when
a link points elsewhere. Every entry is recorded as its kind, its path and
what identifies its content -- a file's checksum, a link's target -- in
bytewise path order, NUL-separated so a name holding a newline cannot pass
for two, and the record is hashed. Modification times and permissions are
left out.

**🧪 Example**

```bash
local before after
dybatpho::dir_hash before ./config
apply_changes
dybatpho::dir_hash after ./config
[[ "${before}" == "${after}" ]] || dybatpho::info "The configuration changed"

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | yes |  | Name of the variable receiving the checksum |
| `$2` | string | yes |  | Directory path |
| `$3` | string | no | `sha256` | Algorithm, one of `md5`, `sha1`, `sha256`, or `sha512` |

**🧩 Variable sets**

- **`The`** (named): variable

**📝 Notes**

- The record format is a contract: snapshots made by `dybatpho::backup_create` are verified against it

---

### `dybatpho::dir_size`

Print the total size of the regular files in a directory tree.
The result is the sum of the files' sizes rather than the disk space they
occupy, so it matches `dybatpho::file_size` instead of `du`, whose block
accounting and flags differ between platforms.

**🧪 Example**

```bash
bytes="$(dybatpho::dir_size ./build)"

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | Directory path |

**📤 Output on stdout**

- Total size in bytes, `0` for a directory holding no files

**📤 Output on stderr**

- An error when part of the tree could not be read

**🚦 Exit codes**

- `1`: The directory is missing, or part of it could not be read; the size printed then counts only what could be read

---

### `dybatpho::file_is_binary`

Return success when a file looks like binary rather than text.
A NUL byte in the first block is the signal `grep` and `git` use, and it is
what makes a file unsafe to pass through line-oriented tools.

**🧪 Example**

```bash
if dybatpho::file_is_binary "${path}"; then
  dybatpho::warn "Refusing to rewrite ${path}"
else
  dybatpho::file_replace "${path}" 'old' 'new'
fi

```

**🧾 Arguments**

| Name | Type | Description |
| --- | --- | --- |
| `$1` | string | File path |

**🚦 Exit codes**

- `0`: The file contains a NUL byte in its first block
- `1`: The file looks like text, or is empty; stop the script when it cannot be read

---

### `dybatpho::create_temp_dir`

Create a temporary directory and register it for cleanup on shell exit.
This is `dybatpho::create_temp` with the argument that asks for a directory
already supplied, because passing `/` as an extension reads like a mistake.

**🧪 Example**

```bash
local workdir
dybatpho::create_temp_dir workdir "build"
printf 'artifact\n' > "${workdir}/out"

```

**🧾 Arguments**

| Name | Type | Required | Default | Description |
| --- | --- | --- | --- | --- |
| `$1` | string | yes |  | Variable name that receives the created path |
| `$2` | string | no | `temp` | Name prefix |
| `$3` | string | no | `${TMPDIR:-/tmp}` | Parent directory |

**🧩 Variable sets**

- **`The`** (named): variable, to the created directory
