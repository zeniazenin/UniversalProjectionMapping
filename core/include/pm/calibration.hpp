// Camera <-> projector mapping built from decoded structured light.
#pragma once

#include "pm/graycode.hpp"

#include <opencv2/core.hpp>
#include <opencv2/imgproc.hpp>
#include <string>

namespace pm {

struct CalibrationOptions {
    int cellSize = 4;              // projector pixels per inverse-map cell
    double ransacThreshold = 3.0;  // projector pixels, for the homography fit
    // Decode errors are found locally: a pixel is kept when it agrees with its neighbours, and
    // a run of agreeing pixels is a surface. Surfaces in front of the wall are kept whatever
    // their depth (they differ from the wall's homography, not from their neighbours).
    double localTolerance = 8.0;   // projector px a pixel may differ from its neighbours' median
    int minSurfacePixels = 25;     // smaller runs of agreeing pixels are dropped as noise
    int fillCells = 6;             // unmeasured cells take a nearby measured cell's surface
    bool legacyGlobalRejection = false;  // old rule: drop pixels > legacyMaxDeviation from the homography
    double legacyMaxDeviation = 60.0;
    int maxFitPoints = 20000;
};

class Calibration {
public:
    Calibration() = default;

    // Build from a decode. Returns false if too few pixels decoded to fit a homography.
    bool build(const DecodeResult& decode, cv::Size projectorSize, const CalibrationOptions& opts = {});

    bool isValid() const { return !projToCamX_.empty(); }

    cv::Size projectorSize() const { return projSize_; }
    cv::Size cameraSize() const { return camSize_; }

    // Root mean square error of the homography fit, in projector pixels, over inliers.
    double rmsError() const { return rms_; }
    // Share of projector cells that the camera actually measured.
    double coverage() const { return coverage_; }
    // Share filled in from a nearby measured cell of the same surface (not measured, not a guess).
    double filled() const { return filled_; }
    // Share of decoded camera pixels dropped as decode errors.
    double rejected() const { return rejected_; }
    // Camera -> projector homography (planar approximation).
    const cv::Mat& homography() const { return H_; }

    // Warp any camera-space image (mask, photo) into projector space.
    cv::Mat warpCameraToProjector(const cv::Mat& cameraImage, int interpolation = cv::INTER_LINEAR) const;

    // Map one camera pixel to projector coordinates. Uses the measured map where it exists.
    cv::Point2f cameraToProjector(cv::Point2f cameraPoint) const;

    // Map an object's outline (camera px). Each point uses measurements from inside the object,
    // so a point on its edge doesn't jump to the wall behind it; unmeasured parts of the object
    // follow the object's own measured surface.
    std::vector<cv::Point2f> outlineToProjector(const std::vector<cv::Point2f>& cameraOutline) const;

    // Camera pixels the projector lights (CV_8U, camera sized).
    const cv::Mat& litMask() const { return lit_; }
    // Outline of the lit region (camera px), largest piece.
    std::vector<cv::Point2f> litOutline() const;

    // Per-pixel lookup maps (projector sized, CV_32F): camera coordinate for each projector pixel.
    const cv::Mat& projectorToCameraX() const { return projToCamX_; }
    const cv::Mat& projectorToCameraY() const { return projToCamY_; }

    // Projector-sized visualisation: green = measured, dark = homography fill.
    cv::Mat coverageImage() const;

    bool save(const std::string& path) const;
    bool load(const std::string& path);

private:
    void expandGrid();
    void labelSurfaces(double tolerance);
    double scaleAt(double x, double y) const;  // projector px per camera px, from the homography
    bool nearestMeasured(cv::Point2f p, int radius, const cv::Mat& allowed, cv::Point& found) const;

    cv::Size projSize_;
    cv::Size camSize_;
    int cellSize_ = 4;
    cv::Mat H_;            // camera -> projector, CV_64F 3x3
    cv::Mat camToProjX_;   // CV_32F camera sized, NaN = unknown
    cv::Mat camToProjY_;
    cv::Mat gridX_;        // CV_32F inverse map at cell resolution
    cv::Mat gridY_;
    cv::Mat gridMeasured_; // CV_8U, 255 = measured cell
    cv::Mat projToCamX_;   // CV_32F projector sized
    cv::Mat projToCamY_;
    cv::Mat lit_;          // CV_8U camera sized
    cv::Mat labels_;       // CV_32S camera sized, surface id per measured pixel (0 = none)
    double rms_ = 0.0;
    double coverage_ = 0.0;
    double filled_ = 0.0;
    double rejected_ = 0.0;
    double tolerance_ = 8.0;
};

}  // namespace pm
