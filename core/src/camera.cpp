#include "pm/camera.hpp"

#include <opencv2/core/utils/logger.hpp>
#include <opencv2/imgcodecs.hpp>

#include <algorithm>
#include <cctype>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <vector>

#ifdef _WIN32
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <mfapi.h>
#include <mfidl.h>
#include <mfobjects.h>
#pragma comment(lib, "mfplat.lib")
#pragma comment(lib, "mf.lib")
#pragma comment(lib, "mfuuid.lib")
#pragma comment(lib, "ole32.lib")
#endif

namespace pm {
namespace {

bool isStillPath(const std::string& source) {
    if (source.find("://") != std::string::npos) return false;  // a network camera's snapshot URL
    std::string s = source;
    std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return char(std::tolower(c)); });
    for (const std::string ext : {".jpg", ".jpeg", ".png"})
        if (s.size() > ext.size() && s.compare(s.size() - ext.size(), ext.size(), ext) == 0) return true;
    return false;
}

#ifdef _WIN32
std::string toUtf8(const wchar_t* w) {
    if (!w) return {};
    const int n = WideCharToMultiByte(CP_UTF8, 0, w, -1, nullptr, 0, nullptr, nullptr);
    if (n <= 1) return {};
    std::string s(size_t(n - 1), '\0');
    WideCharToMultiByte(CP_UTF8, 0, w, -1, s.data(), n, nullptr, nullptr);
    return s;
}
#endif

}  // namespace

std::vector<CameraDevice> listCameraDevices() {
    std::vector<CameraDevice> names;
#ifdef _WIN32
    // Same enumeration OpenCV's Media Foundation backend uses, so position N is camera index N.
    const HRESULT co = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    if (SUCCEEDED(MFStartup(MF_VERSION, MFSTARTUP_LITE))) {
        IMFAttributes* attrs = nullptr;
        if (SUCCEEDED(MFCreateAttributes(&attrs, 1)) &&
            SUCCEEDED(attrs->SetGUID(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE, MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_GUID))) {
            IMFActivate** devices = nullptr;
            UINT32 count = 0;
            if (SUCCEEDED(MFEnumDeviceSources(attrs, &devices, &count))) {
                for (UINT32 i = 0; i < count; ++i) {
                    wchar_t* name = nullptr;
                    UINT32 len = 0;
                    std::string n;
                    if (SUCCEEDED(devices[i]->GetAllocatedString(MF_DEVSOURCE_ATTRIBUTE_FRIENDLY_NAME, &name, &len))) {
                        n = toUtf8(name);
                        CoTaskMemFree(name);
                    }
                    std::string link;
                    if (SUCCEEDED(devices[i]->GetAllocatedString(MF_DEVSOURCE_ATTRIBUTE_SOURCE_TYPE_VIDCAP_SYMBOLIC_LINK,
                                                                 &name, &len))) {
                        link = toUtf8(name);
                        CoTaskMemFree(name);
                    }
                    names.push_back({n.empty() ? "Camera " + std::to_string(i) : n, link});
                    devices[i]->Release();
                }
                CoTaskMemFree(devices);
            }
        }
        if (attrs) attrs->Release();
        MFShutdown();
    }
    if (SUCCEEDED(co)) CoUninitialize();
#else
    // Linux: /dev/videoN with its driver name. Index N is /dev/videoN for OpenCV's V4L2 backend.
    for (int i = 0; i < 16; ++i) {
        const std::filesystem::path dev = "/dev/video" + std::to_string(i);
        if (!std::filesystem::exists(dev)) continue;
        std::ifstream f("/sys/class/video4linux/video" + std::to_string(i) + "/name");
        std::string n;
        std::getline(f, n);
        while (names.size() < size_t(i)) names.push_back({});  // keep positions equal to indexes
        std::error_code ec;
        const auto real = std::filesystem::canonical("/sys/class/video4linux/video" + std::to_string(i) + "/device", ec);
        names.push_back({n.empty() ? "Camera " + std::to_string(i) : n, ec ? dev.string() : real.string()});
    }
#endif
    return names;
}

std::vector<std::string> listCameras() {
    std::vector<std::string> names;
    for (const CameraDevice& d : listCameraDevices()) names.push_back(d.name);
    return names;
}

