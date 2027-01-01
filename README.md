# Glidepath

<img src="Resources/AppIcon-256.png" width="128" alt="Glidepath app icon — a paper plane climbing an amber glide trail on smoked glass">

**A native macOS 26+ computer-use agent for Apple Silicon.** Press `⌃Space` to summon a small pill, click it, speak (or type) what you want done, and Glidepath watches your screen, moves its own cursor, clicks, types, annotates, and works across apps — with your choice of model behind it.

Glidepath is an independent, original app in the spirit of OpenAI's Skydive interaction model. It is **not affiliated with, endorsed by, or shipped by OpenAI**, uses no OpenAI assets or trademarks, and is not an Electron wrapper: it is Swift, SwiftUI, and AppKit compiled straight to a `.app`.

<p align="center">
  <img src="docs/images/floating-bar.png" width="620" alt="Glidepath's light Liquid Glass input capsule in Typing mode with the instruction Open Calculator typed in the field">
</p>

<p align="center"><em>The entire interface when you click the pill: one 372 pt light Liquid Glass input capsule — no model selector, no gear, no tabs.</em></p>

<p align="center">
  <img src="docs/images/demo.gif" width="760" alt="Animated demo: pressing the hotkey shows the small pill, clicking it opens the input capsule, typing Open Calculator sends the run_command open -a Calculator, the reply streams into a separate textbox below the pill and dismisses itself">
</p>

<p align="center"><em>Recorded from the installed build: the pill stays 28 pt tall, the capsule folds back into it on submit, <code>run_command</code> (<code>open -a Calculator</code>) runs in ~100 ms, the answer streams into the separate textbox below, and the textbox dismisses itself — ~1.0 s end to end with a local provider.</em></p>

<p align="center"><a href="https://github.com/cicdauto316/glidepath/releases/latest"><b>⬇ Download the latest DMG</b></a> &nbsp;·&nbsp; <a href="#speed">Speed</a> &nbsp;·&nbsp; <a href="#safety--control">Safety &amp; control</a> &nbsp;·&nbsp; <a href="#architecture">Architecture</a></p>

> **Build status:** `GlidepathCore`'s **80 unit tests pass (80/80)** on macOS 27.2.1 with Swift 6.4.2 / SDK 26.5, and the release app builds cleanly, signs with the stable local `Glidepath Local Code Signing` identity, and packages into `dist/Glidepath-0.1.0.dmg` (sha256 `b5c66bf1138c49413ac8133076a7972c4f01717f52f7670f08d1b9dfc7a7c92b`). The signed DMG is attached to the [GitHub release](https://github.com/cicdauto316/glidepath/releases/latest). The speed pass was verified on a real Apple Silicon Mac with timing traces of app focus, screen capture, key lookup and model requests.

---

## Highlights

