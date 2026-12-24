#include "pm/display.hpp"

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#pragma comment(lib, "user32.lib")
#endif

namespace pm {

std::vector<cv::Rect> monitorRects() {
    std::vector<cv::Rect> out;
#ifdef _WIN32
    // Ask in per-monitor-aware mode for this call only, so sizes are real pixels.
    const DPI_AWARENESS_CONTEXT old = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    EnumDisplayMonitors(
        nullptr, nullptr,
        [](HMONITOR monitor, HDC, LPRECT, LPARAM param) -> BOOL {
            MONITORINFO info{};
            info.cbSize = sizeof(info);
            if (GetMonitorInfoW(monitor, &info)) {
                const RECT& r = info.rcMonitor;
                reinterpret_cast<std::vector<cv::Rect>*>(param)->emplace_back(r.left, r.top, r.right - r.left,
                                                                              r.bottom - r.top);
            }
            return TRUE;
        },
        reinterpret_cast<LPARAM>(&out));
    if (old) SetThreadDpiAwarenessContext(old);
#endif
    return out;
}

}  // namespace pm
