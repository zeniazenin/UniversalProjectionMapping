// Physical monitor rectangles, independent of how the UI toolkit scales coordinates.
//
// Godot on Windows runs "system DPI aware": with a 200% laptop panel and a 100% projector it
// reports the projector at twice its real size, and Windows then shrinks the window by half.
// Patterns must be made at the real pixel size to stay sharp, so the app asks the OS directly.
#pragma once

#include <opencv2/core.hpp>
#include <cstdint>
#include <string>
#include <vector>

namespace pm {

// Monitors in desktop pixels (per-monitor DPI aware), in the OS enumeration order.
// Empty where the platform doesn't support it.
std::vector<cv::Rect> monitorRects();

// One monitor: its rectangle in real pixels plus who it is, so a calibration can be tied to
// the projector it was made with (two projectors can share a resolution).
struct MonitorInfo {
    cv::Rect rect;
    std::string name;    // EDID name, e.g. "SGD SX8" ("" if unknown)
    std::string id;      // stable identity: EDID maker/product code + name, e.g. "SGD1234|SGD SX8"
    std::string device;  // OS device, e.g. "\\.\DISPLAY5"
    int mirrors = 1;     // displays showing this same picture (2+ means Windows is duplicating)
};

// Monitors in the same order as monitorRects(). Empty where the platform doesn't support it.
std::vector<MonitorInfo> monitors();

// A native window's state in real pixels. visible is the OS's own flag, which can be off
// while the toolkit still believes the window is shown.
struct WindowState {
    bool valid = false;
    bool visible = false;
    bool minimized = false;
    cv::Rect rect;
};
WindowState windowState(int64_t handle);

}  // namespace pm
