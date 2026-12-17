# In the Mood

A SwiftUI iOS app that plays music from your Spotify **or Apple Music**
library, matched to a "vibe" slider. Slide toward **Chill** or **Hype** and it
immediately switches to a track whose tempo + energy match.

## How it works

- **Choose a service** — one at a time; switch anytime from the ⋯ menu.
  - **Spotify** — OAuth (Authorization Code + PKCE) via
    `ASWebAuthenticationSession`; tokens live in the Keychain. Playback
    remote-controls your real Spotify app via the Web API player endpoints —
    the app streams nothing itself, so Spotify must be running on some device.
    **Spotify Premium required.**
  - **Apple Music** — MusicKit. Songs play **in-app** via
    `ApplicationMusicPlayer`. **Apple Music subscription + paid Apple
    Developer membership required** (see setup below). Playback works on a
    real iPhone only, not the simulator.
- **Whole library by default** — after connecting, the app loads
  Everything (liked songs + all playlists, deduped). Narrow it from ⋯ →
  Choose music.
- **Intensity slider** — chill at the bottom, intense at the top; the screen
  shows a mood word, not a BPM number. Tracks are matched on a blend of
  tempo, energy, loudness and danceability (`AppConfig.matchMode` switches
  to tempo only; weights in `VibeEngine.blendWeights`). Releasing the
  slider picks a near-match (with slight randomness, avoiding recent
  repeats) and starts it right away. The whole screen slows down and cools
  off as you drag down, and speeds up and heats up as you crank it.
- **Tempo/energy data** — Spotify deprecated its audio-features endpoint in
  Nov 2024, so features come from the free [ReccoBeats](https://reccobeats.com)
  API and are cached on disk. Spotify tracks are looked up by ID; Apple Music
  tracks are matched via text search + ISRC (slower the first time — progress
  is shown — then cached forever). Unknown tracks are excluded from matching
  (or scored neutral if too few are covered).

## Setup (one time, ~5 minutes)

1. Go to the [Spotify Developer Dashboard](https://developer.spotify.com/dashboard)
   and log in with your **Premium** account (required to create apps since
   Feb 2026).
2. Click **Create app** and fill in:
   - **App name / description**: anything (e.g. "In the Mood").
   - **Redirect URI**: `in-the-mood://callback` — must match exactly.
   - **Which API/SDKs are you planning to use?**: check **Web API** and
     **iOS**.
   - Under the app's **iOS** settings, add the bundle ID
     `com.jx3software.inthemood`. The one-tap start (Spotify iOS SDK) is
     refused without it.
3. Save, open the app's **Settings**, and copy the **Client ID**
   (no client secret needed — the app uses PKCE).
4. Paste it into [`InTheMood/AppConfig.swift`](InTheMood/AppConfig.swift):

   ```swift
   static let clientID = "your-client-id-here"
   ```

5. Build and run:

   ```bash
   xcodebuild -project InTheMood.xcodeproj -scheme InTheMood \
     -destination 'platform=iOS Simulator,name=iPhone 16 Pro' build
   ```

   or open `InTheMood.xcodeproj` in Xcode and hit Run.

Your app stays in Spotify's Development Mode — that's fine for personal use.
Only the dashboard owner (and users you allowlist under User Management) can
connect.

## Apple Music setup (one time)

1. Join the paid [Apple Developer Program](https://developer.apple.com/programs/)
   ($99/yr) — MusicKit cannot be enabled on free accounts.
2. In [Certificates, Identifiers & Profiles → Identifiers](https://developer.apple.com/account/resources/identifiers/list),
   create (or edit) the App ID for **`com.jx3software.inthemood`** (explicit
   bundle ID).
3. On that App ID, open the **App Services** tab and check **MusicKit**. Save.
   (There is no "MusicKit capability" to add in Xcode — this portal checkbox
   is the entire setup.)
4. In Xcode: target **InTheMood** → Signing & Capabilities → select your
   Team.
5. Run on a real iPhone signed into the Apple ID that has the Apple Music
   subscription. Note: MusicKit registration can take a few minutes to
   propagate — a token error right after enabling usually resolves by waiting
   and relaunching.

## Notes & limitations

- **Starting.** While nothing is playing, the player shows a **Start
  listening** card. It picks a song for the current mood and plays it.
  Under the button it says where: "Plays on <device>" when a Spotify
  Connect device is open (phone, Mac, speaker; the Web API starts it there
  with no app switch), with **Change** to pick another. The ⋯ menu has the
  same **Play on…** list (`PUT /me/player` moves playback).
- **No Spotify device open.** The app uses the Spotify iOS SDK
  (`SPTAppRemote.authorizeAndPlayURI`, added with Swift Package Manager):
  Spotify opens for a moment, starts the song and returns to
  `in-the-mood://callback`. From then on the phone is a Connect device and
  everything runs on the Web API again; the App Remote connection isn't
  kept. The first time, Spotify asks you to allow In the Mood.
- **If that can't work** (Spotify not installed, or it didn't start within
  ~8 s of coming back), the card switches to **Open Spotify to start**, with
  an **Open Spotify** button (or **Get Spotify** to the App Store). When
  you come back to In the Mood, the waiting song starts by itself.
- The simulator can't install Spotify, so there it always shows the "Open
  Spotify" card, unless Spotify is open on your Mac or phone, in which case
  it plays there.
- "Everything" mode caps at 2,000 tracks (see `AppConfig.maxTracks`).
- Vibe tuning knobs: match mode and tempo range in `AppConfig.swift`, blend weights in `VibeEngine.swift`.
- Visuals pulse on the playing song's beat, timed from its tempo and playback position (Spotify's beat-grid endpoint is closed to this app, so the first beat is assumed at 0:00).
