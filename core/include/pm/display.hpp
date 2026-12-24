// Physical monitor rectangles, independent of how the UI toolkit scales coordinates.
//
// Godot on Windows runs "system DPI aware": with a 200% laptop panel and a 100% projector it
// reports the projector at twice its real size, and Windows then shrinks the window by half.
// Patterns must be made at the real pixel size to stay sharp, so the app asks the OS directly.
#pragma once

#include <opencv2/core.hpp>
#include <vector>

namespace pm {

// Monitors in desktop pixels (per-monitor DPI aware), in the OS enumeration order.
// Empty where the platform doesn't support it.
std::vector<cv::Rect> monitorRects();

}  // namespace pm
