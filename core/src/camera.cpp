#include "pm/camera.hpp"

#include <opencv2/imgcodecs.hpp>

#include <algorithm>
#include <cctype>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <vector>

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

}  // namespace

Camera::~Camera() { close(); }

bool Camera::open(const std::string& source, int width, int height) {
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
    cv::Mat f;
    int failures = 0;
    while (running_) {
        if (!cap_.read(f) || f.empty()) {
            if (++failures > 100) {
                std::lock_guard<std::mutex> lock(mutex_);
                error_ = "Camera stopped sending frames";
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
