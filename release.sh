#!/usr/bin/env bash
# Builds the APK and publishes it as a GitHub release, which installed apps
# pick up. Bump `version:` in pubspec.yaml first. Release notes: ./release.sh "text"
#
# Android only installs an update signed with the same key as the installed
# app. That is ~/.android/debug.keystore on the build machine: back it up.
set -euo pipefail
cd "$(dirname "$0")"

version=$(sed -n 's/^version: \([0-9.]*\).*/\1/p' pubspec.yaml)
[[ -z $(git status --porcelain) ]] || { echo "Commit your changes first."; exit 1; }
! gh release view "v$version" >/dev/null 2>&1 ||
  { echo "v$version is already released: bump the version in pubspec.yaml."; exit 1; }

flutter analyze
flutter test
flutter build apk --release --split-per-abi

apk=build/sifatrr-$version.apk
cp build/app/outputs/flutter-apk/app-arm64-v8a-release.apk "$apk"
git push
gh release create "v$version" "$apk" --target "$(git rev-parse HEAD)" \
  --title "v$version" --notes "${1:-Sifatrr $version}"
