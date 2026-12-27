# Photo Booth App: Phase 1 (Working Camera Test)

## Current status

The code for Milestones 1 to 5 is written, but it has not been tested with a real camera. The app loads Canon's EDSDK from `~/Canon SDK/EDSDK.framework` while it runs, so the SDK is never in this repository. Read `README.md` and the existing code first, and build on it instead of starting again. Ask me for my results from the two test checklists in the README, then fix what failed. Still to do from Milestone 5: a log file.

Added after Phase 1 was planned, at my request: self-running groups with a countdown and one retake per photo, and a named folder for each session. They were tested with the simulated camera only. This replaces the "Not in Phase 1" list for those features, and photos now save as described in `README.md`. Printing, border designs and the on-screen border guide were added after that, tested with a pretend printer only. The photo backlog, a border library and borders made with ChatGPT followed, tested with a stand-in for OpenAI only.

## Your job

Build a small native macOS app that proves one thing: this Mac can run a Canon camera as a two-screen photo booth.

Phase 1 is finished when I can:

1. Plug in the Canon over USB and see its model name in the app.
2. See the same live view on my screen and on a second guest screen.
3. Click Capture and have the camera fire.
4. Find the full-resolution photo saved on the Mac.
5. See that photo on both screens, then have live view come back by itself.
6. Unplug the camera, plug it back in, and keep going without restarting the app.

Write and run real code. Do not hand back a proposal or a mockup.

## How to work with me

- I am new to coding and want to learn. Define a technical term the first time you use it, with a short example.
- Explain why you made each significant technical decision, in a sentence or two.
- When I need to replace code by hand, give me the complete file, not a snippet.
- Work through the milestones below in order. At the end of each one, stop, tell me exactly what to click or plug in to test it, and wait for my result.
- Never say something works unless it was run. Label each result "tested on the real camera", "tested with the simulated camera" or "not tested".

## Target setup

| Item | Value | Status |
|---|---|---|
| Mac | 2020 model, Intel processor | Exact model to be confirmed |
| macOS | Sonoma (14) | Believed, to be confirmed |
| Memory | Unknown, so design for 8 GB | To be confirmed |
| Camera | Canon EOS R6 or R6 Mark II | To be confirmed |
| Guest screen | External monitor or TV, extended desktop | To be confirmed |

Technical choices:

- Swift and AppKit. SwiftUI is fine for simple panels.
- Deployment target: macOS 14.0. Canon says cameras fail to connect on 14.0 and 14.1, so the booth Mac needs 14.2 or later.
- Architecture: Universal Binary (x86_64 and arm64), so I can build on either type of Mac. The booth Mac is Intel. When you add Canon's framework, check that it contains both.
- Xcode 16.2, which needs macOS 14.5 or later.
- Canon EDSDK for the camera.
- No Electron, no web wrapper, and no third-party packages unless you explain why one is necessary.
- The app must run without internet.

## Milestone 0: Check the Mac before writing code

Run these read-only commands and explain the results to me:

```bash
sw_vers
uname -m
system_profiler SPHardwareDataType SPDisplaysDataType SPUSBDataType
xcodebuild -version
df -h /
```

When you show me the results, leave out the serial number and hardware UUID.

Stop and tell me before continuing if any of these is true:

- macOS is older than 14.5. Do not lower or raise the deployment target to work around it.
- This is the booth Mac and `uname -m` does not say `x86_64`. A different Mac used only for building may say `arm64`.
- Xcode is missing or is a version that cannot run here.
- There is too little free disk space for Xcode and event photos.

Then inspect the Canon EDSDK that I downloaded. I will tell you where it is.

- Read its release notes and API documentation.
- Confirm that it lists macOS 14 and my camera model.
- Run `lipo -archs` on the framework's binary to confirm that it includes `x86_64`.
- GitHub's build will not have Canon's SDK, because it must stay out of the repository. Set the project up so that it still builds there with only the simulated camera.
- If any check fails, tell me which one and what my options are, such as an earlier SDK version from Canon. Do not switch to another camera library without asking me.

Canon's headers and documentation in that download are the authority on function names and behavior. If this prompt disagrees with them, follow Canon and tell me. Never invent an SDK function. If the SDK is not there yet, carry on with Milestone 1 and use the simulated camera.

## Milestone 1: Two windows with a simulated camera (written, kept for reference)

Build the app with a fake camera first, so that screen problems and camera problems stay separate.

- Define one `CameraProvider` protocol. A protocol is a list of abilities that a type promises to have, such as "connect", "start live view" and "capture".
- Create `SimulatedCameraProvider`, which produces moving test frames and a generated test photo.
- Show a clear "SIMULATED CAMERA" label on the operator window whenever it is in use. Never fall back to it silently.

**Operator window (main screen)**

- Large live view, not mirrored.
- Camera name and connection status.
- Buttons: Connect, Capture, Swap Screens, Show or Hide Guest Screen, Open Photos Folder.
- The last captured photo.
- A readable message area for errors.
- Live-view frames per second.

**Guest window (second screen)**

- Full screen, with only the live view or the captured photo.
- Live view mirrored, captured photo not mirrored.
- No buttons, menus, file paths or technical errors.
- If the camera drops out, show: "One moment, please. We're getting everything ready for your photo."

