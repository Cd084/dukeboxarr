<p align="center"><img src="assets/icon/dukeboxarr-1024.png" alt="DukeBoxarr icon: a neon-lit jukebox with a spinning record" width="160"></p>

# DukeBoxarr

An old-school touch-screen jukebox for a Plex music library. Browse album "title strips", tap a song or punch in its number, and it joins the queue. When the queue runs dry, an AI DJ, or genre-matched random play, keeps the music going.

It's built with Flutter. It runs on Windows, Ubuntu and Android 15+. It's designed for a touch-screen laptop or a tablet connected to an amp. Extra tablets or PCs can be added as **wallboxes**, which add songs to the jukebox's queue from another room or table.

It can also run as a **server in Docker**: a jukebox with no screen of its own that plays on a Plex player, with its screen in any web browser. See [Docker](#docker-server--web-console).

DukeBoxarr is an independent, free project. It is not affiliated with or endorsed by Plex.

| | |
|---|---|
| ![The jukebox: album title strips with track numbers](docs/screenshots/jukebox.png) | ![Punching in a selection code](docs/screenshots/keypad.png) |
| ![The queue, with bump and remove](docs/screenshots/queue.png) | ![Search across artists, albums and songs](docs/screenshots/search.png) |

---

## Install

Download the file for your device from the [Releases](https://github.com/Cd084/dukeboxarr/releases) page, then follow the steps below. You need a Plex server with a music library.

### Windows

Run `DukeBoxarr-Setup-<version>.exe`.
- It installs for the current user without an admin prompt, into `%LOCALAPPDATA%\Programs\DukeBoxarr`.
- It adds a Start Menu shortcut, plus a desktop shortcut if you tick it.
- To **update**, run a newer installer. It closes DukeBoxarr if it's running and upgrades in place. Settings → About tells you when a new version is out, and **Download** opens its release page.
- Uninstall from Windows Settings → Apps. Settings, the library cache and album numbers are kept.

### Ubuntu 24.04 (or newer)

```sh
sudo apt install ./dukeboxarr_<version>_amd64.deb
```
- It installs to `/opt/dukeboxarr`, adds **DukeBoxarr** to the app menu, and adds a `dukeboxarr` command.
- apt pulls in the audio library (`libmpv2`).
- To **update**, install a newer .deb the same way. To remove it: `sudo apt remove dukeboxarr`.
- Settings and the library cache live in `~/.local/share/ca.dukebox.dukebox/`.

### Android 15 (or newer)
- Copy `DukeBoxarr-<version>.apk` to the tablet and open it.
- Android asks you to allow installing apps from that source (e.g. Files or your browser) the first time.
- To **update**, tap **Install** in Settings → About when a new version is out (Android asks you to confirm, and the first time to allow DukeBoxarr to install apps). Or install a newer APK the same way as the first. Settings and the library are kept.
- **Keep the screen on** (Settings → Display, on by default) stops the tablet sleeping while DukeBoxarr is open. The **Screensaver** (default after 1 hour without a touch) then keeps the panel from burning in, and turns the backlight right down.
- **Playing with the screen off:** while music plays, DukeBoxarr shows a "now playing" notification with lock-screen controls, and keeps the CPU and Wi-Fi awake so the stream from Plex isn't cut.
- **Settings → Background playback:** tap **Allow** so Android doesn't restrict DukeBoxarr's battery use. On Samsung tablets, also set Settings → Apps → DukeBoxarr → Battery → **Unrestricted**, and make sure DukeBoxarr isn't in "Sleeping apps".
- **Full screen** hides Android's status and navigation bars.

### Docker (server + web console)

The server is a jukebox without a screen, for a home server or NAS. It runs all the time, holds the queue, does random and AI play, and sends each song to a **Plex player**: a Plex app on a TV or streamer, Plexamp, or [HouseCast](https://github.com/Cd084/HouseCast). It has no speakers of its own.

Its screen is the **web console**: open `http://<server>:47474` in any browser to get the usual jukebox screen (albums, keypad, search, playlists, queue) and its Settings. DukeBoxarr apps can also pair with it as [wallboxes](#wallboxes), on the same port.

**Run it** with the [`docker-compose.yml`](docker-compose.yml) in this repository:

```sh
docker compose up -d
```

Or with `docker run`:

```sh
docker run -d --name dukeboxarr --restart unless-stopped --network host \
  -v ./data:/data -e DUKEBOXARR_NAME=Jukebox ghcr.io/cd084/dukeboxarr:latest
```

**Set it up:** open `http://<server>:47474`.
1. Sign in with Plex (or paste a token) and **Save & connect**. The server reads your library; this takes a minute or two for a big one.
2. Settings → Output → **Find Plex players**, and choose where the music plays.

**Networking:**
- **Host networking** (above) is simplest: DukeBoxarr apps find the server by themselves when pairing.
- With **published ports** instead (`-p 47474:47474 -p 47475:47475/udp`), the apps can't find it by themselves: type the server's address when pairing. Set `DUKEBOXARR_ADDRESS` so Settings shows the right address.
- On a **macvlan** network, give the container its own fixed IP on your LAN. Discovery works there too.

**Settings** (environment variables, all optional):

| Variable | |
|---|---|
| `DUKEBOXARR_NAME` | The name wallboxes and the Plex dashboard show. Default `Server`. |
| `DUKEBOXARR_PASSWORD` | A password for the web console. Without one, anyone on your network can open it, Settings included (a Settings PIN can lock those). |
| `DUKEBOXARR_PORT` | The port for the web console and wallboxes. Default `47474`. Wallboxes look for `47474`, so only change it if you type the address when pairing. |
| `DUKEBOXARR_ADDRESS` | The address shown for pairing wallboxes, if the container can't see its real one. |
| `PLEX_URL`, `PLEX_TOKEN`, `PLEX_LIBRARY` | Connect to Plex on the first start, instead of in the web console. |
| `TZ` | Time zone for the times in the log. |

**Data:** settings, the library cache and the album numbers are kept in `/data`. Keep that volume so numbers stay the same.

**Update:** `docker compose pull && docker compose up -d`. The web console comes with the server, so browsers get the new version when they reload.

**Good to know:**
- Keep it on your home network. If you want HTTPS, put a reverse proxy in front of it, at the root of its own (sub)domain.
- Requests made in the web console wait in the queue until a Plex player is chosen.
- Each browser keeps its own display settings (cards per screen, number keypad).
- The web console doesn't list other Plex Home users' playlists.
- The image is for x86-64 (amd64).

---

## Features

### The jukebox screen
- **Album title strips:** cards show the number, cover, title, artist, year and track list, 4 per screen by default.
- **No scrolling:** if an album has more tracks than fit, it continues on more cards marked `1/2`, `2/2`, and so on.
- **Page flipping:** swipe, tap the ◀ ▶ buttons, or hold them to flip quickly. The arrow and PgUp/PgDn keys also work.
- **A–Z bar:** jump to artists by first letter (`#` for numbers and symbols).
- **Highlighting:** the song now playing is highlighted, and queued songs are marked on their cards.

### Choosing songs
- **Tap** any song on a card to queue it.
- **Selection codes:** every album has a 4-digit number, and each track a 2-digit number. Album `0123`, track `05` is code **`012305`**.
  - **Keypad pop-up:** live preview of the album or song as you type; SHOW ALBUM jumps the grid to it.
  - **Keypad strip** (optional): a 0–9 strip under the A–Z bar.
  - **Keyboard:** number keys and Enter type codes directly.
- **Search:** artists (tap to filter the grid), albums (tap to jump), or songs (tap to queue, codes shown).
- **Genre filter:** narrow the grid to one or more genres. Filtered views keep the albums' real numbers.
- **Playlists:** your Plex audio playlists, plus those of your other Plex Home users, queued in order or shuffled.
  - Very large playlists (over 200 songs, e.g. "All Music") offer a random 25, 50 or 100 instead.
  - Empty smart playlists are hidden.

### The queue
- **First come, first served.** A request never interrupts the current song; it plays when that song ends.
- **Song overlap** (optional): songs blend into each other like on the radio. The next one starts a few seconds early while the ending song fades out.
- **No duplicates:** a song can't be queued twice, or while it's playing.
- **Next up:** the now-playing bar shows the next song, labelled *AI pick* or *random* when it isn't a request.
- **Queue screen:** the current song, the requests, then the lined-up AI or random picks. Each request has **BUMP** (make it play next) and **remove**, if allowed in Settings. **CLEAR** at the top empties the queue (after a confirmation) when Settings allow it; the current song keeps playing.

### Random play and the AI DJ
When the queue is empty, DukeBoxarr chooses the next song itself.
- **Genre random** (default): a random song weighted toward the genres of the last 15 plays. Songs people chose count 3× as much as random ones, so it follows the room rather than drifting.
- **AI DJ** (optional): a local model running in [Ollama](https://ollama.com) picks 5 songs that fit what people requested recently.
  - "Recently" is a window you choose in Settings: 1 to 24 hours. If nobody requested anything in that window, it follows whatever played.
  - It picks from a few hundred candidates in matching genres, skipping anything played recently.
  - It picks while the current song plays, so there's no gap. A new request makes it re-pick around that request.
  - If Ollama is slow or unreachable, DukeBoxarr falls back to genre random. The music never stops.

### Where the music plays
- **This device:** its speakers, or whatever it's plugged into.
- **A Plex player:** a Plex app on a TV or streamer, Plexamp, or [HouseCast](https://github.com/Cd084/HouseCast) for the whole house. DukeBoxarr stays in charge of the queue:
  - It tells the player which song to play and checks its progress every second to know when the song ends.
  - Pause and skip control the player.
  - If the player stops responding, playback switches back to this device and a warning appears in the top bar. (The [Docker server](#docker-server--web-console) has no speakers: it stops and keeps the queue, and play tries again.)

### Wallboxes
Wallboxes are extra tablets or PCs running DukeBoxarr, like the wall-mounted selectors at diner tables. The device that plays the music is **the jukebox**; a wallbox adds songs to its queue.
- **Same albums, same numbers:** a wallbox copies the jukebox's library and album numbers, and updates them when the jukebox re-syncs.
- **Shared queue:** it shows what's playing and the queue, and its requests join the same first-come, first-served queue. Requests are tagged with the wallbox's name, e.g. "from Patio".
- **Same rules:** the jukebox's queue settings (remove, skip, bump, clear, random play) apply on every wallbox.
- **No Plex sign-in needed:** a wallbox uses the jukebox's Plex connection for album art.
- **Pairing:** a wallbox is paired once with a 6-digit code shown on the jukebox. Paired wallboxes are named Wallbox 1, 2… and can be renamed or removed on the jukebox.
- The jukebox and wallboxes must be on the same network. See [Setting up wallboxes](#setting-up-wallboxes).

### Plex integration
- **Sign-in:** through plex.tv/link (DukeBoxarr gets its own revocable device token), or paste a token.
- **Library cache:** a local copy for instant start-up, and it can re-sync automatically. The old library stays usable during a sync, and a failed sync never damages it.
- **Fixed numbers:** album numbers stay the same as your library grows.
  - New albums get the next free numbers.
  - "Renumber" (in Settings) re-sorts everything A–Z.
  - Numbers are reset automatically if DukeBoxarr is pointed at a different Plex server.
- **Shows up in Plex** (optional):
  - Plays on this device appear in the Plex Dashboard and Tautulli as **"DukeBoxarr (*computer name*)"**.
  - Songs that play to the end count as plays.

### Kiosk-friendly
- **Settings PIN:** guests can't change anything without it.
- **Guest controls:** delete, skip, bump and clear each have their own switch.

### Battery care
- On a tablet or laptop with its charger on a **Home Assistant** smart plug, DukeBoxarr keeps the battery between two marks (80% and 40% by default), so it doesn't swell from sitting at 100% for years. See [Battery care](#battery-care-home-assistant).

### Updates
- DukeBoxarr checks GitHub for a new release about 30 seconds after it starts, then twice a day. A dot on the ⚙ button shows when one is out.
- **Android:** Settings → About → **Install** downloads the new APK and hands it to Android's installer.
- **Windows and Ubuntu:** **Download** opens the release page.
- It can be turned off in Settings → About.

---

## Selection numbers and singles

Many libraries contain thousands of one-track "albums" (loose singles). Giving each its own number would bury the real albums, so DukeBoxarr groups them:

| Release | How it appears |
|---|---|
| Album with **4+ tracks** | Its own number, e.g. `0123 · Black Dog Barking` |
| Singles/EPs by an artist with **3+ loose tracks** | One card per artist: `0456 · Singles & EPs — AC/DC` |
| Everyone else's loose tracks | Packed alphabetically into shared cards: `0789 · Singles · A–B` (20 songs each) |
| Album with **over 99 tracks** | Split into numbered parts: `(Part 1)`, `(Part 2)` |

All three thresholds can be changed in Settings → Catalogue numbering.

---

## Settings

Open with the ⚙ button. If a PIN is set, it's asked for first.

### Plex server
| Setting | What it does |
|---|---|
| Server URL | Your Plex server, e.g. `http://192.168.1.10:32400`. Use the plain `http://` LAN address. |
| Music library | Name of the Plex music library to use (default `Music`) |
| Switch user | Play as one of your Plex Home users (asks for their PIN if they have one). Their restrictions and play history apply. |
| Plex token / Sign in with Plex | Paste a token, or tap **Sign in with Plex** and enter the code shown at **plex.tv/link** |
| Save & connect | Tests the connection and saves |
| Re-sync library | Re-reads the whole library from Plex now |

### Queue
| Setting | Default | What it does |
|---|---|---|
| Allow removing songs from the queue | On | Shows the remove button in the queue |
| Allow skipping the current song | On | Shows the skip button |
| Allow bumping a queued song to the top | On | Shows **BUMP** in the queue |
| Allow clearing the whole queue | On | Shows **CLEAR** at the top of the queue |
| Random play when the queue is empty | On | Keeps music playing when nothing is requested |
| Song overlap (seconds) | 0 (off) | 0–12. The next song starts this long before the current one ends, while the ending song fades out, radio-style. 2–3 s is a good start. Applies when playing on this device; Plex players use their own crossfade. Skipping still cuts straight away. |

### AI DJ (Ollama)
| Setting | Default | What it does |
|---|---|---|
| Use AI for random play | Off | The AI picks the random songs. Needs Ollama. |
| Ollama URL | `http://localhost:11434` | Where Ollama runs |
| Load models / Model | none | Lists the models installed in Ollama so you can choose one. See [Choosing an AI model](#choosing-an-ai-model). |
| Follow songs requested in the last | 3 h | 1, 2, 3, 6, 12 or 24 hours of requests steer the AI |

The last AI error, if any, is shown in this section.

### Library sync
| Setting | Default | What it does |
|---|---|---|
| Automatically re-sync with Plex every | 24 h | Off, 6 h, 12 h, 24 h, 3 days or 7 days. Checked a minute after start-up, then every 15 minutes. |

### Output
| Setting | Default | What it does |
|---|---|---|
| Play music on | This device | **This device** or a Plex player. Tap **Find Plex players** to search; the Plex app must be open on the player. |
| Report playback to Plex | On | Shows DukeBoxarr in the Plex Dashboard and Tautulli, and updates play counts. Plays count toward the signed-in Plex user. |

### Wallboxes (on the jukebox)
| Setting | Default | What it does |
|---|---|---|
| Let wallboxes connect | Off | Lets wallboxes on your network connect. Shows this jukebox's address. |
| Jukebox name | This device's name | Shown on wallboxes, e.g. "Wallbox 1 → Lounge" |
| Pair a wallbox | — | Shows a 6-digit code for 5 minutes. Each code works once. |
| Paired wallboxes | — | Shows whether each one is connected, with **Rename** and **Remove**. A removed wallbox needs a new code. |
| Make this device a wallbox | — | Turns this device into a wallbox. It forgets its Plex sign-in; display settings and the Settings PIN are kept. |

On a wallbox, Settings shows **This wallbox** (its name, the jukebox it's paired with, and whether it's connected), **Reload library**, **Pair with a different jukebox** and **Make this device the jukebox**, plus Security, Display and About. Everything else comes from the jukebox.

### Battery care (Home Assistant)
Shown only on devices with a battery. Each device (the jukebox and each wallbox) has its own.

| Setting | Default | What it does |
|---|---|---|
| Home Assistant URL / Long-lived access token | — | Where Home Assistant is, and a token from your Home Assistant profile → Security. Any user works; it needn't be an administrator. **Connect** saves them and lists Home Assistant's switches. |
| Charger plug | None | The switch the charger is plugged into. None = battery care off. |
| Turn the charger off at | 80% | The plug goes off at or above this |
| Turn it back on at | 40% | The plug goes on at or below this. In between, the plug is left alone. |
| Report the battery to Home Assistant | On | Every minute, as a Battery sensor (see below) |

### Security
| Setting | Default | What it does |
|---|---|---|
| Settings PIN | Off | 4–8 digits, entered twice. **Set PIN**, **Change PIN** or **Remove**. |

### Display
| Setting | Default | What it does |
|---|---|---|
| Full screen | Off | Full-screen window, remembered between launches. **F11** toggles it, unless a Settings PIN is set. |
| Screensaver | 1 hour | After this long without a touch (Off, 5 min – 4 hours), a black screen with slowly drifting "Touch to open DukeBoxarr" text (and the song playing) covers the app so nothing burns into the screen. On Android it also turns the backlight right down. The first touch only wakes it. **Try it** shows it now. Set per device; not in the web console. |
| Show other Plex Home users' playlists | On | Lists their playlists under yours on the Playlists screen. PIN-protected users (other than the account owner) are skipped. |
| Show number keypad under the A–Z bar | Off | Always-visible 0–9 strip with code display, **GO** (show album) and **SELECT** |
| Album cards per screen | 4 | 2–6. In landscape, 5–6 cards use two rows; in portrait, 3+ cards use two rows. |

### About
| Setting | Default | What it does |
|---|---|---|
| Check for new versions | On | Checks GitHub for a new release soon after start-up and twice a day. **Check now** checks straight away. |

### Catalogue numbering
| Setting | Default | What it does |
|---|---|---|
| Releases with fewer tracks than this count as singles | 4 | Below this, a release is grouped with singles instead of getting its own number |
| Artists with this many singles get their own card | 3 | Otherwise their singles go into shared "Singles · A–B" cards |
| Songs per shared "Singles" card | 20 | 10–40 |
| Renumber all albums | — | Re-sorts all numbers A–Z. Printed or remembered codes will change. |

### Setting up wallboxes

1. **On the jukebox:** open Settings → Wallboxes, turn on **Let wallboxes connect**, and optionally give the jukebox a name.
2. Press **PAIR A WALLBOX**. A 6-digit code appears.
3. **On the new device:** install DukeBoxarr, and on the first-run screen choose **This device is: A wallbox**.
4. Press **Find jukeboxes** and pick yours, or type the address shown on the jukebox.
5. Enter the code and press **PAIR**. The wallbox copies the library and is ready.

Things to know:
- The jukebox listens on **TCP port 47474**, and on **UDP port 47475** for **Find jukeboxes**. Windows asks once whether to allow DukeBoxarr through the firewall: allow it on private networks.
- If **Find jukeboxes** finds nothing (some routers block broadcasts), type the jukebox's address instead.
- If the jukebox is off or unreachable, the wallbox keeps trying to reconnect and says it's not connected.
- Wallboxes show the jukebox's own playlists, but not those of other Plex Home users.

### Choosing an AI model

The AI DJ needs a small, fast, non-reasoning model that follows instructions well and knows music. DukeBoxarr switches off "thinking" for models that support it. Big reasoning models are slower and pick no better.

**Recommended**
| Model | Size on GPU | Why |
|---|---|---|
| **`qwen3.5:4b`** ⭐ | ~3–4 GB | Best picks in testing, and the fastest. The default choice. |
| `qwen3.5:9b` | ~6–7 GB | Also good, a little slower. A fine choice if you already have it, e.g. shared with [B-Side](https://github.com/Cd084/B-Side). |
| `llama3.1:8b` | ~5–6 GB | Usable. Leans toward classic rock and chart hits. |

**Not recommended**
- `gemma4:e4b` and `qwen2.5:7b-instruct` returned valid picks, but often off-style (pop songs after a hard-rock request).
- 27B+ and reasoning models (e.g. `deepseek-r1`) are much slower, with no better results for this job.

**Test results:** one run per model, three Airbourne songs as the requests, candidates all tagged just "Pop/Rock" by Plex. Plex genres are broad, so the model's own music knowledge decides the fit.

| Model | Time (model loaded) | Picks |
|---|---|---|
| qwen3.5:4b | ~10 s | Metallica, AC/DC, Halestorm, Sum 41, Green Day |
| qwen3.5:9b | ~14 s | AC/DC ×2, Guns N' Roses, Airbourne (live), Arctic Monkeys |
| llama3.1:8b | ~13 s | Springsteen, Def Leppard ×2, Whitesnake, AC/DC |
| qwen2.5:7b-instruct | ~14 s | Tina Turner, KISS, Elton John, AC/DC, Joe Cocker |
| gemma4:e4b | ~10 s | Lenny Kravitz, Harry Styles, Sabrina Carpenter, Shawn Mendes, Kim Wilde |

**Notes**
- Times are from an older 2× Nvidia P40 server.
- The first request after the model has been unloaded takes 20–50 s longer while Ollama loads it. DukeBoxarr keeps the model loaded for 30 minutes after each use.
- DukeBoxarr picks during the current song, so any model that answers in well under a song's length is fine.
- Install a model with `ollama pull qwen3.5:4b`, then choose it under Settings → AI DJ → Load models.

You can compare models on your own library with the live test (see [Building](#building)).

---

## Tips

- **Use a separate Plex user for DukeBoxarr.** Create a Plex Home or managed user (e.g. "Jukebox") and sign DukeBoxarr in as it. Guests' plays then stay out of your own history and recommendations, and Tautulli can mute notifications for just that user.
- **A Plex player isn't found:**
  1. Open Plex on the device first, signed in to the same account. Players such as [HouseCast](https://github.com/Cd084/HouseCast) that register with Plex per Home user are found for the user DukeBoxarr plays as.
  2. Make sure it allows remote control ("Advertise as player").
  3. On the server, check that Settings → Network → *Enable local network discovery (GDM)* is on.
- **Forgot the Settings PIN:** close DukeBoxarr and delete the `flutter.adminPin` line from `%APPDATA%\ca.dukebox\dukebox\shared_preferences.json`.
- **Where data lives (Windows):**
  - Settings: `%APPDATA%\ca.dukebox\dukebox\shared_preferences.json`
  - Library cache and album numbers: `%APPDATA%\ca.dukebox\dukebox\dukebox\` (`library.json`, `numbers.json`)
  - These folders, and the package id `ca.dukebox`, still use the project's original name "dukebox". Changing them would lose existing settings and album numbers.

---

## Battery care (Home Assistant)

A tablet or laptop left on its charger at 100% for years swells its battery. Put the charger on a smart plug that Home Assistant can switch, then in **Settings → Battery care** enter Home Assistant's address and a long-lived access token, tap **Connect** and choose the plug. DukeBoxarr then checks the battery every minute and:

- turns the plug **off** when the battery reaches the high mark (default 80%)
- turns it back **on** at the low mark (default 40%)
- leaves it alone in between, so it doesn't flick on and off

If DukeBoxarr can't tell the battery level, it turns the plug on, to be safe.

**Safety automation.** DukeBoxarr can only turn the plug back on while it's running. It also reports the battery to Home Assistant once a minute (**Report the battery to Home Assistant**, on by default), the way Home Assistant's own phone apps do: the device appears as **DukeBoxarr** (a wallbox as **DukeBoxarr *its name***) under Settings → Devices & services → Mobile App, with a Battery sensor, usually `sensor.dukeboxarr_battery`. Settings shows the actual name once it exists. Add this automation so that Home Assistant turns the plug on if those reports stop, for example when the app has been closed or the Wi-Fi is down. Change the sensor and `switch.tablet_charger` to yours:

```yaml
alias: DukeBoxarr charger safety
triggers:
  - trigger: template
    value_template: >
      {{ states.sensor.dukeboxarr_battery is none
         or now() - states.sensor.dukeboxarr_battery.last_updated > timedelta(minutes=10) }}
    for: "00:01:00"
  - trigger: homeassistant
    event: start
conditions:
  - condition: state
    entity_id: switch.tablet_charger
    state: "off"
actions:
  - action: switch.turn_on
    target:
      entity_id: switch.tablet_charger
mode: single
```

Home Assistant forgets the sensor when it restarts, until the next report. The `start` trigger turns the plug on after a restart, and DukeBoxarr turns it off again if the battery is still full.

On Android, set DukeBoxarr's battery use to **Unrestricted** (Settings → Background playback) so Android doesn't stop it while the charger is off. This is the same scheme as [Porchlight](https://github.com/Cd084/Porchlight)'s.

## Privacy

- DukeBoxarr talks to:
  - **plex.tv**, for sign-in and Plex Home profiles;
  - **your Plex server**;
  - **Plex players** on your network, if you choose one as the output;
  - **your Ollama server**, if you turn on the AI DJ;
  - **GitHub**, to check for new versions (can be turned off);
  - **your Home Assistant**, if you set up battery care;
  - **wallboxes** on your network, if you turn them on. Only paired wallboxes can see the library or add songs.
- The Docker server's **web console** is open to your network unless you set `DUKEBOXARR_PASSWORD`. Browsers never get your Plex token: the server fetches album art and playlists for them.
- There are no ads, no analytics and no tracking.
- With **Report playback to Plex** on, plays appear in your Plex server's history like any other Plex app's.

## Problems and ideas

Please [open an issue](https://github.com/Cd084/dukeboxarr/issues). Include:
- your device and operating system;
- the DukeBoxarr version (Settings → About);
- what you did, what you expected, and what happened instead.

---

## Building

You need the [Flutter SDK](https://docs.flutter.dev/get-started/install). For Windows builds you also need Visual Studio 2022, or its Build Tools, with the C++ desktop workload. Audio playback uses [media_kit](https://pub.dev/packages/media_kit) (libmpv), which is downloaded during the build.

```sh
flutter run -d windows               # run in debug mode (press r to hot reload)
flutter build windows --release      # build to build\windows\x64\runner\Release\dukeboxarr.exe
flutter test                         # unit tests
```

**The Docker server** (`bin/server.dart`) is plain Dart, with no Flutter: the jukebox core in `lib/` avoids Flutter there (see `lib/core/`). Its web console is the Flutter app built for the web, which switches to console mode in a browser.

```sh
docker build -t dukeboxarr .                       # the image
./tool/build_server.sh                             # just the server, to build/server/
flutter build web --release --no-web-resources-cdn # just the web console, to build/web/
DUKEBOXARR_WEB=build/web DUKEBOXARR_DATA=/tmp/dbx build/server/dukeboxarr-server
```

### Releasing

**Make a release:**
1. Bump `version:` in `pubspec.yaml`.
   - Use `X.Y.Z+build` and raise the build number every release.
   - The version appears in Settings → About, in the .exe's file properties, in the installer and in Plex.
2. Add an entry to `CHANGELOG.md`.
3. Build:
   ```powershell
   .\tool\build_installer.ps1     # needs Inno Setup 6: winget install JRSoftware.InnoSetup
   ```
   This builds the release, bundles the Visual C++ runtime DLLs, and writes `installer\Output\DukeBoxarr-Setup-<version>.exe`.
4. Commit, then tag: `git tag vX.Y.Z` and `git push --tags`.
   - Pushing the tag starts the **Release** GitHub Action.
   - It builds the Windows installer, the Ubuntu .deb and the Android APK on GitHub's machines and attaches them to the GitHub Release for that tag.
   - It also pushes the Docker image to `ghcr.io/cd084/dukeboxarr` as `:<version>` and `:latest`.
   - Installed copies find the new release through the update check, so attach the APK and installers with their usual names (`.apk`, `-Setup-<version>.exe`, `.deb`).
   - The APK is signed with the release key, stored as the `ANDROID_KEYSTORE_BASE64` and `ANDROID_KEYSTORE_PASSWORD` repository secrets.
   - Releases are not marked as pre-releases: the in-app update check only sees GitHub's "latest release".

**Build the Android APK:** `.\tool\build_android.ps1`
- It writes `installer\Output\DukeBoxarr-<version>.apk`.
- It needs the Android SDK and JDK 17+ (`flutter doctor` checks both).
- It signs with the release key from `android\key.properties`, a file kept out of git.
- **Keep that key safe:** Android only installs an update over an existing copy if both are signed with the same key.

**Build the Ubuntu .deb yourself:**
- On Ubuntu 24.04: `./tool/build_linux.sh` (the required packages are listed at the top of the script).
- From Windows: `.\tool\build_linux_wsl.ps1`, which builds inside an `Ubuntu-24.04` WSL distro.
- The .deb is written to `installer/Output/`.

There's an optional live test of the AI DJ against your own Ollama and cached library:

```powershell
$env:DUKEBOX_LIVE=1; $env:OLLAMA_URL='http://<ollama-host>:11434'; $env:AI_MODEL='qwen3.5:9b'; $env:SEED_ARTIST='AC/DC'
flutter test test/ai_dj_live_test.dart
```

### Project layout
| Path | Purpose |
|---|---|
| `lib/plex_client.dart` | Plex server and plex.tv API: library, playlists, players, sign-in, progress reports |
| `lib/library.dart` | Library cache, auto-sync, catalogue numbering and singles grouping |
| `lib/jukebox.dart` | Queue, playback, random/AI look-ahead, history, Plex reporting (`HostJukebox`); a wallbox mirrors it (`WallboxJukebox`) |
| `lib/ai_dj.dart` | Ollama song picker |
| `lib/output.dart` | Outputs: this device (media_kit) and remote Plex player |
| `lib/wallbox/` | Wallboxes: the jukebox's server (`host.dart`), the wallbox side (`client.dart`) and the messages they share (`protocol.dart`) |
| `lib/updates.dart` | GitHub release check and Android self-update |
| `lib/battery_care.dart`, `lib/device_battery*.dart` | Battery care: reads this device's battery and switches the charger plug in Home Assistant |
| `lib/admin.dart` | What the jukebox's Settings screen does: directly, or on the server from the web console |
| `lib/core/` | Small stand-ins so the jukebox core also runs without Flutter (the server) and in a browser |
| `bin/server.dart`, `lib/server/` | The Docker server, and its web console's server side |
| `lib/console/` | The web console: the server's screen in a browser |
| `Dockerfile`, `server/pubspec.yaml`, `tool/build_server.sh` | Building the server and the Docker image |
| `lib/settings.dart` | All settings and their defaults |
| `lib/ui/` | Screens: grid, cards, keypad, search, playlists, queue, settings, PIN |
| `installer/dukeboxarr.iss` | Inno Setup installer script |
| `tool/build_installer.ps1` | Builds the Windows release and installer |
| `tool/build_linux.sh` / `build_linux_wsl.ps1` | Builds the Ubuntu .deb (on Linux, or via WSL from Windows) |
| `linux/packaging/` | Linux menu entry and icon |
| `tool/build_android.ps1` | Builds the signed Android APK |
| `tool/make_icons.py`, `assets/icon/` | Draws the app icon and writes it out for every platform (`python tool/make_icons.py`) |
| `android/app/proguard-rules.pro` | Stops release-build code shrinking from breaking plugins |
| `.github/workflows/release.yml` | Builds the installers and the Docker image for each release tag |

---

## Related projects

- **[HouseCast](https://github.com/Cd084/HouseCast)**: whole-house synchronized audio for Plex, using old Android phones as speakers. Choose HouseCast as DukeBoxarr's Plex player and every room plays the jukebox in sync.

---

## Licence

Copyright © 2026 Cd084.

DukeBoxarr is free software: you can share and change it under the terms of the [GNU General Public License v3.0](LICENSE). If you distribute a modified version, you must make its source code available under the same licence. It comes with no warranty.
