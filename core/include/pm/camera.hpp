// Threaded camera capture. Keeps only the newest frame so the UI never lags behind.
//
// Sources: "0", "1", ... for local (USB) cameras, or a URL such as
// "rtsp://192.168.1.20:554/stream" or "http://192.168.1.20:8080/video" for Wi-Fi cameras
// and phone webcam apps. A path ending in .jpg, .jpeg or .png is a still: it is loaded once and
// served as the newest frame.
#pragma once

#include <opencv2/core.hpp>
#include <opencv2/videoio.hpp>

#include <atomic>
#include <cstdint>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

namespace pm {

// Names of the local cameras; position N is the camera opened with source "N".
// An empty name marks an index with no camera (Linux, gaps in /dev/videoN).
std::vector<std::string> listCameras();

// A local camera with a stable identity. id is the OS device path (Windows: the symbolic link,
// which names the USB vendor/product and port), so a choice survives other cameras being
// plugged in or out, which renumbers indexes. Same order as listCameras().
struct CameraDevice {
    std::string name;
    std::string id;
};
std::vector<CameraDevice> listCameraDevices();

class Camera {
public:
    Camera() = default;
    ~Camera();
    Camera(const Camera&) = delete;
    Camera& operator=(const Camera&) = delete;

    // Opens the source and starts the capture thread. Width/height are requests (0 = default).
    bool open(const std::string& source, int width = 0, int height = 0);
    void close();
    bool isOpen() const { return running_; }

    // Newest frame (BGR, 8-bit). Returns false if no frame yet.
    // frameId increases by one for every frame received; use it to wait for a fresh frame.
    bool latest(cv::Mat& out, uint64_t* frameId = nullptr) const;
    uint64_t frameCount() const { return frameId_; }

    // Lock or release auto exposure where the driver supports it. Returns true if accepted.
    bool setAutoExposure(bool enabled);

    std::string lastError() const;

private:
    void loop();
    bool openStill(const std::string& path);

    cv::VideoCapture cap_;
    std::thread thread_;
    std::atomic<bool> running_{false};
    std::atomic<uint64_t> frameId_{0};
    mutable std::mutex mutex_;
    cv::Mat frame_;
    std::string error_;
};

}  // namespace pm
