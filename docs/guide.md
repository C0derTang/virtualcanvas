# VirtualCanvas guide

[Back to the quick start](../README.md#run-it-on-your-mac)

## Drawing tools

The purple strip in the camera preview matches the left toolbar from top to bottom. Hover to highlight a tool, tap once to select it, then lift the pen before moving back onto the canvas. Tool taps work even with **Hand gestures** off. You can also click any tool with the mouse.

| Tool | What it does |
| --- | --- |
| Pen | Draws a line of uniform width. |
| Brush | Makes thinner or thicker marks as you change direction, like an angled nib. |
| Fill | Recolors the connected area you tap. It stays selected across taps and color changes. |
| Eraser | Paints white. Picking a color switches back to Pen. |

Pen, Brush, and Eraser each remember their own width. If your pen or brush matches the fill underneath, a dashed guide shows the stroke until you lift. The guide stays out of the exported image.

**If a fill leaks**, undo with ⌘Z and check the entire outline, including the part offscreen. Fill can bridge a small gap between the ends of a single camera Pen stroke. Gaps between separate strokes and openings made with the eraser still let color through. Filling the open background stops at the edges of the current view.

### Pick a color

Tap a swatch or open the **color wheel** at the bottom left. The picker has 16 presets. The bottom-right swatch on the toolbar starts as teal and remembers your latest custom color or extra preset.

- Drag on the rainbow strip to choose a hue. Drag across the gradient to change saturation and up to increase brightness.
- Enter a six-digit hex value and press Return to use an exact color.
- Select the **eyedropper** and tap the canvas to sample a color. Picking a tool or swatch cancels sampling.

Tap **×**, the wheel, or outside the picker to close it. The closing tap leaves no ink.

### Undo, clear, and save

Tap **Undo** or **Redo** below Eraser. Lift the pen between taps. The **trash** button clears the whole canvas, and one Undo restores it.

Press ⌘S to export a 2000 × 1250 PNG without the cursor or grid. The export keeps the original framing if all the ink fits on the initial page. Otherwise it includes offscreen ink too. Press ⌘O to reopen a PNG. You can draw, erase, fill, or sample colors on the imported image. Only new edits have undo history.

## Move around the canvas

Lift the pen and place your index fingertip on the desk inside the outline, to the right of the purple strip. Point toward the top of the preview and keep the rest of your fingers curled. Keep the fingertip away from the edges so the camera can see it clearly. You can keep holding the pencil.

- **Pan** by tucking in your thumb and sliding your index fingertip on the desk.
- **Zoom** by keeping your index fingertip on the desk and spreading or pinching your thumb. The purple ring marks the point that stays fixed. Zoom gets more gradual above 200% and below 50%.
- **Stop** by lifting your finger. Reposition your hand in the air before starting another gesture.

On a trackpad, scroll to pan and pinch to zoom at the pointer. The minus and plus buttons zoom around the center. Click the percentage (⌘0) to return to the origin at 100%, or **Fit** (⌘1) to see all ink. Zoom in to draw finer details. Navigation leaves the undo history alone.

## Desk View settings

Click the sliders button in the top bar. To change cameras, click **Stop camera** first. While the camera is live, use the preview to check whether the app sees the pen as hovering or drawing.

| Setting | When to change it |
| --- | --- |
| **Smoothing** (70% by default) | Raise it for steadier curves or lower it for small details. At 0% you get the measured tip positions. Tool taps and gestures always use the original measurements. |
| **Preview lead** | Lower it if the cursor overshoots turns. Only the live preview uses the predicted position. |
| **Hand gestures** | Turn this off to disable camera-based pan and zoom. |
| **Pan sensitivity** and **Zoom sensitivity** | Lower either for finer control or raise it for larger movements. Both default to 100% and remember values from 25% to 200% in 5% steps. |

### Improve tip tracking

The camera estimates contact from the gap between the pen tip and its shadow. It cannot measure physical pressure. A tip hovering very close to the surface can look like a touch.

- **Strokes run together.** Lift high enough to see a gap between tip and shadow in the preview. Quick lifts between camera frames can join letters.
- **Strokes break or disappear.** Keep the tip and some of the barrel visible. Try clean matte paper and a single lamp to the side. Reflections, old ink, and overlapping shadows can confuse the tracker.
- **A pencil loses tracking.** Leave some yellow paint visible above your grip. For the eraser end, keep the blue band, metal sleeve, and red rubber visible. Both ends draw with the selected tool. Flipping the pencil breaks the stroke.
- **Gestures stop early.** Keep the fingertip and its shadow visible. Lift to release, then try again closer to the center of the outline.

## Manual setup

Start with automatic tracking. If you need a different writing area or contact threshold, stop the camera and choose **Manual setup** in **Desk View settings**.

1. **Frame your desk.** Pick a camera. Keep the centered area or drag its four handles, then click **Use this area**.
2. **Capture two positions.** Click **Start countdown**. Rest the tip on the desk for three seconds. When the prompt changes, lift about 5 mm above the same spot for three seconds. Keep your grip steady.
3. **Mark the tip.** Use the magnifier to click the tip in the first photo. If automatic matching fails, click the raised tip in the second photo.
4. **Test a few taps.** Watch for **Touching** and **Pen up**. The inset marks the nib edge in blue and the shadow edge in orange. Raise the threshold for stray marks or lower it for missed taps. Click **Start drawing**.

**Correct the first point** lets you retry on the same photos. **Retake lift only** keeps the first point and gives you three seconds to lift a bit higher. If you move the lamp, retake both photos. You can revisit **Check contact** without clearing the drawing.

## Record a clip

With the camera off, choose **Pen Recorder** in Desk View settings or launch the app with `--recorder`. Choose a camera and microphone, use **Preview** to check framing, then click **Record clip**. Recording begins when the timer appears.

**Auto** prefers the built-in Mac microphone and falls back to the system input. The green bars show the audio going into the saved movie. If you see a silence warning, check mute or stop and choose a different mic. Video still saves.

For a tracking sample, start with two quiet seconds. Alternate writing and hovering. Include light and heavy strokes, and avoid talking or typing so you can hear the pen.

**Stop & save** closes the camera and microphone. **Play clip** previews the result, **Show in Finder** locates the file, and **Clips** opens `~/Movies/VirtualCanvas`. Each QuickTime movie contains H.264 video and uncompressed 48 kHz, 16-bit mono PCM audio.

During live drawing, use **Record with mic** and the adjacent mic menu. Stopping this recording disconnects the mic and leaves the camera running. The tracker ignores audio in both modes.

## How tracking works

Automatic tracking locates the leading edge of the tip and looks for a continuous shadow against the desk. A tracked tip lowered in place can start a stroke on the first contact frame. A new or fast-moving tip needs a second frame to confirm contact, then the app includes the first point. A visible gap, a jump, or lost tracking breaks the stroke.

For a yellow pencil, the tracker follows the shaft to the sharpened point. On the other end, it uses the blue band as a reference for the red rubber edge as the pencil tilts. It compares shadows with recent touches to catch quick lifts and filters slow movement more strongly than fast strokes.

Manual calibration aligns the strongest pen edges in the two photos. It finds paths across the nib where the shadow joins on contact and separates on lift. The detector searches near the predicted tip, then widens its search if it loses the pen. It checks for exposed desk pixels between the nib and a sustained patch of shadow.

The gap is measured in camera pixels. A visible median gap or insufficient shadow evidence stops drawing even at the lowest threshold. When the edges meet, the threshold sets how many scans must agree to start a stroke. Separate thresholds for touching and lifting reduce flicker. Calibration photos stay in memory until matching succeeds, you retake them, or you cancel.

## Replay a recording

Run these commands from the repository root. The automatic replay uses the live detector on the video track, with or without sound.

```sh
swift run -c release PenReplay "/path/to/clip.mov" > /tmp/live-trace.csv
```

The CSV includes time, tip position in camera pixels, state, shadow contrast, and restored initial points. Processing times exclude video decoding, display, and camera delay.

For manual replay, specify the times in seconds of a touch and a later lift, then the tip’s horizontal and vertical position as fractions of the frame from the top left. This example uses a touch at 1 second, a lift at 4 seconds, and a tip 40% across and 55% down.

```sh
swift run -c release PenReplay "/path/to/clip.mov" 1 4 0.40 0.55 > /tmp/pen-trace.csv
```

Append two more coordinates for the raised tip if automatic matching fails. Manual replay reports timestamps, normalized camera positions, contact scores, estimated shadow gaps, and pen states at the default threshold.

## Testing and benchmarks

- `make test` runs synthetic tests for tracking, calibration, gestures, drawing tools, history, PNG output, and audio/video recording without activating hardware.
- `make bench` benchmarks the manual tracker on a moving grayscale pen at 1920 × 1440 with varying shadow intensity and separation. It reports detector time, tip error, and contact classifications.

The app drops late frames and sends the measured point to the interface before rendering the preview. Gesture recognition runs separately and skips frames while busy.

| Live metric | What it measures |
| --- | --- |
| Rate | Frames delivered per second. At 30 fps, frames are about 33 ms apart. |
| Frame age | Median time from capture timestamp to the main thread over the last second, including detection. It excludes display time and can omit some camera processing. |
| Detection | Mean time spent accessing and tracking a frame. |

To check accuracy, tap nine targets across the writing area. Lift between taps and inspect the exported image for missed dots or connecting lines. Repeat at several pen angles.

To measure motion-to-screen delay, record the pen and screen together at high frame rate. Count the frames between a change of direction and the same change on screen. Compare **Preview lead** at zero and at your preferred setting.
