# VirtualCanvas

## Draw without calibration

Open `dist/VirtualCanvas.app` or build and launch it with `make run` on macOS 14 or newer with Swift 5.10 or later. Choose Desk View, click **Start drawing** and allow camera access if prompted. Drawing runs on this Mac and needs only the camera. The microphone is used only for a clip you explicitly record.

Rest the pen on a light, plain surface inside the outline in the preview. Hold the pen so its tip points toward the top of the camera image and the barrel is visible below it. Write normally and lift between strokes. Use a side light that casts a visible shadow beyond the tip. A dark or strongly colored pen or cap is easiest to track. No tape, key presses, reference photos or corner clicks are needed.

For a yellow wood pencil, leave some of the painted shaft visible above your grip. The tracker follows the shaft to the sharpened point and checks for a faint shadow on either side. If you flip the pencil, it looks for a blue band on the metal sleeve and measures the red rubber edge above it. The tracker checks the shadow beside that edge and follows the distance between the band and the rubber as the pencil tilts. Keep the sleeve and a little yellow paint visible. Both ends draw ink. A flip breaks the stroke.

The live tracker finds the leading edge of the tip and checks for a continuous shadow against the surrounding desk. A tracked tip lowered in place can start drawing on the first contact frame. A newly acquired or fast-moving tip needs a second frame to confirm contact. The first point is then included in the stroke. A visible gap, a jump or loss of the tip breaks the stroke.

Fast lifts between frames can join letters. Busy backgrounds, ink on the paper, an obscured tip or a soft shadow can cause stray or missing strokes. Use **Stop camera** to change cameras. **Manual setup** lets you choose a writing area and tune the contact threshold.

## Move around the infinite canvas

Lift the pen and keep your hand inside the Desk View outline. **Hand gestures** is on by default. Recognition runs locally on a separate worker and skips frames while busy.

- **Pan** by pointing with your index finger, with your thumb tucked in and the other fingers curled. Move in the direction you want the canvas to follow.
- **Zoom** by extending your thumb as well. Spread your thumb and index finger to zoom in or pinch to zoom out. The purple ring marks the starting midpoint that stays fixed during zoom.
- Relax your hand to release. You can repeat the gesture from a new position to travel farther.

The trackpad also works with the camera off. Scroll to pan and pinch to zoom at the pointer. The minus and plus controls zoom around the center. Click the percentage (⌘0) to return to the origin at 100%, or **Fit** (⌘1) to see all ink. Navigation leaves the undo history alone. The pen and eraser widths are measured on screen, so zoom in to add fine detail.

## Record a clip

Choose **Pen Recorder** from the idle canvas or launch with `--recorder`. Choose your camera and microphone. Desk View is selected when available. Use **Preview** to check framing or go straight to **Record clip**. Allow camera and microphone access if prompted. Recording begins when the timer appears.

For a useful sample, start with two quiet seconds. Alternate a few seconds of writing with a few seconds of hovering. Include light and heavy strokes. Avoid talking, music and keyboard noise so the sound of the pen stands out.

**Stop & save** closes the camera and microphone. Each clip is saved in `~/Movies/VirtualCanvas` as a QuickTime movie with H.264 video and uncompressed 48 kHz, 16-bit mono PCM audio. Use **Play clip** to check the sound, **Show in Finder** to locate that clip or **Clips** to open the folder. Recordings stay local. During live drawing you can also use **Record with mic**. Stopping that recording disconnects the microphone and keeps the camera running. The tracker always ignores audio.

## Optional manual setup

1. **Frame your desk.** Use a visible pen tip on plain matte paper. Aim a lamp from the side so a gap appears between the nib and shadow on lift. Click **Manual setup**. Pick Desk View, keep the centered area or drag its four handles, then choose **Use this area**.
2. **Rest, then lift.** Click **Start countdown**. Rest the tip on the desk for the first three seconds. When the prompt changes, lift about 5 mm above the same spot for three seconds. Keep your grip steady. After both photos are captured, use the magnifier to click the tip once in the first photo. If automatic matching fails, click the raised tip in the second photo. **Correct the first point** lets you retry on the same photos. **Retake lift only** keeps your first click and gives you three seconds to raise the pen a little higher.
3. **Test a few taps.** The label should switch between **Touching** and **Pen up**. The inset marks the nib edge in blue and the shadow edge in orange. A visible gap or missing shadow keeps the pen up. Increase the threshold for stray marks or lower it for missed taps. Click **Start drawing** when ready. You can revisit **Check contact** without clearing the drawing.

