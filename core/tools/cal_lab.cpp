// Offline calibration lab: decode saved captures (cap_00.png ...) and report where decoded
// pixels disagree with the wall homography. Usage: cal_lab <dir> <projW> <projH>
#include "pm/calibration.hpp"
#include "pm/graycode.hpp"

#include <opencv2/calib3d.hpp>
#include <opencv2/imgcodecs.hpp>
#include <opencv2/imgproc.hpp>

#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <string>
#include <vector>

int main(int argc, char** argv) {
    if (argc < 4) return 2;
    const std::string dir = argv[1];
    const int pw = std::atoi(argv[2]), ph = std::atoi(argv[3]);
    pm::GrayCode gc(pw, ph);
    std::vector<cv::Mat> caps;
    for (int i = 0; i < gc.patternCount(); ++i) {
        char n[32];
        std::snprintf(n, sizeof(n), "/cap_%02d.png", i);
        cv::Mat m = cv::imread(dir + n, cv::IMREAD_UNCHANGED);
        if (m.empty()) { std::printf("missing %s\n", n); return 1; }
        caps.push_back(m);
    }
    const pm::DecodeResult d = gc.decode(caps);
    // Ground truth: dots projected at known points and found in the camera (hardware run).
    struct Dot { float cx, cy, px, py; };
    const Dot dots[] = {
        {486, 288, 192, 162}, {568, 288, 576, 162}, {652, 292, 960, 162}, {734, 294, 1344, 162}, {818, 296, 1728, 162},
        {486, 368, 192, 540}, {576, 384, 576, 540}, {658, 387, 960, 540}, {731, 375, 1344, 540}, {815, 377, 1728, 540},
        {487, 448, 192, 918}, {566, 449, 576, 918}, {733, 464, 1344, 918}, {812, 457, 1728, 918},
        {492, 484, 192, 1026}, {572, 489, 576, 1026}, {655, 494, 960, 1026}, {734, 489, 1344, 1026}, {811, 480, 1728, 1026}};
    for (int legacy = 1; legacy >= 0; --legacy) {
        pm::CalibrationOptions o;
        o.legacyGlobalRejection = legacy;
        pm::Calibration c;
        if (!c.build(d, {pw, ph}, o)) { std::printf("build failed\n"); return 1; }
        std::printf("%s: coverage %.1f%% filled %.1f%% rejected %.1f%%\n  dots:", legacy ? "OLD" : "NEW", c.coverage() * 100,
                    c.filled() * 100, c.rejected() * 100);
        for (const auto& t : dots) {
            const cv::Point2f q = c.cameraToProjector({t.cx, t.cy});
            std::printf(" %.0f", std::hypot(q.x - t.px, q.y - t.py));
        }
        std::printf("\n");
        {
            // Kept (green) vs decoded-but-dropped (red), each surface tinted.
            cv::Mat v;
            cv::cvtColor(caps[0], v, caps[0].channels() == 1 ? cv::COLOR_GRAY2BGR : cv::COLOR_BGRA2BGR);
            v = v * 0.5;
            const pm::Calibration& cc = c;
            for (int y = 0; y < d.valid.rows; ++y)
                for (int x = 0; x < d.valid.cols; ++x) {
                    if (!d.valid.at<uchar>(y, x)) continue;
                    const cv::Point2f q = cc.cameraToProjector({float(x), float(y)});
                    const bool kept = std::abs(q.x - (d.projX.at<int>(y, x) + 0.5f)) < 0.01f && std::abs(q.y - (d.projY.at<int>(y, x) + 0.5f)) < 0.01f;
                    v.at<cv::Vec3b>(y, x) = kept ? cv::Vec3b(0, 200, 0) : cv::Vec3b(0, 0, 255);
                }
            cv::imwrite(dir + (legacy ? "/lab_kept_old.png" : "/lab_kept_new.png"), v);
        }
        if (!legacy) {
            cv::imwrite(dir + "/lab_coverage_new.png", c.coverageImage());
            cv::Mat lit;
            cv::cvtColor(c.litMask(), lit, cv::COLOR_GRAY2BGR);
            const auto lo = c.litOutline();
            std::vector<cv::Point> pts;
            for (auto& p : lo) pts.emplace_back(int(p.x), int(p.y));
            cv::polylines(lit, std::vector<std::vector<cv::Point>>{pts}, true, cv::Scalar(0, 0, 255), 2);
            cv::imwrite(dir + "/lab_lit.png", lit);
        }
    }
    pm::Calibration cal;
    if (!cal.build(d, {pw, ph})) { std::printf("build failed\n"); return 1; }
    std::printf("decoded %.1f%%  rms %.2f  coverage %.1f%%\n", d.validFraction * 100, cal.rmsError(), cal.coverage() * 100);
    const cv::Mat& H = cal.homography();
    cv::Mat base;
    cv::cvtColor(caps[0], base, caps[0].channels() == 1 ? cv::COLOR_GRAY2BGR : cv::COLOR_BGRA2BGR);
    cv::Mat vis = base * 0.6;
    long valid = 0, rej = 0;
    std::vector<long> rowRej(d.valid.rows / 20 + 1, 0), rowVal(d.valid.rows / 20 + 1, 0);
    for (int y = 0; y < d.valid.rows; ++y)
        for (int x = 0; x < d.valid.cols; ++x) {
            if (!d.valid.at<uchar>(y, x)) continue;
            ++valid;
            ++rowVal[y / 20];
            const double* h = H.ptr<double>();
            const double w = h[6] * x + h[7] * y + h[8];
            const double ex = (h[0] * x + h[1] * y + h[2]) / w, ey = (h[3] * x + h[4] * y + h[5]) / w;
            const double dx = ex - (d.projX.at<int>(y, x) + 0.5), dy = ey - (d.projY.at<int>(y, x) + 0.5);
            const double dev = std::sqrt(dx * dx + dy * dy);
            cv::Vec3b c = dev > 60 ? cv::Vec3b(0, 0, 255) : dev > 20 ? cv::Vec3b(0, 200, 255) : cv::Vec3b(0, 200, 0);
            if (dev > 60) { ++rej; ++rowRej[y / 20]; }
            vis.at<cv::Vec3b>(y, x) = c;
        }
    std::printf("valid %ld, rejected by maxDeviation %ld (%.1f%%)\n", valid, rej, 100.0 * rej / std::max(1L, valid));
    for (size_t r = 0; r < rowVal.size(); ++r)
        if (rowVal[r]) std::printf("  rows %3zu-%3zu: valid %6ld rejected %6ld\n", r * 20, r * 20 + 19, rowVal[r], rowRej[r]);
    cv::imwrite(dir + "/lab_deviation.png", vis);
    return 0;
}
