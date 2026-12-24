# Projection Mapper

Projection mapping with a camera mounted on the projector: the app calibrates itself, finds
objects in the scene, and maps effects onto them. Windows first, Android later; galvo laser
output is a later phase.

Design doc: see the project's "Projection mapping app: MVP design" document.

## Status

**Milestone 1: automatic calibration.**

- Connect a camera: pick it by name from the list (USB cameras are listed with their Windows names), or choose a network stream (`rtsp://` / `http://`), a `.jpg` / `.png` still, or the simulated camera. The live picture shows as soon as you pick one. The choice is remembered by the camera itself (USB ids and name), so it holds when Windows renumbers cameras after a replug. With no choice yet, an external camera is preferred over the built-in one; infrared and virtual cameras are never picked by themselves. If the remembered camera is unplugged, the app says so and picks it up when it comes back.
- Pick the projector's screen, listed by name (`Screen 2 · S2-TEK TV`); the app opens a fullscreen output window there and checks with Windows that it really shows. Screens are re-read when a projector is plugged in, and Duplicate mode (Win+P) is called out.
- Camera placement guidance: the projector shows a white grid, the app finds it in the camera
  view and tells you to turn, tilt, move back or closer, fix focus or exposure.
- Gray code structured light (46 patterns at 1080p) builds a per-pixel camera ↔ projector map.
- The result (alignment error, measured coverage) is shown, saved, and reloaded on startup. Each calibration
  belongs to one projector (by its EDID name) and one camera. Plug in a different projector, even one with the
  same resolution, and Setup opens with "New projector found"; the old one's calibration is kept and loads
  by itself when you switch back.
- Press **B** at any time to black out the projector. **Esc** cancels a running calibration.

**Milestone 2: scene scan.**

- **Scan** sends a still to Gemini, which finds the objects in it: names and outlines, drawn over
  the still and on the projector. A scan of a furnished room takes about 13 seconds.
- **Skip calibration** on the first screen tries this with a webcam or a photo. Outlines are then
  stretched over the projector rather than aligned to the real objects.
- `SceneScanner.refine()` can ask Nano Banana 3 for a more exact cutout of one object; the editor
  has no button for it yet.

**Milestone 3: mapping editor.**

The app has two modes, switched at the top: **Setup** (connect, place the camera, calibrate) and
**Create** (the editor). Once a calibration exists for the connected camera and projector, the app
opens straight into Create; **Recalibrate** at the bottom goes back to Setup.

- Calibration keeps things that stand out from the wall (a table, a vase): each decoded camera
  pixel is checked against its neighbours rather than against the wall, runs of agreeing pixels
  are surfaces, and gaps are filled from the same surface. Outlines are mapped from measurements
  inside the object, so an edge point doesn't jump to the wall behind it. `core/tools/cal_lab`
  replays saved captures offline to compare rules.
- Calibrated, Create works in the projector's area only: the picture shows just the part the
  projector lights, straightened to the projector's shape, and only that part is sent to Gemini
  (scan, describe, refine). Outlines crossing the edge are cut to it; objects entirely outside are
  hidden, not deleted, and come back if the setup changes to cover them. Drawing stays inside.
  Without a calibration the whole picture is used.
- Layout: objects on the left (with their effects nested under them), the picture in the middle,
  the effect gallery or the selected effect's settings on the right, show controls and the
  projector's status along the bottom.
- Pick what to work on three ways: click an object on the picture or in the list; **Draw** one
  (corners snap to nearby objects' corners; click the first corner, double-click or Enter to
  close; or freehand); or type it in the box under the picture.
- The box under the picture understands one sentence: with nothing selected, "the vase on the left
  shelf" finds it; with an object selected, "melt slowly in deep blue" sets its effect; "make the
  armchair glow red" does both. It says what it understood, and the result stays editable.