You can also drag with a mouse or trackpad. **⌘Z** and **⇧⌘Z** undo and redo. **⌘S** exports a 2000 × 1250 PNG without the cursor or grid. It includes offscreen ink and keeps the original framing when all ink fits on the initial page. Export before closing. Drawings only live in memory.

### How the camera-only tracker works

Calibration aligns the strongest pen edges in the two photos and discounts changes in shadow and exposure. The tracker searches for the pen silhouette near its predicted location, then tries a wider search after loss. It refines position across several angles. Calibration finds short paths across the pen edge where the cast shadow joins the nib at rest and separates on lift. Each frame, the detector locates the nib edge again, then checks for exposed desk pixels before the first sustained patch of shadow. A visible median gap or insufficient shadow evidence immediately stops drawing, even at the lowest contact threshold. The gap is in camera pixels, not a physical height. When the edges meet, the threshold sets how many scans must agree to start a stroke. Separate thresholds for touching and lifting reduce flicker. Leaving the page, a large jump, loss of tracking or window deactivation breaks the stroke.

Contact is a visual estimate. A pen hovering very close to the desk can look identical to one touching it. Soft or multiple shadows, reflective surfaces, existing ink, large changes of grip and an obscured nib can all cause missed or extra strokes. If the shadow stays attached when you lift, choose **Retake lift only** and raise the pen a little higher. If you move the lamp, retake both photos. If the cursor drifts off the nib, redo setup with a clearer tip and a steadier grip. The app does not measure physical pressure.

Camera and microphone data stay local. Calibration keeps the two stills in memory until matching succeeds, you retake them or you cancel setup. The microphone is connected only while recording. No clips are uploaded automatically.

## Replay a recording through the tracker

Automatic replay runs the live detector on the video track. Movies with and without sound work identically. The CSV contains time, tip position in camera pixels, state, shadow contrast and any restored initial points. The reported processing times exclude video decoding, display and camera delay.

```sh
swift run -c release PenReplay "/path/to/clip.mov" > /tmp/live-trace.csv
```

For the manual camera-only detector, `PenReplay` also accepts two reference times and coordinates. Choose a point in time when the tip is down and a later one when the tip is lifted. Specify the first tip position as fractions of frame width and height measured from the top left. For a tip 40% across and 55% down, with down and lifted frames at 1 and 4 seconds, run

```sh
swift run -c release PenReplay "/path/to/clip.mov" 1 4 0.40 0.55 > /tmp/pen-trace.csv
```

Append two more coordinates for the raised tip if automatic matching fails. Output includes timestamp, normalized camera position, contact score, estimated shadow gap and pen state at the default threshold. You can compare the output with pen sounds in the movie. This manual mode ignores the audio track.

## Performance and testing

The capture delegate drops late frames and sends the measured point to the UI before rendering the camera thumbnail. Adaptive smoothing stabilizes small movements. Preview lead extrapolates a short temporary tail that never enters the saved path. Reduce it if the cursor overshoots turns.

- **Rate** counts delivered frames per second. A 30 fps source samples every 33.3 ms.
- **Frame age** reports the median time from the capture timestamp to the main thread over the last second, when available. This includes detection. It excludes screen presentation and may exclude some camera processing.
- **Detection** reports mean time spent accessing and tracking the frame.

Use `make test` for synthetic tests of visual contact and shadow separation, automatic tracking, calibration, contact, perspective mapping, motion, stroke breaks, history, PNG output and a two-second audio/video recording. The tests use generated inputs without activating hardware. Run `make bench` for an optimized benchmark of the manual tracker on a moving grayscale pen at 1920 × 1440 with varying shadow intensity and separation. It reports detector time, tip error and contact classifications. These synthetic measurements exclude physical capture and display.

To validate a desk setup, tap nine targets across the writing area, lift between them and check the exported positions for missed dots or connecting lines. Repeat with several pen angles. To measure motion-to-screen delay, record the pen and screen together at high frame rate and count frames between direction changes. Compare preview lead at zero and at the preferred setting.
