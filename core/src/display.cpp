#include "pm/display.hpp"

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#pragma comment(lib, "user32.lib")
#endif

#include <map>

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

#ifdef _WIN32
namespace {
std::string utf8(const wchar_t* w) {
    if (!w || !*w) return {};
    const int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
    std::string s(size_t(n > 0 ? n - 1 : 0), '\0');
    if (n > 1) WideCharToMultiByte(CP_UTF8, 0, w, -1, s.data(), n, nullptr, nullptr);
    return s;
}

struct Target {
    std::string name, path;
};

// GDI device ("\\.\DISPLAY5") -> the displays it drives, from the active display paths.
std::map<std::string, std::vector<Target>> activeTargets() {
    std::map<std::string, std::vector<Target>> out;
    UINT32 nPaths = 0, nModes = 0;
    if (GetDisplayConfigBufferSizes(QDC_ONLY_ACTIVE_PATHS, &nPaths, &nModes) != ERROR_SUCCESS) return out;
    std::vector<DISPLAYCONFIG_PATH_INFO> paths(nPaths);
    std::vector<DISPLAYCONFIG_MODE_INFO> modes(nModes);
    if (QueryDisplayConfig(QDC_ONLY_ACTIVE_PATHS, &nPaths, paths.data(), &nModes, modes.data(), nullptr) != ERROR_SUCCESS)
        return out;
    paths.resize(nPaths);
    for (const DISPLAYCONFIG_PATH_INFO& p : paths) {
        DISPLAYCONFIG_SOURCE_DEVICE_NAME src{};
        src.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_SOURCE_NAME;
        src.header.size = sizeof(src);
        src.header.adapterId = p.sourceInfo.adapterId;
        src.header.id = p.sourceInfo.id;
        if (DisplayConfigGetDeviceInfo(&src.header) != ERROR_SUCCESS) continue;
        DISPLAYCONFIG_TARGET_DEVICE_NAME tgt{};
        tgt.header.type = DISPLAYCONFIG_DEVICE_INFO_GET_TARGET_NAME;
        tgt.header.size = sizeof(tgt);
        tgt.header.adapterId = p.targetInfo.adapterId;
        tgt.header.id = p.targetInfo.id;
        Target t;
        if (DisplayConfigGetDeviceInfo(&tgt.header) == ERROR_SUCCESS) {
            t.name = utf8(tgt.monitorFriendlyDeviceName);
            t.path = utf8(tgt.monitorDevicePath);
        }
        out[utf8(src.viewGdiDeviceName)].push_back(t);
    }
    return out;
}

// "\\?\DISPLAY#SGD1234#5&2a1b&0&UID4352#{...}" -> "SGD1234": the EDID maker and product
// code. The rest of the path names the port, which changes when the cable is moved.
std::string productCode(const std::string& path) {
    const size_t a = path.find('#');
    if (a == std::string::npos) return {};
    const size_t b = path.find('#', a + 1);
    return path.substr(a + 1, b == std::string::npos ? std::string::npos : b - a - 1);
}
}  // namespace
#endif

std::vector<MonitorInfo> monitors() {
    std::vector<MonitorInfo> out;
#ifdef _WIN32
    const DPI_AWARENESS_CONTEXT old = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    EnumDisplayMonitors(
        nullptr, nullptr,
        [](HMONITOR monitor, HDC, LPRECT, LPARAM param) -> BOOL {
            MONITORINFOEXW info{};
            info.cbSize = sizeof(info);
            if (GetMonitorInfoW(monitor, &info)) {
                const RECT& r = info.rcMonitor;
                MonitorInfo m;
                m.rect = cv::Rect(r.left, r.top, r.right - r.left, r.bottom - r.top);
                m.device = utf8(info.szDevice);
                reinterpret_cast<std::vector<MonitorInfo>*>(param)->push_back(m);
            }
            return TRUE;
        },
        reinterpret_cast<LPARAM>(&out));
    if (old) SetThreadDpiAwarenessContext(old);
    const auto targets = activeTargets();
    for (MonitorInfo& m : out) {
        const auto it = targets.find(m.device);
        if (it == targets.end() || it->second.empty()) continue;
        const Target& t = it->second.front();
        m.name = t.name;
        m.mirrors = int(it->second.size());
        const std::string code = productCode(t.path);
        m.id = code.empty() && t.name.empty() ? std::string() : code + "|" + t.name;
    }
#endif
    return out;
}

WindowState windowState(int64_t handle) {
    WindowState s;
#ifdef _WIN32
    HWND hwnd = reinterpret_cast<HWND>(static_cast<intptr_t>(handle));
    if (!hwnd || !IsWindow(hwnd)) return s;
    const DPI_AWARENESS_CONTEXT old = SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    RECT r{};
    GetWindowRect(hwnd, &r);
    if (old) SetThreadDpiAwarenessContext(old);
    s.valid = true;
    s.visible = IsWindowVisible(hwnd) != FALSE;
    s.minimized = IsIconic(hwnd) != FALSE;
    s.rect = cv::Rect(r.left, r.top, r.right - r.left, r.bottom - r.top);
#else
    (void)handle;
#endif
    return s;
}

}  // namespace pm
