# Sifatrr

A small Android app for my own Sonarr and Radarr.

- **Home**: releases for the next 30 days, recently added, missing
- **Discover**: trending, popular and recommended
- **Library**: shows and movies, filtered by downloaded or missing
- **Search**: finds shows and movies together as you type, then add them
- **Title page**: file details, live download progress, seasons and episodes,
  cast, where to watch, similar titles. Search for releases, change monitoring
  or quality, and delete (files are kept unless you tick the box)

Screens open from a saved copy and refresh behind it, so they also work while
the servers are unreachable. Pull down to refresh by hand. Images are
downloaded once.

## Install and update

Get the APK from the [latest release](https://github.com/mahi160/sifatrr/releases/latest).
The app then offers new releases itself; Android asks you to allow installs
from Sifatrr the first time.

To publish one: bump `version:` in `pubspec.yaml`, commit, run `./release.sh`.

## Setup (in the app)

Open Settings and enter, for each server:

- address, e.g. `192.168.1.10:8989` (add the URL base if you use one)
- optional Tailscale address; whichever answers first is used
- API key (Sonarr/Radarr: Settings > General > Security)

Movie lists in Discover come from Radarr and need nothing extra. Show lists,
where to watch and similar titles need a free TMDB key from <https://www.themoviedb.org/settings/api>. IMDb
ratings come from Radarr.

The font is Spline Sans (`assets/fonts/OFL.txt`).

## Build

Flutter is in `~/development/flutter` (add its `bin` to `PATH`).

```sh
flutter test
flutter analyze
flutter build apk --release --split-per-abi
```

Most phones need `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`.
The release build is signed with this machine's debug key: fine for
sideloading, but an APK built on another machine will not update the install.
