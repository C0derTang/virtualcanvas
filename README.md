# VirtualCanvas

Draw on paper with a regular pen or pencil and watch your strokes appear on an infinite canvas on your Mac. VirtualCanvas uses Desk View or an overhead camera to follow the tip. Lift the pen to stop drawing.

**[Join the waitlist for the full Mac app →](https://virtualcanvas.vercel.app/)**

Want to try it now? You can build the current version from source.

## Run it on your Mac

You’ll need macOS 14 or later and Swift 5.10 or later. In Terminal, run these commands to download, build, and open the app.

```sh
git clone https://github.com/C0derTang/virtualcanvas.git
cd virtualcanvas
make run
```

Next time, open `dist/VirtualCanvas.app` directly. You can also draw with a mouse or trackpad while the camera is off.

## Draw your first stroke

1. Place plain, light-colored paper on your desk. Aim a lamp from the side so the pen tip casts a clear shadow.
2. Click the sliders icon to open **Desk View settings**. Choose **Desk View** or a camera pointed down at your desk.
3. Click **Start drawing** and allow camera access. Check that the tip is inside the preview outline, to the right of the purple strip.
4. Point the pen toward the top of the preview. Draw a line, lift the tip clear of its shadow, then draw another line.

If the lines connect, try lifting a little higher or moving the lamp. If strokes go missing, keep the tip visible and try a darker pen. [Manual setup](docs/guide.md#manual-setup) lets you fine-tune contact detection.

## Controls

| Action | How |
| --- | --- |
| Change tools or colors | Tap the purple strip with the pen or click the left toolbar. |
| Pan | Slide your index finger on the desk with your thumb tucked in, or scroll on the trackpad. |
| Zoom | Keep your index finger on the desk and pinch or spread your thumb, or pinch on the trackpad. |
| Fit all artwork | ⌘1 |
| Return to the origin at 100% | ⌘0 |
| Undo / redo | ⌘Z / ⇧⌘Z |
| Export / open a PNG | ⌘S / ⌘O |

**Export before closing.** The PNG includes offscreen ink. You can draw over it when you reopen it, but individual strokes and undo history are lost.

## Privacy

Drawing runs locally on your Mac. The microphone turns on only when you choose to record a clip. Recordings stay in `~/Movies/VirtualCanvas`.

## Learn more

- [Drawing tools, gestures, and settings](docs/guide.md)
- [Recording and replaying clips](docs/guide.md#record-a-clip)
- [Testing and benchmarks](docs/guide.md#testing-and-benchmarks)

## License

VirtualCanvas is available under the [MIT License](LICENSE).
