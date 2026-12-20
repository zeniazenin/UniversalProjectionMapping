// Live camera placement guidance.
//
// The projector shows a solid white frame. Each camera frame is analysed to find the
// bright projected quad, and the result is turned into plain hints ("Turn the camera
// left", "Move the camera back") the UI shows over the live view.
#pragma once

#include <opencv2/core.hpp>
#include <string>
#include <vector>

namespace pm {

enum class HintKind {
    NotFound,    // no projected area visible
    TurnLeft,    // projected area cut off on the camera's left edge
    TurnRight,
    TiltUp,
    TiltDown,
    MoveBack,    // projected area touches several edges: camera too close / zoomed in
    MoveCloser,  // projected area is small in the camera frame
    Focus,       // image is blurry
    TooBright,   // projected area saturates
    TooDark,     // projected area barely brighter than ambient
    Good,
};

struct Hint {
    HintKind kind;
    std::string text;
};

struct PlacementOptions {
    double edgeMargin = 0.03;    // fraction of frame size a corner must stay away from the edge
    double minAreaShare = 0.25;  // projected quad should fill at least this share of the frame
    double minSharpness = 0.6;   // grid line contrast (0..1) inside the quad
    int minBrightness = 60;      // 90th percentile grey level inside the quad
    double maxSaturatedShare = 0.5;  // share of quad pixels at 250+ before we call it overexposed
};

struct PlacementReport {
    bool found = false;               // a bright quad was detected
    bool ready = false;               // all checks passed, calibration can start
    std::vector<cv::Point2f> corners; // quad corners in camera pixels: TL, TR, BR, BL
    double areaShare = 0.0;
    double sharpness = 0.0;
    double brightness = 0.0;
    double saturatedShare = 0.0;
    std::vector<Hint> hints;          // most important first; contains one Good hint when ready
};

// Image the projector should display during placement (projector sized, CV_8UC1).
cv::Mat placementPattern(cv::Size projectorSize);

// Analyse one camera frame (8-bit, 1/3/4 channels). ambient is an optional capture of
// the scene with the projector showing black; it improves detection with room light on.
PlacementReport analyzePlacement(const cv::Mat& cameraFrame,
                                 const cv::Mat& ambient = cv::Mat(),
                                 const PlacementOptions& opts = {});

}  // namespace pm
