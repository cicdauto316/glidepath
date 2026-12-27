# Glidepath

<img src="Resources/AppIcon-256.png" width="128" alt="Glidepath app icon — a paper plane climbing an amber glide trail on smoked glass">

**A native macOS 26+ computer-use agent for Apple Silicon.** Press a hotkey, speak (or type) what you want done, and Glidepath watches your screen, moves its own cursor, clicks, types, annotates, and works across apps — with your choice of model behind it.

Glidepath is an independent, original app in the spirit of OpenAI's Skydive interaction model. It is **not affiliated with, endorsed by, or shipped by OpenAI**, uses no OpenAI assets or trademarks, and is not an Electron wrapper: it is Swift, SwiftUI, and AppKit compiled straight to a `.app`.

> **Build status:** `GlidepathCore`'s 80 unit tests pass in Linux Docker, and all 30 macOS source files type-check against the Linux stubs (14 stub modules, including `AudioToolbox` and `CoreAudio`). The latest source — including input-only Audio Queue microphone capture with automatic retry, the Google Gemini Transcribe Live provider and continuous hands-free voice — **compiled with 0 errors, was signed with the stable local `Glidepath Local Code Signing` identity, packaged into a DMG, installed to `/Applications` and launched on a real Apple Silicon Mac** (macOS 27.2.1, Swift 6.4.2, arm64, Command Line Tools only; `scripts/build_mac_app.sh` auto-selected the installed macOS 26.5 SDK because SDK 27's SwiftUI needs Xcode's `SwiftUIMacros` plugin). `dist/Glidepath-0.1.0.dmg` (sha256 `a6d25b555d877e425c4bac8b46e2cb0ef5e0a5e6377a9753b0da9d92a1158974`) mounts, verifies, installs and launches, and the app stays running. The microphone path was verified in real use on the Mac after granting access (listening worked; no Core Audio failures or crash reports appeared in the logs). The earlier ad-hoc build's TCC rows were reset once when switching to the stable identity; the new build needs one-time re-granting of permissions (future rebuilds keep them). What still needs a human at the Mac: the one-time permission grants, webcam, model keys, the continuous-voice checks and the rest of the interactive behavior checklist in [docs/QA_CHECKLIST.md](docs/QA_CHECKLIST.md).

---

## Highlights

- **Floating top-center control bar.** Summon with `⌃Space`, drag it anywhere, drop it on a top-left or top-right corner to collapse it to a quiet pill, click the pill to expand.
- **Voice in, screen out.** Speech is *only* ever transcribed into an instruction. Glidepath has **no text-to-speech, no spoken replies, and no TTS provider** — answers are on-screen text, annotations, and actions.
- **Continuous hands-free voice.** On by default: just talk. Glidepath keeps one speech session open across turns, re-arms automatically at launch and after every task, and lets you interrupt a running task by simply speaking a new instruction. Mute/Resume (button, hotkey, or `Esc Esc`) stops it; waiting silence never leaves your Mac, and clean provider disconnects reconnect automatically.
- **Switch providers and models anywhere.**
  - From the bar: click the provider/model chip for a searchable picker with a provider menu, **Refresh Models**, capability badges, and a manual model-ID field.
  - From Settings → Providers: every provider (built-in and custom) has the same picker, plus its own key, endpoint, headers, and body fields.
  - Switches apply on the **very next model call**, even in the middle of a running task — the agent loop resolves the active provider/model before every step.
