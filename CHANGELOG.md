# Changelog

DukeBoxarr's version lives in `pubspec.yaml` (`version: X.Y.Z+build`). Each release gets a git tag `vX.Y.Z` and an installer built with `tool\build_installer.ps1`.

## 0.19.1 — 2026-12-23

- **Screensaver setting in the web console:** the Docker server's web console showed the screensaver after an hour but had no way to change it or turn it off. Settings → Display (this browser) now has the **Screensaver** setting and **Try it**. Like the other display settings there, it's kept per browser, so turning it off on one computer doesn't change it on the others.

## 0.19.0 — 2026-12-19

- **Screensaver:** after an hour without a touch, a black screen with slowly drifting, dim "Touch to open DukeBoxarr" text (and the song that's playing) covers the app, so the album grid and buttons don't burn into the screen. On Android it also turns the backlight right down. The first touch only wakes the screen; it never presses a button underneath. Change the time or turn it off in Settings → Display → **Screensaver** (Off, 5 minutes up to 4 hours); **Try it** shows it straight away. Each jukebox and wallbox has its own setting.

## 0.18.2 — 2026-12-19

- **Add a whole card:** each card now has an **ADD ALL** button in its number strip that queues every song on the card. If some of them are already playing or queued, it says how many and asks whether to add the rest. On albums spread over several cards it asks whether to add just this card or the whole album. Turn it off in Settings → Queue → **Allow adding a whole card** (on by default; wallboxes and the web console follow the jukebox's setting).

## 0.18.1 — 2026-12-19

- **A–Z letters work again:** tapping any letter jumped to the same page (an artist sorted as "[unknown]") and then did nothing. The jump compared letters in uppercase, where "[" sorts after "Z". Selections that start with a symbol or digit now only count for **#**.

## 0.18.0 — 2026-12-18

- **Battery care (Home Assistant):** on a tablet or laptop, DukeBoxarr can keep the battery between two marks so it doesn't swell from sitting at 100% for years. Put the charger on a smart plug in Home Assistant, then in Settings → **Battery care** enter Home Assistant's address and a long-lived access token and choose the plug. DukeBoxarr turns the plug off at the high mark (default 80%) and back on at the low mark (default 40%). It also reports the battery to Home Assistant every minute, as a sensor on a "DukeBoxarr" device in the Mobile App integration, so a Home Assistant automation can turn the plug back on if DukeBoxarr stops (see the README). Works on the jukebox and on wallboxes; the section only appears on devices with a battery.
- **Bigger A–Z letters on tablets:** the tool buttons (Keypad, Random, Search, Playlists) are now stacked 2×2, and each letter is its own button at least 40 dp wide, in one or two rows. On narrow screens (portrait tablets) the letters get a full-width strip above the page arrows. Before, a tablet squeezed the letters to about 14 dp each in landscape and to almost nothing in portrait, so they were hard or impossible to tap.

## 0.17.2 — 2026-12-12

- **New app icon:** a neon-lit jukebox with a spinning record, in DukeBoxarr's own colours, replacing the default Flutter icon on Windows, Linux, Android and the web console. On Android it reshapes to fit your launcher and supports themed (single-colour) icons. `tool/make_icons.py` regenerates all icons.

## 0.17.1 — 2026-12-12

- Same as 0.17.0. 0.17.0 has no release downloads: its Windows build stopped because GitHub's Windows build machines no longer include `unzip` (fixed).

## 0.17.0 — 2026-12-12

- **Clear queue:** a **CLEAR** button at the top of the queue removes every requested song (after a confirmation); the current song keeps playing. It has its own switch, Settings → Queue → **Allow clearing the whole queue**, on by default. Like the other queue rules it applies on wallboxes and can be set from the web console. A wallbox only clears the songs it saw, so a request that arrives at the same moment survives.

## 0.16.2 — 2026-12-02

- Same as 0.16.0. 0.16.0 and 0.16.1 have no release downloads: their builds stopped on a release-workflow problem and a flaky test (both fixed).

## 0.16.0 — 2026-12-02

- **Docker server with a web console.** DukeBoxarr can run as a server: a jukebox with no screen of its own that plays on a Plex player and runs all the time. Its screen is a web page (`http://<server>:47474`) with the usual albums, keypad, search, playlists and queue, plus its Settings. DukeBoxarr apps pair with it as wallboxes. The image is `ghcr.io/cd084/dukeboxarr`; see the README.
- When nothing can play a request (a server with no Plex player chosen), the song waits in the queue and the message says so, instead of "Now playing".

## 0.15.0 — 2026-12-01

- **Random button** on the bottom bar: picks a random selection (within the current filter, if any) and shows it as the first card, followed by the cards after it. Page flips carry on from there; the letter bar goes back to normal pages.
- **iPad/iPhone builds are discontinued.** 0.13.2 is the last release with an `.ipa`; DukeBoxarr is now built for Windows, Ubuntu and Android.
- The README now covers wallboxes and the update check.
- The update check also finds releases marked as pre-releases. 0.14.0 couldn't see them, so releases are no longer marked as pre-releases.

## 0.14.0 — 2026-11-30

- **Wallboxes:** extra tablets or PCs running DukeBoxarr can add songs to the jukebox's queue from another room or table. They show the same albums under the same numbers, plus the queue and what's playing. Requests show who made them ("from Bar"). The jukebox's queue settings (remove, skip, bump, random play) apply on wallboxes too.
  - On the jukebox: Settings → Wallboxes → turn on **Let wallboxes connect**, then **Pair a wallbox** to show a 6-digit code. Paired wallboxes are named Wallbox 1, 2… and can be renamed or removed there.
  - On the new device: choose **A wallbox** on the first-run screen, press **Find jukeboxes** (or type the address the jukebox shows), and enter the code. A wallbox needs no Plex sign-in: it copies the jukebox's library and uses its Plex connection for artwork.
  - Settings can switch a device between jukebox and wallbox later.
  - The jukebox listens on TCP port 47474 (and UDP 47475 for discovery). Windows asks once whether to allow it through the firewall.
- **Find Plex players now finds HouseCast** (and other players registered per Plex Home user) when the jukebox plays as a Home user other than the account owner. If you switched user before updating, pick the user again in Settings.
- **Update check:** DukeBoxarr looks for new releases on GitHub soon after it starts and twice a day (Settings → About, can be turned off). A dot on the Settings button shows when one is out. On Android, **Install** downloads the new APK and Android asks you to confirm. On Windows and Linux, **Download** opens the release page.

## 0.13.2 — 2026-11-24

- **DukeBoxarr is now free software under the GPL-3.0 licence.** Settings → About shows the licence notice and where to find the source code.
- The README has screenshots and a new Install section.

## 0.13.1 — 2026-11-15

- **Android: the stream keeps going with the screen off.** While music plays, DukeBoxarr now holds a wake lock and a Wi-Fi lock (like Plexamp/Spotify), so a real tablet's Wi-Fi no longer dozes and drops the connection to Plex. Both are released when paused or when the queue ends.
- **Settings → Background playback (Android):** shows whether Android restricts DukeBoxarr's battery use, with an **Allow** button for Android's own prompt to make it unrestricted. It also lists the extra Samsung settings to check.

## 0.13.0 — 2026-11-15

- **Android: keeps playing with the screen locked.** Playback now runs as a media playback service (audio_service), with a "now playing" notification and play/pause/skip on the lock screen, in the notification shade and from Bluetooth/headset buttons (also on iPad). Android previously cut DukeBoxarr's network in Doze, so songs failed to load and the queue was skipped empty.
- **Network trouble no longer empties the queue:** a song that fails to load is retried 3 times. If Plex can't be reached, playback stops with a message and the queue is kept, with failed requests back in front.

- **iPad / iPhone (iOS 15+):** an unsigned `.ipa` is built for each release, to install by sideloading with SideStore or AltStore. The app is set up to allow plain-http connections to Plex and Ollama on the home network, ask for local-network access, and keep playing in the background. Plex shows the device by its name.

## 0.12.0 — 2026-10-23

- **Song overlap** (Settings → Queue): 0–12 seconds, off by default. The next song starts that long before the current one ends, while the ending song fades out, radio-style. Applies when playing on this device; skipping still cuts straight away.
- The Android APK is now built and signed by the release workflow and attached to each release.

## 0.11.0 — 2026-10-22

- **Android app (Android 15+):** a signed APK (`tool/build_android.ps1`). Tested on an Android 15 tablet emulator: setup, library sync, browsing and playback.
- **Keep the screen on** setting (on by default): stops a tablet or PC from sleeping while DukeBoxarr is open.
- On Android, Plex shows the device as its model name (e.g. "DukeBoxarr (Google Pixel Tablet)").

## 0.10.2 — 2026-10-22

- **Shared playlists:** the Playlists screen also lists other Plex Home users' playlists, in a section per user. Each playlist is read with its owner's access. This can be turned off in Settings → Display.
- **Full screen:** Settings → Display → Full screen, remembered between launches. F11 toggles it unless a Settings PIN is set.

## 0.10.1 — 2026-10-21

- **Plex Home users:** Settings → Switch user lists your Home users (asking for a PIN where one is set). DukeBoxarr then browses and plays as that user, so restrictions and play history follow them. The account sign-in is kept, so switching doesn't need a new sign-in.

## 0.10.0 — 2026-10-21

- **Ubuntu 24.04+ support:** a .deb package (`tool/build_linux.sh`, or `tool/build_linux_wsl.ps1` from Windows) with an app-menu entry and a `dukeboxarr` command.
- **Automated releases:** pushing a `vX.Y.Z` tag builds the Windows installer and the Ubuntu .deb on GitHub and attaches them to the release.

## 0.9.0 — 2026-10-21

The first versioned release.

- **Jukebox grid:** album title strips with no scrolling (long albums continue on more cards), A–Z jump, swipe and hold-to-flip.
- **Selection codes:** 4-digit album + 2-digit track. Use the pop-up keypad, the optional on-screen keypad strip, or the keyboard.
- **Queue:** first come, first served. Requests never interrupt the current song. Bump to top, remove, skip; each can be switched off.
- **Random play:** genre-weighted from recent plays, or the **AI DJ** (Ollama), steered by requests from the last 1–24 hours.
- **Search, genre filter and Plex playlists:** large playlists offer a random sample.
- **Output:** this device or a Plex player (TV, streamer, Plexamp), with automatic fallback to this device.
- **Plex:** plex.tv/link sign-in, cached library with auto-sync, stable album numbers, and playback reported to the Plex Dashboard and Tautulli.
- **Settings PIN** for kiosk use.
- **Windows installer:** per-user install, Start Menu and optional desktop shortcut, in-place upgrades.
