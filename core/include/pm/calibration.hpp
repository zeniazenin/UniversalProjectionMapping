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
    double maxDeviation = 60.0;    // drop decoded pixels this far (projector px) from the homography;
                                   // generous so real 3D objects survive, tight enough to drop bit errors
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
    // Share of projector cells that the camera actually measured (rest are homography fill).
    double coverage() const { return coverage_; }
    // Camera -> projector homography (planar approximation).
    const cv::Mat& homography() const { return H_; }

    // Warp any camera-space image (mask, photo) into projector space.
    cv::Mat warpCameraToProjector(const cv::Mat& cameraImage, int interpolation = cv::INTER_LINEAR) const;

    // Map one camera pixel to projector coordinates. Uses the measured map where it exists.
    cv::Point2f cameraToProjector(cv::Point2f cameraPoint) const;

    // Per-pixel lookup maps (projector sized, CV_32F): camera coordinate for each projector pixel.
    const cv::Mat& projectorToCameraX() const { return projToCamX_; }
    const cv::Mat& projectorToCameraY() const { return projToCamY_; }

    // Projector-sized visualisation: green = measured, dark = homography fill.
    cv::Mat coverageImage() const;

    bool save(const std::string& path) const;
    bool load(const std::string& path);

private:
    void expandGrid();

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
    double rms_ = 0.0;
    double coverage_ = 0.0;
};

}  // namespace pm
