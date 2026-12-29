#!/usr/bin/env bash
# Local remotes and a fake releases API. No network, credentials or user refs.
set -euo pipefail
root=$(cd "$(dirname "$0")/../.." && pwd)
tmp=$(mktemp -d)
trap 'rm -rf -- "$tmp"' EXIT
export GIT_CONFIG_GLOBAL=/dev/null GIT_CONFIG_NOSYSTEM=1 GIT_ALLOW_PROTOCOL=file
export GITHUB_REPOSITORY=1219-life/3x-ui GITHUB_STEP_SUMMARY="$tmp/summary" GITHUB_OUTPUT="$tmp/outputs"

git init -q -b main "$tmp/upstream"
cd "$tmp/upstream"
git config user.name test
git config user.email test@example.invalid
mkdir -p .github/workflows internal/config internal/web/service/panel
printf '1.0.0\n' > internal/config/version
printf 'upstream\n' > .github/workflows/release.yml
printf '#!/bin/bash\n# upstream\n' > update.sh
git add .
git commit -qm 'first stable'
git tag v1.0.0
base=$(git rev-parse HEAD)
printf '1.1.0\n' > internal/config/version
printf 'new upstream workflow\n' > .github/workflows/release.yml
git commit -qam 'next stable'
git tag v1.1.0
printf '1.2.0\n' > internal/config/version
printf '#!/bin/bash\n# conflict\n' > update.sh
git commit -qam 'conflict'
git tag v1.2.0

git init --bare -q -b main "$tmp/origin"
git init -q -b main "$tmp/fork"
cd "$tmp/fork"
git remote add origin "$tmp/origin"
git fetch --no-tags "$tmp/upstream" refs/tags/v1.0.0
git switch -q --detach "$base"
git config "url.file://$tmp/upstream.insteadOf" https://github.com/MHSanaei/3x-ui.git
git config user.name test
git config user.email test@example.invalid
printf 'v1.0.0 %s\n' "$base" > .github/upstream-stable
printf 'fork\n' > .github/workflows/release.yml
cp "$root"/{install,update,x-ui}.sh .
mkdir -p internal/web/service/panel
cp "$root/internal/web/service/panel/panel.go" internal/web/service/panel/
git add .
git commit -qm 'fork'
git push -q origin HEAD:refs/heads/main

gh() {
  case "$*" in
    'api repos/MHSanaei/3x-ui/releases/latest') echo "$upstream_release" ;;
    'api --paginate repos/1219-life/3x-ui/releases?per_page=100') echo "$published" ;;
    *) return 1 ;;
  esac
}
export -f gh
sync_test() {
  export upstream_release="$1" published="$2"
  : > "$GITHUB_OUTPUT"
  bash "$root/.github/scripts/sync-stable.sh"
}
reject() {
  if sync_test "$1" '[]' > "$tmp/rejected.log" 2>&1; then
    echo "Incorrectly accepted $1"
    exit 1
  fi
  test ! -s "$GITHUB_OUTPUT"
}
release='{"tag_name":"v1.1.0","prerelease":false,"draft":false}'
reject '{"tag_name":"v1.1.0","prerelease":true,"draft":false}'
reject '{"tag_name":"v1.1.0","prerelease":false,"draft":true}'
reject '{"tag_name":"v1.1.0-rc1","prerelease":false,"draft":false}'
sync_test "$release" '[]'
grep -Fx 'tag=v1.1.0' "$GITHUB_OUTPUT"
grep -Fx "ref=$(git rev-parse HEAD)" "$GITHUB_OUTPUT"
test "$(cat internal/config/version)" = 1.1.0
test "$(cat .github/workflows/release.yml)" = fork
cmp update.sh "$root/update.sh"
sync_test "$release" "[$release]"
test ! -s "$GITHUB_OUTPUT"
sync_test "$release" '[]'
grep -Fx "ref=$(git rev-parse HEAD)" "$GITHUB_OUTPUT"
reject '{"tag_name":"v1.0.0","prerelease":false,"draft":false}'
previous=$(git rev-parse HEAD)
reject '{"tag_name":"v1.2.0","prerelease":false,"draft":false}'
test "$(git --git-dir="$tmp/origin" rev-parse main)" = "$previous"
echo 'Stable sync tests passed.'
