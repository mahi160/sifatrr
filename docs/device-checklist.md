# Device checklist

What the tests replace with fakes: platform channels, permission prompts, the
background engine, the launcher and the installer.

Use a disposable device or profile and a test server, with a debug build
(`flutter run`). Watch `adb logcat | grep trakrr`. A debug APK cannot update a
published install, or the other way round, unless both use the same key.

| Run | Date | App version | Android / API | Device |
| --- | ---- | ----------- | ------------- | ------ |
|     |      |             |               |        |

Note what happened next to each box.

## Network

- [ ] Wi-Fi to mobile data and back: the other address is used.
- [ ] VPN (Tailscale) on and off: the other address is used.
- [ ] Resume after some minutes in the background: data refreshes.
- [ ] Engine recreation (turn on "Don't keep activities", leave and return):
      one network change still causes exactly one round of requests.

## Background queue

- [ ] Queue a title away from the servers, close the app, reconnect: it is added
      once, with a notification.
- [ ] `adb shell dumpsys jobscheduler | grep -A5 sifatrr` shows one job while a
      title waits and none afterwards.
- [ ] Queue another title just as the job finishes: a job is still registered.
- [ ] Notification permission denied: the title is still added, with no
      repeated prompt.
- [ ] Notification permission granted: one notification.

## Widget

- [ ] Add it: coming releases show, matching the app.
- [ ] Resize to the smallest and largest heights: no clipped row.
- [ ] Rotate the launcher, if it can: no clipped row.
- [ ] Largest font and display size: no clipped row.
- [ ] Next day without opening the app: yesterday is gone and "as of" shows.
- [ ] One server off: "incomplete" shows. No releases at all: "Nothing coming
      up."
- [ ] Change to other servers: nothing of the previous ones remains.
- [ ] Update from 0.3.0: the old widget content still shows before opening.

## Update

- [ ] Installs not yet allowed: allow them, tap Update again, no second download.
- [ ] Cancel the installer, then retry.
- [ ] Damage the downloaded APK without changing its size
      (`adb shell run-as com.mahi.sifatrr`, in `cache/updates`): it is fetched
      again.
- [ ] Update over the previous release keeps settings and waiting titles.
