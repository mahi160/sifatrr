# Sifatrr

A small Android app for my own Sonarr and Radarr.

- **Upcoming**: episodes and movie releases for the next 30 days
- **Library**: my shows and movies with download status
- **Discover**: TMDB trending and search, add to Sonarr/Radarr

## Setup (in the app)

Open Settings and enter, for each server:

- address, e.g. `192.168.1.10:8989` (add the URL base if you use one)
- optional Tailscale address; whichever answers first is used
- API key (Sonarr/Radarr: Settings > General > Security)

TMDB trending needs a free key from <https://www.themoviedb.org/settings/api>.
Search and everything else work without it. IMDb ratings come from Radarr.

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
