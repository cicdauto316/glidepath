# Glidepath — Mac build & QA checklist

Run this on the Apple Silicon Mac (macOS 26, Xcode 26 selected). Items marked **[user]** need a human at the Mac (TCC prompts, mic, webcam, physical input).

## 0. Toolchain sanity

```bash
sw_vers                         # expect macOS 26.x
uname -m                        # expect arm64
xcode-select -p                 # expect /Applications/Xcode.app/Contents/Developer
xcrun --sdk macosx --show-sdk-version   # expect 26.x
swift --version                 # Swift 6.x
```

Before syncing from the Pi, run `bash scripts/check_linux.sh` there: it validates the plist/icons/shell scripts, syntax-parses every Swift file, type-checks all 30 macOS target files against the type-level stubs in `scripts/linux_stubs/`, and runs the 80 GlidepathCore tests in Docker.

## 1. Build, sign, package

> **Status from the first real build (2026-12-26):** built on `panda`'s MacBook Pro (macOS 27.2.1, arm64, Swift 6.4.2, Command Line Tools only) with SDK 26.5 auto-selected by `build_mac_app.sh`. `swift build` succeeded with 0 errors, `codesign --verify --deep --strict` passed, the DMG mounts with `Glidepath.app` + `/Applications` symlink, `Glidepath-0.1.0.dmg` sha256 verified on the Pi, and both the normal launch and `--settings` launch stayed running with no crash reports. Remaining items below need a human at the Mac.
>
> **Latest source built on the Mac (2026-12-27):** input-only Audio Queue microphone capture with automatic retry (fixing `com.apple.coreaudio.avfaudio error 2003329396` from the old mic+speaker aggregate), the Google Gemini Transcribe Live provider and continuous hands-free voice passed Linux validation (`scripts/check_linux.sh`: 80 tests, all 30 macOS files type-check against the stubs), then compiled with 0 errors on the Mac (Swift 6.4.2, SDK 26.5). The build is now signed with the stable local `Glidepath Local Code Signing` identity (`designated => identifier "com.glidepath.app" and certificate leaf = H"7a76d9af6c61a9886e627bde7ddf1eecb1bc2332"`), so TCC grants survive future rebuilds. `dist/Glidepath-0.1.0.dmg` (sha256 `a6d25b555d877e425c4bac8b46e2cb0ef5e0a5e6377a9753b0da9d92a1158974`) verified, mounted, installed to `/Applications/Glidepath.app`, passed `codesign --verify --deep --strict`, and launched and stayed running (stale ad-hoc rows for `com.glidepath.app` were reset via `tccutil` for ScreenCapture, Accessibility, Microphone, and Camera). The previous ad-hoc build's microphone path was verified in real use after granting access (listening worked; no Core Audio failures, no mic+speaker aggregate, no crash reports), and the same source is in this build. One-time re-granting of permissions on the stable-signed build plus the remaining interactive checks in §5, §7, §7b and the other `[user]` sections need a human at the Mac.

```bash
bash scripts/build_mac_app.sh
bash scripts/make_dmg.sh
codesign -dv --verbose=4 dist/Glidepath.app   # Authority=Glidepath Local Code Signing, Identifier=com.glidepath.app
codesign -d -r - dist/Glidepath.app            # designated => identifier "com.glidepath.app" and certificate leaf = H"…"
codesign --verify --deep --strict dist/Glidepath.app
spctl --assess --type execute dist/Glidepath.app || true   # expected to reject self-signed/not notarized
ls -la dist/                                    # Glidepath.app, Glidepath-0.1.0.dmg, .sha256
```

Watch for any Swift compiler errors/warnings in `Sources/Glidepath` (first real compile of the macOS target) and fix before continuing.

## 2. First launch & bundle basics **[user]**

