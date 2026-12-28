setup() {
  load test_helper
  RELEASE_SH="${DYBATPHO_DIR}/scripts/release.sh"
}

# Run the release script as a user would, always as a rehearsal: a refusal is
# what these tests are about, and `--dry-run` keeps a regression from stamping,
# committing or pushing anything if the refusal ever stops happening.
release() {
  env -u DYBATPHO_MODULES -u DYBATPHO_LOADED_MODULES -u GITHUB_TOKEN -u GITLAB_TOKEN \
    "${RELEASE_SH}" --dry-run "$@"
}

@test "release.sh refuses options that cannot all be honoured before doing anything" {
  # `--publish` is the default, and it needs the tag pushed. Finding that out
  # after the tree was stamped, committed and tagged left a half-made release.
  run --separate-stderr release --no-push
  assert_failure
  assert_stderr --partial "--publish needs the tag pushed"
  refute_stderr --partial "Releasing"

  run --separate-stderr release --sign --no-bundle
  assert_failure
  assert_stderr --partial "--sign needs the checksum file"

  run --separate-stderr release --draft --no-publish
  assert_failure
  assert_stderr --partial "--draft needs --publish"

  # Reaching this refusal also proves `--bump minor` parses: its choices were
  # once declared with `|`, which the spec reads as one choice, so every
  # `--bump` value was rejected.
  run --separate-stderr release --version 9.9.9 --bump minor
  assert_failure
  assert_stderr --partial "--version and --bump"
  refute_stderr --partial "Validation error"
}

@test "release.sh regenerates the docs from a checkout whose path has a space" {
  # The docs step handed `dybatpho::dry_run` the script path as one string,
  # which it evaluates; under a directory with a space in its name the path
  # split in two and the release stopped after stamping VERSION.
  local repo="${BATS_TEST_TMPDIR}/re lease"
  mkdir -p "${repo}/scripts" "${repo}/docs"
  cp -R "${DYBATPHO_DIR}/src" "${repo}/src"
  cp "${DYBATPHO_DIR}/init.sh" "${DYBATPHO_DIR}/VERSION" "${repo}/"
  # A changelog of its own: the repository's is empty under `Unreleased` right
  # after every release, and the script rightly refuses to release nothing.
  printf '%s\n' '# Changelog' '' '## [Unreleased]' '' '### Fixed' '' '- Something.' \
    > "${repo}/CHANGELOG.md"
  cp "${RELEASE_SH}" "${repo}/scripts/release.sh"
  printf '%s\n' '#!/usr/bin/env bash' \
    'printf "regenerated\n" > "$(cd "$(dirname "$0")/.." && pwd)/docs/marker"' > "${repo}/scripts/docs.sh"
  chmod +x "${repo}/scripts/docs.sh"
  git -C "${repo}" init -q
  git -C "${repo}" remote add origin "git@github.com:example/release-space.git"
  git -C "${repo}" -c user.name=t -c user.email=t@example.test add -A
  git -C "${repo}" -c user.name=t -c user.email=t@example.test commit -q -m "feat: start"

  run --separate-stderr env -u DYBATPHO_MODULES -u DYBATPHO_LOADED_MODULES \
    GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.test GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.test \
    "${repo}/scripts/release.sh" --version 9.9.9 --no-push --no-publish --no-bundle --yes
  assert_success
  assert_equal "$(cat "${repo}/docs/marker")" "regenerated"
  assert_equal "$(git -C "${repo}" log -1 --format=%s)" "chore(release): v9.9.9"
}