**Screen behavior**

- Let me choose which screen is the guest screen, and remember it by a stable display ID.
- Do not use `NSScreen.main` to decide, because it changes with keyboard focus.
- If the guest screen is unplugged, hide the guest window. It must never cover the operator window. Bring it back when the screen returns.
- If the screens are mirrored, tell me to switch to extended desktop.
- With only one screen, show the guest view in a normal resizable window for testing.
- Never stretch the picture.

**Stop and test:** both windows, swapping screens, unplugging and reconnecting the second screen.

## Milestone 2: Connect to the real Canon

- Load the EDSDK from `~/Canon SDK/` while the app runs. Do not embed it.
- Create `CanonCameraProvider`, using the same `CameraProvider` protocol.
- Detect the camera, open a session and show its model name and, where supported, battery level.
- Follow the SDK's threading and event-handling rules exactly, and send every SDK command through one place so that commands cannot overlap.
- Check every SDK return code. Log the code, and show me a plain-English message.
- Close the session cleanly when the app quits.
- Keep the camera from going to sleep while the booth is open, where the SDK allows it.

Known things to check if the camera is not found or is "busy":

- Another program may be holding the camera: EOS Utility, Photos, Image Capture, Lightroom, Capture One, or a macOS background camera service. Identify it and tell me. Do not permanently disable any system service.
- The camera's USB connection setting may need to be on remote control, and its Wi-Fi may need to be off.
- The cable may be charge-only.
- App Sandbox or code-signing settings may block the camera or the Canon framework. Explain any setting you change, and change only this app's settings, never the Mac's security settings.

**Stop and test:** connect before launch, connect after launch, and turn the camera off and on.

## Milestone 3: Real live view on both screens

- Open one live-view stream, decode each frame once, and send that frame to both windows. Never open two camera connections.
- If the Mac falls behind, drop old frames so that the picture does not lag further and further behind.
- Keep the operator buttons responsive throughout.
- Aim for 20 to 30 frames per second. 10 to 15 is acceptable for this test. Report the measured number.

**Stop and test:** run live view for 15 minutes. Report the frame rate, and memory use at the start and end.

## Milestone 4: Capture and save the full photo

- Capture fires the physical shutter through the SDK.
- Use JPEG for Phase 1. If the camera is set to RAW, tell me instead of changing the setting silently.
- Download the actual photo file from the camera. Never save a live-view frame as the photo.
- Save to `~/Pictures/PhotoBooth/Phase1/Originals/`, with names like `TEST_20261223_143015_0001.JPG`.
- Write to a temporary file first, then move it into place. Never overwrite an existing photo.
- Show the photo on both screens for 4 seconds, then return to live view.
- Ignore extra clicks while a capture is in progress.
- Photos taken with the camera's own shutter button should also appear and save, where the SDK supports it.
- If focus fails and the camera does not fire, tell me and return to live view. Do not hang.
- Respect the exposure settings on the camera. Do not change them.

For each photo, show its pixel dimensions, file size, and the time from click to photo on screen. Compare the dimensions with the camera's full-resolution specification.

**Stop and test:** 20 captures in a row, plus 5 from the camera's own shutter button.

## Milestone 5: Recover from problems

- Detect when the camera is unplugged or powered off, and keep both windows open.
- Reconnect automatically at a sensible interval, with a manual Connect button as well.
- Return to live view after reconnecting.
- Never fire the shutter again automatically because an earlier capture was uncertain.
- Keep a log file that I can send for help.

**Stop and test:** unplug during live view, unplug right after pressing Capture, and turn the camera off and on.

## Not in Phase 1

Do not build these yet, and do not add placeholder buttons for them: countdown, sessions, retakes, templates, overlays, editing, printing, QR codes, email, text messages, gallery, slideshow, events, branding, volunteer mode, PINs, Stream Deck, webcams, RAW.

They come in later phases. If `FULL-SPEC.md` is in this folder, read it for context only, and do not build from it. Keep camera, display, storage and screen code in separate files so that later phases can be added without a rewrite.

## Project rules

- Use Git, and commit after each milestone that passes. Git keeps a history of the project, so we can go back if something breaks.
- Keep Canon's SDK files out of Git, using `.gitignore`. They are licensed to me and should not be published.
- Write automated tests for file naming, duplicate-capture protection and screen selection.
- Do not delete photos or any files outside this project.

## Deliver at the end of Phase 1

1. The Xcode project and full source code.
2. A built `.app` that opens on this Mac by double-clicking.
3. A `README.md` covering setup, how to build it, where the SDK goes and how to run the test.
4. A `TEST-RESULTS.md` with this table filled in from real results:

| Test | Result | Real camera or simulated | Notes |
|---|---|---|---|
| Camera detected with correct model name | | | |
| Live view on both screens | | | |
| Measured frame rate | | | |
| 20 captures in a row | | | |
| Saved photo is full resolution | | | |
| Average time from click to photo | | | |
| Camera's own shutter button | | | |
| Camera unplugged and reconnected | | | |
| Guest screen unplugged and reconnected | | | |
| One hour of continuous running | | | |

5. A short, honest recommendation: is this setup reliable enough to start Phase 2?

Start by reading the existing code, then do Milestone 0.