- [ ] `open dist/Glidepath.app` shows the floating bar top-center and a paper-plane menu-bar icon; no Dock icon.
- [ ] Menu bar icon menu: Show Glidepath, Hide Glidepath, Settings…, Quit Glidepath.
- [ ] Bar drag via the dotted grip works; drop top-left → pill at top-left; drop top-right → pill top-right; drop center → expands at top-center.
- [ ] Click pill expands; collapse chevron collapses; stays clickable with another app frontmost (bar never activates Glidepath).
- [ ] Quit and relaunch: collapsed/expanded state, corner, settings persist. `~/Library/Application Support/Glidepath/settings.json` exists and contains **no keys**.

## 3. Settings window **[user]**

- [ ] Gear button / `⌘,` opens Settings; Dock icon appears while open; closing restores previous frontmost app and Dock icon disappears.
- [ ] Sidebar tabs render: Providers, Speech, Camera, General, Permissions.
- [ ] ⌘C/⌘V/⌘A/⌘Z work in text editors (API key fields, custom instructions, headers) via the programmatic Edit menu.
- [ ] Settings window resizes down to 920×600 without clipping controls.

## 4. Providers & model switching **[user]**

- [ ] Kilo Gateway is the default active provider with an empty model list; picker shows “No models listed yet”.
- [ ] Save a valid Kilo key → **Refresh Models** loads the live catalog (status “Loaded N models”); vision+tools models rank first with badges.
- [ ] Click a row in Settings picker → becomes active model; sidebar row and bar chip update immediately.
- [ ] Bar chip popover: provider switcher, search filter, Refresh Models, manual ID field + Use, selecting a row closes popover.
- [ ] Type a manual model ID → added and selected; Refresh Models again → manual ID still present.
- [ ] Switch to a second provider (e.g. OpenAI or OpenRouter) and select a model there; switch back and forth — each provider remembers its own model.
- [ ] Missing key → Refresh shows “Add an API key first…” and Run surfaces a clear missing-key message.
- [ ] Add Custom Provider: rename, change protocol, base URL, toggle requires-key/model-fetch, add `X-Test: 1` header + `{"foo": "bar"}` body → Apply → valid/invalid JSON errors both behave. Remove Provider deletes it and its key.
- [ ] Restore Defaults on a built-in provider resets URL/protocol but keeps key and manual IDs.
- [ ] (If available) Ollama or LM Studio without a key: Refresh Models lists local models.
- [ ] **Mid-task switch:** start a multi-step task, open the bar chip while running, pick a different vision+tools model on the same or another provider — next step in the activity/latency header shows the new model and the task completes.

## 5. Permissions **[user]**

- [ ] Permissions tab shows live status; Grant buttons open the right System Settings panes; status flips to Granted within ~2 s after enabling.
- [ ] Microphone initially “Not requested”; Request Access triggers the mic prompt.
- [ ] Camera initially “Not requested”; Camera tab Test Photo triggers the camera prompt.
- [ ] Accessibility: Glidepath appears in Privacy & Security → Accessibility and synthetic actions work after granting.
- [ ] Screen Recording: screenshots succeed after granting (and relaunch if macOS demands).
- [ ] Stable signing identity: `codesign -d -r - /Applications/Glidepath.app` shows `identifier "com.glidepath.app" and certificate leaf = H"…"` (not `cdhash`). After granting all permissions once, rebuild/reinstall/relaunch (same `Glidepath Local Code Signing` identity) and confirm Accessibility, Screen Recording, Microphone, and Camera stay granted without toggling them again.

## 6. Typing mode & basic task **[user]**

- [ ] `⌘D` switches to Typing and focuses the field; type an instruction, Return sends; panel resigns key so target app is usable.
- [ ] Give a simple task in TextEdit: “Type ‘Hello from Glidepath’ in the front document.” Activity rows show screenshot, click/type/take_screenshot summaries; final response streams and stays in the bar; Clear resets.
- [ ] `Esc Esc` during a run stops it, shows “Stopped.”, clears annotations/cursor; `⌃Space` during run also stops.
- [ ] Latency HUD toggle shows first-token/step/tool/total numbers.

## 7. Voice input **[user]**