- 12 effects, each its own shader in `godot/effects/`: outline trace, fill and pulse, spotlight,
  wipe reveal, fire, melt, zoom pop, glitch, water ripple, smoke dissolve, growing vines and
  collapsing bricks. The gallery shows each one animated; hovering a card previews it on the
  picture, clicking applies it. Each has colour, speed, strength and 2–3 settings of its own.
- **Spread**: fire, smoke, melt, collapse, vines, outline glow, zoom pop and ripples can leave
  their object (flames lick up from its real top edges, drips run below it, rings carry on
  outward). The Spread slider goes from "stays inside" to "far", as a share of the object's
  size; it fades softly and stops at the edge of the projectable area. Fill, spotlight, wipe and
  glitch always stay inside. "Huge flames" or "keep the fire inside the frame" in the describe
  box set it too.
- Stack several effects on one object; reorder, mute or delete them. **E** adjusts an outline's
  corners (drag, click an edge to add one, right-click to remove one).
- Gemini requests never block: the app shows progress and elapsed time, and **Cancel** stops them.
- Every edit can be undone. Changes are saved as you go and the last show reopens on the next
  start. **Shows** saves and loads named shows. **Lock** keeps outlines from being moved, drawn or
  deleted during a show.
- The bottom bar always shows where the output goes, and says how to fix a missing projector.

| Key | Does |
| --- | --- |
| Ctrl+Z / Ctrl+Y (Ctrl+Shift+Z) | Undo / redo |
| B | Blackout the projector |
| Space | Play / pause |
| L | Lock / unlock outlines |
| P / F | Draw with corners / freehand |
| E | Adjust the selected outline |
| M | Mute the selected effect |
| Delete | Delete the selected effect or object |
| Esc | Cancel drawing, deselect |

Next: galvo laser output, Android.

## Settings (`.env`)

Copy `.env.example` to `.env` in the repo root (beside this README), or beside the exported app,
and fill it in. Git ignores `.env`; never commit it.

| Setting | What |
| --- | --- |
| `GEMINI_API_KEY` | Needed for scene scan. Get one at <https://aistudio.google.com/apikey>. |
| `GEMINI_VISION_MODEL` | Finds the objects. Default `gemini-helium`. |
| `GEMINI_IMAGE_MODEL` | Refines outlines. Default `gemini-nano-banana-3` (paid tier only). |
| `CAMERA_SOURCE` | Camera to use when none was picked in the app: part of a camera's name (`OBSBOT`), a stream URL, an image path or `sim`. A camera picked in the app wins. A bare number (`0`, `1`…) is a last resort, because Windows renumbers cameras when one is replugged. |
| `PROJECTOR_SCREEN` | Projector screen selected at startup, 1 = first screen. Normally not needed: the app finds the projector it was calibrated with by its name. |

Blank settings fall back to environment variables of the same name, then to the default.

The still is sent to Google only when you press **Scan** or describe an object that isn't outlined yet. Requests ask
Google not to store it (`store: false`).

## Layout

| Path | What |
| --- | --- |
| `core/` | C++17 vision library on OpenCV, no Godot dependency. Camera capture, Gray code, calibration map, placement analysis. Object outlines. Unit tests with a simulated projector and camera. |
| `gdextension/` | `ProjectionCore` Godot class wrapping the core. |
| `godot/` | Godot 4.5 app: setup wizard, camera preview, scene scan, mapping editor, projector output window. |
| `godot/effects/` | One shader per effect, plus `common.gdshaderinc`. The list the editor and Gemini see is in `scripts/effect_catalog.gd`. |
| `.github/workflows/build.yml` | CI: Linux tests and end-to-end run, Windows build packaged as an artifact. |

## Run on Windows

**Easiest:** download the `projection-mapper-windows` artifact from the latest successful
GitHub Actions run, unzip it and run `ProjectionMapper.exe`. Nothing else to install. For scene
scan, copy `.env.example` beside it to `.env` and fill in your Gemini key.

**Build it yourself:**

