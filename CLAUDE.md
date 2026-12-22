# LanDrop: notes for continuing the work

File sharing over the local network between Windows 10/11 and Android 10+ (Flutter, Kotlin, C++).

## Rules from the user
- Always reply in **Slovak**. Code, comments and commit messages in English.
- The repository stays **private**. Never touch the user's other repositories.
- Never print or commit the signing key or its passwords.
- No placeholders, TODOs or mock features. Fix every analyzer and test failure.
- Say plainly what was and was not tested.

## State (2026-12-22)
- v1.0.0 is released: https://github.com/e3fko/landrop/releases/tag/v1.0.0. Commits after the tag change only docs and tools.
- Installed and paired: the user's PC (Windows 10, from the release), a Samsung A56 (Android 17) and a Lenovo tablet (Android 16). The Android devices run the last build before the tag, with the same app code.
- `docs/TESTOVANIE.md` lists what was verified and what is still open. Keep it up to date after every test.
- Main open checks: QR scanning with a camera, hotspot between two phones, long transfer with the phone screen off, Windows 11, Windows to Windows, drag and drop, tray and autostart.
- No feature work is pending.

## Where things are
- `PLAN.md`: architecture and protocol. `README.md`: user guide (Slovak).
- `lib/core`: protocol, transfers, discovery, pairing, no UI. `lib/platform`: Android and Windows bridges. `lib/app.dart`: controller and settings. `lib/ui/strings.dart`: all texts in both languages.
- `android/app/src/main/kotlin/...`: file access, foreground service, network binding. `windows/runner`: tray, window, drag and drop.
- `installer/landrop.iss`, `tool/test_installer.ps1`, `.github/workflows/build.yml`.
- `tool/device/ui.sh`: helpers for driving the app on real devices.

## Build and test
- Flutter is not on PATH: `export PATH="$HOME/develop/flutter/bin:$PATH"`.
- `flutter analyze` and `flutter test` (39 tests, under a minute). `LANDROP_LARGE=1 flutter test test/large_file_test.dart` needs 9 GB of disk and about 8 minutes.
- There is no Visual Studio here, so Windows and signed Android builds come only from GitHub Actions. Get them with `gh run download <id> -n windows|windows-app|android`.
- A push to `main` cancels the previous run on `main`. Tag runs are not cancelled.

## Release
1. Raise `version` in `pubspec.yaml`, **including the number after `+`**, or Android refuses the update.
2. Write `docs/release-notes/vX.Y.Z.md` in Slovak. The release job reads it.
3. Wait for green CI on `main`, test that build, then push the tag `vX.Y.Z`. It must match `pubspec.yaml`.
4. Download the release, run `sha256sum -c SHA256SUMS.txt` and check the APK signer: SHA-256 starts with `1c34375f`.

The key and `key.properties` are in `~/.landrop-signing`, outside the repository. CI has them as secrets. The user was told to back them up; whether they did is not known.

## Lessons learned
- AOT removes fields that are never read. The single instance lock was released that way, so `release()` uses it.
- Use `package:material_ui/material_ui.dart`, not `package:flutter/material.dart`.
- `desktop_drop`, `tray_manager` and `window_manager` caused dependency conflicts, hence the own runner code.
- Samsung's numeric keyboard has no dot, so the IP field uses the URL keyboard.
- Dismissing the Windows firewall prompt creates a blocking rule that wins over an allow rule. The installer removes rules for its own program path first.
- With the PC display off, a dialog appeared only a while after waking it. Probably no frames are drawn then; not proven.
- First hotspot test: the PC dropped off the hotspot when data started and went back to home Wi-Fi. Cause unknown. It worked with auto-connect to the home network turned off.

## Testing on devices
- `uiautomator dump` fails while a transfer animates. Take a screenshot and tap coordinates.
- An Android device receives only with LanDrop in front or with "Prijímať aj na pozadí" on.
- Hand files to the Windows app with `landrop.exe <path>`; the running instance takes them.
- The user may confirm dialogs at the same time, so check the state before tapping.
- The PC has only Wi-Fi. Joining a hotspot cuts this session off, so run such a test as one script that always returns to the home network, plus a separate watchdog.
- Android Studio emulators named Altea belong to the user. `landrop_a10` and `landrop_a11` are ours.
- The file picker shows personal photos. Use only own test files in `Download/LDTest` and delete them afterwards.