Camera::~Camera() { close(); }

bool Camera::open(const std::string& source, int width, int height) {
    // OpenCV logs a warning per failed grab; the app reports failures itself.
    cv::utils::logging::setLogLevel(cv::utils::logging::LOG_LEVEL_ERROR);
    close();
    {
        // Don't let a previous source's last frame or error show up as this one's.
        std::lock_guard<std::mutex> lock(mutex_);
        frame_.release();
        error_.clear();
    }
    if (isStillPath(source)) return openStill(source);
    bool isIndex = !source.empty();
    for (char c : source) isIndex = isIndex && std::isdigit(static_cast<unsigned char>(c));

    bool ok = false;
    if (isIndex) {
        const int index = std::stoi(source);
#ifdef _WIN32
        // Media Foundation gives the widest webcam support on Windows; fall back to DirectShow.
        ok = cap_.open(index, cv::CAP_MSMF) || cap_.open(index, cv::CAP_DSHOW);
#else
        ok = cap_.open(index, cv::CAP_ANY);
#endif
    } else {
        ok = cap_.open(source, cv::CAP_FFMPEG) || cap_.open(source, cv::CAP_ANY);
    }
    if (!ok) {
        std::lock_guard<std::mutex> lock(mutex_);
        error_ = "Could not open camera source: " + source;
        return false;
    }
    if (width > 0) cap_.set(cv::CAP_PROP_FRAME_WIDTH, width);
    if (height > 0) cap_.set(cv::CAP_PROP_FRAME_HEIGHT, height);
    cap_.set(cv::CAP_PROP_BUFFERSIZE, 1);  // keep latency low where supported

    running_ = true;
    thread_ = std::thread(&Camera::loop, this);
    return true;
}

bool Camera::openStill(const std::string& path) {
    // Read through std::filesystem so paths with non-ASCII characters work on Windows, where
    // cv::imread expects the system code page.
    cv::Mat img;
    std::ifstream f(std::filesystem::u8path(path), std::ios::binary);
    const std::vector<uchar> bytes((std::istreambuf_iterator<char>(f)), std::istreambuf_iterator<char>());
    if (!bytes.empty()) img = cv::imdecode(bytes, cv::IMREAD_COLOR);
    std::lock_guard<std::mutex> lock(mutex_);
    if (img.empty()) {
        error_ = "Could not read the image file: " + path;
        return false;
    }
    frame_ = img;
    ++frameId_;
    running_ = true;  // no capture thread; latest() keeps returning this frame
    return true;
}

void Camera::close() {
    running_ = false;
    if (thread_.joinable()) thread_.join();
    if (cap_.isOpened()) cap_.release();
}

void Camera::loop() {
    const uint64_t startId = frameId_;
    cv::Mat f;
    int failures = 0;
    while (running_) {
        if (!cap_.read(f) || f.empty()) {
            if (++failures > 100) {
                std::lock_guard<std::mutex> lock(mutex_);
                error_ = frameId_ == startId ? "The camera opened but sends no picture. Another app may be using it: close it and pick the camera again."
                                       : "Camera stopped sending frames";
                running_ = false;
                break;
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
            continue;
        }
        failures = 0;
        {
            std::lock_guard<std::mutex> lock(mutex_);
            f.copyTo(frame_);
            ++frameId_;
        }
    }
}

bool Camera::latest(cv::Mat& out, uint64_t* frameId) const {
    std::lock_guard<std::mutex> lock(mutex_);
    if (frame_.empty()) return false;
    frame_.copyTo(out);
    if (frameId) *frameId = frameId_;
    return true;
}

bool Camera::setAutoExposure(bool enabled) {
    if (!cap_.isOpened()) return false;
#ifdef _WIN32
    // DirectShow/MSMF: 1 = auto, 0 = manual (driver dependent).
    return cap_.set(cv::CAP_PROP_AUTO_EXPOSURE, enabled ? 1 : 0);
#else
    // V4L2: 3 = aperture priority (auto), 1 = manual.
    return cap_.set(cv::CAP_PROP_AUTO_EXPOSURE, enabled ? 3 : 1);
#endif
}

std::string Camera::lastError() const {
    std::lock_guard<std::mutex> lock(mutex_);
    return error_;
}

}  // namespace pm
