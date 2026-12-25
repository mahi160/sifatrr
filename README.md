# Trakrr

A small Android app for my own Sonarr, Radarr and Jellyfin.

- **Watching** (Jellyfin): now playing, continue watching and next up on Home;
  watched marks on posters, seasons and episodes; mark watched or unwatched;
  open a title in Jellyfin
- **Home**: releases for the next 30 days, recently added, missing
- **Discover**: trending, popular and recommended
- **Library**: shows and movies, filtered by downloaded, missing or unseen
- **Search**: finds shows and movies together as you type, then add them
- **Title page**: file details, live download progress, seasons and episodes,
  cast, where to watch, similar titles. Search for releases, change monitoring
  or quality, and delete (files are kept unless you tick the box)

Screens open from a saved copy and refresh behind it, so they also work while
the servers are unreachable. Pull down to refresh by hand. Images are
downloaded once.

## Install and update

Get the APK from the [latest release](https://github.com/mahi160/trakrr/releases/latest).
The app then offers new releases itself; Android asks you to allow installs
from Trakrr the first time.

The Android id is still `com.mahi.sifatrr` (the first name), so that older
installs update in place.

To publish one: bump `version:` in `pubspec.yaml` (both parts of `x.y.z+build`),
commit, run `./release.sh`. It refuses to publish an APK signed with another key.

## Setup (in the app)

The first launch walks through each service; every step can be skipped, and
Settings changes them later. For each server:

- address, e.g. `192.168.1.10:8989` (add the URL base if you use one)
- optional Tailscale address. When both answer, the encrypted one (Tailscale or
  HTTPS) is used. API keys are only sent to an address that answers like that
  server. A plain home address is still unencrypted: to never send anything that
  way, leave it empty and keep Tailscale on
- API key (Sonarr/Radarr: Settings > General > Security)

Jellyfin takes no key: sign in with a Quick Connect code, or with a password
that is sent once and not stored.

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
