# Projection Mapper

Projection mapping with a camera mounted on the projector: the app calibrates itself, finds
objects in the scene, and maps effects onto them. Windows first, Android later; galvo laser
output is a later phase.

Design doc: see the project's "Projection mapping app: MVP design" document.

## Status

**Milestone 1: automatic calibration.**

- Connect a camera: pick it by name from the list (USB cameras are listed with their Windows names), or choose a network stream (`rtsp://` / `http://`), a `.jpg` / `.png` still, or the simulated camera. The live picture shows as soon as you pick one, and the choice is remembered.
- Pick the projector's screen; the app opens a fullscreen output window there.
- Camera placement guidance: the projector shows a white grid, the app finds it in the camera
  view and tells you to turn, tilt, move back or closer, fix focus or exposure.
- Gray code structured light (46 patterns at 1080p) builds a per-pixel camera ↔ projector map.
- The result (alignment error, measured coverage) is shown, saved, and reloaded on startup.
- Press **B** at any time to black out the projector. **Esc** cancels a running calibration.

**Milestone 2: scene scan.**

- Take a still and let Gemini find the objects in it: names and outlines, drawn over the still
  and on the projector.
- Rename, hide or delete objects. They are saved and come back on the next start.
- **Refine** asks Nano Banana 3 for a cutout of one object and uses it as a more exact outline.
- **Scan without calibrating** on the first screen tries this with a webcam or a photo. Outlines
  are then stretched over the projector rather than aligned to the real objects.

**Milestone 3: mapping editor.**

- **Open mapping editor** (from the result or scan step) shows the still with the objects, the
  object list on the left and the effect panel on the right. The projector shows the show live,
  at its real resolution.
- Choose what to work on three ways: click an object on the still, **draw** a new one (click to
  place points, drag to move, right-click to delete, double-click or Enter to close; or draw
  freehand), or **describe** it ("the vase on the left shelf") and Gemini finds it in the still.
- 12 effects, each its own shader in `godot/effects/`: outline trace, fill and pulse, spotlight,
  wipe reveal, fire, melt, zoom pop, glitch, water ripple, smoke dissolve, growing vines and
  collapsing bricks. Each has colour, speed, strength and 2–3 settings of its own; every change
  shows on the projector at once.
- Stack several effects on one object; reorder, mute or delete them.
- **Describe the effect** in words ("melt it slowly in deep blue with a glowing outline") and
  Gemini picks the effects and settings; you can still adjust them.
- Play/pause, brightness, **B** for blackout, save and load named shows. Changes are saved as
  you go and come back on the next start.

Next: galvo laser output, Android.

## Settings (`.env`)

Copy `.env.example` to `.env` in the repo root (beside this README), or beside the exported app,
and fill it in. Git ignores `.env`; never commit it.

| Setting | What |
| --- | --- |
| `GEMINI_API_KEY` | Needed for scene scan. Get one at <https://aistudio.google.com/apikey>. |
| `GEMINI_VISION_MODEL` | Finds the objects. Default `gemini-helium`. |
| `GEMINI_IMAGE_MODEL` | Refines outlines. Default `gemini-nano-banana-3` (paid tier only). |
| `CAMERA_SOURCE` | Camera selected at startup, overriding the remembered choice: `0`, `1`… (position in the camera list), a stream URL, an image path or `sim`. Leave empty to use the list. |
| `PROJECTOR_SCREEN` | Projector screen selected at startup, 1 = first screen. |

Blank settings fall back to environment variables of the same name, then to the default.

The still is sent to Google only when you press **Detect objects** or **Refine**. Requests ask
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
godot --path godot --script res://tests/effects_test.gd    # every effect stays inside its object
godot --path godot --script res://tests/mapping_test.gd    # editor end to end with the simulated camera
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
