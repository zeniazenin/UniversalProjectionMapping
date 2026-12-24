// Object outlines: turn segmentation masks or polygons into simple outlines, and map them
// from camera space to projector space.
#pragma once

#include "pm/calibration.hpp"

#include <opencv2/core.hpp>
#include <vector>

namespace pm {

using Outline = std::vector<cv::Point2f>;

struct OutlineOptions {
    double threshold = 127;            // mask values above this are inside the object
    double tolerance = 0.003;          // simplification, as a share of the outline's perimeter
    double minAreaFraction = 0.0002;   // drop outlines smaller than this share of the image
};

// Largest outer contour of an 8-bit mask, in image pixels. The mask covers `box` and is
// stretched to fit it; a mask the same size as the image covers the whole image instead.
// Returns an empty outline if nothing big enough is inside.
Outline maskToOutline(const cv::Mat& mask, cv::Rect box, cv::Size imageSize, const OutlineOptions& opts = {});

// Same clean-up for a polygon in image pixels: clips it to the image, resolves
// self-intersections and simplifies it.
Outline polygonToOutline(const Outline& polygon, cv::Size imageSize, const OutlineOptions& opts = {});

// Image pixels -> projector pixels. Uses the calibration when it is valid (scaling first if the
// image isn't the size the calibration was made at); otherwise stretches the image over the projector.
Outline outlineToProjector(const Outline& outline, cv::Size imageSize, const Calibration& calibration,
                           cv::Size projectorSize);

// Intersection over union of two outlines drawn on an image of this size.
double outlineOverlap(const Outline& a, const Outline& b, cv::Size imageSize);

// Draw outlines on black with a faint fill. Colours are BGR.
cv::Mat renderOutlines(const std::vector<Outline>& outlines, const std::vector<cv::Scalar>& colors, cv::Size size,
                       int thickness);

// Distance from each pixel inside an outline to its edge, for effects that follow the shape.
// Covers the outline's bounding box (returned in `box`), scaled so its long side is at most
// maxSide. 8-bit: 255 is the largest distance, which is returned in `maxDistance` (outline pixels).
cv::Mat edgeDistance(const Outline& outline, int maxSide, cv::Rect* box, double* maxDistance);

// Distance from the shape (0 inside it) over its bounding box grown by `margin` on every side,
// for effects that spread beyond the object. CV_32F scaled so 1.0 = *maxDistance pixels.
cv::Mat outsideDistance(const Outline& outline, int margin, int maxSide, cv::Rect* box, double* maxDistance);

// Filled polygon as an 8-bit mask of `size`, edges feathered by `feather` pixels (soft limit).
cv::Mat polygonMask(const Outline& polygon, cv::Size size, double feather);

}  // namespace pm