- **Bring your own model.** Kilo Gateway (default), OpenAI, Anthropic, Google Gemini, OpenRouter, Groq, xAI, DeepSeek, Ollama, LM Studio, and fully custom endpoints speaking OpenAI Chat Completions, OpenAI Responses, or Anthropic Messages.
- **Seven speech-to-text options + free on-device fallback.** Deepgram (Flux / Nova-3), Google Gemini Transcribe Live (free tier), ElevenLabs Scribe v3 Live (speech-to-text only), AssemblyAI Realtime, OpenAI Realtime transcription, Groq Whisper, custom OpenAI-compatible transcription, and Apple's on-device `SpeechAnalyzer`/`SpeechTranscriber` (macOS 26, no key, no network).
- **Real computer use.** Continuous screen vision via ScreenCaptureKit, its own animated cursor and annotations, synthetic clicks/drags/scroll/keys/typing, accessibility-tree reading (`read_ui`), app focusing, and a privacy-gated webcam `take_photo` tool.
- **You stay in control.** Touching the physical mouse or keyboard cancels the run immediately. Sensitive actions (deleting, sending, buying, permissions, terminals…) need per-action approval in a focused confirmation card: **Return** approves, **Esc** denies, or stop the task.
- **Resilient to a moving screen.** Every click, drag, scroll, key press and text entry is validated against the world the model's screenshot was taken from: if the frontmost app changed, the focused window moved or resized, the display configuration changed, the point is under Glidepath's own floating bar, or the cursor is being warped away, the action is refused with a clear reason and a fresh screenshot instead of landing in the wrong place. See [Resilience](#resilience-target-changes-cursor-drift-and-loops).
- **Tuned for speed, honest about physics.** Native app, latest-frame capture, streamed tool execution, screen-settle detection, prompt caching, optional eager start from stable partial transcripts, and a latency HUD. See [Honest speed expectations](#honest-speed-expectations).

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

Open `dist/Glidepath-0.1.0.dmg`, drag **Glidepath** to **Applications**, eject, then either right-click Glidepath → **Open** → **Open**, or clear the quarantine flag:

```bash
xattr -dr com.apple.quarantine /Applications/Glidepath.app
open /Applications/Glidepath.app
```

Glidepath is a menu-bar accessory (`LSUIElement`): on launch it shows the floating bar and a paper-plane icon appears in the menu bar. There is no Dock icon until you open Settings.

---

## Using Glidepath

### First run: permissions

Open the bar's gear button (or menu bar icon → **Settings…**, `⌘,`) → **Permissions**. Glidepath requests each permission only when you trigger it, and the status refreshes every 2 seconds while Settings is open.

| Permission | Why | Trigger |
|---|---|---|
| **Accessibility** | Post synthetic clicks/drags/keys, read the accessibility tree (`read_ui`), detect physical takeover, Esc Esc | **Grant Access** |
| **Screen Recording** | Capture the active display so the model can see the screen | **Grant Access** (usually needs quitting and reopening Glidepath afterwards) |
| **Microphone** | Voice input for the chosen speech recognizer | First time you start listening, or **Request Access** |
| **Camera** | Only for `take_photo` when your instruction explicitly asks for a webcam photo, or the test button | First photo/test, or **Request Access** |

> **Code signing & permissions:** macOS ties TCC permissions to the app's designated code requirement, not its name or path. An **ad-hoc** signature (`codesign -s -`) has a requirement of `cdhash H"…"`, which changes on every rebuild: System Settings can keep showing a toggle as on while the rebuilt app is silently treated as a stranger. `build_mac_app.sh` therefore signs with a stable self-signed local certificate (`designated => identifier "com.glidepath.app" and certificate leaf = H"…"`), so once you grant permissions they survive future rebuilds. Moving from an ad-hoc build (or forcing `GLIDEPATH_ADHOC=1`) invalidates the old grants: run `tccutil reset <Service> com.glidepath.app` for `ScreenCapture`, `Accessibility`, `Microphone`, `Camera` (or remove the stale entries in System Settings) and grant once more. On a new Mac the certificate is created automatically on the first build; `scripts/create_signing_cert.sh` can also be run directly.

### The floating bar

- **Summon / talk:** `⌃Space` (configurable in General). In Voice mode it starts listening if you're muted; while hands-free is listening it mutes; while Glidepath is working it stops the task.
- **Continuous voice (default):** In Voice mode with continuous voice on, press **Talk** (or the hotkey) once on first run to grant the microphone, then just speak. Glidepath keeps the speech session open and listens for the next instruction after each task without another button press. See [Continuous voice (hands-free)](#continuous-voice-hands-free).
- **Mute / Resume:** while hands-free is listening the voice button reads **Mute** (and the hotkey or `Esc Esc` also mutes). Auto-listen stays off until you click **Resume** or press the hotkey. Switching to Typing with `⌘D` stops listening and switching back to Voice rearms it.
- **Interrupt while working:** in continuous voice, just start talking while a task runs. The running row shows a live mic/level and “Talk to interrupt”; the finished transcript cancels the current task and Glidepath starts the new instruction as soon as the old one stops (never two runs at once).
- **Voice / Typing toggle:** `⌘D` — flips between speaking and typing an instruction; in Typing mode the input field is focused.
- **One-shot voice:** turn off **Continuous voice** in Settings → Speech to get press-to-talk behavior: click **Talk** or press the hotkey, speak, pause, and the session stops after sending the transcript.
- **Eager start:** with **eager start** on streaming providers, a stable partial transcript starts the task early; the final transcript is matched against it so nothing is sent twice, and in continuous mode the session stays open.
- **Typing:** switch with `⌘D`, type, press **Return**.
- **Stop:** **Stop** button, `Esc Esc`, or the main hotkey while running. `Esc Esc` while listening also mutes hands-free. Physically moving the mouse or typing on the keyboard during a run cancels it and hands control straight back to you.
- **Activity & response:** the response card streams the model's text, lists every tool call with a plain-English summary and result, shows an image-attachment note when a screenshot/photo joins the conversation, and auto-scrolls. **Clear** resets it. Screenshot pixels are not rendered in the card — only the activity notes.
- **Latency HUD:** enable in Settings → General to see first-token, step, tool, and total timings measured on this Mac.
- **Model chip:** shows the active provider and model. Click it to switch provider/model on the fly; see [Switching providers and models](#switching-providers-and-models).
- **Drag & dock:** use the dotted grip at the far left. Drop near the top-left or top-right corner to collapse into a pill; drop anywhere else to snap back to top-center. The pill can be dragged along the top edge and clicked to expand. `Esc Esc` while idle collapses the bar; again hides it.
- **Status banner:** permission hints, missing keys, model errors, and cancellation notices appear just below the input row and can be dismissed.

### Hotkeys

| Shortcut | Action |
|---|---|
| `⌃Space` (default; 5 presets in General) | Show bar; Voice mode: talk when idle, mute when hands-free listening, retry when paused; Typing mode: focus typing field; while running: stop the task |
| `⌘D` | Switch Voice ↔ Typing (registered globally while listening or starting — including hands-free — so it can still stop the mic; at rest it doesn't steal `⌘D` from other apps) |
| `Esc Esc` | Stop task, stop one-shot listening, and mute hands-free voice so it doesn't auto-rearm; while idle collapse the bar to its corner pill; again hide the pill |
| `↩` | Send typed instruction; in the approval card, **Approve** |
| `Esc` | In the approval card, **Deny** |

---

## Switching providers and models

Every provider has first-class model switching:

1. **Floating bar chip** → popover with a provider picker, the active model, search across names/IDs/capabilities, **Refresh Models**, rows with capability badges (Vision + tools, Vision, Tools, context size), and a **Manual model ID** field with **Use**. Picking a model closes the popover.
2. **Settings → Providers** → select any provider in the sidebar (the active one is badged **ACTIVE**). The **Model** card embeds the same searchable picker, Refresh Models button, fetch status, and manual ID field.
3. **Mid-task switching:** the agent resolves provider + model before every step. Change the model chip while Glidepath is working and the next model call uses the new model, keeping the conversation and tool history. (The new model still needs vision + tool-calling support to finish the task well.)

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

Keys are saved only when you press **Save Key** and are stored solely in the macOS Keychain (service `com.glidepath.app`, accounts `provider.<id>` and `stt.<id>`). They are never written to `settings.json`, logs, or the activity feed. **Remove** deletes them from the Keychain.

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
- **Automatic arming.** In Voice mode Glidepath auto-listens at launch (only when microphone permission is already granted — it never fires the first-run macOS TCC prompt on its own), after every task finishes, and when switching back to Voice from Typing. Press **Talk** or the hotkey once to grant the microphone on first use.
- **Mute and resume.** Clicking **Mute**, pressing the main hotkey while listening, or `Esc Esc` sets a session mute and blocks auto-listen until you click **Resume** or press the hotkey again. Switching to Typing (`⌘D`) stops listening and cancels pending auto-listen; switching back to Voice rearms it (respecting mute).
- **Input-only capture, transient failures retry.** `AudioCaptureEngine` uses an `AudioQueue` targeting mono PCM16 at the provider's rate (16 kHz, 24 kHz for OpenAI Realtime) in 40 ms buffers with three queued buffers. It never activates the default output device, so Core Audio does not build a mic+speaker aggregate whose wired buffer can fail `mlock` under memory pressure (the old `AVAudioEngine` path's `com.apple.coreaudio.avfaudio error 2003329396`). A Core Audio start failure is retried three times inside the session (0.4/0.8/1.6 s, notice “Microphone unavailable — retrying…”); if capture still fails, armed hands-free stays armed and retries with 1/2/4/8 s backoff (status “Microphone unavailable — retrying automatically…”). Only after 4 failed reconnect rounds does it pause hands-free with the retry hotkey.
- **Other failures block auto-retry.** A denied microphone, missing speech key, or provider/transport failure surfaces the error and pauses hands-free until you retry, toggle continuous voice, switch provider, save/remove a key, or grant microphone access. This prevents reconnect loops against a misconfigured provider.
- **Interrupting a running task (barge-in).** With a persistent session, speaking while Glidepath works commits a new instruction: it is stored as the pending instruction and the current run is cancelled; `finishRun` then starts the pending instruction (never concurrent runs). A newer spoken instruction replaces an older pending one. While running, the bar shows a live mic/level, “Talk to interrupt”, and a Mute/Resume control.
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

## Safety & takeover

- **Physical takeover:** `PhysicalInputMonitor` watches for real mouse movement/clicks and key presses during a run (ignoring Glidepath's own synthetic events and single Esc presses). Any physical input cancels the task immediately, clears annotations, hides the cursor, and tells you why.
- **Per-action confirmation:** the system prompt instructs the model to call `request_confirmation` before destructive, irreversible, financial, account, permission, or system-level actions (and for sensitive shortcuts like `⌘Q`, terminal commands, form submissions). The approval card shows the request summary, reason, and optional details: **Approve** (Return), **Deny** (Esc), or **Stop task**. Approve applies to that single action only.
- **Hard blocks:** a safety policy in `GlidepathCore` enforces confirmation/denial for dangerous key combinations and commands even if the model doesn't ask.
- **Own UI is excluded:** every screenshot excludes Glidepath's bar, overlay, annotations, and dialogs, so the model never sees its own chrome.
- **Bounded runs:** step limit (default 40, up to 200), image-context cap (default 3), and history cap (default 8 units) keep cost and latency in check; the loop ends cleanly with a message instead of looping forever.
- **No persistence of screen or audio:** screenshots, photos, and audio live only in memory for the run. Only `settings.json` and Keychain items persist.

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
| Point lies under the floating bar, approval card, Settings or another visible Glidepath window | Refused; the model is told to choose an unobstructed point |
| Glidepath's own approval card just closed | The guard waits up to ~1.2 s for focus to return to the target app before deciding |

- **Cursor drift:** before every mouse-down and before every scroll chunk, `InputController` re-asserts the pointer at the exact target and checks where the window server says it actually is. If another utility, Remote Desktop session or display manager keeps moving it, the move is retried twice and then `InputError.pointerDrift` is returned (with a fresh screenshot) rather than letting the click land elsewhere. `scroll` without x/y is anchored at the last pointer position or the centre of the frontmost window — never wherever the system cursor happened to drift.
- **Focus by verification:** `focus_app` unhides, activates and retries up to three times, then checks that the app is genuinely frontmost. If it never comes to the front (still launching, startup dialog, blocked), the tool fails with an explanation instead of claiming success. App switches that happen mid-screenshot are detected and the frame is retaken so the screenshot and target snapshot agree.
- **Settle detection:** after each screen-changing action, Glidepath keeps capturing frames until two consecutive frames match below the menu bar (the ticking clock rows are excluded), for up to three frames. Late-opening menus, popovers, sheets and finishing animations make it into the next screenshot instead of being one model step behind.
- **One screen-changing action per reply:** if the model emits several tool calls in one turn, calls after the first one that changes the screen are not executed; each gets an explanatory error result and a fresh screenshot is attached. Read-only calls (`take_screenshot`, `read_ui`, `list_apps`, `annotate`, `clear_annotations`) can still be grouped before the action.
- **Repeated-failure breaker:** the same call (normalized name + arguments) failing twice is blocked from running again; the model gets its last error plus advice and a fresh screenshot. A successful screen-changing action clears the slate. Two blocked retries in a row stop the run with a clear message instead of spinning until the step limit.
- **Paste settle:** text insertion waits 320 ms after ⌘V before restoring the previous clipboard, so slow apps finish reading the pasteboard.

## Honest speed expectations

Skydive-style speed with a third-party API is a sequence of screenshot → HTTP request → model tokens → tool execution → settle → next screenshot. OpenAI's own realtime computer-use loop is a private, co-located streaming system; **no third-party client can match that latency profile**, and anyone claiming otherwise is selling something. What Glidepath does to be as fast as the model allows:

- Native Swift/AppKit/SwiftUI — no browser runtime, no Electron.
- ScreenCaptureKit grabs the latest frame on demand right before each model request, not a stale periodic screenshot.
- Tool calls stream and execute as soon as each call finishes generating; screenshots are taken right after the screen settles.
- Settle detection after actions (configurable by **Action Speed**) avoids racing animations; **Fast** mode is the default (45 ms cursor glide, tiny click dwell, paste for nearly any typed text, 30 ms settle). **Deliberate** adds generous delays for VNC/remote desktops.
- Prompt caching: providers that support prompt caching get stable, cache-friendly prefixes (Anthropic cache control, OpenAI automatic caching, Gemini/OpenRouter caching where supported).
- Eager start on speech lets the run begin before the transcript is finalized.
- Continuous voice removes press-to-talk between turns: one session stays open, auto-rearms after each task, and speech while working interrupts and redirects the task through the same fast model loop. It cannot replicate Skydive's realtime audio-visual loop, but it mirrors the continuous hands-free interaction with third-party providers and free speech tiers.
- The optional latency HUD reports measured first-token, per-step, tool, and total times so you can see exactly where time goes.

Your real-world latency is dominated by the model provider and model you select. Local models on Ollama/LM Studio can be private and cheap but usually much slower per step; Groq is fast but only for the models it hosts; frontier models via Kilo/OpenAI/Anthropic/Gemini are typically the most reliable at vision + tool calling.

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
    UI/                           Theme, FloatingBarView + FloatingBarController, ProviderModelPicker,
                                  ConfirmationDialog, SettingsView (+ Providers/Speech/Camera/General/
                                  Permissions tabs), SettingsWindowController
    Speech/                       AppleSpeechSession (SpeechAnalyzer/SpeechTranscriber),
                                  BatchSTTSession, VoiceController
    Agent/                        MacToolExecutor / MacToolCore (screens, input, overlays, AX, camera),
                                  TargetGuard (target/display/window/cursor-occlusion guards)
    Services/                     HotkeyManager (Carbon + Esc Esc event tap), PhysicalInputMonitor,
                                  AccessibilityReader, LatencyTracker
    *.swift                       ScreenCaptureService, InputController, OverlayController,
                                  CameraCaptureService, AudioCaptureEngine, KeychainStore, PermissionHelpers
Tests/GlidepathCoreTests/         80 XCTest cases (agent loop + batching/failure-breaker resilience, providers, speech protocol clients,
                                  model catalog, picker rows, settings, context pruning, safety,
                                  continuous-voice audio gate/text matching/persistent turn detection,
                                  camera intent, activity summaries, custom-field parsing, JSON)
Resources/                        Info.plist, original app icon (1024 master, 256 preview, prebuilt AppIcon.icns)
scripts/                          make_icon.py, make_icns.py, test_core_linux.sh, check_linux.sh,
                                  linux_stubs/ (type-level Apple framework stubs for Linux type-checking),
                                  sync_to_mac.sh, remote_build.sh, build_mac_app.sh, make_dmg.sh
docs/QA_CHECKLIST.md              Manual Mac QA script (TCC, mic, webcam, model switching, takeover)
```

Key design points:

- **Provider abstraction:** `ModelProvider` streams `ModelStreamEvent`s from a normalized `[ChatMessage]` + tool definitions; each adapter translates tools, image parts, tool calls/results, and cache controls to its wire format. `AgentLoop` never knows which vendor is answering.
- **Settings:** `settings.json` lives in `~/Library/Application Support/Glidepath/`; writes are debounced 350 ms, flushed on quit. Secrets are Keychain-only.
- **Window model:** the bar is a borderless `.nonactivatingPanel` so clicking it doesn't activate Glidepath or steal focus from your target app. It resigns key as soon as a task starts so physical typing goes to the target app and triggers takeover. Only Settings and the approval card activate Glidepath and restore the previously frontmost app on dismiss.
- **Tool surface:** `take_screenshot`, `move_pointer`, `click`, `drag`, `scroll`, `press_key`, `type_text`, `focus_app`, `list_apps`, `read_ui`, `annotate`, `clear_annotations`, `take_photo`, `wait`, `request_confirmation`.

---

## Testing

Everything that can be verified without a Mac:

```bash
scripts/check_linux.sh
# 1. validates Resources/Info.plist and both icon files (including the prebuilt AppIcon.icns)
# 2. bash -n over scripts/*.sh
# 3. in swift:6.3.3-bookworm:
#      - compiles 12 type-level stub modules (AppKit, SwiftUI, Combine, AVFoundation, Speech, CoreGraphics,
#        ScreenCaptureKit, ImageIO, ApplicationServices, Carbon, Security, UniformTypeIdentifiers)
#      - swiftc -parse over every Glidepath and GlidepathCore source file
#      - swiftc -typecheck over all 30 macOS target files in Swift 5 mode against the stubs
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
| Screen captures are black or fail | Confirm Screen Recording is on, then quit and reopen Glidepath. `permissions` status in Settings → Permissions refreshes automatically |
| Clicks don't land / takeover isn't detected | Grant Accessibility; with the stable local signing identity the grant survives rebuilds. If you rebuilt with `GLIDEPATH_ADHOC=1` or switched identities, remove/re-add Glidepath in System Settings → Privacy & Security → Accessibility (or `tccutil reset Accessibility com.glidepath.app`) and grant again |
| Hotkey does nothing | Another app owns the combo. Pick another preset in Settings → General; the registration status is shown there |
| `⌘D` doesn't toggle while idle | By design: it's only registered while listening/starting so it doesn't intercept `⌘D` in other apps |
| `Refresh Models` fails | Save the API key first; check the base URL and protocol in Settings → Providers. Local servers must be running (Ollama `:11434`, LM Studio `:1234`) |
| Model answers but never acts | The model likely lacks vision or tool-calling. Pick one ranked **Vision + tools** in the picker |
| Apple Speech first use is slow | macOS is downloading the on-device speech model; the bar shows a download notice. Later runs are instant |
| Permissions show Granted/on in System Settings but Glidepath says not granted | The stored TCC requirement doesn't match this build (an ad-hoc rebuild or a different signing identity). `tccutil reset Accessibility com.glidepath.app` (likewise `ScreenCapture`, `Microphone`, `Camera`) and grant once more; the default `Glidepath Local Code Signing` identity then keeps grants across rebuilds |
| `swift build` fails on macOS 26 APIs | Install Xcode 26 and `sudo xcode-select -s /Applications/Xcode.app`; check `xcrun --sdk macosx --show-sdk-version` reports 26.x |

---

## Legal & trademarks

Glidepath is an original independent project. It is not affiliated with OpenAI; "Skydive" is referenced only to describe the interaction style Glidepath aims to bring to a bring-your-own-model Mac app. All provider names and model IDs are property of their respective owners.