- **Skydive-style floating pill, hidden until summoned.** Nothing floats over your apps at launch. Press `⌃Space` (Skydive's default shortcut) to show a small light Liquid Glass pill at top center; press `⌃Space` again and it disappears. The pill stays small: it shows a brand mark, a state glyph (keyboard, mic, level bars, spinner) and one word — `Glidepath`, `Listening`, `Working`, `Muted` or `Paused` — never a model selector, gear, chevron or text.
- **One minimal input capsule.** Click the pill and it expands to a single 372 pt glass capsule: brand-mark drag handle, then either the Typing row (keyboard icon, `Ask Glidepath…` field, mic button that turns into an amber send arrow when you type) or the Voice row (Talk/Mute, level bars, live transcript, provider line, keyboard button). Submitting folds it straight back into the pill. Clicking the pill while a task runs opens a compact running row with the live instruction, Mute/Resume (hands-free voice) and a red **Stop**.
- **Replies live in their own textbox — and dismiss themselves.** Assistant text, tool activity and status stream into a separate Liquid Glass textbox below the pill (a click-through, non-activating panel, so the pill itself never grows and nothing steals your focus). While a task runs the textbox stays up; once the answer is delivered it auto-dismisses after a short read window proportional to the text length (1.5–4.5 s; 6 s for errors) and stays gone until there is new content to show.
- **Voice in, screen out.** Speech is *only* ever transcribed into an instruction. Glidepath has **no text-to-speech, no spoken replies, and no TTS provider** — answers are on-screen text and actions.
- **Continuous hands-free voice.** On by default: just talk. Glidepath keeps one speech session open across turns, re-arms automatically at launch and after every task, and lets you interrupt a running task by simply speaking a new instruction. **Mute/Resume** (voice button, or `Esc Esc` to mute) stops it; waiting silence never leaves your Mac, and clean provider disconnects reconnect automatically.
- **Switch providers and models from Settings.** Menu bar icon → **Provider & Model…** opens Settings → Providers (or **Settings…** → Providers). Every provider — built-in and custom — has the same searchable picker with **Refresh Models**, capability badges, and a manual model-ID field; the active provider is badged **ACTIVE**. Switches apply on the **very next model call**, even in the middle of a running task — the agent loop resolves the active provider/model before every step.
- **Bring your own model.** Kilo Gateway (default), OpenAI, Anthropic, Google Gemini, OpenRouter, Groq, xAI, DeepSeek, Ollama, LM Studio, and fully custom endpoints speaking OpenAI Chat Completions, OpenAI Responses, or Anthropic Messages.
- **Seven speech-to-text options + free on-device fallback.** Deepgram (Flux / Nova-3), Google Gemini Transcribe Live (free tier), ElevenLabs Scribe v3 Live (speech-to-text only), AssemblyAI Realtime, OpenAI Realtime transcription, Groq Whisper, custom OpenAI-compatible transcription, and Apple's on-device `SpeechAnalyzer`/`SpeechTranscriber` (macOS 26, no key, no network).
- **Real computer use, the fast way.** Continuous screen vision via ScreenCaptureKit, its own animated cursor and annotations, synthetic clicks/drags/scroll/keys/typing, accessibility-tree reading (`read_ui`), reliable app focusing/launching, and a privacy-gated webcam `take_photo` tool.
- **Shell & Shortcuts for maximum speed.** `run_command` runs any zsh command (foreground, or detached with `background=true` and polled/stopped via `check_command`) — `open -a "Google Chrome"`, `open https://…`, `shortcuts run "Name"`, `mdfind`, `git`, `defaults` — so Glidepath uses the terminal instead of clicking through the UI whenever that is faster. Keyboard shortcuts are preferred over menus, and `focus_app` opens or switches to any installed app by name, partial name or bundle ID (e.g. "Pages" → Pages Creator Studio).
- **You stay in control.** Stop whenever you like with the **Stop** button (click the pill while it runs) or `Esc Esc`. Moving the mouse or typing on the keyboard does *not* abort the run — you can watch, point, or work alongside Glidepath, and the main hotkey only shows or hides the pill. Sensitive actions (deleting, sending, buying, permissions, dangerous shell commands…) need per-action approval in a focused confirmation card: **Return** approves, **Esc** denies, or stop the task.
- **Resilient to a moving screen.** Every click, drag, scroll, key press and text entry is validated against the world the model's screenshot was taken from: if the frontmost app changed, the focused window moved or resized, the display configuration changed, the point is under one of Glidepath's own panels (pill, capsule, reply textbox, approval card, Settings), or the cursor is being warped away, the action is refused with a clear reason and a fresh screenshot instead of landing in the wrong place. See [Resilience](#resilience-target-changes-cursor-drift-and-loops).
- **Light Liquid Glass UI.** The pill, input capsule and reply textbox are built with macOS 26's native Liquid Glass (`.glassEffect`) in a light palette with warm amber accents — small, unobtrusive, and legible over any wallpaper.
- **Tuned for speed, honest about physics.** Native app, latest-frame capture, shared keep-alive model connections, a direct JSON request encoder, cached image encodings, downscaled screenshots with exact click mapping, LaunchServices app activation, non-blocking key storage, streamed tool execution, screen-settle detection, prompt caching, optional eager start from stable partial transcripts, and a latency HUD. See [Speed](#speed).

---

## Glidepath vs Freefall (side by side)

[Watch the side-by-side clip](docs/videos/glidepath-vs-freefall.mp4) (22 s, 1920×684, Glidepath on the left, Freefall on the right).

<video src="docs/videos/glidepath-vs-freefall.mp4" controls width="960"></video>

Both apps were given the same task, *"Open Calculator and compute 17 times 23"*, and both used the same model, `glm-5.3-flash`. The runs were **sequential**, not simultaneous, because the two agents share one cursor. In this single run, Freefall showed 391 at about 8 s and Glidepath at about 16 s on the screen recording. Treat this as one anecdotal data point: it is not a benchmark, and the timings include start-up and setup differences between the two runs.

---

## Requirements

| | |
|---|---|
| Mac | Apple Silicon (M1 or newer) |
| OS | macOS 26.0 or later (Glidepath uses macOS 26 `SpeechAnalyzer` APIs) |
| Toolchain (to build) | Xcode 26+ **or** the Xcode Command Line Tools with a macOS 26.x SDK installed. With only CLT, `build_mac_app.sh` prefers an installed SDK 26.x because SDK 27's SwiftUI needs Xcode's `SwiftUIMacros` plugin; override with `GLIDEPATH_SDK=/path/to/MacOSX.sdk` |
| Optional | Docker on Linux for running the cross-platform core tests |

The shipped DMG is **signed with a self-signed local identity** (`Glidepath Local Code Signing`, auto-created in a dedicated keychain on the build Mac), not notarized with a Developer ID. On first launch macOS Gatekeeper will block a downloaded DMG; see [Installing from the DMG](#installing-from-the-dmg).

---

## Building on your Mac

Glidepath is authored on a Raspberry Pi and synced to the Mac over SSH. From the repo root on the Pi:

```bash
# one-shot: rsync → swift build → assemble .app → stable-local sign → DMG → pull DMG back
GLIDEPATH_MAC_HOST=you@your-mac.local scripts/remote_build.sh

# or step by step
scripts/sync_to_mac.sh you@your-mac.local
ssh you@your-mac.local 'cd ~/Projects/glidepath && bash scripts/build_mac_app.sh && bash scripts/make_dmg.sh'
scp you@your-mac.local:Projects/glidepath/dist/Glidepath-0.1.0.dmg dist/
```

`GLIDEPATH_SSH_PORT` and `GLIDEPATH_SSH_KEY` are supported by both scripts; any `~/.ssh/config` alias works as the host. The Pi's public key (`~/.ssh/id_ed25519.pub` on the Pi) must be in the Mac's `~/.ssh/authorized_keys`, with Remote Login enabled in System Settings → General → Sharing.

Or build directly on the Mac from a checkout/copy of this folder:

```bash
bash scripts/build_mac_app.sh    # → dist/Glidepath.app (release, signed, verified)
bash scripts/make_dmg.sh         # → dist/Glidepath-0.1.0.dmg (+ .sha256)
open dist/Glidepath.app
```

What `build_mac_app.sh` does:

1. `swift build -c release --product Glidepath` — the `Glidepath` executable target only exists on macOS (`Package.swift` gates it with `#if os(macOS)`). When only Command Line Tools are installed, the script passes `--sdk` with an installed macOS 26.x SDK automatically (override with `GLIDEPATH_SDK`); with full Xcode it uses Xcode's default SDK.
2. Assembles `dist/Glidepath.app/Contents/{Info.plist,PkgInfo,MacOS/Glidepath,Resources/AppIcon.icns}`.
3. Copies the committed `Resources/AppIcon.icns` (built on any OS from `AppIcon-1024.png` by `scripts/make_icns.py`; falls back to `sips` + `iconutil` only if the ICNS is missing).
4. Signs with `Glidepath Local Code Signing` — a self-signed certificate auto-created once in a dedicated keychain (`~/Library/Keychains/glidepath-signing.keychain-db`) by `scripts/create_signing_cert.sh` (works over SSH, no keychain prompts, no Apple Developer account) — then runs `codesign --verify --deep --strict`. The designated requirement is `identifier "com.glidepath.app" and certificate leaf = H"…"` instead of a per-build cdhash, so TCC grants survive rebuilds. `GLIDEPATH_ADHOC=1` (or `GLIDEPATH_SIGN_IDENTITY=-`) forces ad-hoc signing; `GLIDEPATH_SIGN_IDENTITY=<name>` selects another installed identity (e.g. a Developer ID).

`make_dmg.sh` stages the app with an `/Applications` symlink and creates a compressed (`UDZO`) DMG plus a `.sha256` file.

### Installing from the DMG

Download the latest signed DMG from [GitHub Releases](https://github.com/cicdauto316/glidepath/releases/latest) (`Glidepath-0.1.0.dmg` + `.sha256`), or build it locally (`dist/Glidepath-0.1.0.dmg`). Open it, drag **Glidepath** to **Applications**, eject, then either right-click Glidepath → **Open** → **Open**, or clear the quarantine flag:

```bash
xattr -dr com.apple.quarantine /Applications/Glidepath.app
open /Applications/Glidepath.app
```

Glidepath is a menu-bar accessory (`LSUIElement`): on launch it stays hidden — nothing floats over your apps; a paper-plane icon appears in the menu bar. Press `⌃Space` to show the pill. There is no Dock icon until you open Settings.

---

## Using Glidepath

### First run: permissions

Click the menu bar paper-plane icon → **Settings…** → **Permissions**. Glidepath requests each permission only when you trigger it, and the status refreshes every 2 seconds while Settings is open.

| Permission | Why | Trigger |
|---|---|---|
| **Accessibility** | Post synthetic clicks/drags/keys, read the accessibility tree (`read_ui`), run the `Esc Esc` stop gesture | **Grant Access** |
| **Screen Recording** | Capture the active display so the model can see the screen | **Grant Access** (usually needs quitting and reopening Glidepath afterwards) |
| **Microphone** | Voice input for the chosen speech recognizer | First time you start listening (Talk), or **Request Access** |
| **Camera** | Only for `take_photo` when your instruction explicitly asks for a webcam photo, or the test button | First photo/test, or **Request Access** |

> **Code signing & permissions:** macOS ties TCC permissions to the app's designated code requirement, not its name or path. An **ad-hoc** signature (`codesign -s -`) has a requirement of `cdhash H"…"`, which changes on every rebuild: System Settings can keep showing a toggle as on while the rebuilt app is silently treated as a stranger. `build_mac_app.sh` therefore signs with a stable self-signed local certificate (`designated => identifier "com.glidepath.app" and certificate leaf = H"…"`), so once you grant permissions they survive future rebuilds. Moving from an ad-hoc build (or forcing `GLIDEPATH_ADHOC=1`) invalidates the old grants: run `tccutil reset <Service> com.glidepath.app` for `ScreenCapture`, `Accessibility`, `Microphone`, `Camera` (or remove the stale entries in System Settings) and grant once more. On a new Mac the certificate is created automatically on the first build; `scripts/create_signing_cert.sh` can also be run directly.

### The pill, the input capsule, and the reply textbox

<p align="center">
  <img src="docs/images/floating-bar-collapsed.png" width="300" alt="Glidepath's small top-center pill: brand mark, keyboard icon and the word Glidepath">
  &nbsp;&nbsp;
  <img src="docs/images/reply-textbox.png" width="480" alt="Glidepath's reply textbox under the pill, showing the tool activity, the reply Opened Calculator and the latency HUD">
</p>

<p align="center"><em>Left: the whole idle UI — a 28 pt pill with no model chip, gear or chevron. Right: during a run and right after it, the pill stays small and activity, the answer and the optional latency HUD appear in a separate textbox underneath.</em></p>

- **Summon / hide:** `⌃Space` (configurable in General) toggles a small pill at top center: press once to show it, press again and it goes away. No floating window sits on top of your apps while it is hidden — only the menu bar paper-plane icon remains. The hotkey never starts listening, sends, mutes or stops anything by itself.
- **The pill:** Click the state label to expand, or drag it to dock. The 28 pt pill shows **Stop** while a task is running, so you can stop it without expanding first. When idle, hover to reveal **Hide**; hiding is not the same as stopping.
- **Updates:** In Settings → General, click **Check for Updates**, or use the same command in the menu bar. Glidepath compares the installed version with its latest GitHub release. It opens the release page on request; it never installs an update automatically.
- **The input capsule (372 pt):** opens at top center. In Typing mode the field is focused immediately, so one click on the pill is enough to start typing. The left brand mark is the drag handle. `⌘D` (or the mic/keyboard button in the capsule) flips between Voice and Typing. While a task is running, clicking the pill opens a compact running row: status eyebrow, the live instruction, a Mute/Resume or Listen button when continuous voice is on, and the red **Stop** button.
- **Submitting folds it back into the pill.** Press `Return` (or the amber send arrow) to send a typed instruction; a spoken instruction does the same. The capsule collapses to the pill while the task runs — progress, activity and the reply never inflate the pill.
- **The reply textbox:** a separate Liquid Glass box (360 pt wide) centered under the pill in its own click-through, non-activating panel. It shows status messages (permission hints, missing keys, model errors, cancellation notices), the two most recent tool/activity rows with plain-English summaries and results, and the streaming/final assistant text (up to 10 lines, auto-scrolled). Screenshot pixels are never rendered — only activity notes. It is **transient**: while a task runs it stays visible; once the answer is delivered it dismisses itself after `max(1.5, min(4.5, 1.1 + characters × 0.018))` seconds (about 1.5–2 s for a short reply, capped at 4.5 s) or 6 s for status errors. New activity or text brings it back; hiding the pill dismisses it and it stays dismissed when the pill is summoned again until new content arrives.
- **Latency HUD:** enable in Settings → General to see first-token, step, tool, and total timings measured on this Mac at the bottom of the reply textbox.
- **Drag & dock:** drag the brand mark in the pill or capsule to move it. Drop the pill at a top-left or top-right corner to dock it there; drop it anywhere else and it returns to top center. Dropping the capsule near a top corner collapses and docks it there too.
- **Continuous voice (default):** in Voice mode with continuous voice on, click **Talk** once on first run to grant the microphone, then just speak. Glidepath keeps the speech session open and listens for the next instruction after each task without another button press. See [Continuous voice (hands-free)](#continuous-voice-hands-free).
- **Mute / Resume:** while hands-free is listening the voice button reads **Mute** (and `Esc Esc` also mutes when the pill is hidden). Auto-listen stays off until you click **Resume**. Switching to Typing with `⌘D` stops listening and switching back to Voice rearms it.
- **Interrupt while working:** in continuous voice, just start talking while a task runs. Speaking a new instruction shows “Redirecting…” in the reply textbox, cancels the current task and Glidepath starts the new instruction as soon as the old one stops (never two runs at once). Click the pill to reveal the running row (with Mute/Resume) if you want to watch or stop it directly.
- **One-shot voice:** turn off **Continuous voice** in Settings → Speech to get click-to-talk behavior: click **Talk**, speak, pause, and the session stops after sending the transcript.
- **Eager start:** with **eager start** on streaming providers, a stable partial transcript starts the task early; the final transcript is matched against it so nothing is sent twice, and in continuous mode the session stays open.
- **Typing:** switch with `⌘D` (or the keyboard button), type, press `Return`.
- **Stop:** **Stop** button (click the pill while it runs) or `Esc Esc`. `Esc Esc` while listening also mutes hands-free. Moving the mouse or typing on the keyboard never cancels a run — you can watch or point at the screen while Glidepath works.
- **Where's the model selector?** Deliberately not in the pill or capsule. Switch via the menu bar icon → **Provider & Model…**, or Settings → Providers; see [Switching providers and models](#switching-providers-and-models).

### Hotkeys

| Shortcut | Action |
|---|---|
| `⌃Space` (default; presets in General) | Show/hide the small centered pill (Skydive's default shortcut). Click the pill to expand the input capsule. It never starts, stops or mutes a task by itself |
| `⌘D` | Switch Voice ↔ Typing (also works via the capsule's mic/keyboard button). Registered globally only while listening or starting — including hands-free — so it can still stop the mic; at rest it doesn't steal `⌘D` from other apps |
| `Esc Esc` | While working: stop the task and mute hands-free voice. When idle: hide the pill. When the pill is already hidden: stop one-shot listening or mute hands-free voice |
| `↩` | Send a typed instruction; in the approval card, **Approve** |
| `Esc` | In the approval card, **Deny** |

---

## Switching providers and models

The floating bar no longer carries a provider/model chip — the pill stays minimal. Every provider still has first-class model switching in Settings:

1. **Menu bar icon → Provider & Model…** opens Settings straight to **Providers** (the active provider is badged **ACTIVE**). Select any provider in the sidebar: its **Model** card embeds the searchable picker — search across names/IDs/capabilities, **Refresh Models** with fetch status, rows with capability badges (Vision + tools, Vision, Tools, context size), and a **Manual model ID** field with **Use**. Picking a model applies it immediately.
2. **Mid-task switching:** the agent resolves provider + model before every step. Open Settings while Glidepath is working, pick another model/provider and close Settings — the next model call uses it while keeping the conversation and tool history. (While Settings is frontmost, pointer actions on your other apps are refused by the target guard; returning focus to the target app resumes the run.) The new model still needs vision + tool-calling support to finish the task well.

How model lists work:

- Built-in presets ship with **empty model lists** — nothing is hard-coded or stale. Click **Refresh Models** to fetch the provider's live catalog (requires the saved API key where needed; local servers like Ollama/LM Studio need none). Fetched catalogs are cached in memory for the session and ranked with vision + tool-capable models first.
- **Manual IDs always win:** any ID you type is added to the provider's list and is preserved across refreshes. Selecting an incompatible model is allowed; its row is dimmed and an explanation tooltip is shown.
- The provider must speak one of three protocols: **OpenAI Chat Completions**, **OpenAI Responses**, or **Anthropic Messages**. Each preset hard-codes the right protocol; custom providers choose it explicitly.
- **Restore Defaults** resets a built-in provider's URL, protocol, and headers while keeping your key and manual model IDs. **Remove Provider** (custom only) deletes the provider, its key, and its selections.

### Built-in providers

| Provider | Protocol | Base URL | Key |
|---|---|---|---|
| **Kilo Gateway** (default) | OpenAI Chat Completions | `https://ai-gateway.kilo.ai/api/v1` | Required (`kilo_pat_…`) |
| OpenAI | OpenAI Responses | `https://api.openai.com/v1` | Required (platform API key) |
| Anthropic | Anthropic Messages | `https://api.anthropic.com` | Required |
| Google Gemini | OpenAI Chat Completions | `https://generativelanguage.googleapis.com/v1beta/openai` | Required |
| OpenRouter | OpenAI Chat Completions | `https://openrouter.ai/api/v1` | Required |
| Groq | OpenAI Chat Completions | `https://api.groq.com/openai/v1` | Required |
| xAI | OpenAI Responses | `https://api.x.ai/v1` | Required |
| DeepSeek | OpenAI Chat Completions | `https://api.deepseek.com/v1` | Required |
| Ollama (local) | OpenAI Chat Completions | `http://localhost:11434/v1` | None |
| LM Studio (local) | OpenAI Chat Completions | `http://localhost:1234/v1` | Optional/existing local server |
| **Custom provider** | Choose per provider | Editable | Toggleable |

Custom providers add: display name, protocol picker, base URL, optional endpoint override, **requires API key** and **supports model fetching** toggles, custom headers (`Name: value` per line), and an **extra JSON body fields** object merged into every chat request. Apply those with **Apply Headers & Body**; invalid headers/JSON show inline errors.

### API keys

Keys are saved only when you press **Save Key** and live in a private per-user file, `~/Library/Application Support/Glidepath/secrets.json`, with POSIX permissions `0600` inside a `0700` folder (accounts `provider.<id>` and `stt.<id>`). They are never written to `settings.json`, logs, or the activity feed, and **Glidepath never touches the macOS Keychain** — locally signed builds have no Team ID, so Keychain items get pinned to each binary's cdhash and pop an approval dialog after every rebuild (which used to block launch and the first model request for seconds). A private file survives rebuilds with zero prompts and reads in microseconds. **Remove** deletes the saved key.

---

## Speech recognition (input only)

Settings → **Speech** configures transcription. **There is no text-to-speech anywhere in Glidepath.** ElevenLabs, Deepgram, Google Gemini, AssemblyAI, OpenAI, Groq, and custom endpoints are used strictly for speech-to-text.

| Provider | Default model | Streaming | Key | Notes |
|---|---|---|---|---|
| **Apple Speech (on-device)** | macOS 26 `SpeechAnalyzer` | Yes | None | Free, private, offline after the first-run model download; `SpeechTranscriber` with volatile + final results |
| **Deepgram** | `flux-general-en` (alt: `flux-general-multi`, `nova-3`) | Yes (server turn detection) | Required | Keyterms supported; Flux handles end-of-turn server-side; $200 one-time credit then pay-as-you-go |
| **Google Gemini Transcribe Live** | `gemini-transcribe-live-1` (alt: `gemini-3.5-transcribe-live`) | Yes (server turn detection) | Required | Free tier with very large token allowance (free-tier audio may improve Google products); 88 languages, up to 1,000 vocabulary terms, 10-minute session cap |
| **ElevenLabs** | `scribe_v3_live` (alt: `scribe_v2_realtime`) | Yes (server turn detection) | Required | Scribe **speech-to-text only** — no TTS endpoints are ever called |
| **AssemblyAI Realtime** | `assemblyai-stt-3-7-realtime-agent` | Yes (server turn detection) | Required | Keyterms supported |
| **OpenAI Realtime Transcription** | `gpt-live-transcribe` | Yes | Required | Realtime transcription session (`intent=transcription`), not a chat/realtime voice session |
| **Groq Whisper** | `whisper-large-v3-turbo` | No (batch) | Required | Buffers audio, uploads WAV after local VAD detects silence |
| **Custom OpenAI-compatible** | you type it | No (batch) | Optional | Any `/audio/transcriptions` endpoint; base URL + model ID |

Per-provider speech options: model field + suggestion menu, language hint, custom endpoint override (except Apple), keyterm list (Deepgram/ElevenLabs/AssemblyAI/Google), key storage, **eager start** toggle (streaming providers only), **pause before committing a turn** (250–1500 ms local VAD), and **eager-start stability** (250–1000 ms).

How a turn ends: providers with server-side endpointing (Deepgram Flux, Google Gemini Transcribe Live, ElevenLabs, AssemblyAI) emit their own end-of-turn; Apple Speech, OpenAI Realtime, and batch Whisper/custom use Glidepath's local RMS voice-activity detector (`vadSilenceMs`) to commit. Streaming providers can start the task early from a stable partial (`eagerStableMs`).

Google notes: get a key at `aistudio.google.com/apikey`, leave Language empty or `auto` for automatic detection across 88 languages (or enter a BCP-47 code such as `en-US`; plain `en` maps to `en-US`). Glidepath connects to the Gemini Live API over WebSocket, waits for `setupComplete`, then streams raw 16 kHz PCM in 100 ms-friendly chunks, shows `interimInputTranscription` live, commits on the server's finalized `inputTranscription`, and sends `audioStreamEnd` when asked to commit. Sessions are capped at 10 minutes; continuous voice reconnects automatically when a session ends.

### Continuous voice (hands-free)

Continuous voice is **on by default** (`stt.continuousVoice` in `settings.json`; older settings files decode with it on). It mirrors the always-listening, interrupt-by-talking interaction feel of OpenAI's Skydive study — not its private co-located realtime audio-visual model loop.

- **One persistent session.** `VoiceController` stays in its listening phase after a turn commits instead of tearing the provider session down. `TurnDetector` is reused across turns, ignoring duplicate/stale provider finals and accepting a repeated command once local speech starts a new utterance.
- **Automatic arming.** In Voice mode Glidepath auto-listens at launch (only when microphone permission is already granted — it never fires the first-run macOS TCC prompt on its own), after every task finishes, and when switching back to Voice from Typing. Click **Talk** in the capsule once to grant the microphone on first use.
- **Mute and resume.** Clicking **Mute** or pressing `Esc Esc` sets a session mute and blocks auto-listen until you click **Resume**. The main hotkey only shows or hides the pill, so it never mutes or interrupts listening. Switching to Typing (`⌘D`) stops listening and cancels pending auto-listen; switching back to Voice rearms it (respecting mute).
- **Input-only capture, transient failures retry.** `AudioCaptureEngine` uses an `AudioQueue` targeting mono PCM16 at the provider's rate (16 kHz, 24 kHz for OpenAI Realtime) in 40 ms buffers with three queued buffers. It never activates the default output device, so Core Audio does not build a mic+speaker aggregate whose wired buffer can fail `mlock` under memory pressure (the old `AVAudioEngine` path's `com.apple.coreaudio.avfaudio error 2003329396`). A Core Audio start failure is retried three times inside the session (0.4/0.8/1.6 s, notice “Microphone unavailable — retrying…”); if capture still fails, armed hands-free stays armed and retries with 1/2/4/8 s backoff (status “Microphone unavailable — retrying automatically…”). Only after 4 failed reconnect rounds does it pause hands-free with a “Click Talk to try again” message.
- **Other failures block auto-retry.** A denied microphone, missing speech key, or provider/transport failure surfaces the error in the reply textbox and pauses hands-free until you retry (Talk), toggle continuous voice, switch provider, save/remove a key, or grant microphone access. This prevents reconnect loops against a misconfigured provider.
- **Interrupting a running task (barge-in).** With a persistent session, speaking while Glidepath works commits a new instruction: it is stored as the pending instruction and the current run is cancelled; `finishRun` then starts the pending instruction (never concurrent runs). A newer spoken instruction replaces an older pending one. Click the pill during a run to see the running row — status (e.g. “Talk to interrupt”), the live instruction, a live mic/level, and a Mute/Resume/Listen button. With the pill kept small, the reply textbox shows the redirect status.
- **Eager start in continuous mode.** An eager start begins the task while the session stays open. When the provider's final arrives, it is matched against the eager partial with `VoiceTextMatch` within a 6 s window and ignored if it is the same utterance; a different final is treated as a new instruction/barge-in, and stale eager state expires. A local-silence commit also tells providers whose commit is not a no-op (e.g. OpenAI Realtime) to finalize.
- **Local voice gate and privacy.** The microphone stays armed locally while hands-free is listening, but a `SpeechAudioGate` holds waiting silence in a bounded ~400 ms PCM16 pre-roll buffer and does not stream it. Speech onset flushes the pre-roll plus the current chunk; once sending starts, chunks (including trailing silence) are forwarded so server-side end-of-turn detection can hear the pause. `finishTurn()` resets the gate on commit; a short noise burst that produces no pending transcript stops sending after ~2.5 s. With Apple Speech, audio never leaves the Mac.
- **Reconnect on clean disconnects.** When a provider closes a healthy session (for example Google Live's 10-minute cap), `VoiceController` reports a clean disconnect rather than an error. Armed hands-free reconnects with 1/2/4/8 s backoff; a session that becomes ready resets the counter, while more than 4 consecutive closes without a ready state blocks auto-retry with an explanatory message. In one-shot mode or when not armed, the old “speech service closed the connection” message is shown.
- **Settings changes.** Changing the speech provider restarts immediately. Changing model, language, endpoint, or keyterms debounces 650 ms and reconnects once with the finished settings. Timing sliders and the eager-start toggle apply on the next session/reconnect. Saving or removing the active provider's key reconnects immediately.
- **Launch mode.** `--typing` is applied before `AppModel.start()`, so launching in typing mode never starts listening.

---

## Camera

The camera is off by default and private by design:

- The model can call `take_photo` **only** when the current instruction explicitly asks for a camera/webcam photo (see `CameraIntent` in `GlidepathCore`). "Take a screenshot" or "a photo of the screen" never opens the camera.
- The photo is JPEG-compressed, attached to the model conversation (capped by "Screenshots kept in model context", newest first), and shown as an activity note.
- Saving to `~/Pictures/Glidepath/Glidepath-<timestamp>.jpg` happens **only** when you explicitly ask to save the photo.
- Settings → Camera: device picker (Automatic → built-in → Continuity Camera → first available, or a specific camera incl. iPhone Continuity Camera), **Refresh**, keep-warm toggle, JPEG quality slider, and **Take Test Photo** (reports resolution + device; test photos are never sent or saved).

---

## Safety & control

- **Stop only when you say so:** moving the mouse, dragging, scrolling or typing on the keyboard does **not** interrupt a running task. Stop explicitly with the **Stop** button (click the pill while it runs) or `Esc Esc`; Glidepath clears its annotations and hides its cursor when stopped. The main hotkey only shows or hides the pill; it never stops, mutes or sends anything by itself. (With hands-free continuous voice on, speaking a new instruction intentionally redirects the task; mute or switch to Typing to stop that.)
- **Per-action confirmation:** the system prompt instructs the model to call `request_confirmation` before destructive, irreversible, financial, account, permission, or system-level actions (and for sensitive shortcuts like `⌘Q`, destructive terminal commands, form submissions). The approval card shows the request summary, reason, and optional details: **Approve** (Return), **Deny** (Esc), or **Stop task**. Approve applies to that single action only.
- **Hard blocks:** a safety policy in `GlidepathCore` enforces confirmation for dangerous key combinations and for privileged or destructive shell commands (`sudo`, `rm -rf`, `diskutil erase`, `shutdown`, `killall`, `curl | sh`, `git push --force`, …) even if the model doesn't ask.
- **Own UI is excluded:** every screenshot excludes Glidepath's pill, input capsule, reply textbox, overlay, annotations, and dialogs, so the model never sees its own chrome.
- **Bounded runs:** step limit (default 40, up to 200), image-context cap (default 3), and history cap (default 8 units) keep cost and latency in check; the loop ends cleanly with a message instead of looping forever.
- **No persistence of screen or audio:** screenshots, photos, and audio live only in memory for the run. Only `settings.json`, `secrets.json` (0600) and background-command log files in the temp directory persist.

---

## Resilience: target changes, cursor drift and loops

Computer-use agents usually fail at the seams: the app in front changes, a window moves while the model thinks, a utility warps the cursor, a menu opens one frame late, or the model repeats the same dead click. Glidepath treats each of those as a recoverable event instead of acting on stale coordinates.

**Before every pointer or keyboard action** (`click`, `drag`, `scroll`, `move_pointer`, `press_key`, `type_text`) `MacToolCore` compares the live environment with the snapshot recorded when the model's latest screenshot was taken:

| Condition | What happens |
|---|---|
| Frontmost app is no longer the one in the screenshot | Refused; the error names both apps and a fresh screenshot is attached |
| Focused window of that app moved, resized or was replaced (> 3 pt) | Refused; the error gives the old and new frames and attaches a fresh screenshot |
| Display disconnected, resized or rearranged | Refused; stale overlay cursor/annotations are cleared on the next capture |
| Coordinates outside the screenshot (beyond a 2 px tolerance) | Refused instead of silently clamping to the edge |
| Point lies under Glidepath's own UI (pill, input capsule, reply textbox, approval card, Settings or another visible Glidepath window) | Refused; the model is told to choose an unobstructed point |
| Glidepath's own approval card just closed | The guard waits up to ~1.2 s for focus to return to the target app before deciding |

- **Cursor drift:** before every mouse-down and before every scroll chunk, `InputController` re-asserts the pointer at the exact target and checks where the window server says it actually is. If another utility, Remote Desktop session or display manager keeps moving it, the move is retried twice and then `InputError.pointerDrift` is returned (with a fresh screenshot) rather than letting the click land elsewhere. `scroll` without x/y is anchored at the last pointer position or the centre of the frontmost window — never wherever the system cursor happened to drift.
- **Focus by verification:** `focus_app` matches running apps and every installed app (file name, `Info.plist` display name, bundle ID, prefixes, substrings, vendor prefixes like "Apple Pages", compact bundle IDs like "VS Code" → `com.microsoft.vscode`), launches it if needed and brings it to the front through LaunchServices (`openApplication(at: activates: true, createsNewApplicationInstance: false)`, falling back to `open -a`). On macOS 14+ `NSRunningApplication.activate(options:)` is cooperative and is silently ignored from a background menu-bar app — it returned `true` while nothing happened, which cost ~2.8 s of failed retries plus extra model round trips. LaunchServices activation reaches the front in **~16 ms** for a running app and ~0.6 s for a cold Pages launch. `focus_app` still verifies the app is genuinely frontmost and retries up to three times before reporting an error. App switches that happen mid-screenshot are detected and the frame is retaken so the screenshot and target snapshot agree.
- **Shell commands:** `run_command` runs a zsh command off the main thread with a timeout, returning the exit code plus stdout/stderr, and attaches a fresh screenshot afterwards. `background=true` starts it detached with output captured to a temp log and returns a job id immediately; `check_command` reports status/output or stops it. `list_apps` lists both running and installed applications so the model knows what is available.
- **Settle detection:** after each screen-changing action, Glidepath keeps capturing frames until two consecutive frames match below the menu bar (the ticking clock rows are excluded), for up to three frames. Late-opening menus, popovers, sheets and finishing animations make it into the next screenshot instead of being one model step behind.
- **One screen-changing action per reply:** if the model emits several tool calls in one turn, calls after the first one that changes the screen are not executed; each gets an explanatory error result and a fresh screenshot is attached. Read-only calls (`take_screenshot`, `read_ui`, `list_apps`, `annotate`, `clear_annotations`) can still be grouped before the action.
- **Repeated-failure breaker:** the same call (normalized name + arguments) failing twice is blocked from running again; the model gets its last error plus advice and a fresh screenshot. A successful screen-changing action clears the slate. Two blocked retries in a row stop the run with a clear message instead of spinning until the step limit.
- **Paste settle:** text insertion waits `pasteboardRestoreMs` after ⌘V before restoring the previous clipboard (Fast 140 ms, Balanced 220 ms, Deliberate 320 ms), so slow apps finish reading the pasteboard.

## Speed

Glidepath's local path from "action done" to "next screenshot ready for the model" is now tens of milliseconds, and the request path was cut several-fold. Measured on the Apple Silicon test Mac (release build, macOS 27.2.1):

<p align="center">
  <img src="docs/images/speed-benchmarks.png" width="860" alt="Before/after latency table: focus a running app 2,800 ms to 16 ms; API key lookup 7,300 ms to under 1 ms; request encoding 29.7 ms to 7.1 ms; screenshot payload 475 KB to 298 KB; cold app launch 617 ms">
</p>

| Operation | Before | After |
|---|---|---|
| Focus an already-running app (e.g. Chrome) | `activate()` silently ignored on macOS 14+ → ~2.8 s of failed retries, then the model retried | LaunchServices reopen activates in **~16 ms** (0.3 ms to frontmost) |
| Cold-launch an app (Pages Creator Studio) | — | **617 ms** to frontmost |
| Provider API key lookup | **7.3 s** blocked on a Keychain approval dialog (main thread) | **< 1 ms** from a private `0600` file, no dialog ever |
| OpenAI-compatible request encoding, 3 screenshots ×10 | 29.7 ms | **7.1 ms** |
| Anthropic request encoding ×10 | 28.8 ms | **7.9 ms** |
| Five sequential SSE requests | 5 separate TCP/TLS connections | **1 reused keep-alive connection** |
| Screenshot payload (Fast: 1728×1117 → 1280×827) | ~475 KB / image | **~298 KB / image** (~37% fewer vision tokens, ~40% less upload) |
| Capture + settle after an action | 30 ms settle + 2–3 full frames (~200 ms) | ~120 ms typical; cached shareable content, zero-copy signature, no hash on the last frame |
| Input timings (Fast) | 55 ms multi-click, 14 ms key dwell, 320 ms paste restore, 18 ms per scroll chunk incl. trailing | 40 ms multi-click, 8 ms key dwell, 140 ms paste restore, 8 ms between chunks, no trailing pause |
| Streamed UI updates | SwiftUI re-render on every token | coalesced to 20 Hz; first token published immediately |
| AX probes for the frontmost window | system timeout (seconds) on the main thread when an app is busy | 0.3 s cap, off the main actor, overlapped with capture |

What makes it fast:

- **Shared keep-alive SSE session.** Every streaming model request reuses one delegate-backed `URLSession` routed by task identifier, keeping HTTP/1.1 keep-alive and HTTP/2/3 connections warm across agent steps instead of paying a fresh TCP + TLS handshake per step.
- **Direct JSON request encoder.** Provider request bodies (multi-megabyte vision payloads) are written straight to UTF-8 bytes instead of going through `JSONEncoder`'s boxed containers — ~4× faster. Each SSE event is parsed once and reused for error detection and chunk parsing; streamed fragments are buffered in place; `ImageAttachment` caches its base64/data-URL across steps.
- **Screenshot sizing with exact geometry.** Fast mode downscales screenshots to a 1280 px longest edge (Balanced 1600, Deliberate native) so uploads and vision prefill are smaller, while `ScreenGeometry` is recomputed for the encoded image's pixel grid so every model coordinate maps back onto the display exactly.
- **Fast, correct app activation.** LaunchServices reopen activation replaces the cooperative `NSRunningApplication.activate` call, and `focus_app` resolves partial names, vendor prefixes and bundle IDs across all installed apps.
- **No blocking Keychain.** API keys live in a private `0600` file; launch, continuous voice and every model step read them in microseconds with no approval dialogs.
- **Monotonic timing, coalesced UI.** `LatencyTracker` uses the monotonic uptime clock, and `AppModel` publishes streamed text and the latency HUD at most every 50 ms (first token and step boundaries are flushed immediately).
- **Fast input timings.** Click dwell, double-click interval, key dwell, scroll chunk delay, paste-restore delay, direct-type chunk delay and drag duration scale with **Action Speed** (Fast: 45 ms cursor glide, 8 ms click dwell, 30 ms settle, 8 ms key dwell, 140 ms paste restore, 150 ms drag). Deliberate keeps generous delays for VNC/remote desktops.
- **Screen-settle detection** after actions (2–3 frames, quiet gap from `ActionSpeed`) so late-opening menus still make it into the next screenshot without waiting longer than needed.
- **Opt-in trace:** launch with `GLIDEPATH_TRACE=1` to print a millisecond timeline of task start, step start, first token, tool start/finish, context attachment and completion to stderr.

Skydive-style speed with a third-party API is still a sequence of screenshot → HTTP request → model tokens → tool execution → settle → next screenshot. OpenAI's own realtime computer-use loop is a private, co-located streaming system; no third-party client can match that latency profile. Your real-world latency is dominated by the model provider and model you select. Local models on Ollama/LM Studio can be private and cheap but usually much slower per step; Groq is fast but only for the models it hosts; frontier models via Kilo/OpenAI/Anthropic/Gemini are typically the most reliable at vision + tool calling. The optional latency HUD reports measured first-token, per-step, tool and total times so you can see exactly where time goes.

---

## Architecture

```
Sources/
  GlidepathCore/                  Cross-platform library (Foundation only; tested on Linux)
    Agent/                        AgentLoop (streaming tool loop, confirmation gate),
                                  SystemPrompt, SafetyPolicy, ContextWindow, AgentTools, AgentEvent,
                                  ToolCallSummary
    Models/                       AppSettings, ProviderConfig, ChatModels, ModelPickerCatalog,
                                  CustomProviderFieldParser
    Providers/                    OpenAI Chat Completions, OpenAI Responses, Anthropic Messages,
                                  ModelCatalogService, ProviderRegistry
    Speech/                       STTPresets, STTSession implementations (WebSocket streaming, batch,
                                  Apple Speech bridge, realtime transcription), TurnDetector,
                                  SpeechAudioGate (local pre-roll/stream gate), VoiceTextMatch (eager dedupe)
    Camera/                       CameraIntent (explicit-request gating)
    Utilities/                    JSONValue, HTTP helpers
  Glidepath/                      macOS-only executable (AppKit + SwiftUI)
    App/                          GlidepathMain (@main), AppDelegate, AppModel
    UI/                           Theme, FloatingBarView (small pill + 372 pt input capsule),
                                  ReplyBubbleView (separate auto-dismissing reply textbox),
                                  FloatingBarController, ProviderModelPicker, ConfirmationDialog,
                                  SettingsView (+ Providers/Speech/Camera/General/Permissions tabs),
                                  SettingsWindowController
    Speech/                       AppleSpeechSession (SpeechAnalyzer/SpeechTranscriber),
                                  BatchSTTSession, VoiceController
    Agent/                        MacToolExecutor / MacToolCore (screens, input, shell, overlays, AX, camera),
                                  TargetGuard (target/display/window/cursor-occlusion guards),
                                  ShellJobStore (background command jobs + captured output)
    Services/                     HotkeyManager (Carbon + Esc Esc event tap), AccessibilityReader, LatencyTracker
    *.swift                       ScreenCaptureService, InputController, OverlayController,
                                  CameraCaptureService, AudioCaptureEngine, SecretStore, PermissionHelpers
Tests/GlidepathCoreTests/         80 XCTest cases (agent loop + batching/failure-breaker resilience, providers, speech protocol clients,
                                  model catalog, picker rows, settings, context pruning, safety,
                                  continuous-voice audio gate/text matching/persistent turn detection,
                                  camera intent, activity summaries, custom-field parsing, JSON)
Resources/                        Info.plist, original app icon (1024 master, 256 preview, prebuilt AppIcon.icns)
scripts/                          make_icon.py, make_icns.py, test_core_linux.sh, check_linux.sh,
                                  linux_stubs/ (type-level Apple framework stubs for Linux type-checking),
                                  sync_to_mac.sh, remote_build.sh, build_mac_app.sh, make_dmg.sh
docs/QA_CHECKLIST.md              Manual Mac QA script (TCC, mic, webcam, model switching, control)
```

Key design points:

- **Provider abstraction:** `ModelProvider` streams `ModelStreamEvent`s from a normalized `[ChatMessage]` + tool definitions; each adapter translates tools, image parts, tool calls/results, and cache controls to its wire format. `AgentLoop` never knows which vendor is answering.
- **Settings:** `settings.json` lives in `~/Library/Application Support/Glidepath/`; writes are debounced 350 ms, flushed on quit. API keys live in `secrets.json` (0600) beside it — never in `settings.json`, logs, or the Keychain.
- **Window model:** the pill/capsule and the reply textbox are borderless `.nonactivatingPanel`s at status-bar level (the reply textbox is click-through), so clicking them never activates Glidepath or steals focus from your target app. The capsule takes key only while you type in it and resigns key as soon as a task starts, so your typing goes to the target app. Only Settings and the approval card activate Glidepath and restore the previously frontmost app on dismiss. Moving the mouse or typing never cancels a run.
- **Collapsed pill vs. reply textbox:** `isBarCollapsed` switches `FloatingBarView` between the small pill and the input capsule; `startTask` collapses it, and `FloatingBarController` drives a second panel hosting `ReplyBubbleView`. Content changes reset a `replyAutoHideTask`; when a delivered answer has been on screen for its read window, the textbox hides itself and `replyDismissed` keeps it hidden until new content arrives.
- **Tool surface:** `take_screenshot`, `move_pointer`, `click`, `drag`, `scroll`, `press_key`, `type_text`, `focus_app`, `run_command`, `check_command`, `list_apps`, `read_ui`, `annotate`, `clear_annotations`, `take_photo`, `wait`, `request_confirmation`.

---

## Testing

All 80 `GlidepathCore` unit tests pass on the Mac itself (80/80, Swift 6.4.2, macOS 27.2.1) using a local XCTest shim runner, and the same suite is wired for Linux CI:

```bash
scripts/check_linux.sh
# 1. validates Resources/Info.plist and both icon files (including the prebuilt AppIcon.icns)
# 2. bash -n over scripts/*.sh
# 3. in swift:6.3.3-bookworm:
#      - compiles 12 type-level stub modules (AppKit, SwiftUI, Combine, AVFoundation, Speech, CoreGraphics,
#        ScreenCaptureKit, ImageIO, ApplicationServices, Carbon, Security, UniformTypeIdentifiers)
#      - swiftc -parse over every Glidepath and GlidepathCore source file
#      - swiftc -typecheck over all 31 macOS target files in Swift 5 mode against the stubs
#        (AppDelegate.swift is checked via a temporary copy with @objc/#selector rewritten)
#      - swift test → 80 GlidepathCore tests passing
```

Cross-platform core tests only:

```bash
scripts/test_core_linux.sh
# → swift:6.3.3-bookworm container, `swift test`, 80 passing
```

**What the stubs are and aren't.** `scripts/linux_stubs/*.swift` are hand-written, type-level stand-ins for the Apple frameworks Glidepath imports. They model the API shapes and main-actor isolation our code relies on (View/ViewBuilder, modifiers, property wrappers, NSView/NSPanel, AVFoundation capture & audio, SpeechAnalyzer, CoreGraphics events, Carbon hot keys…). They cannot prove our calls match Apple's real SDK signatures — only Xcode 26 can do that — but they do make the whole macOS target pass Swift's type checker on Linux, which is how several real compile errors were caught (missing `import Combine`/`SwiftUI`/`GlidepathCore`, a `fileprivate` overlay access, a `Character`-vs-`String` dictionary lookup, a missing `await`, a shadowed `if let` assignment in `LatencyTracker`). Pure app-support logic (activity summaries, model picker rows, custom-provider header/JSON parsing) lives in `GlidepathCore` and is covered by the same tests. Real compilation and linking happen on the Mac (done once already: Swift 6.4.2 / SDK 26.5, 0 errors). Interactive runtime QA — TCC prompts, microphone, webcam, provider keys, model switching, full checklist — happens on the Mac with the user present; follow [docs/QA_CHECKLIST.md](docs/QA_CHECKLIST.md).

---

## Troubleshooting

| Symptom | Fix |
|---|---|
| Gatekeeper says the app is damaged or can't be opened | Right-click → Open, or `xattr -dr com.apple.quarantine /Applications/Glidepath.app` |
| Nothing is on screen after launch | By design: Glidepath starts hidden. Look for the paper-plane icon in the menu bar and press `⌃Space` to show the small pill |
| I can't find the provider/model selector | It's not in the pill or capsule; use menu bar icon → **Provider & Model…**, or Settings → Providers |
| The reply disappeared | The reply textbox auto-dismisses after the read window (1.5–4.5 s; 6 s for errors). Run again to see it; the textbox reappears on any new status, activity or answer |
| Screen captures are black or fail | Confirm Screen Recording is on, then quit and reopen Glidepath. `permissions` status in Settings → Permissions refreshes automatically |
| Clicks or keys don't land | Grant Accessibility; with the stable local signing identity the grant survives rebuilds. If you rebuilt with `GLIDEPATH_ADHOC=1` or switched identities, remove/re-add Glidepath in System Settings → Privacy & Security → Accessibility (or `tccutil reset Accessibility com.glidepath.app`) and grant again |
| An app can't be found by `focus_app` | `focus_app` searches running apps and every `.app` under `/Applications`, `/System/Applications` and `~/Applications` by file name, display name, bundle ID, prefix and vendor prefix (e.g. "Pages" → Pages Creator Studio), then falls back to LaunchServices `open -a`. `list_apps` prints the installed catalog too |
| A background command's output is empty | `check_command` with its job id shows the latest output; `stop=true` terminates it. Logs are kept in the temp directory under `GlidepathJobs/` |
| Hotkey does nothing | Another app owns the combo. Pick another preset in Settings → General; the registration status is shown there |
| `⌘D` doesn't toggle while idle | By design: it's only registered while listening/starting so it doesn't intercept `⌘D` in other apps. Use the mic/keyboard button in the capsule when idle |
| `Refresh Models` fails | Save the API key first; check the base URL and protocol in Settings → Providers. Local servers must be running (Ollama `:11434`, LM Studio `:1234`) |
| Model answers but never acts | The model likely lacks vision or tool-calling. Pick one ranked **Vision + tools** in the picker |
| Apple Speech first use is slow | macOS is downloading the on-device speech model; the reply textbox shows a download notice. Later runs are instant |
| Permissions show Granted/on in System Settings but Glidepath says not granted | The stored TCC requirement doesn't match this build (an ad-hoc rebuild or a different signing identity). `tccutil reset Accessibility com.glidepath.app` (likewise `ScreenCapture`, `Microphone`, `Camera`) and grant once more; the default `Glidepath Local Code Signing` identity then keeps grants across rebuilds |
| `swift build` fails on macOS 26 APIs | Install Xcode 26 and `sudo xcode-select -s /Applications/Xcode.app`; check `xcrun --sdk macosx --show-sdk-version` reports 26.x |

---

## Legal & trademarks

Glidepath is an original independent project. It is not affiliated with OpenAI; "Skydive" is referenced only to describe the interaction style Glidepath aims to bring to a bring-your-own-model Mac app. All provider names and model IDs are property of their respective owners.
