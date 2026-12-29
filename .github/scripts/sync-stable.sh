#!/usr/bin/env bash
# Runs only in a fresh checkout of the fork's default branch.
set -euo pipefail

die() { echo "::error::$*" >&2; exit 1; }
upstream=MHSanaei/3x-ui
repo=1219-life/3x-ui
[[ "$GITHUB_REPOSITORY" == "$repo" ]] || die "Unexpected fork"
[[ $(git rev-parse HEAD) == "$(git rev-parse origin/main)" ]] || die "Stale checkout"
[[ -z $(git status --porcelain) ]] || die "Working tree must be clean"

read -r previous base < .github/upstream-stable
stable='^v(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)$'
[[ "$previous" =~ $stable && "$base" =~ ^[0-9a-f]{40}$ ]] || die "Invalid upstream lock"
tag=$(gh api "repos/$upstream/releases/latest" |
  jq -er 'select(.draft == false and .prerelease == false) | .tag_name')
[[ "$tag" =~ $stable ]] || die "Upstream latest is not a stable vX.Y.Z tag"
[[ $(printf '%s\n' "$tag" "$previous" | sort -V | tail -1) == "$tag" ]] || die "Refusing downgrade to $tag"

# Never import upstream tags into the fork's tag namespace. Ours must point
# to the build with this fork's updater, not to the original upstream tree.
remote="https://github.com/$upstream.git"
git fetch --no-tags "$remote" "refs/tags/$tag"
source_sha=$(git rev-parse 'FETCH_HEAD^{commit}')
[[ "v$(git show "$source_sha:internal/config/version")" == "$tag" ]] || die "Version mismatch for $tag"

if [[ "$tag" == "$previous" ]]; then
  [[ "$source_sha" == "$base" ]] || die "Upstream moved $tag"
else
  if ! git cat-file -e "$base^{commit}" 2>/dev/null; then
    git fetch --no-tags "$remote" "refs/tags/$previous"
    [[ $(git rev-parse 'FETCH_HEAD^{commit}') == "$base" ]] || die "Upstream moved $previous"
  fi
  # Replay only the upstream release delta, keeping our changes via a
  # three-way merge. Never push upstream workflow commits with GITHUB_TOKEN.
  git diff --binary --full-index --no-renames "$base" "$source_sha" -- . ':(exclude).github' |
    git apply --3way --index --allow-empty || die "Resolve the upstream conflict manually; main was not updated"
  printf '%s %s\n' "$tag" "$source_sha" > .github/upstream-stable
  git add .github/upstream-stable
fi

[[ "v$(cat internal/config/version)" == "$tag" ]] || die "Unexpected fork version"
for file in update.sh install.sh x-ui.sh; do
  bash -n "$file"
  grep -Fq "$repo/" "$file" || die "Missing fork URL in $file"
done
panel=internal/web/service/panel/panel.go
grep -Fq "\"$repo\"" "$panel" || die "Panel update repository changed"
if grep -Ein 'https://[^ "]+/mhsanaei/3x-ui/' "$panel" install.sh x-ui.sh update.sh; then
  die "Upstream update URL reintroduced"
fi

# A completed Release is the final step. A failed build or draft is retried
# even if the synchronization commit has already landed.
releases=$(gh api --paginate "repos/$repo/releases?per_page=100" | jq -cs 'add')
status=$(jq -r --arg t "$tag" '.[] | select(.tag_name == $t) |
  if .draft then "draft" elif .prerelease then "prerelease" else "published" end' <<< "$releases")
if [[ "$status" == published && "$tag" == "$previous" ]]; then
  echo "$tag is already published." | tee -a "$GITHUB_STEP_SUMMARY"
  exit 0
fi
[[ -z "$status" || "$status" == draft ]] || die "A release already uses $tag"

if [[ "$tag" != "$previous" ]]; then
  git config user.name "github-actions[bot]"
  git config user.email "41898282+github-actions[bot]@users.noreply.github.com"
  git commit -m "chore: sync $upstream $tag ($source_sha)"
  git push origin HEAD:refs/heads/main
fi
sha=$(git rev-parse HEAD)
if git show-ref --verify --quiet "refs/tags/$tag"; then
  [[ $(git rev-parse "refs/tags/$tag^{commit}") == "$sha" ]] || die "$tag already points elsewhere"
fi
printf 'tag=%s\nref=%s\n' "$tag" "$sha" >> "$GITHUB_OUTPUT"
echo "Building $tag from $sha (upstream $source_sha)." | tee -a "$GITHUB_STEP_SUMMARY"
