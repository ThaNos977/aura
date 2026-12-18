<p align="center"><img src="docs/icon.png" width="128" alt="Aura icon"></p>

<h1 align="center">Aura</h1>
<p align="center"><b>Your music, your aura.</b> A Spotify companion for macOS that turns your screen into the song.</p>

---

## What it does

- **A living stage.** Behind everything, slowly turning, blurred copies of the cover flow through a liquid field (drawn on the GPU), tinted by the song's mood and swelling with the bass.
- **Songs that land.** On every song change the old cover shrinks and loses color, the stage morphs to the new palette, the new cover drops in from the side you skipped toward, and the title types itself in letter by letter. On the first beat, the edge light flashes in the new colors.
- **Lyrics you can see being sung.** Each word fills as it's sung; held notes stretch and glow; background vocals in parentheses float on their own. Real word timing is used when the lyrics have it.
- **Five signature lyric looks (plus Mix):**
  - **3D Kinetic:** extruded words swing in on the beat, paired with expressive inline emojis.
  - **Messages:** lyrics arrive as iMessage bubbles, Apple Pay cards, and Apple Maps location cards.
  - **Constellation:** words become twinkling star nodes connected by glowing lines.
  - **Kinetic Poster** (default): every line is set as a poster, with the line's key words in huge type, landing as they're sung.
  - **Stage:** calm left-aligned lines; the current one is sharp, the rest fall out of focus.
  - **Mix:** smoothly rotates through all five looks.
- **Mood lighting.** Aura measures energy, tempo, brightness and bass from Spotify's audio on your Mac and places each song on the mood wheel (excited, happy, content, calm, sad, low, tense, intense). Mood shapes colors, motion speed and how hard the light hits.
- **Full RGB control.** Album + Mood (with a slider between them), Solid, Gradient, Rainbow or Section shift (a new color at each drop). Beat sync, bass pulse, beat strobe (off by default, capped at 3 flashes a second), breathe or still. Brightness, saturation, speed, reactivity, thickness, and which screen edges light up. Color wheel, hex, eyedropper and saved presets.
- **Three ways to play:** a big window (full artwork or a tilting cover card that follows your mouse), full screen, and a floating mini player.
- **Away mode:** after a few idle minutes, the stage, lyrics and controls fill the screen. No clock: just the music.
- **Controls:** play/pause, previous/next, ±15 seconds, scrubbing over a trace of the song's loudness, Up Next, and a volume slider for your Mac's output (AirPods included).
- **Considerate:** battery saver on battery or Low Power Mode, follows Reduce Motion, rests when nothing plays, optional launch at login, checks GitHub for updates.

## Privacy

- **No screen recording, no microphone.** Beat detection uses a Core Audio *process tap* on **Spotify's own processes only**, so audio from other apps never reaches Aura. Each buffer is reduced to a few numbers (loudness, bands, beat, brightness, tempo), then dropped. Nothing is saved.
- **Spotify sign-in** uses OAuth with PKCE, so no client secret is shipped. The refresh token lives in your Keychain.

## Requirements

- macOS 14.2+ (Apple silicon or Intel)
- Spotify **Premium**. Spotify only allows Web API playback control for Premium accounts, and your developer app must be owned by a Premium account.

## Install

### Option 1: Download the Mac App (Recommended)
1. Download **`Aura-2.0.0-macOS.zip`** from the [Latest Release](https://github.com/ThaNos977/aura/releases/latest).
2. Unzip it and drag **`Aura.app`** into your **Applications** folder.
3. Open **Aura** (if macOS asks on first launch because it isn't notarized, right-click `Aura.app` → **Open**, or run `xattr -cr /Applications/Aura.app`).

### Option 2: Build from Source
```bash
git clone https://github.com/ThaNos977/aura.git && cd aura
xcode-select --install          # once; Xcode itself is not needed
./build.sh && ditto build/Aura.app /Applications/Aura.app && open /Applications/Aura.app
```

Or double-click **`Rebuild & Install.command`**.

### Connect Spotify (one time)

1. Create an app at <https://developer.spotify.com/dashboard> (tick **Web API**).
2. Add the Redirect URI `http://127.0.0.1:8898/callback`.
3. Paste the app's **Client ID** into Aura's welcome window and click **Sign in with Spotify**.

macOS will ask once for **System Audio Recording Only**. Allow it for beat sync. After each rebuild, Keychain may ask whether Aura can read its saved sign-in; click **Always Allow**.

## Shortcuts

| Key | Action |
|---|---|
| Space | Play / pause |
| ← → | Previous / next |
| J / K | Back / forward 15 seconds |
| L | Cover ↔ lyrics |
| F | Full screen |
| M | Mini player |
| ? | Show all shortcuts |
| Esc | Close a panel, leave full screen, close |
| ⌘1 ⌘2 ⌘3 | Player · Mini player · Lyrics |
| ⌘, | Settings |

## Code map

| Path | What it does |
|---|---|
| `Spotify/` | PKCE sign-in, callback server, Keychain, Web API player and queue calls |
| `App/NowPlaying.swift` | Polls playback, interpolates progress, loads art, colors, lyrics and Up Next |
| `App/AppState.swift` | Windows, shortcuts, display sleep, and the wiring between everything |
| `App/Stage.swift` | Song-change choreography, the stage clock (slows while paused), energy trace |
| `Media/AudioAnalyzer.swift` | Spotify-only Core Audio tap → loudness, bands, beat, FFT features |
| `Media/Mood.swift` | Mood from the audio (valence × arousal, eight moods) |
| `Media/ColorEngine.swift` | One color engine for light, stage and lyrics; readability guard |
| `Media/Lyrics.swift`, `LyricTiming.swift` | LRCLIB lookup, LRC + word-tag parsing, word timing |
| `Views/FluidStage.swift` | The living stage (Metal shader compiled at launch) |
| `Views/LyricEngine.swift`, `LyricLooks.swift` | Word fill, flow layout, the five signature looks |
| `Views/LyricsScreen.swift` | Lyrics screen and the Extras looks |
| `Views/LightPanel.swift`, `EdgeGlow.swift` | RGB controls and the notch-aware edge light |

## Credits

Lyrics are fetched at runtime from [LRCLIB](https://lrclib.net), a free community database. Their licensing is unclear, so keep Aura personal, or switch to a licensed provider before distributing builds. Aura isn't affiliated with Spotify.

MIT © 2026 Deven Patil