1. Install Visual Studio 2022 (Desktop C++), CMake 3.20+, and Git.
2. Install OpenCV: `choco install opencv` (or download the Windows release from opencv.org and
   extract it to `C:\tools\opencv`). Without admin rights, extract it anywhere and use that
   folder in the commands below: `opencv-4.13.0-windows.exe -oC:\my\tools -y` gives
   `-DOpenCV_DIR=C:/my/tools/opencv/build`.
3. Build:
   ```
   cmake -S gdextension -B build -G "Visual Studio 17 2022" -A x64 -DOpenCV_DIR=C:/tools/opencv/build
   cmake --build build --config Release
   copy C:\tools\opencv\build\x64\vc16\bin\opencv_videoio_ffmpeg*.dll godot\bin\
   ```
   The DLLs land in `godot/bin/`.
4. Open `godot/` in Godot 4.5+ and run.

**Build `ProjectionMapper.exe` yourself:**

1. Build the extension as above, then once more for release exports (a debug build makes the
   exported app crash on exit):
   ```
   cmake -S gdextension -B build-release -G "Visual Studio 17 2022" -A x64 -DOpenCV_DIR=C:/tools/opencv/build -DGODOTCPP_TARGET=template_release
   cmake --build build-release --config Release
   ```
2. Install Godot's export templates for 4.5 (Editor > Manage Export Templates, or extract
   `Godot_v4.5-stable_export_templates.tpz` from the Godot release into
   `%APPDATA%\Godot\export_templates\4.5.stable`).
3. Run `powershell -ExecutionPolicy Bypass -File tools\package_windows.ps1 -Godot <path to Godot console exe>`.
   You get `dist\ProjectionMapper\` and `dist\ProjectionMapper-windows.zip`, with the OpenCV and
   Visual C++ runtime DLLs included.

## Try it without hardware

Pick **Simulated camera** in the camera list. The projector output is fed through a virtual camera with
perspective, ambient light and noise, so the whole wizard runs on one screen.

## Tests

```
cmake -S core -B build-core -DCMAKE_BUILD_TYPE=Release && cmake --build build-core -j
./build-core/pm_core_tests
# after building the extension:
godot --headless --path godot --import
godot --headless --path godot --script res://tests/e2e_sim.gd
godot --headless --path godot --script res://tests/ui_sim.gd
godot --headless --path godot --script res://tests/scan_test.gd   # scene scan with canned answers
godot --headless --path godot --script res://tests/effect_parse_test.gd   # describe-effect answers
# these render, so they need a GPU (or xvfb + Mesa):
godot --path godot --script res://tests/effects_test.gd    # every effect stays inside its object at Spread 0
godot --path godot --script res://tests/spread_test.gd     # Spread: light beyond the object, area limit, fps
godot --path godot --script res://tests/mapping_test.gd    # editor end to end with the simulated camera
godot --headless --path godot --script res://tests/devices_test.gd   # camera and projector identity
godot --headless --path godot --script res://tests/area_test.gd      # Create works in the projector's area only
godot --path godot --script res://tests/projector_window_test.gd   # Windows: output window really shows
# one real scan; needs a key, uses the network and may cost money:
godot --headless --path godot --script res://tests/live_scan.gd -- photo.jpg --refine
```

Simulated results (1080p projector, 720p camera): median decode error 0.8 projector px,
homography RMS 0.5 px, 100% coverage, about 0.2 s to decode and build the map.

## Camera tips

- Bluetooth can't carry live video. Use USB, a Wi-Fi IP camera (RTSP), or a phone webcam app
  (for example, an `http://<phone-ip>:8080/video` MJPEG stream).
- Wi-Fi cameras lag. If calibration comes out noisy, raise **Pattern delay** to 600–1000 ms.
- The projector must be a separate screen: press Win+P and choose **Extend**, and set the projector's input to HDMI. The Connect step lists screens with their real resolution, even when the laptop screen uses display scaling.
- Calibrate in a dim room. Lock the camera's autofocus if its software allows.
