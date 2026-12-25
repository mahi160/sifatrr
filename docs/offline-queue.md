# Plan: queue adds while Sonarr/Radarr are unreachable

Status: proposed, not built.

## Goal

With internet but no route to the servers, find a title, choose folder and
quality, and queue it. It is added by itself once a server is reachable, also
while the app is closed, with a notification.

## Decisions taken with the owner

- The offline case is "internet, but no servers". No search without internet.
- TMDB provides offline search. The key is already in the app.
- Queued titles are added in the background, with a notification.
- Folder and quality are chosen when queuing, last choice preselected.

## What stands in the way today

1. Search uses the Sonarr/Radarr lookup, so it fails without them.
2. Opening a Discover title also looks it up on the server, so the page never
   opens.
3. Folder and quality lists are fetched live and not saved.
4. The only storage is the cache folder, which Android may empty and which
   updates clear. A queue must not live there.
5. The app picks an address again when it is reopened or a request fails. If
   the network changes while it stays open, one request can still wait on the
   old address before the other one is tried.

## Design

### Store the intent, not the server's object

One file per queued title in the app support folder: kind, TMDB id, TVDB id
(shows), title, year, poster, quality profile id, folder, monitor option,
search-on-add, time queued, state (`waiting` or `failed`) and last error.

One file per title means the app and the background task never overwrite each
other's changes.

### Sending

One function, used by both the app and the background task. Each server is
handled on its own:

1. Nothing waiting for this server: do nothing.
2. Fetch the library. Unreachable: stop, everything stays `waiting`.
3. For each title:
   - already in the library: remove from the queue;
   - folder or profile gone: `failed`;
   - otherwise look it up (`tmdb:` or `tvdb:`) and add it.
4. Result of an add:
   - accepted: remove and notify;
   - no answer, server error, or rejected API key: stay `waiting`;
   - rejected (HTTP 400): check the library again, since the other side may
     have added it first. Still missing: `failed`, with the server's message.

Checking the library first makes a repeat harmless, for example after an add
whose answer was lost. `ApiException` needs to carry the HTTP status for this.

### Finding titles without the servers

- Search uses the server lookup as now. For a server that cannot be reached,
  TMDB movie or TV search fills in, with a line saying additions will be queued.
- A title page opens from TMDB data when the lookup cannot run.
- Shows need a TVDB id. It is fetched from TMDB while queuing; a show without
  one is refused there and then, not later.
- A failed connection is remembered for 30 s so each keystroke does not wait
  again. The chosen address is forgotten when the app resumes.

### Saved server options

Quality profiles and root folders are saved and refreshed whenever a server is
reachable. Before the first successful connection nothing can be queued, and
the sheet says so.

### Screens

- Title page: **Add when connected**, or **Queued** with change and remove.
- Home: a **Waiting to be added** row. Failed titles show why, and offer retry
  or remove.
- Posters of queued titles get a clock badge. No new tab.

### Background

- `workmanager`: a check about every 15 minutes, only with a network, scheduled
  only while something is waiting.
- `flutter_local_notifications`: one notification per title added or failed.
  Permission is asked the first time something is queued; refusing it only
  silences the messages. Needs Java desugaring enabled in Gradle.
- Tailscale must be on for a check away from home to succeed.
- Android may delay checks by minutes or hours to save battery. Opening the app
  always sends the queue at once.

## Phases

Each is a release that works on its own.

**First release: queue, sent while the app is open.** Storage, sending, TMDB fallback
search and title page, saved options, screens, the address fix. Sends on start,
on resume, and every 30 s while something waits.

**Second release: background and notifications.**

## Checks

Tests through the app, with only the network faked:

- servers down: search, queue a movie and a show;
- servers back: the right request is sent once and the queue empties;
- title already in the library: no request;
- rejected add: shown as failed; retry works;
- one server down: the other's titles still go;
- the queue survives a restart and saving Settings.

On the emulator, the servers are made unreachable with a wrong port in the
app's Settings, so the containers stay up. Background work is forced with
`adb shell cmd jobscheduler run`. Real battery-saving delays can only be seen
on the phone.

Testing against the real TMDB needs a key on this PC.

## Not included

- Queuing delete, monitor or search actions.
- Search with no internet at all.
- A queue shared between devices.
- Parking titles on a TMDB or Trakt list for the servers to import: needs an
  account sign-in, Sonarr cannot import TMDB lists, and folder choice is lost.
