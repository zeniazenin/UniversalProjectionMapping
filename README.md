# Projection Mapper

Projection mapping with a camera mounted on the projector: the app calibrates itself, finds
objects in the scene, and maps effects onto them. Windows first, Android later; galvo laser
output is a later phase.

Design doc: see the project's "Projection mapping app: MVP design" document.

## Status

**Milestone 1 (this code): automatic calibration.**

- Connect a camera (USB index, `rtsp://` / `http://` stream, or `sim` for a simulated camera).
- Pick the projector's screen; the app opens a fullscreen output window there.
- Camera placement guidance: the projector shows a white grid, the app finds it in the camera
  view and tells you to turn, tilt, move back or closer, fix focus or exposure.
- Gray code structured light (46 patterns at 1080p) builds a per-pixel camera ↔ projector map.
- The result (alignment error, measured coverage) is shown, saved, and reloaded on startup.
- Press **B** at any time to black out the projector. **Esc** cancels a running calibration.

Next: M2 scene scan with Nano Banana 3, M3 effects library.

## Layout

| Path | What |
| --- | --- |
| `core/` | C++17 vision library on OpenCV, no Godot dependency. Camera capture, Gray code, calibration map, placement analysis. Unit tests with a simulated projector and camera. |
| `gdextension/` | `ProjectionCore` Godot class wrapping the core. |
| `godot/` | Godot 4.5 app: setup wizard, camera preview, projector output window. |
| `.github/workflows/build.yml` | CI: Linux tests and end-to-end run, Windows build packaged as an artifact. |

## Run on Windows

**Easiest:** download the `projection-mapper-windows` artifact from the latest successful
GitHub Actions run, unzip it, and open the folder with
[Godot 4.5+](https://godotengine.org/download/windows/) (`Godot.exe --path <folder>` or
Import in the project manager). Press F5 to run.

**Build it yourself:**

1. Install Visual Studio 2022 (Desktop C++), CMake 3.20+, and Git.
2. Install OpenCV: `choco install opencv` (or download the Windows release from opencv.org and
   extract it to `C:\tools\opencv`).
3. Build:
   ```
   cmake -S gdextension -B build -G "Visual Studio 17 2022" -A x64 -DOpenCV_DIR=C:/tools/opencv/build
   cmake --build build --config Release
   copy C:\tools\opencv\build\x64\vc16\bin\opencv_videoio_ffmpeg*.dll godot\bin\
   ```
   The DLLs land in `godot/bin/`.
4. Open `godot/` in Godot 4.5+ and run.

## Try it without hardware

Type `sim` as the camera. The projector output is fed through a virtual camera with
perspective, ambient light and noise, so the whole wizard runs on one screen.

## Tests

```
cmake -S core -B build-core -DCMAKE_BUILD_TYPE=Release && cmake --build build-core -j
./build-core/pm_core_tests
godot --headless --path godot --script res://tests/e2e_sim.gd   # after building the extension
```

Simulated results (1080p projector, 720p camera): median decode error 0.8 projector px,
homography RMS 0.5 px, 100% coverage, about 0.2 s to decode and build the map.

## Camera tips

- Bluetooth can't carry live video. Use USB, a Wi-Fi IP camera (RTSP), or a phone webcam app
  (for example, an `http://<phone-ip>:8080/video` MJPEG stream).
- Wi-Fi cameras lag. If calibration comes out noisy, raise **Pattern delay** to 600–1000 ms.
- Calibrate in a dim room. Lock the camera's autofocus if its software allows.
