#!/usr/bin/env bash
# Builds the APK and publishes it as a GitHub release, which installed apps
# pick up. Bump `version:` in pubspec.yaml first, both parts of x.y.z+build.
# Release notes: ./release.sh "text"
#
# Android only installs an update signed with the same key as the installed
# app. That is ~/.android/debug.keystore on the build machine: back it up.
set -euo pipefail
cd "$(dirname "$0")"

# SHA-256 of the certificate every published APK is signed with (public).
certificate=007cf9fdc74d65b56c7e940eedc793cefc9567d7b91b7daf954270e8af404bd0

die() { echo "$*" >&2; exit 1; }

apksigner=$(ls "${ANDROID_HOME:?set ANDROID_HOME}"/build-tools/*/apksigner | sort -V | tail -1)
version=$(sed -n 's/^version: \([0-9]*\.[0-9]*\.[0-9]*\)+[0-9]*$/\1/p' pubspec.yaml)
build=$(sed -n 's/^version: .*+\([0-9]*\)$/\1/p' pubspec.yaml)
[[ -n $version && -n $build ]] || die "pubspec.yaml needs: version: x.y.z+build"
[[ -z $(git status --porcelain) ]] || die "Commit your changes first."

# Both numbers must go up: the app offers by version, Android installs by build.
latest=$(gh release list --limit 1 --exclude-drafts --json tagName -q '.[].tagName')
if [[ -n $latest ]]; then
  newest=$(printf '%s\n' "${latest#v}" "$version" | sort -V | tail -1)
  [[ v$version != "$latest" && $newest == "$version" ]] ||
    die "$latest is already released: bump the version in pubspec.yaml."
  git fetch --quiet --tags origin
  previous=$(git show "$latest:pubspec.yaml" | sed -n 's/^version: .*+\([0-9]*\)$/\1/p')
  ((build > previous)) || die "The build number must be above $previous."
fi

flutter analyze
flutter test
flutter build apk --release --split-per-abi

apk=build/trakrr-$version.apk
cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk "$apk"
# A new machine or a deleted keystore would silently sign with another key.
"$apksigner" verify --print-certs "$apk" | grep -q "SHA-256 digest: $certificate" ||
  die "Not signed with the release key: installed apps would reject this APK."

git push
gh release create "v$version" "$apk" --target "$(git rev-parse HEAD)" \
  --title "v$version" --notes "${1:-Trakrr $version}"
