# Trakrr

A small Android app for my own Sonarr, Radarr and Jellyfin.

- **Watching** (Jellyfin): now playing, continue watching and next up on Home;
  mark watched or unwatched; open a title in Jellyfin
- **Home**: releases for the next 30 days, recently added, missing
- **Activity**: every download with what is wrong with the stuck ones (remove,
  or remove and blocklist), server warnings and free disk space
- **Discover**: trending, popular and recommended
- **Library**: shows and movies, filtered by downloaded, missing or unwatched,
  sorted by date added, name or size
- **Free up space**: what you have watched, biggest first, to delete together.
  A show still airing loses only its watched episodes and stays in Sonarr
- **Collections**: film series you own part of, and what is missing
- **History** (Jellyfin): what you watched, with counts and hours
- **Search**: finds shows and movies together as you type, then add them
- **Title page**: file details, live download progress, seasons and episodes,
  cast, where to watch, similar titles and the rest of the collection. Search
  for releases or pick one by hand, change monitoring or quality, and delete
  (files are kept unless you tick the box)
- **Home screen widget**: coming releases

Every poster says where its title stands in words: Downloaded, Missing, 12 of
36 episodes, Downloading, Stuck, Not released, Not monitored or Waiting to add.
A tick means watched and nothing else.

Screens open from a saved copy and refresh behind it, so they also work while
the servers are unreachable. Pull down to refresh by hand. Images are
downloaded once.

## Adding while away from the servers

With internet but no way to your servers, Search looks on TMDB instead (needs
the TMDB key). Choose folder and quality from the lists saved last time and the
title waits on the phone. It is added once the server answers: at once if the
app is open, otherwise from a background check that Android runs about every
15 minutes, with a notification. Something already added by then is left alone;
a refusal is shown under "Waiting to be added" on Home, with Retry.

A title is only sent to the server it was chosen on. If you change that
server's addresses, or it was queued by 0.3.0, it waits until you tap Send here.

A show can only be queued if TMDB knows its TVDB id. Some phones stop
background work to save battery; then it is sent when the app is next opened.

## Install and update

Get the APK from the [latest release](https://github.com/mahi160/trakrr/releases/latest).
The app then offers new releases itself; Android asks you to allow installs
from Trakrr the first time.

The Android id is still `com.mahi.sifatrr` (the first name), so that older
installs update in place.

Only the arm64 APK is published, as `trakrr-x.y.z.apk`, and the app takes only
that file. Drafts and pre-releases are never offered.

To publish one: bump `version:` in `pubspec.yaml` (both parts of `x.y.z+build`),
commit and push to `main`, then run the `release` workflow in GitHub's Actions
tab with "Publish" on. It runs `./release.sh`, which also works on the owner's
machine and refuses to publish an APK signed with another key. See
[docs/signing.md](docs/signing.md) for the one-time setup and the key's backup.
`./release.sh --check` checks the version without building, `--build` builds and
checks the signature; neither publishes.

If a run fails before "Publishing failed", nothing was published: fix and rerun.
After that message, look at the release page, delete a draft or release left for
that version (and its tag, if it is on the wrong commit), then rerun. The
commit may already be pushed; that is harmless.

## Setup (in the app)

The first launch walks through each service; every step can be skipped, and
Settings changes them later. For each server:

- address, e.g. `192.168.1.10:8989` (add the URL base if you use one)
- optional Tailscale address. When both answer, the encrypted one (Tailscale or
  HTTPS) is used. API keys are only sent to an address that answers like that
  server. A plain home address is still unencrypted: to never send anything that
  way, leave it empty and keep Tailscale on. The plain one is used when the
  encrypted one does not answer, or takes 1.5 seconds longer. A Tailscale
  address is only encrypted while Tailscale is on
- addresses take `http://` or `https://`, a port and a URL base; not a user
  name, password, `?` or `#`
- API key (Sonarr/Radarr: Settings > General > Security)

Jellyfin takes no key: sign in with a Quick Connect code, or with a password
that is sent once and not stored.

Movie lists in Discover come from Radarr and need nothing extra. Show lists,
where to watch and similar titles need a free TMDB key from <https://www.themoviedb.org/settings/api>. IMDb
ratings come from Radarr.

The font is Spline Sans (`assets/fonts/OFL.txt`).

## Build

Needs Flutter 3.50.4 (Dart 3.14.4). Building the APK also needs JDK 17 and the
Android SDK with platform 37. Analyzing and testing need neither, and are what
GitHub runs on every push (`.github/workflows/check.yml`).

On the owner's machine Flutter is in `~/development/flutter` (add its `bin` to
`PATH`).

```sh
flutter test
flutter analyze
flutter build apk --release --split-per-abi
```

Most phones need `build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`.
The release build is signed with this machine's debug key: fine for
sideloading, but an APK built on another machine will not update the install.
