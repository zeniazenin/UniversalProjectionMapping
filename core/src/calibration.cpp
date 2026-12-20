#include "pm/calibration.hpp"

#include <opencv2/calib3d.hpp>
#include <opencv2/imgproc.hpp>

#include <cmath>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <limits>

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

    // 2. Camera -> projector dense map, dropping decode errors far from the homography.
    camToProjX_ = cv::Mat(camSize_, CV_32F, cv::Scalar(kNaN));
    camToProjY_ = cv::Mat(camSize_, CV_32F, cv::Scalar(kNaN));
    const int gw = (projSize_.width + cellSize_ - 1) / cellSize_;
    const int gh = (projSize_.height + cellSize_ - 1) / cellSize_;
    cv::Mat sumX(gh, gw, CV_64F, cv::Scalar(0)), sumY(gh, gw, CV_64F, cv::Scalar(0));
    cv::Mat cnt(gh, gw, CV_32S, cv::Scalar(0));
    const double maxDev2 = opts.maxDeviation * opts.maxDeviation;

    for (int y = 0; y < camSize_.height; ++y) {
        const uchar* v = d.valid.ptr<uchar>(y);
        const int* px = d.projX.ptr<int>(y);
        const int* py = d.projY.ptr<int>(y);
        float* ox = camToProjX_.ptr<float>(y);
        float* oy = camToProjY_.ptr<float>(y);
        for (int x = 0; x < camSize_.width; ++x) {
            if (!v[x]) continue;
            const float u = px[x] + 0.5f, w = py[x] + 0.5f;
            const cv::Point2d e = applyH(H_, x, y);
            if ((e.x - u) * (e.x - u) + (e.y - w) * (e.y - w) > maxDev2) continue;
            ox[x] = u;
            oy[x] = w;
            const int cx = px[x] / cellSize_, cy = py[x] / cellSize_;
            sumX.at<double>(cy, cx) += x;
            sumY.at<double>(cy, cx) += y;
            cnt.at<int>(cy, cx) += 1;
        }
    }

    // 3. Projector -> camera inverse map per cell; unmeasured cells come from the homography.
    cv::Mat Hinv = H_.inv();
    gridX_ = cv::Mat(gh, gw, CV_32F);
    gridY_ = cv::Mat(gh, gw, CV_32F);
    gridMeasured_ = cv::Mat(gh, gw, CV_8U, cv::Scalar(0));
    long measured = 0;
    for (int cy = 0; cy < gh; ++cy) {
        for (int cx = 0; cx < gw; ++cx) {
            const int c = cnt.at<int>(cy, cx);
            if (c > 0) {
                gridX_.at<float>(cy, cx) = float(sumX.at<double>(cy, cx) / c);
                gridY_.at<float>(cy, cx) = float(sumY.at<double>(cy, cx) / c);
                gridMeasured_.at<uchar>(cy, cx) = 255;
                ++measured;
            } else {
                const cv::Point2d p = applyH(Hinv, (cx + 0.5) * cellSize_, (cy + 0.5) * cellSize_);
                gridX_.at<float>(cy, cx) = float(p.x);
                gridY_.at<float>(cy, cx) = float(p.y);
            }
        }
    }
    coverage_ = double(measured) / double(gw * gh);
    expandGrid();
    return true;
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
    return {float(q.x), float(q.y)};
}

cv::Mat Calibration::coverageImage() const {
    cv::Mat img;
    if (!isValid()) return img;
    cv::Mat small(gridMeasured_.size(), CV_8UC3, cv::Scalar(40, 20, 20));
    small.setTo(cv::Scalar(60, 200, 60), gridMeasured_);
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
    c.expandGrid();
    *this = std::move(c);
    return true;
}

}  // namespace pm