@test "release.sh checksums only the bundle it builds" {
  # The checksums covered every file in `dist/`, which is never cleaned, so a
  # bundle from an earlier release was listed in the published SHA256SUMS
  # while only the new bundle was uploaded, and `sha256sum -c` failed.
  local repo="${BATS_TEST_TMPDIR}/repo"
  mkdir -p "${repo}/scripts" "${repo}/dist" "${repo}/docs"
  touch "${repo}/docs/.keep"
  cp -R "${DYBATPHO_DIR}/src" "${repo}/src"
  cp "${DYBATPHO_DIR}/init.sh" "${DYBATPHO_DIR}/VERSION" "${repo}/"
  printf '%s\n' '# Changelog' '' '## [Unreleased]' '' '### Fixed' '' '- Something.' \
    > "${repo}/CHANGELOG.md"
  cp "${RELEASE_SH}" "${repo}/scripts/release.sh"
  # The real bundler is not what is under test; any file at `--output` will do.
  printf '%s\n' '#!/usr/bin/env bash' 'printf "bundle\n" > "$4"' > "${repo}/scripts/bundle.sh"
  chmod +x "${repo}/scripts/bundle.sh"
  printf '%s\n' "dist/" > "${repo}/.gitignore"
  git -C "${repo}" init -q
  git -C "${repo}" remote add origin "git@github.com:example/release-dist.git"
  git -C "${repo}" -c user.name=t -c user.email=t@example.test add -A
  git -C "${repo}" -c user.name=t -c user.email=t@example.test commit -q -m "feat: start"
  printf 'old\n' > "${repo}/dist/dybatpho-1.0.0.bundle.sh"

  run --separate-stderr env -u DYBATPHO_MODULES -u DYBATPHO_LOADED_MODULES \
    GIT_AUTHOR_NAME=t GIT_AUTHOR_EMAIL=t@example.test GIT_COMMITTER_NAME=t GIT_COMMITTER_EMAIL=t@example.test \
    "${repo}/scripts/release.sh" --version 9.9.9 --no-push --no-publish --no-docs --yes
  assert_success
  local bundle
  bundle="$(find "${repo}/dist" -name 'dybatpho-9.9.9.bundle.sh')"
  [[ -n "${bundle}" ]]
  run cat "${bundle%/*}/SHA256SUMS"
  assert_output --regexp '^[0-9a-f]+  dybatpho-9\.9\.9\.bundle\.sh$'
}

@test "release.sh releases on every remote, each on its own forge" {
  # The release went to one remote only, `origin`, so a repository mirrored on
  # GitLab and GitHub never got its GitHub release.
  local repo="${BATS_TEST_TMPDIR}/mirror"
  mkdir -p "${repo}/scripts" "${repo}/docs"
  cp -R "${DYBATPHO_DIR}/src" "${repo}/src"
  cp "${DYBATPHO_DIR}/init.sh" "${DYBATPHO_DIR}/VERSION" "${repo}/"
  printf '%s\n' '# Changelog' '' '## [Unreleased]' '' '### Fixed' '' '- Something.' \
    > "${repo}/CHANGELOG.md"
  cp "${RELEASE_SH}" "${repo}/scripts/release.sh"
  git -C "${repo}" init -q
  git -C "${repo}" remote add origin "git@gitlab.com:example/mirror.git"
  git -C "${repo}" remote add gh "git@github.com:example/mirror.git"
  git -C "${repo}" -c user.name=t -c user.email=t@example.test add -A
  git -C "${repo}" -c user.name=t -c user.email=t@example.test commit -q -m "feat: start"
  # Started from outside any repository: the forge is read from the remotes of
  # the repository released, never from the working directory's.
  mkdir -p "${BATS_TEST_TMPDIR}/elsewhere"
  cd "${BATS_TEST_TMPDIR}/elsewhere"

  run env -u DYBATPHO_MODULES -u DYBATPHO_LOADED_MODULES -u GITHUB_TOKEN -u GITLAB_TOKEN \
    "${repo}/scripts/release.sh" --dry-run --version 9.9.9 --no-docs --no-bundle --yes
  assert_success
  assert_output --partial "Pushing to origin"
  assert_output --partial "Pushing to gh"
  assert_output --partial "Creating the gitlab release on origin"
  assert_output --partial "Creating the github release on gh"

  run env -u DYBATPHO_MODULES -u DYBATPHO_LOADED_MODULES -u GITHUB_TOKEN -u GITLAB_TOKEN \
    "${repo}/scripts/release.sh" --dry-run --version 9.9.9 --no-docs --no-bundle --yes --remote gh
  assert_success
  refute_output --partial "Pushing to origin"
  assert_output --partial "Creating the github release on gh"
}
