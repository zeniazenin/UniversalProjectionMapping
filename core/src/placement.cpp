#include "pm/placement.hpp"

#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <cmath>

namespace pm {
namespace {

cv::Mat toGray8(const cv::Mat& img) {
    if (img.empty() || img.type() == CV_8UC1) return img;
    cv::Mat g;
    cv::cvtColor(img, g, img.channels() == 4 ? cv::COLOR_BGRA2GRAY : cv::COLOR_BGR2GRAY);
    return g;
}

// Order 4 points as TL, TR, BR, BL.
std::vector<cv::Point2f> orderCorners(const std::vector<cv::Point>& pts) {
    std::vector<cv::Point2f> p(pts.begin(), pts.end());
    std::vector<cv::Point2f> out(4);
    auto sum = [](const cv::Point2f& a) { return a.x + a.y; };
    auto diff = [](const cv::Point2f& a) { return a.x - a.y; };
    out[0] = *std::min_element(p.begin(), p.end(), [&](auto& a, auto& b) { return sum(a) < sum(b); });
    out[2] = *std::max_element(p.begin(), p.end(), [&](auto& a, auto& b) { return sum(a) < sum(b); });
    out[1] = *std::max_element(p.begin(), p.end(), [&](auto& a, auto& b) { return diff(a) < diff(b); });
    out[3] = *std::min_element(p.begin(), p.end(), [&](auto& a, auto& b) { return diff(a) < diff(b); });
    return out;
}

}  // namespace

cv::Mat placementPattern(cv::Size projectorSize) {
    // White field with a thin grid: the field is easy to find, the lines give focus detail.
    cv::Mat img(projectorSize, CV_8UC1, cv::Scalar(255));
    const int spacing = std::max(32, projectorSize.width / 30);
    const int thickness = std::max(2, projectorSize.width / 640);
    for (int x = spacing; x < projectorSize.width - spacing / 2; x += spacing)
        cv::line(img, {x, 0}, {x, projectorSize.height - 1}, cv::Scalar(0), thickness);
    for (int y = spacing; y < projectorSize.height - spacing / 2; y += spacing)
        cv::line(img, {0, y}, {projectorSize.width - 1, y}, cv::Scalar(0), thickness);
    return img;
}

PlacementReport analyzePlacement(const cv::Mat& cameraFrame, const cv::Mat& ambient, const PlacementOptions& opts) {
    PlacementReport r;
    cv::Mat gray = toGray8(cameraFrame);
    if (gray.empty()) {
        r.hints.push_back({HintKind::NotFound, "No camera image"});
        return r;
    }
    cv::Mat work = gray;
    cv::Mat amb = toGray8(ambient);
    const bool haveAmbient = !amb.empty() && amb.size() == gray.size();
    if (haveAmbient) {
        cv::subtract(gray, amb, work);
        // Showing the grid instead of black must brighten something. If almost nothing
        // changed, the projector isn't showing our window (wrong screen, wrong input).
        cv::Mat changed;
        cv::absdiff(gray, amb, changed);
        if (cv::countNonZero(changed > 40) < int(gray.total() / 200)) {
            r.hints.push_back({HintKind::NotFound,
                               "The projector isn't showing the grid. Check the projector screen selection "
                               "and that the projector's input is set to this computer."});
            return r;
        }
    }

    cv::Mat blurred, mask;
    cv::GaussianBlur(work, blurred, cv::Size(5, 5), 0);
    const double otsu = cv::threshold(blurred, mask, 0, 255, cv::THRESH_BINARY | cv::THRESH_OTSU);
    if (otsu < 20) {  // nothing bright enough to separate from the background
        r.hints.push_back({HintKind::NotFound, "Can't see the projected image. Point the camera at it."});
        return r;
    }
    // Close over the grid lines, then drop specks.
    const int k = std::max(9, gray.cols / 60) | 1;
    cv::morphologyEx(mask, mask, cv::MORPH_CLOSE, cv::getStructuringElement(cv::MORPH_RECT, {k, k}));
    cv::morphologyEx(mask, mask, cv::MORPH_OPEN, cv::getStructuringElement(cv::MORPH_RECT, {5, 5}));

    std::vector<std::vector<cv::Point>> contours;
    cv::findContours(mask, contours, cv::RETR_EXTERNAL, cv::CHAIN_APPROX_SIMPLE);
    if (contours.empty()) {
        r.hints.push_back({HintKind::NotFound, "Can't see the projected image. Point the camera at it."});
        return r;
    }
    const auto& biggest = *std::max_element(contours.begin(), contours.end(), [](auto& a, auto& b) {
        return cv::contourArea(a) < cv::contourArea(b);
    });
    const double frameArea = double(gray.total());
    const double area = cv::contourArea(biggest);
    if (area < frameArea * 0.02) {
        r.hints.push_back({HintKind::NotFound, "Can't see the projected image. Point the camera at it."});
        return r;
    }

    std::vector<cv::Point> hull, quad;
    cv::convexHull(biggest, hull);
    cv::approxPolyDP(hull, quad, 0.02 * cv::arcLength(hull, true), true);
    if (quad.size() != 4) {
        // Fall back to the rotated bounding box when the outline is clipped into a 5-6 sided shape.
        cv::Point2f box[4];
        cv::minAreaRect(hull).points(box);
        quad.assign(box, box + 4);
    }
    r.found = true;
    r.corners = orderCorners(quad);
    r.areaShare = area / frameArea;

    // Which camera edges does the bright region touch? Touching means it is cut off there.
    const int W = gray.cols, H = gray.rows;
    const int mx = std::max(2, int(W * opts.edgeMargin)), my = std::max(2, int(H * opts.edgeMargin));
    const cv::Rect bb = cv::boundingRect(biggest);
    const bool left = bb.x <= mx, right = bb.x + bb.width >= W - mx;
    const bool topEdge = bb.y <= my, bottom = bb.y + bb.height >= H - my;
    const int touching = int(left) + int(right) + int(topEdge) + int(bottom);

    if (touching >= 3 || (left && right) || (topEdge && bottom)) {
        r.hints.push_back({HintKind::MoveBack, "Move the camera back or zoom out so it sees the whole image"});
    } else {
        if (left) r.hints.push_back({HintKind::TurnLeft, "Turn the camera left"});
        if (right) r.hints.push_back({HintKind::TurnRight, "Turn the camera right"});
        if (topEdge) r.hints.push_back({HintKind::TiltUp, "Tilt the camera up"});
        if (bottom) r.hints.push_back({HintKind::TiltDown, "Tilt the camera down"});
    }
    if (touching == 0 && r.areaShare < opts.minAreaShare)
        r.hints.push_back({HintKind::MoveCloser, "Zoom in or move the camera closer so the image fills more of the view"});

    // Exposure and focus inside the detected region.
    cv::Mat region(gray.size(), CV_8U, cv::Scalar(0));
    cv::fillConvexPoly(region, hull, cv::Scalar(255));
    cv::erode(region, region, cv::getStructuringElement(cv::MORPH_RECT, {9, 9}));
    // Brightness of the lit field: the upper part of the histogram, ignoring the grid lines.
    {
        cv::Mat hist;
        const int channels[] = {0};
        const int bins[] = {256};
        const float range[] = {0, 256};
        const float* ranges[] = {range};
        cv::calcHist(&gray, 1, channels, region, hist, 1, bins, ranges);
        const double total = cv::sum(hist)[0];
        double acc = 0;
        int p90 = 0;
        for (int i = 0; i < 256; ++i) {
            acc += hist.at<float>(i);
            if (acc >= total * 0.9) { p90 = i; break; }
        }
        r.brightness = p90;
        // Focus: how dark the projected grid lines stay relative to the white field.
        // Blur (or a camera too far away to resolve the lines) washes them out.
        acc = 0;
        int p3 = 0;
        for (int i = 0; i < 256; ++i) {
            acc += hist.at<float>(i);
            if (acc >= total * 0.03) { p3 = i; break; }
        }
        r.sharpness = p90 > 0 ? double(p90 - p3) / p90 : 0.0;
        double saturated = 0;
        for (int i = 250; i < 256; ++i) saturated += hist.at<float>(i);
        r.saturatedShare = total > 0 ? saturated / total : 0.0;
    }

    if (r.saturatedShare > opts.maxSaturatedShare)
        r.hints.push_back({HintKind::TooBright, "Image is overexposed. Lower the camera exposure or brightness"});
    else if (r.brightness < opts.minBrightness)
        r.hints.push_back({HintKind::TooDark, "Image is too dark. Dim the room lights or raise camera exposure"});
    if (r.sharpness < opts.minSharpness)
        r.hints.push_back({HintKind::Focus, "Image looks blurry. Adjust the camera focus"});

    if (r.hints.empty()) {
        r.ready = true;
        r.hints.push_back({HintKind::Good, "Camera position looks good"});
    }
    return r;
}

}  // namespace pm
