#include "pm/outline.hpp"

#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <cmath>

namespace pm {
namespace {

std::vector<cv::Point> toPixels(const Outline& o) {
    std::vector<cv::Point> out;
    out.reserve(o.size());
    for (const auto& p : o) {
        if (!std::isfinite(p.x) || !std::isfinite(p.y)) continue;
        // Far outside is as good as outside; keeps the integer conversion and drawing safe.
        out.emplace_back(cvRound(std::clamp(p.x, -20000.f, 20000.f)), cvRound(std::clamp(p.y, -20000.f, 20000.f)));
    }
    return out;
}

// Largest outer contour of a binary image, simplified and shifted by `offset`.
Outline largestContour(const cv::Mat& binary, cv::Point offset, cv::Size imageSize, const OutlineOptions& opts) {
    std::vector<std::vector<cv::Point>> contours;
    cv::findContours(binary, contours, cv::RETR_EXTERNAL, cv::CHAIN_APPROX_NONE, offset);
    double best = 0;
    const std::vector<cv::Point>* pick = nullptr;
    for (const auto& c : contours) {
        const double a = cv::contourArea(c);
        if (a > best) {
            best = a;
            pick = &c;
        }
    }
    if (!pick || best < std::max(16.0, opts.minAreaFraction * double(imageSize.area()))) return {};
    std::vector<cv::Point> simple;
    cv::approxPolyDP(*pick, simple, std::max(0.5, opts.tolerance * cv::arcLength(*pick, true)), true);
    if (simple.size() < 3) return {};
    return Outline(simple.begin(), simple.end());
}

}  // namespace

Outline maskToOutline(const cv::Mat& mask, cv::Rect box, cv::Size imageSize, const OutlineOptions& opts) {
    if (mask.empty() || mask.type() != CV_8UC1 || imageSize.width < 1 || imageSize.height < 1) return {};
    if (mask.size() == imageSize) box = cv::Rect(cv::Point(0, 0), imageSize);
    if (box.width < 1 || box.height < 1 || box.width > 20000 || box.height > 20000) return {};

    cv::Mat scaled;
    cv::resize(mask, scaled, box.size(), 0, 0, cv::INTER_LINEAR);
    const cv::Rect visible = box & cv::Rect(cv::Point(0, 0), imageSize);
    if (visible.empty()) return {};
    cv::Mat binary;
    cv::threshold(scaled(visible - box.tl()), binary, opts.threshold, 255, cv::THRESH_BINARY);
    return largestContour(binary, visible.tl(), imageSize, opts);
}

Outline polygonToOutline(const Outline& polygon, cv::Size imageSize, const OutlineOptions& opts) {
    if (imageSize.width < 1 || imageSize.height < 1) return {};
    const std::vector<cv::Point> px = toPixels(polygon);
    if (px.size() < 3) return {};
    cv::Mat canvas(imageSize, CV_8U, cv::Scalar(0));
    cv::fillPoly(canvas, std::vector<std::vector<cv::Point>>{px}, cv::Scalar(255));
    return largestContour(canvas, {0, 0}, imageSize, opts);
}

Outline outlineToProjector(const Outline& outline, cv::Size imageSize, const Calibration& calibration,
                           cv::Size projectorSize) {
    Outline out;
    if (imageSize.width < 1 || imageSize.height < 1) return out;
    out.reserve(outline.size());
    const bool calibrated = calibration.isValid();
    const cv::Size target = calibrated ? calibration.cameraSize() : projectorSize;
    const float sx = float(target.width) / float(imageSize.width);
    const float sy = float(target.height) / float(imageSize.height);
    Outline scaled;
    scaled.reserve(outline.size());
    for (const auto& p : outline) scaled.emplace_back(p.x * sx, p.y * sy);
    const Outline mapped = calibrated ? calibration.outlineToProjector(scaled) : scaled;
    for (const auto& r : mapped)
        if (std::isfinite(r.x) && std::isfinite(r.y)) out.push_back(r);
    if (out.size() < 3) out.clear();
    return out;
}

double outlineOverlap(const Outline& a, const Outline& b, cv::Size imageSize) {
    if (a.size() < 3 || b.size() < 3 || imageSize.width < 1 || imageSize.height < 1) return 0.0;
    cv::Mat ma(imageSize, CV_8U, cv::Scalar(0)), mb = ma.clone(), both, either;
    cv::fillPoly(ma, std::vector<std::vector<cv::Point>>{toPixels(a)}, cv::Scalar(255));
    cv::fillPoly(mb, std::vector<std::vector<cv::Point>>{toPixels(b)}, cv::Scalar(255));
    cv::bitwise_and(ma, mb, both);
    cv::bitwise_or(ma, mb, either);
    const int n = cv::countNonZero(either);
    return n ? double(cv::countNonZero(both)) / n : 0.0;
}

cv::Mat renderOutlines(const std::vector<Outline>& outlines, const std::vector<cv::Scalar>& colors, cv::Size size,
                       int thickness) {
    cv::Mat img(size, CV_8UC3, cv::Scalar(0, 0, 0));
    for (size_t i = 0; i < outlines.size(); ++i) {
        const std::vector<std::vector<cv::Point>> px{toPixels(outlines[i])};
        if (px[0].size() < 3) continue;
        const cv::Scalar color = i < colors.size() ? colors[i] : cv::Scalar(255, 255, 255);
        cv::fillPoly(img, px, color * 0.2);
    }
    // Lines go on after every fill so overlapping objects keep their full outline.
    for (size_t i = 0; i < outlines.size(); ++i) {
        const std::vector<std::vector<cv::Point>> px{toPixels(outlines[i])};
        if (px[0].size() < 3) continue;
        const cv::Scalar color = i < colors.size() ? colors[i] : cv::Scalar(255, 255, 255);
        cv::polylines(img, px, true, color, std::max(1, thickness), cv::LINE_AA);
    }
    return img;
}

cv::Mat edgeDistance(const Outline& outline, int maxSide, cv::Rect* box, double* maxDistance) {
    if (outline.size() < 3) return cv::Mat();
    const cv::Rect r = cv::boundingRect(outline);
    if (r.width < 1 || r.height < 1) return cv::Mat();
    const double scale = std::min(1.0, double(std::max(8, maxSide)) / std::max(r.width, r.height));
    const cv::Size size(std::max(1, int(std::lround(r.width * scale))), std::max(1, int(std::lround(r.height * scale))));
    // One pixel of black around the shape so the edge always counts as outside.
    cv::Mat mask = cv::Mat::zeros(size + cv::Size(2, 2), CV_8U);
    std::vector<cv::Point> pts;
    pts.reserve(outline.size());
    for (const auto& p : outline)
        pts.emplace_back(int(std::lround((p.x - r.x) * scale)) + 1, int(std::lround((p.y - r.y) * scale)) + 1);
    cv::fillPoly(mask, std::vector<std::vector<cv::Point>>{pts}, cv::Scalar(255));
    cv::Mat dist;
    cv::distanceTransform(mask, dist, cv::DIST_L2, cv::DIST_MASK_PRECISE);
    dist = dist(cv::Rect(1, 1, size.width, size.height)).clone();
    double maxV = 0;
    cv::minMaxLoc(dist, nullptr, &maxV);
    cv::Mat out;
    dist.convertTo(out, CV_8U, maxV > 0 ? 255.0 / maxV : 0.0);
    if (box) *box = r;
    if (maxDistance) *maxDistance = maxV / scale;
    return out;
}

cv::Mat outsideDistance(const Outline& outline, int margin, int maxSide, cv::Rect* box, double* maxDistance) {
    if (outline.size() < 3) return cv::Mat();
    cv::Rect r = cv::boundingRect(outline);
    if (r.width < 1 || r.height < 1) return cv::Mat();
    margin = std::max(1, margin);
    r = cv::Rect(r.x - margin, r.y - margin, r.width + 2 * margin, r.height + 2 * margin);
    const double scale = std::min(1.0, double(std::max(8, maxSide)) / std::max(r.width, r.height));
    const cv::Size size(std::max(1, int(std::lround(r.width * scale))), std::max(1, int(std::lround(r.height * scale))));
    cv::Mat outside(size, CV_8U, cv::Scalar(255));
    std::vector<cv::Point> pts;
    pts.reserve(outline.size());
    for (const auto& p : outline) pts.emplace_back(int(std::lround((p.x - r.x) * scale)), int(std::lround((p.y - r.y) * scale)));
    cv::fillPoly(outside, std::vector<std::vector<cv::Point>>{pts}, cv::Scalar(0));
    cv::Mat dist;
    cv::distanceTransform(outside, dist, cv::DIST_L2, cv::DIST_MASK_PRECISE);
    double maxV = 0;
    cv::minMaxLoc(dist, nullptr, &maxV);
    maxV = std::max(maxV, 1.0);
    if (box) *box = r;
    if (maxDistance) *maxDistance = maxV / scale;
    return dist / maxV;
}

cv::Mat polygonMask(const Outline& polygon, cv::Size size, double feather) {
    if (polygon.size() < 3 || size.width < 1 || size.height < 1) return cv::Mat();
    cv::Mat m(size, CV_8U, cv::Scalar(0));
    cv::fillPoly(m, std::vector<std::vector<cv::Point>>{toPixels(polygon)}, cv::Scalar(255), cv::LINE_AA);
    if (feather > 0.5) {
        // Feather inwards, so nothing reaches past the polygon itself.
        const int k = std::max(1, int(std::lround(feather)));
        cv::erode(m, m, cv::getStructuringElement(cv::MORPH_ELLIPSE, {2 * k + 1, 2 * k + 1}));
        cv::GaussianBlur(m, m, cv::Size(0, 0), feather * 0.5);
    }
    return m;
}

}  // namespace pm