- [ ] Apple Speech (default): `⌃Space` starts listening (mic prompt once), level bars respond, speaking shows live transcript, pause commits and starts the task. First use may show a model-download notice.
- [x] Microphone starts reliably with the built-in speaker/output present: input-only `AudioQueue` capture (no speaker aggregate), verified in real use on 2026-12-27 after granting access — listening worked, with no `com.apple.coreaudio.avfaudio error 2003329396`, no `mlock` failure, and no crash report. (With the stable local signing identity this grant persists across rebuilds; ad-hoc fallback builds still reset it.)
- [ ] `⌘D` while listening switches to Typing and stops listening; `⌘D` idle does not intercept `⌘D` in other apps (e.g. Safari bookmark).
- [ ] A cloud STT provider with key (e.g. Deepgram Flux, Google Gemini Transcribe Live, or Groq Whisper) transcribes correctly; batch provider commits after silence.
- [ ] Google Gemini Transcribe Live (AI Studio key): interim text appears live, final commits the turn on server VAD, and `en` / `auto` language modes both work.
- [ ] Eager start: with a streaming provider, a stable partial transcript can start the task before final; final transcript does not double-send.
- [ ] Confirm no spoken audio is ever produced by Glidepath (input-only).

## 7b. Continuous hands-free voice **[user]**

Continuous voice defaults to on; for one-shot press-to-talk tests, turn it off in Settings → Speech first (and verify §7 still behaves as before with it off).

**Auto-listen and multi-turn**

- [ ] Fresh-settings launch (no `~/Library/Application Support/Glidepath/settings.json`): Settings → Speech shows **Continuous voice (hands-free)** on; the toggle state persists across relaunch.
- [ ] Legacy settings file (written before this feature, no `continuousVoice` key) loads with continuous voice on and still starts.
- [ ] Microphone **not yet requested**: launching Glidepath does **not** show a macOS microphone prompt and does not start listening; pressing Talk/`⌃Space` prompts once. After allowing, it starts listening and later launches auto-listen with no prompt.
- [ ] Microphone already granted: launch (Voice mode) enters listening on its own — headline “Listening — just talk”, button reads **Mute**, provider line mentions “hands-free”; no button press needed.
- [ ] Launch with `--typing`: does **not** auto-listen; bar opens in Typing mode.
- [ ] Give 3 tasks in a row using only speech, pausing naturally between them: each starts and completes, and after each task the bar returns to hands-free listening without pressing anything.
- [ ] Say the same short instruction twice in a row (“open Notes”, wait, then “open Notes” again): the second one also runs (not swallowed as a duplicate).
- [ ] Apple Speech multi-turn: several turns in one session; a slightly refined final after local-silence commit does not cause a duplicate run.
- [ ] Batch provider (Groq Whisper or custom): speaking then pausing commits and uploads; the next utterance works in the same hands-free session without a press.
- [ ] Speech onset is not clipped (first syllable captured thanks to the local pre-roll), and idle silence while listening does not show up as transcript or trigger turns.

**Mute, resume, mode switching**

- [ ] Click **Mute** while listening: listening stops, headline reads “Hands-free voice is muted”, button reads **Resume**, and the bar does not auto-rearm (verify even after finishing a task started by typing).
- [ ] Press `⌃Space` (main hotkey) while hands-free listening: same mute behavior; press it again (or click **Resume**) to listen again.
- [ ] `Esc Esc` while listening (no task running): stops/mutes hands-free with “Stopped.”; it stays muted until Resume/hotkey.
- [ ] `⌘D` while listening switches to Typing and stops the mic; `⌘D` back to Voice rearms (unless muted — muted state is kept for the session).
- [ ] Toggle **Continuous voice** off while listening: listening stops; `⌃Space`/Talk now does one-shot listening and stops listening after commit. Toggle it back on: auto-listen resumes.
- [ ] Provider with missing key (e.g. cloud STT with no saved key): hands-free shows the missing-key error and does not loop reconnects; saving a key or picking another provider clears the block and resumes listening.
- [ ] Microphone permission denied: hands-free shows the permission error and pauses without a retry loop; granting access in System Settings and pressing the hotkey clears it and starts listening.
- [ ] Transient Core Audio start failure (e.g. wired-memory pressure while `llama-server` is running): the bar shows “Microphone unavailable — retrying…” / “…retrying automatically…” and recovers on its own once Core Audio can start; only after repeated failures does hands-free pause with the retry hotkey.

