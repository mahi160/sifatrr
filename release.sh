#!/usr/bin/env bash
# Builds the APK and publishes it as a GitHub release, which installed apps
# pick up. Bump `version:` in pubspec.yaml first, both parts of x.y.z+build.
# Release notes: ./release.sh "text"
# Only check whether a release could be made: ./release.sh --check
# Only build and check the signature: ./release.sh --build
# The release workflow on GitHub runs this same script.
#
# Only stable releases: the app does not offer drafts or pre-releases.
# If a run fails, nothing is published unless it says otherwise: fix and rerun.
#
# Android only installs an update signed with the same key as the installed
# app. That is ~/.android/debug.keystore on the build machine: back it up.
set -euo pipefail
cd "$(dirname "$0")"

# SHA-256 of the certificate every published APK is signed with (public).
certificate=007cf9fdc74d65b56c7e940eedc793cefc9567d7b91b7daf954270e8af404bd0

die() { echo "$*" >&2; exit 1; }

apksigner=$(ls "${ANDROID_HOME:?set ANDROID_HOME}"/build-tools/*/apksigner 2>/dev/null |
  sort -V | tail -1) || die "No apksigner under $ANDROID_HOME/build-tools."
command -v java >/dev/null || die "java is not on PATH: apksigner needs it."
n='(0|[1-9][0-9]*)'
line=$(grep -E "^version: $n\.$n\.$n\+[1-9][0-9]*$" pubspec.yaml) ||
  die "pubspec.yaml needs: version: x.y.z+build"
version=${line#version: }
build=${version#*+}
version=${version%+*}
tag=v$version
asset=trakrr-$version.apk # The name the app looks for.
apk=build/$asset

build_signed() {
  flutter analyze
  flutter test
  flutter build apk --release --split-per-abi
  cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk "$apk"
  # A new machine or a deleted keystore would silently sign with another key.
  local certs
  certs=$("$apksigner" verify --print-certs "$apk") ||
    die "apksigner could not check $apk."
  grep -q "SHA-256 digest: $certificate" <<<"$certs" ||
    die "Not signed with the release key: installed apps would reject this APK."
}

if [[ ${1:-} == --build ]]; then
  build_signed
  echo "$apk is signed with the release key. Nothing was published."
  exit
fi
[[ -z $(git status --porcelain) ]] || die "Commit your changes first."
head=$(git rev-parse HEAD)

# The commit [tag] points at on GitHub; empty when there is no such tag.
tagged() {
  git ls-remote --tags origin "refs/tags/$tag" "refs/tags/$tag^{}" | tail -1 | cut -f1
}

# Both numbers must go up: the app offers by version, Android installs by build.
latest=$(gh release list --limit 1000 --exclude-drafts --exclude-pre-releases \
  --json tagName -q '.[].tagName' | sort -V | tail -1)
if [[ -n $latest ]]; then
  newest=$(printf '%s\n' "${latest#v}" "$version" | sort -V | tail -1)
  [[ $tag != "$latest" && $newest == "$version" ]] ||
    die "$latest is already released: bump the version in pubspec.yaml."
  git fetch --quiet --tags origin
  previous=$(git show "$latest:pubspec.yaml" | sed -n 's/^version: .*+\([0-9]*\)$/\1/p')
  [[ -n $previous ]] || die "Cannot read the build number of $latest."
  ((build > previous)) || die "The build number must be above $previous."
fi
# gh would release an existing tag as it is, whatever is being built.
existing=$(tagged)
[[ -z $existing || $existing == "$head" ]] ||
  die "Tag $tag is already on another commit: bump the version."
! gh release view "$tag" >/dev/null 2>&1 ||
  die "A release or draft for $tag exists: look at it on GitHub."

if [[ ${1:-} == --check ]]; then
  echo "$tag (build $build) can be released."
  exit
fi

build_signed

git push || die "Push failed: nothing was published."
gh release create "$tag" "$apk" --target "$head" \
  --title "$tag" --notes "${1:-Trakrr $version}" ||
  die "Publishing failed after the push. If GitHub shows a draft or release for $tag, delete it; then rerun."

# Success is what GitHub now serves, not that the upload command returned.
size=$(($(wc -c <"$apk")))
gh release view "$tag" --json isDraft,isPrerelease,assets \
  -q 'select((.isDraft or .isPrerelease) | not) | .assets[] | "\(.name) \(.size)"' |
  grep -qxF "$asset $size" ||
  die "$tag is on GitHub, but not as a stable release with $asset of $size bytes: check it."
[[ $(tagged) == "$head" ]] || die "$tag does not point at $head: check it."
echo "Released $tag."
