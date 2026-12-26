# Signing continuity

Android installs an update only when it is signed with the certificate of the
installed app. Every published APK uses the debug key of the original build
machine, `~/.android/debug.keystore`. Lose it and installed apps can never be
updated: the only way forward is uninstalling, which erases settings, the
sign-in and titles waiting to be added.

Never commit the keystore, or change `applicationId` (`com.mahi.sifatrr`) or the
signing config without a planned migration.

## Releasing from GitHub

`.github/workflows/release.yml` holds the one copy of the key outside the
owner's hands, as a secret. The debug password is public, so whoever gets the
file can sign an update: keep the protections below. A secret cannot be read
back, so it is not a backup.

Set up once, in the repository's Settings, Environments:

1. Create `release`.
2. Add yourself under "Required reviewers".
3. Under "Deployment branches and tags", allow only `main`.
4. Add the key to that environment, from the build machine:

```sh
base64 -w0 ~/.android/debug.keystore | gh secret set DEBUG_KEYSTORE --env release
```

Do 1 to 3 before 4. Then run Actions, release, "Run workflow" with "Publish"
off: it builds and checks the signature only.

## Backup

- Owner: the repository owner (`mahi160`), and nobody else.
- Keep two encrypted copies away from the build machine, for example in a
  password manager and on an offline disk.
- Record the certificate's SHA-256 with them. It is public, and is
  `certificate=` in `release.sh`.

## Verify a copy or an APK

```sh
# The keystore (the standard debug password is "android").
keytool -list -v -keystore debug.keystore -alias androiddebugkey -storepass android

# A published APK.
"$ANDROID_HOME"/build-tools/<version>/apksigner verify --print-certs trakrr-x.y.z.apk
```

Both SHA-256 values must match `release.sh` (keytool prints it with colons, in
upper case).

## Restore and drill

Do this on a spare machine or user account, after each new backup:

1. Restore the copy to `~/.android/debug.keystore` (mode 600). Keep any keystore
   already there under another name.
2. Verify it as above.
3. Build: `flutter build apk --release --split-per-abi`, and verify the APK.
4. On a test device with the previous release installed and set up, run
   `adb install -r build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`.
   It must install, and settings and waiting titles must still be there. (The
   build number must not be lower than the installed one.)
5. Remove the restored key from the spare machine.

`release.sh` refuses to publish an APK with another certificate; this is tested
with stand-ins in `test/release_test.dart`.

## A dedicated release key

A separate decision, not taken. Moving to another key needs APK Signature Scheme
v3 key rotation (only honoured from Android 9) or a reinstall by every user, so
it must be planned and tried on a device first.