**Interrupting a running task (barge-in)**

- [ ] Start a multi-step task (e.g. a slow model or many steps). While it runs, the running row shows a live mic/level, “Talk to interrupt”, and a **Mute** button.
- [ ] While it runs, speak a new instruction: status shows “Redirecting…”, the old task stops, and the new instruction starts immediately after it stops — activity log resets for the new run and two tasks never run concurrently.
- [ ] Barge-in while the approval card is open: the card closes/denies, the old task stops, and the new instruction starts.
- [ ] Barge-in twice in quick succession: the newest spoken instruction wins.
- [ ] Click **Mute** during a run: the task keeps running; the row offers **Resume**/**Listen**, and speaking does nothing until resumed.
- [ ] Click **Stop** (or main hotkey) during a run: task stops; hands-free listening remains active for the next instruction (unless you muted).
- [ ] Physical mouse/keyboard takeover during a run: task stops with the takeover message, and hands-free listening remains active (or muted if you muted).

**Eager start, reconnects, settings**

- [ ] With a streaming provider and eager start on: a stable partial starts the task; the provider's final for the same utterance does not start it twice and does not barge-in on the task it just started; the next spoken instruction still works.
- [ ] With eager start on, speak a different instruction while the eager-started task is still running: it barges in as a new instruction.
- [ ] Switching speech provider in Settings while hands-free listening reconnects immediately to the new provider (and stops the old session).
- [ ] Editing model/language/endpoint/keyterms while hands-free listening reconnects once about 0.65 s after typing stops, not on every keystroke.
- [ ] Saving or removing the active speech provider's key reconnects/restarts listening immediately (or shows the blocked error).
- [ ] Google Gemini Transcribe Live: leave hands-free idle past the 10-minute session cap (or let the connection drop cleanly): status shows “Speech service ended the session — reconnecting…”, Glidepath reconnects with backoff and hands-free listening resumes.
- [ ] Repeated clean disconnects without a ready state (e.g. disable network for a few reconnect attempts) eventually show “closed the connection repeatedly” and stop auto-retry; pressing the hotkey/Talk clears it and retries.
- [ ] Mac sleep/wake while hands-free is armed: after waking, if the session is gone it shows the reconnect/blocked state rather than staying silently dead; manual Resume/Talk recovers.

**Privacy check**

- [ ] While hands-free is idle-listening in a quiet room (especially with a cloud provider), waiting silence is not streamed to the provider (local gate holds ~400 ms pre-roll and sends only from speech onset plus trailing silence); confirm via network/provider usage if possible.
- [ ] With Apple Speech selected, no audio leaves the Mac.

## 8. Safety, confirmation, takeover **[user]**

- [ ] Ask for something that needs approval (e.g. “Delete the selected file in Finder” on a dummy file): approval card appears above the bar, approval brings Glidepath forward; Return approves once, Esc denies, Stop ends the task.
- [ ] After approving/denying, focus returns to the app you were using.
- [ ] During a run, moving the physical mouse/typing cancels with “Stopped because you took over…” and the target app receives your input.
- [ ] Single physical Esc and modifier-only presses do **not** cancel the run.
- [ ] Screenshots never show the Glidepath bar, overlay, or approval card.

## 8b. Resilience: target changes, cursor drift, loops **[user]**

- [ ] **Frontmost app changes while the model is thinking:** start a task on a slow model, then click another app before the model's next action. The action is refused with “Action not performed — the frontmost app is now …”, the target app does not receive the click/keystrokes, and the next step shows the new app's screenshot.
- [ ] **Window moves or resizes:** while the model is thinking, drag or resize the target window. The next pointer action is refused with “focused window … moved, resized or was replaced …” and a fresh screenshot; no click lands at the old coordinates.
- [ ] **Display configuration changes:** during a slow step, change the display resolution or rearrange displays. The next pointer action is refused with the display-change message; the overlay cursor/annotations are cleared; the next screenshot uses the new layout.
- [ ] **Glidepath's own UI is never clicked:** ask Glidepath to click a control at top-centre that sits under its floating bar. The click is refused as covered by Glidepath's floating bar (or the model chooses an unobstructed point); Glidepath never clicks its own Stop, model chip or gear.
- [ ] **Out-of-bounds coordinates** are refused with a message instead of clicking the screen edge (check the activity log detail when the model uses impossible coordinates).
- [ ] **Batch deferral:** if a model returns several tool calls in one turn (click + type_text + read_ui), only calls before the first screen-changer run; the others show a red “Not executed … changed the screen” row, and the next step has a fresh screenshot. (Core tests cover this; observe it when a provider emits parallel tool calls.)
- [ ] **Repeated failing call:** provoke the same failing action repeatedly (e.g., a point under the bar requested twice, then again): after 2 failures the third identical attempt is not executed and shows “already failed 2 times”; after two blocked retries the run stops with “Stopped: the same … action kept failing …”.
- [ ] **Settle detection:** an action that opens a slow menu, popover or sheet shows that UI in the very next screenshot rather than one step later (menu-bar clock ticks do not confuse it).
- [ ] **Focus verification:** `focus_app` to a slow or hidden app either lands with the app actually frontmost and a matching screenshot, or fails with “did not come to the front” and attaches a fresh screenshot.
- [ ] **Scroll anchoring:** with the pointer drifted to another window (or after a `move_pointer` to a different area), `scroll` without x/y still scrolls the frontmost window, not the window under the drifted cursor.
- [ ] **Approval flow:** approve a confirmation action; the following click/keyboard action lands in the target app (the guard waits for focus to return after the approval card closes) rather than failing with “Glidepath's own window is still in front”.
- [ ] **Cursor drift (optional, advanced):** from Terminal run a short loop that calls `CGWarpMouseCursorPosition` to move the cursor during a task; the click is either retried onto the target or refused with the pointer-drift message — it never lands at the warped location.

## 9. Screen overlay & tools **[user]**

- [ ] Overlay cursor is visible and animated; annotations (`annotate`, `clear_annotations`) draw and clear.
- [ ] `read_ui` returns useful controls (e.g. in System Settings or Finder).
- [ ] `focus_app` + `list_apps` work; `press_key` with modifiers (e.g. `cmd+l`) works.
- [ ] `paste` path for longer text uses clipboard and restores or behaves as designed.

## 10. Camera **[user]**

- [ ] Camera tab lists built-in camera and, if present, Continuity Camera; Automatic + specific selection works; Test Photo reports resolution/device and saves nothing.
- [ ] “Take a photo with the webcam and tell me what you see” → camera indicator turns on only when `take_photo` runs; photo attaches (activity note), answer describes it, nothing saved.
- [ ] “Take a photo and save it” → JPEG appears in `~/Pictures/Glidepath/`.
- [ ] “Take a screenshot” never triggers `take_photo`.
- [ ] Keep-warm off: camera light turns off after run. Keep-warm on: session stays warm until app quits or toggle off.

## 11. DMG install **[user]**

- [ ] Open DMG, drag to Applications, eject.
- [ ] First launch from `/Applications` after downloading over the network (or with `xattr -w com.apple.quarantine` simulated) → right-click Open / `xattr -dr com.apple.quarantine` works.
- [ ] `(cd dist && shasum -a 256 -c Glidepath-0.1.0.dmg.sha256)` passes.

## 12. Report back

Collect: build log (compiler errors/warnings), `codesign -dv` output, DMG path + sha256, screenshots of bar expanded/collapsed/popover/Settings tabs/confirmation card, and notes for any failed checkbox above.
