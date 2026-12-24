#include "pm/calibration.hpp"

#include <opencv2/calib3d.hpp>
#include <opencv2/imgproc.hpp>

#include <cmath>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <algorithm>
#include <limits>
#include <vector>

namespace pm {
namespace {

constexpr float kNaN = std::numeric_limits<float>::quiet_NaN();
constexpr char kMagic[8] = {'P', 'M', 'C', 'A', 'L', '0', '0', '1'};

cv::Point2d applyH(const cv::Mat& H, double x, double y) {
    const double* h = H.ptr<double>();
    const double w = h[6] * x + h[7] * y + h[8];
    return {(h[0] * x + h[1] * y + h[2]) / w, (h[3] * x + h[4] * y + h[5]) / w};
}

void writeMat(std::ofstream& f, const cv::Mat& m) {
    const int32_t hdr[3] = {m.rows, m.cols, m.type()};
    f.write(reinterpret_cast<const char*>(hdr), sizeof(hdr));
    cv::Mat c = m.isContinuous() ? m : m.clone();
    f.write(reinterpret_cast<const char*>(c.data), static_cast<std::streamsize>(c.total() * c.elemSize()));
}

bool readMat(std::ifstream& f, cv::Mat& m) {
    int32_t hdr[3];
    if (!f.read(reinterpret_cast<char*>(hdr), sizeof(hdr))) return false;
    if (hdr[0] < 0 || hdr[1] < 0 || hdr[0] > 20000 || hdr[1] > 20000) return false;
    m.create(hdr[0], hdr[1], hdr[2]);
    return static_cast<bool>(
        f.read(reinterpret_cast<char*>(m.data), static_cast<std::streamsize>(m.total() * m.elemSize())));
}

}  // namespace

bool Calibration::build(const DecodeResult& d, cv::Size projectorSize, const CalibrationOptions& opts) {
    *this = Calibration();
    projSize_ = projectorSize;
    camSize_ = d.valid.size();
    cellSize_ = std::max(1, opts.cellSize);

    // 1. Sample correspondences and fit a camera -> projector homography.
    std::vector<cv::Point2f> camPts, projPts;
    const long validCount = cv::countNonZero(d.valid);
    if (validCount < 100) return false;
    const int stride = std::max<long>(1, validCount / std::max(1, opts.maxFitPoints));
    long seen = 0;
    for (int y = 0; y < camSize_.height; ++y) {
        const uchar* v = d.valid.ptr<uchar>(y);
        const int* px = d.projX.ptr<int>(y);
        const int* py = d.projY.ptr<int>(y);
        for (int x = 0; x < camSize_.width; ++x) {
            if (!v[x]) continue;
            if (seen++ % stride) continue;
            camPts.emplace_back(float(x), float(y));
            projPts.emplace_back(px[x] + 0.5f, py[x] + 0.5f);
        }
    }
    if (camPts.size() < 8) return false;
    cv::Mat inliers;
    H_ = cv::findHomography(camPts, projPts, cv::RANSAC, opts.ransacThreshold, inliers, 2000, 0.995);
    if (H_.empty()) return false;
    double sq = 0.0;
    int n = 0;
    for (size_t i = 0; i < camPts.size(); ++i) {
        if (!inliers.at<uchar>(int(i))) continue;
        const cv::Point2d p = applyH(H_, camPts[i].x, camPts[i].y);
        sq += (p.x - projPts[i].x) * (p.x - projPts[i].x) + (p.y - projPts[i].y) * (p.y - projPts[i].y);
        ++n;
    }
    rms_ = n ? std::sqrt(sq / n) : 0.0;

    // 2. Camera -> projector dense map. Each decoded pixel is checked against its neighbours,
    //    not against the wall: a table or vase in front of the wall is off the wall's homography
    //    by a lot, but agrees with the pixels around it. Bit errors don't.
    camToProjX_ = cv::Mat(camSize_, CV_32F, cv::Scalar(kNaN));
    camToProjY_ = cv::Mat(camSize_, CV_32F, cv::Scalar(kNaN));
    tolerance_ = opts.localTolerance;
    long decoded = 0, kept = 0;
    for (int y = 0; y < camSize_.height; ++y) {
        const uchar* v = d.valid.ptr<uchar>(y);
        const int* px = d.projX.ptr<int>(y);
        const int* py = d.projY.ptr<int>(y);
        float* ox = camToProjX_.ptr<float>(y);
        float* oy = camToProjY_.ptr<float>(y);
        for (int x = 0; x < camSize_.width; ++x) {
            if (!v[x]) continue;
            ++decoded;
            const float u = px[x] + 0.5f, w = py[x] + 0.5f;
            if (opts.legacyGlobalRejection) {
                const cv::Point2d e = applyH(H_, x, y);
                if ((e.x - u) * (e.x - u) + (e.y - w) * (e.y - w) >
                    opts.legacyMaxDeviation * opts.legacyMaxDeviation)
                    continue;
            } else {
                // Neighbours' values carried over to this pixel along the wall's local slope, so
                // decoding can be sparse (only a few pixels nearby) without the offset counting.
                constexpr int R = 4;
                float nx[(2 * R + 1) * (2 * R + 1)], ny[(2 * R + 1) * (2 * R + 1)];
                int n = 0;
                const cv::Point2d hp = applyH(H_, x, y);
                for (int dy = -R; dy <= R; ++dy) {
                    const int yy = y + dy;
                    if (yy < 0 || yy >= camSize_.height) continue;
                    const uchar* vv = d.valid.ptr<uchar>(yy);
                    for (int dx = -R; dx <= R; ++dx) {
                        const int xx = x + dx;
                        if ((!dx && !dy) || xx < 0 || xx >= camSize_.width || !vv[xx]) continue;
                        const cv::Point2d hn = applyH(H_, xx, yy);
                        nx[n] = float(d.projX.ptr<int>(yy)[xx] + 0.5 + hp.x - hn.x);
                        ny[n] = float(d.projY.ptr<int>(yy)[xx] + 0.5 + hp.y - hn.y);
                        ++n;
                    }
                }
                if (n < 3) continue;  // isolated
                std::nth_element(nx, nx + n / 2, nx + n);
                std::nth_element(ny, ny + n / 2, ny + n);
                const double tol = std::max(opts.localTolerance, 2.0 * scaleAt(x, y));
                if (std::abs(u - nx[n / 2]) > tol || std::abs(w - ny[n / 2]) > tol) continue;
            }
            ox[x] = u;
            oy[x] = w;
            ++kept;
        }
    }
    // Runs of agreeing pixels are surfaces; tiny ones are noise.
    labelSurfaces(opts.localTolerance);
    if (!opts.legacyGlobalRejection && opts.minSurfacePixels > 1) {
        std::vector<int> size;
        for (int y = 0; y < camSize_.height; ++y) {
            const int* l = labels_.ptr<int>(y);
            for (int x = 0; x < camSize_.width; ++x)
                if (l[x]) {
                    if (l[x] >= int(size.size())) size.resize(l[x] + 1, 0);
                    ++size[l[x]];
                }
        }
        for (int y = 0; y < camSize_.height; ++y) {
            int* l = labels_.ptr<int>(y);
            for (int x = 0; x < camSize_.width; ++x)
                if (l[x] && size[l[x]] < opts.minSurfacePixels) {
                    l[x] = 0;
                    camToProjX_.at<float>(y, x) = kNaN;
                    camToProjY_.at<float>(y, x) = kNaN;
                    --kept;
                }
        }
    }
    rejected_ = decoded ? double(decoded - kept) / double(decoded) : 0.0;
    lit_ = d.lit.empty() ? cv::Mat() : d.lit.clone();
    if (lit_.empty()) {
        lit_ = cv::Mat(camSize_, CV_8U, cv::Scalar(0));
        lit_.setTo(255, camToProjX_ == camToProjX_);  // non-NaN
    }

    // 3. Projector -> camera inverse map per cell. A cell on a depth edge can be seen in two
    //    places (the vase and the wall behind it); it takes the surface most of its pixels are on.
    const int gw = (projSize_.width + cellSize_ - 1) / cellSize_;
    const int gh = (projSize_.height + cellSize_ - 1) / cellSize_;
    std::vector<std::pair<int, int>> members;  // (cell, camera pixel index)
    members.reserve(size_t(std::max(0L, kept)));
    for (int y = 0; y < camSize_.height; ++y) {
        const float* ox = camToProjX_.ptr<float>(y);
        const float* oy = camToProjY_.ptr<float>(y);
        for (int x = 0; x < camSize_.width; ++x) {
            if (std::isnan(ox[x])) continue;
            const int cx = std::min(gw - 1, int(ox[x]) / cellSize_), cy = std::min(gh - 1, int(oy[x]) / cellSize_);
            members.emplace_back(cy * gw + cx, y * camSize_.width + x);
        }
    }
    std::sort(members.begin(), members.end());
    cv::Mat Hinv = H_.inv();
    gridX_ = cv::Mat(gh, gw, CV_32F);
    gridY_ = cv::Mat(gh, gw, CV_32F);
    gridMeasured_ = cv::Mat(gh, gw, CV_8U, cv::Scalar(0));
    long measured = 0;
    for (size_t i = 0; i < members.size();) {
        size_t j = i;
        while (j < members.size() && members[j].first == members[i].first) ++j;
        // Dominant surface in this cell.
        int best = 0, bestCount = 0;
        for (size_t k = i; k < j; ++k) {
            const int l = labels_.ptr<int>()[members[k].second];
            int c = 0;
            for (size_t m = i; m < j; ++m) c += labels_.ptr<int>()[members[m].second] == l;
            if (c > bestCount) { bestCount = c; best = l; }
        }
        double sx = 0, sy = 0;
        int n = 0;
        for (size_t k = i; k < j; ++k) {
            const int idx = members[k].second;
            if (labels_.ptr<int>()[idx] != best) continue;
            sx += idx % camSize_.width;
            sy += idx / camSize_.width;
            ++n;
        }
        const int cell = members[i].first;
        gridX_.at<float>(cell / gw, cell % gw) = float(sx / n);
        gridY_.at<float>(cell / gw, cell % gw) = float(sy / n);
        gridMeasured_.at<uchar>(cell / gw, cell % gw) = 255;
        ++measured;
        i = j;
    }
    // Unmeasured cells: continue the nearest measured cell's surface (keeps its offset from the
    // wall instead of averaging across a depth edge); far from any measurement, the homography.
    cv::Mat notMeasured = gridMeasured_ == 0, dist, nearest;
    long filled = 0;
    if (measured > 0)
        cv::distanceTransform(notMeasured, dist, nearest, cv::DIST_L2, cv::DIST_MASK_5, cv::DIST_LABEL_PIXEL);
    std::vector<cv::Point> labelPos;
    if (measured > 0) {
        labelPos.resize(size_t(gw) * gh + 1);
        for (int cy = 0; cy < gh; ++cy)
            for (int cx = 0; cx < gw; ++cx)
                if (gridMeasured_.at<uchar>(cy, cx)) labelPos[nearest.at<int>(cy, cx)] = {cx, cy};
    }
    for (int cy = 0; cy < gh; ++cy) {
        for (int cx = 0; cx < gw; ++cx) {
            if (gridMeasured_.at<uchar>(cy, cx)) continue;
            const cv::Point2d p = applyH(Hinv, (cx + 0.5) * cellSize_, (cy + 0.5) * cellSize_);
            if (measured > 0 && dist.at<float>(cy, cx) <= opts.fillCells) {
                const cv::Point m = labelPos[nearest.at<int>(cy, cx)];
                const cv::Point2d pm = applyH(Hinv, (m.x + 0.5) * cellSize_, (m.y + 0.5) * cellSize_);
                gridX_.at<float>(cy, cx) = float(gridX_.at<float>(m.y, m.x) + p.x - pm.x);
                gridY_.at<float>(cy, cx) = float(gridY_.at<float>(m.y, m.x) + p.y - pm.y);
                gridMeasured_.at<uchar>(cy, cx) = 128;
                ++filled;
            } else {
                gridX_.at<float>(cy, cx) = float(p.x);
                gridY_.at<float>(cy, cx) = float(p.y);
            }
        }
    }
    coverage_ = double(measured) / double(gw * gh);
    filled_ = double(filled) / double(gw * gh);
    expandGrid();
    return true;
}

double Calibration::scaleAt(double x, double y) const {
    if (H_.empty()) return 1.0;
    const cv::Point2d a = applyH(H_, x, y), b = applyH(H_, x + 1, y), c = applyH(H_, x, y + 1);
    const double det = (b.x - a.x) * (c.y - a.y) - (b.y - a.y) * (c.x - a.x);
    return std::sqrt(std::abs(det));
}

void Calibration::labelSurfaces(double tolerance) {
    // Union-find over measured pixels; neighbours join when their projector coordinates differ
    // by about what one camera pixel spans on a surface, not by a depth jump.
    const int w = camSize_.width, h = camSize_.height;
    std::vector<int> parent(size_t(w) * h, -1);
    auto find = [&](int i) {
        while (parent[i] != i) {
            parent[i] = parent[parent[i]];
            i = parent[i];
        }
        return i;
    };
    for (int y = 0; y < h; ++y) {
        const float* ox = camToProjX_.ptr<float>(y);
        for (int x = 0; x < w; ++x)
            if (!std::isnan(ox[x])) parent[size_t(y) * w + x] = int(size_t(y) * w + x);
    }
    constexpr int R = 3;  // decoding is often sparse: link pixels a few apart
    for (int y = 0; y < h; ++y) {
        for (int x = 0; x < w; ++x) {
            const int i = y * w + x;
            if (parent[i] < 0) continue;
            const double link = std::max(tolerance, 2.0 * scaleAt(x, y));
            const float u = camToProjX_.at<float>(y, x), v = camToProjY_.at<float>(y, x);
            const cv::Point2d hp = applyH(H_, x, y);
            for (int dy = 0; dy <= R; ++dy)
                for (int dx = -R; dx <= R; ++dx) {
                    if (dy == 0 && dx <= 0) continue;
                    const int xx = x + dx, yy = y + dy;
                    if (xx < 0 || xx >= w || yy >= h) continue;
                    const int j = yy * w + xx;
                    if (parent[j] < 0) continue;
                    const cv::Point2d hn = applyH(H_, xx, yy);
                    if (std::abs(camToProjX_.at<float>(yy, xx) + hp.x - hn.x - u) > link ||
                        std::abs(camToProjY_.at<float>(yy, xx) + hp.y - hn.y - v) > link)
                        continue;
                    const int a = find(i), b = find(j);
                    if (a != b) parent[std::max(a, b)] = std::min(a, b);
                }
        }
    }
    labels_ = cv::Mat(camSize_, CV_32S, cv::Scalar(0));
    for (int i = 0; i < w * h; ++i)
        if (parent[i] >= 0) labels_.ptr<int>()[i] = find(i) + 1;
}

bool Calibration::nearestMeasured(cv::Point2f p, int radius, const cv::Mat& allowed, cv::Point& found) const {
    const int cx = int(std::lround(p.x)), cy = int(std::lround(p.y));
    double best = 1e18;
    bool ok = false;
    for (int y = std::max(0, cy - radius); y <= std::min(camSize_.height - 1, cy + radius); ++y)
        for (int x = std::max(0, cx - radius); x <= std::min(camSize_.width - 1, cx + radius); ++x) {
            if (std::isnan(camToProjX_.at<float>(y, x))) continue;
            if (!allowed.empty() && !allowed.at<uchar>(y, x)) continue;
            const double d2 = (x - p.x) * (x - p.x) + (y - p.y) * (y - p.y);
            if (d2 < best) { best = d2; found = {x, y}; ok = true; }
        }
    return ok && best <= double(radius) * radius;
}

void Calibration::expandGrid() {
    // Cell centres sit at (i + 0.5) * cellSize; INTER_LINEAR resize of a grid scaled by an exact
    // integer factor places source samples at the same centres.
    const cv::Size full(gridX_.cols * cellSize_, gridX_.rows * cellSize_);
    cv::Mat fx, fy;
    cv::resize(gridX_, fx, full, 0, 0, cv::INTER_LINEAR);
    cv::resize(gridY_, fy, full, 0, 0, cv::INTER_LINEAR);
    const cv::Rect roi(0, 0, projSize_.width, projSize_.height);
    projToCamX_ = fx(roi).clone();
    projToCamY_ = fy(roi).clone();
}

cv::Mat Calibration::warpCameraToProjector(const cv::Mat& cameraImage, int interpolation) const {
    cv::Mat out;
    if (!isValid()) return out;
    cv::remap(cameraImage, out, projToCamX_, projToCamY_, interpolation, cv::BORDER_CONSTANT, cv::Scalar::all(0));
    return out;
}

cv::Point2f Calibration::cameraToProjector(cv::Point2f p) const {
    const int x = int(std::lround(p.x)), y = int(std::lround(p.y));
    if (x >= 0 && y >= 0 && x < camToProjX_.cols && y < camToProjX_.rows) {
        const float u = camToProjX_.at<float>(y, x);
        if (!std::isnan(u)) return {u, camToProjY_.at<float>(y, x)};
    }
    if (H_.empty()) return {kNaN, kNaN};
    const cv::Point2d q = applyH(H_, p.x, p.y);
    cv::Point m;
    if (!camToProjX_.empty() && nearestMeasured(p, 4, cv::Mat(), m)) {
        // A gap of a few pixels: continue the nearest measured surface.
        const cv::Point2d hm = applyH(H_, m.x, m.y);
        return {float(camToProjX_.at<float>(m.y, m.x) + q.x - hm.x), float(camToProjY_.at<float>(m.y, m.x) + q.y - hm.y)};
    }
    return {float(q.x), float(q.y)};
}

std::vector<cv::Point2f> Calibration::outlineToProjector(const std::vector<cv::Point2f>& outline) const {
    std::vector<cv::Point2f> out;
    if (!isValid() || outline.size() < 3) {
        for (const auto& p : outline) out.push_back(cameraToProjector(p));
        return out;
    }
    // The object's own measured pixels (a pixel or two of slack for outlines drawn on the edge).
    std::vector<cv::Point> poly;
    for (const auto& p : outline) poly.emplace_back(int(std::lround(p.x)), int(std::lround(p.y)));
    cv::Mat inside(camSize_, CV_8U, cv::Scalar(0));
    cv::fillPoly(inside, std::vector<std::vector<cv::Point>>{poly}, cv::Scalar(255));
    cv::erode(inside, inside, cv::getStructuringElement(cv::MORPH_ELLIPSE, {3, 3}));
    std::vector<cv::Point2f> camPts, projPts;
    const cv::Rect box = cv::boundingRect(poly) & cv::Rect(0, 0, camSize_.width, camSize_.height);
    for (int y = box.y; y < box.y + box.height; ++y)
        for (int x = box.x; x < box.x + box.width; ++x)
            if (inside.at<uchar>(y, x) && !std::isnan(camToProjX_.at<float>(y, x))) {
                camPts.emplace_back(float(x), float(y));
                projPts.emplace_back(camToProjX_.at<float>(y, x), camToProjY_.at<float>(y, x));
            }
    // The object's main surface, for parts of it the camera couldn't measure (dark wood, glass).
    cv::Mat Hobj;
    if (camPts.size() >= 40) {
        std::vector<cv::Point2f> a, b;
        const size_t step = std::max<size_t>(1, camPts.size() / 4000);
        for (size_t i = 0; i < camPts.size(); i += step) { a.push_back(camPts[i]); b.push_back(projPts[i]); }
        const cv::Point2f c = camPts[camPts.size() / 2];
        Hobj = cv::findHomography(a, b, cv::RANSAC, std::max(3.0, 2.0 * scaleAt(c.x, c.y)), cv::noArray(), 2000, 0.995);
    }
    for (const auto& p : outline) {
        cv::Point m;
        if (nearestMeasured(p, 12, inside, m)) {
            // Fit the nearby pixels of the same surface, so the point lands where that surface is.
            const int label = labels_.at<int>(m.y, m.x);
            std::vector<cv::Point2f> a, b;
            const int r = 12;
            for (int y = std::max(0, m.y - r); y <= std::min(camSize_.height - 1, m.y + r); ++y)
                for (int x = std::max(0, m.x - r); x <= std::min(camSize_.width - 1, m.x + r); ++x)
                    if (inside.at<uchar>(y, x) && labels_.at<int>(y, x) == label) {
                        a.emplace_back(float(x), float(y));
                        b.emplace_back(camToProjX_.at<float>(y, x), camToProjY_.at<float>(y, x));
                    }
            const cv::Point2d hp = applyH(H_, p.x, p.y), hm = applyH(H_, m.x, m.y);
            cv::Point2f q(float(camToProjX_.at<float>(m.y, m.x) + hp.x - hm.x),
                          float(camToProjY_.at<float>(m.y, m.x) + hp.y - hm.y));
            if (a.size() >= 12) {
                cv::Mat A = cv::estimateAffine2D(a, b, cv::noArray(), cv::RANSAC, std::max(3.0, 2.0 * scaleAt(p.x, p.y)));
                if (!A.empty()) {
                    const double* r0 = A.ptr<double>(0);
                    const double* r1 = A.ptr<double>(1);
                    const cv::Point2f f(float(r0[0] * p.x + r0[1] * p.y + r0[2]), float(r1[0] * p.x + r1[1] * p.y + r1[2]));
                    if (cv::norm(f - q) < 4.0 * std::max(tolerance_, 3.0 * scaleAt(p.x, p.y))) q = f;
                }
            }
            out.push_back(q);
        } else if (!Hobj.empty()) {
            out.push_back(cv::Point2f(applyH(Hobj, p.x, p.y)));
        } else {
            out.push_back(cameraToProjector(p));
        }
    }
    return out;
}

std::vector<cv::Point2f> Calibration::litOutline() const {
    std::vector<cv::Point2f> out;
    if (lit_.empty()) return out;
    cv::Mat m;
    // Close small unlit gaps (dark books), then drop thin bits (glare, chair legs) so the area
    // is a calm shape rather than every speck that caught light.
    const int k = std::max(5, (std::min(camSize_.width, camSize_.height) / 60) | 1);
    cv::morphologyEx(lit_, m, cv::MORPH_CLOSE, cv::getStructuringElement(cv::MORPH_ELLIPSE, {k, k}));
    cv::morphologyEx(m, m, cv::MORPH_OPEN, cv::getStructuringElement(cv::MORPH_ELLIPSE, {2 * k + 1, 2 * k + 1}));
    std::vector<std::vector<cv::Point>> contours;
    cv::findContours(m, contours, cv::RETR_EXTERNAL, cv::CHAIN_APPROX_SIMPLE);
    int best = -1;
    double area = 0;
    for (int i = 0; i < int(contours.size()); ++i) {
        const double a = cv::contourArea(contours[i]);
        if (a > area) { area = a; best = i; }
    }
    if (best < 0) return out;
    std::vector<cv::Point> simple;
    cv::approxPolyDP(contours[best], simple, std::max(2.0, k * 0.4), true);
    for (const auto& p : simple) out.emplace_back(float(p.x), float(p.y));
    return out;
}

cv::Mat Calibration::coverageImage() const {
    cv::Mat img;
    if (!isValid()) return img;
    cv::Mat small(gridMeasured_.size(), CV_8UC3, cv::Scalar(40, 20, 20));
    small.setTo(cv::Scalar(60, 200, 60), gridMeasured_ == 255);
    small.setTo(cv::Scalar(50, 120, 50), gridMeasured_ == 128);  // filled from a nearby measurement
    cv::resize(small, img, cv::Size(gridMeasured_.cols * cellSize_, gridMeasured_.rows * cellSize_), 0, 0,
               cv::INTER_NEAREST);
    return img(cv::Rect(0, 0, projSize_.width, projSize_.height)).clone();
}

bool Calibration::save(const std::string& path) const {
    if (!isValid()) return false;
    std::ofstream f(path, std::ios::binary);
    if (!f) return false;
    f.write(kMagic, sizeof(kMagic));
    const int32_t ints[5] = {projSize_.width, projSize_.height, camSize_.width, camSize_.height, cellSize_};
    f.write(reinterpret_cast<const char*>(ints), sizeof(ints));
    const double dbl[2] = {rms_, coverage_};
    f.write(reinterpret_cast<const char*>(dbl), sizeof(dbl));
    writeMat(f, H_);
    writeMat(f, camToProjX_);
    writeMat(f, camToProjY_);
    writeMat(f, gridX_);
    writeMat(f, gridY_);
    writeMat(f, gridMeasured_);
    // Added later; older readers stop before these.
    writeMat(f, lit_.empty() ? cv::Mat(1, 1, CV_8U, cv::Scalar(0)) : lit_);
    const double extra[3] = {tolerance_, filled_, rejected_};
    f.write(reinterpret_cast<const char*>(extra), sizeof(extra));
    return static_cast<bool>(f);
}

bool Calibration::load(const std::string& path) {
    std::ifstream f(path, std::ios::binary);
    if (!f) return false;
    char magic[8];
    if (!f.read(magic, sizeof(magic)) || std::memcmp(magic, kMagic, sizeof(kMagic)) != 0) return false;
    int32_t ints[5];
    double dbl[2];
    if (!f.read(reinterpret_cast<char*>(ints), sizeof(ints))) return false;
    if (!f.read(reinterpret_cast<char*>(dbl), sizeof(dbl))) return false;
    Calibration c;
    c.projSize_ = {ints[0], ints[1]};
    c.camSize_ = {ints[2], ints[3]};
    c.cellSize_ = ints[4];
    c.rms_ = dbl[0];
    c.coverage_ = dbl[1];
    if (!readMat(f, c.H_) || !readMat(f, c.camToProjX_) || !readMat(f, c.camToProjY_) || !readMat(f, c.gridX_) ||
        !readMat(f, c.gridY_) || !readMat(f, c.gridMeasured_))
        return false;
    if (c.cellSize_ < 1 || c.gridX_.empty()) return false;
    cv::Mat lit;
    double extra[3];
    if (readMat(f, lit) && lit.size() == c.camSize_ && f.read(reinterpret_cast<char*>(extra), sizeof(extra))) {
        c.lit_ = lit;
        c.tolerance_ = extra[0];
        c.filled_ = extra[1];
        c.rejected_ = extra[2];
    } else {
        // Older file: what was measured is what's known to be lit.
        c.lit_ = cv::Mat(c.camSize_, CV_8U, cv::Scalar(0));
        c.lit_.setTo(255, c.camToProjX_ == c.camToProjX_);
    }
    c.labelSurfaces(c.tolerance_);
    c.expandGrid();
    *this = std::move(c);
    return true;
}

}  // namespace pm
