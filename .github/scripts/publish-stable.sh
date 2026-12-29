#!/usr/bin/env bash
set -euo pipefail

repo=1219-life/3x-ui
tag=$RELEASE_TAG
sha=$RELEASE_SHA
[[ "$GITHUB_REPOSITORY" == "$repo" && "$tag" =~ ^v[0-9]+\.[0-9]+\.[0-9]+$ && "$sha" =~ ^[0-9a-f]{40}$ ]]
[[ $(gh api "repos/$repo/commits/main" --jq .sha) == "$sha" ]] || {
  echo "::error::main changed during the build"
  exit 1
}

cd packages
files=()
for archive in x-ui-linux-{amd64,arm64,armv7,armv6,armv5,386,s390x}.tar.gz x-ui-windows-amd64.zip; do
  test -s "$archive"
  test -s "$archive.sha256"
  sha256sum --check --strict "$archive.sha256"
  [[ $(sha256sum "$archive") == "$(cat "$archive.sha256")" ]]
  files+=("$archive" "$archive.sha256")
done

# Only resume an unpublished draft owned by this build. Do not replace
# assets of a published version or move an existing version tag.
draft=$(gh api --paginate "repos/$repo/releases?per_page=100" |
  jq -cs --arg t "$tag" 'add | map(select(.tag_name == $t)) | first')
if [[ "$draft" == null ]]; then
  gh release create "$tag" --repo "$repo" --draft --target "$sha" \
    --title "3X-UI $tag" \
    --notes "Built from https://github.com/MHSanaei/3x-ui/releases/tag/$tag with stable updates from $repo. Image: ghcr.io/$repo:$tag"
else
  jq -e --arg sha "$sha" '.draft and .target_commitish == $sha' <<< "$draft"
fi
gh release upload "$tag" --repo "$repo" --clobber "${files[@]}"
release=$(gh release view "$tag" --repo "$repo" --json assets,isDraft,isPrerelease,targetCommitish)
jq -e --arg sha "$sha" '.isDraft and (.isPrerelease | not) and .targetCommitish == $sha and (.assets | length == 16)' <<< "$release"
for file in "${files[@]}"; do
  digest="sha256:$(sha256sum "$file" | cut -d ' ' -f1)"
  jq -e --arg f "$file" --arg d "$digest" '.assets | any(.name == $f and .digest == $d)' <<< "$release"
done
gh release edit "$tag" --repo "$repo" --draft=false --latest
[[ $(gh api "repos/$repo/commits/$tag" --jq .sha) == "$sha" ]]
gh api "repos/$repo/releases/latest" |
  jq -e --arg t "$tag" '.tag_name == $t and .draft == false and .prerelease == false and (.assets | length == 16)'
echo "Published https://github.com/$repo/releases/tag/$tag and ghcr.io/$repo:$tag" >> "$GITHUB_STEP_SUMMARY"
