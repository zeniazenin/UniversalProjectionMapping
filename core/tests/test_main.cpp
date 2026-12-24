// Synthetic tests: a virtual projector and camera related by a known perspective warp.
#include "pm/calibration.hpp"
#include "pm/camera.hpp"
#include "pm/graycode.hpp"
#include "pm/outline.hpp"
#include "pm/placement.hpp"

#include <opencv2/calib3d.hpp>
#include <opencv2/imgcodecs.hpp>
#include <opencv2/imgproc.hpp>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <string>
#include <vector>

static int failures = 0;
#define CHECK(cond, ...)                                              \
    do {                                                              \
        if (!(cond)) {                                                \
            ++failures;                                               \
            std::printf("FAIL %s:%d: %s  ", __FILE__, __LINE__, #cond); \
            std::printf(__VA_ARGS__);                                 \
            std::printf("\n");                                        \
        }                                                             \
    } while (0)

struct Scene {
    cv::Size proj, cam;
    cv::Mat Hpc;     // projector -> camera
    cv::Mat albedo;  // camera sized surface reflectance 0..1
    double ambient = 18, gain = 200, noise = 3, blur = 0.8;
    cv::RNG rng{1234};

    cv::Mat capture(const cv::Mat& projected) {
        cv::Mat warped;
        cv::warpPerspective(projected, warped, Hpc, cam, cv::INTER_AREA, cv::BORDER_CONSTANT, 0);
        cv::Mat f;
        warped.convertTo(f, CV_32F, gain / 255.0);
        f = f.mul(albedo) + ambient;
        if (blur > 0) cv::GaussianBlur(f, f, cv::Size(0, 0), blur);
        cv::Mat n(cam, CV_32F);
        rng.fill(n, cv::RNG::NORMAL, 0, noise);
        f += n;
        cv::Mat out;
        f.convertTo(out, CV_8U);
        return out;
    }
};

static Scene makeScene(cv::Size proj, cv::Size cam, std::vector<cv::Point2f> camQuad) {
    Scene s;
    s.proj = proj;
    s.cam = cam;
    std::vector<cv::Point2f> pq = {{0, 0}, {float(proj.width), 0}, {float(proj.width), float(proj.height)},
                                   {0, float(proj.height)}};
    s.Hpc = cv::getPerspectiveTransform(pq, camQuad);
    // Textured surface: smooth variation between 0.35 and 1.0, like a painted wall with objects.
    cv::Mat small(12, 16, CV_32F);
    s.rng.fill(small, cv::RNG::UNIFORM, 0.35, 1.0);
    cv::resize(small, s.albedo, cam, 0, 0, cv::INTER_CUBIC);
    cv::threshold(s.albedo, s.albedo, 1.0, 1.0, cv::THRESH_TRUNC);
    return s;
}

static void testGrayIdentity() {
    pm::GrayCode gc(1000, 600);
    CHECK(gc.bitsX() == 10 && gc.bitsY() == 10, "bits %d %d", gc.bitsX(), gc.bitsY());
    for (int v = 0; v < 2048; ++v) CHECK(pm::GrayCode::fromGray(pm::GrayCode::toGray(v)) == v, "gray %d", v);
    std::vector<cv::Mat> caps;
    for (int i = 0; i < gc.patternCount(); ++i) caps.push_back(gc.pattern(i));
    auto d = gc.decode(caps);
    int bad = 0;
    for (int y = 0; y < 600; y += 7)
        for (int x = 0; x < 1000; x += 3)
            if (d.projX.at<int>(y, x) != x || d.projY.at<int>(y, x) != y) ++bad;
    CHECK(bad == 0, "identity decode errors: %d", bad);
    CHECK(d.validFraction > 0.999, "valid %.4f", d.validFraction);
}

static void testSimulatedCalibration(cv::Size proj, cv::Size cam) {
    const float W = float(cam.width), H = float(cam.height);
    Scene s = makeScene(proj, cam, {{0.12f * W, 0.13f * H}, {0.9f * W, 0.08f * H}, {0.94f * W, 0.9f * H},
                                    {0.08f * W, 0.85f * H}});
    pm::GrayCode gc(proj.width, proj.height);
    auto t0 = std::chrono::steady_clock::now();
    std::vector<cv::Mat> caps;
    for (int i = 0; i < gc.patternCount(); ++i) caps.push_back(s.capture(gc.pattern(i)));
    auto t1 = std::chrono::steady_clock::now();
    auto d = gc.decode(caps);
    auto t2 = std::chrono::steady_clock::now();

    // Decoded projector coords vs ground truth.
    cv::Mat Hcp = s.Hpc.inv();
    std::vector<double> errs;
    for (int y = 0; y < cam.height; y += 2)
        for (int x = 0; x < cam.width; x += 2) {
            if (!d.valid.at<uchar>(y, x)) continue;
            std::vector<cv::Point2f> in{{float(x), float(y)}}, out;
            cv::perspectiveTransform(in, out, Hcp);
            const double ex = d.projX.at<int>(y, x) + 0.5 - out[0].x, ey = d.projY.at<int>(y, x) + 0.5 - out[0].y;
            errs.push_back(std::hypot(ex, ey));
        }
    std::sort(errs.begin(), errs.end());
    const double med = errs[errs.size() / 2], p99 = errs[errs.size() * 99 / 100];
    std::printf("  proj %dx%d cam %dx%d: %d patterns, decoded %.1f%% of camera, median err %.2f px, p99 %.2f px\n",
                proj.width, proj.height, cam.width, cam.height, gc.patternCount(), 100 * d.validFraction, med, p99);
    std::vector<cv::Point2f> pc = {{0, 0}, {float(proj.width), 0}, {float(proj.width), float(proj.height)},
                                   {0, float(proj.height)}}, cc;
    cv::perspectiveTransform(pc, cc, s.Hpc);
    const double quadShare = cv::contourArea(cc) / double(cam.area());
    std::printf("  decoded %.1f%% of the projected area\n", 100 * d.validFraction / quadShare);
    CHECK(d.validFraction / quadShare > 0.95, "valid share of quad %.3f", d.validFraction / quadShare);
    CHECK(med < 1.5, "median %.2f", med);

    pm::Calibration cal;
    CHECK(cal.build(d, proj), "build failed");
    auto t3 = std::chrono::steady_clock::now();
    std::printf("  homography rms %.2f px, coverage %.1f%%\n", cal.rmsError(), 100 * cal.coverage());
    CHECK(cal.rmsError() < 1.5, "rms %.2f", cal.rmsError());
    CHECK(cal.coverage() > 0.95, "coverage %.3f", cal.coverage());

    // Inverse map vs truth over the projector interior.
    double sum = 0, worst = 0;
    int n = 0;
    for (int y = 20; y < proj.height - 20; y += 9)
        for (int x = 20; x < proj.width - 20; x += 9) {
            std::vector<cv::Point2f> in{{x + 0.5f, y + 0.5f}}, out;
            cv::perspectiveTransform(in, out, s.Hpc);
            const double e = std::hypot(cal.projectorToCameraX().at<float>(y, x) - out[0].x,
                                        cal.projectorToCameraY().at<float>(y, x) - out[0].y);
            sum += e;
            worst = std::max(worst, e);
            ++n;
        }
    std::printf("  projector->camera map: mean err %.2f cam px, worst %.2f\n", sum / n, worst);
    CHECK(sum / n < 1.0, "mean inverse error %.2f", sum / n);

    // A camera-space mask lands where it should in projector space.
    cv::Mat camMask(cam, CV_8U, cv::Scalar(0));
    cv::Mat projTruth(proj, CV_8U, cv::Scalar(0));
    cv::rectangle(projTruth, cv::Rect(proj.width / 3, proj.height / 3, proj.width / 4, proj.height / 4), 255, -1);
    cv::warpPerspective(projTruth, camMask, s.Hpc, cam, cv::INTER_NEAREST);
    cv::Mat back = cal.warpCameraToProjector(camMask, cv::INTER_NEAREST);
    cv::Mat diff;
    cv::bitwise_xor(back, projTruth, diff);
    const double iouErr = double(cv::countNonZero(diff)) / cv::countNonZero(projTruth);
    std::printf("  mask round trip mismatch %.2f%%\n", 100 * iouErr);
    CHECK(iouErr < 0.05, "mask mismatch %.3f", iouErr);

    // Save and load.
    const std::string path = "pm_test_calibration.bin";
    CHECK(cal.save(path), "save");
    pm::Calibration loaded;
    CHECK(loaded.load(path), "load");
    CHECK(cv::norm(loaded.projectorToCameraX(), cal.projectorToCameraX(), cv::NORM_INF) < 1e-4, "load mismatch");
    std::remove(path.c_str());

    auto ms = [](auto a, auto b) { return std::chrono::duration<double, std::milli>(b - a).count(); };
    std::printf("  timings: simulate %.0f ms, decode %.0f ms, build %.0f ms\n", ms(t0, t1), ms(t1, t2), ms(t2, t3));
}

// A box standing in front of the wall: the projector's light that hits it shows up in the camera
// well away from where the wall would put it (over 100 projector px of parallax), and a few
// pixels per frame are garbage (decode noise). The box must be kept as a surface of its own.
static void testParallax() {
    const cv::Size proj(1920, 1080), cam(1280, 720);
    Scene s = makeScene(proj, cam, {{150, 95}, {1150, 70}, {1185, 650}, {105, 620}});
    const cv::Rect boxP(760, 420, 420, 300);  // part of the projector image that lands on the box
    cv::Mat shift = (cv::Mat_<double>(3, 3) << 1.04, 0, -20, 0, 1.04, 62, 0, 0, 1);
    const cv::Mat Hbox = shift * s.Hpc;  // projector -> camera on the box's face
    std::vector<cv::Point2f> pq = {{float(boxP.x), float(boxP.y)}, {float(boxP.br().x), float(boxP.y)},
                                   {float(boxP.br().x), float(boxP.br().y)}, {float(boxP.x), float(boxP.br().y)}},
                             boxCam, wallCam;
    cv::perspectiveTransform(pq, boxCam, Hbox);
    cv::perspectiveTransform(pq, wallCam, s.Hpc);
    cv::Mat boxMask(cam, CV_8U, cv::Scalar(0));
    std::vector<cv::Point> bc;
    for (auto& p : boxCam) bc.emplace_back(int(std::lround(p.x)), int(std::lround(p.y)));
    cv::fillPoly(boxMask, std::vector<std::vector<cv::Point>>{bc}, 255);
    cv::RNG noiseRng(99);
    auto capture = [&](const cv::Mat& pattern) {
        cv::Mat wallPat = pattern.clone();
        wallPat(boxP).setTo(0);  // the box's shadow on the wall
        cv::Mat wall = s.capture(wallPat), box;
        cv::Mat warped;
        cv::warpPerspective(pattern, warped, Hbox, cam, cv::INTER_AREA, cv::BORDER_CONSTANT, 0);
        warped.convertTo(box, CV_8U, 0.9 * s.gain / 255.0, s.ambient);
        cv::GaussianBlur(box, box, cv::Size(0, 0), 0.8);
        box.copyTo(wall, boxMask);
        for (int i = 0; i < cam.area() / 400; ++i)  // garbage pixels
            wall.at<uchar>(noiseRng.uniform(0, cam.height), noiseRng.uniform(0, cam.width)) = uchar(noiseRng.uniform(0, 256));
        return wall;
    };
    pm::GrayCode gc(proj.width, proj.height);
    std::vector<cv::Mat> caps;
    for (int i = 0; i < gc.patternCount(); ++i) caps.push_back(capture(gc.pattern(i)));
    const pm::DecodeResult d = gc.decode(caps);
    const cv::Mat Hcb = Hbox.inv(), Hcw = s.Hpc.inv();
    std::vector<cv::Point2f> c0, c1;
    cv::perspectiveTransform(std::vector<cv::Point2f>{boxCam[0]}, c0, Hcw);
    std::printf("  box parallax: %.0f projector px\n", cv::norm(c0[0] - pq[0]));
    CHECK(cv::norm(c0[0] - pq[0]) > 100, "parallax too small");

    // The box's own outline, slightly inside its face as a detector would draw it.
    std::vector<cv::Point2f> outline;
    const cv::Point2f mid = (boxCam[0] + boxCam[2]) * 0.5f;
    for (auto& p : boxCam) outline.push_back(p + (mid - p) * 0.03f);
    std::vector<cv::Point2f> want;
    cv::perspectiveTransform(outline, want, Hcb);

    double err[2] = {0, 0};
    for (int legacy = 0; legacy < 2; ++legacy) {
        pm::CalibrationOptions o;
        o.legacyGlobalRejection = legacy;
        pm::Calibration cal;
        CHECK(cal.build(d, proj, o), "build failed");
        // Point by point on the box face and the wall.
        std::vector<double> boxErr, wallErr;
        for (int y = 0; y < cam.height; y += 3)
            for (int x = 0; x < cam.width; x += 3) {
                if (!d.valid.at<uchar>(y, x)) continue;
                const bool onBox = boxMask.at<uchar>(y, x) && cv::pointPolygonTest(boxCam, {float(x), float(y)}, true) > 3;
                std::vector<cv::Point2f> t;
                cv::perspectiveTransform(std::vector<cv::Point2f>{{x + 0.5f, y + 0.5f}}, t, onBox ? Hcb : Hcw);
                const cv::Point2f q = cal.cameraToProjector({float(x), float(y)});
                (onBox ? boxErr : wallErr).push_back(cv::norm(q - t[0]));
            }
        std::sort(boxErr.begin(), boxErr.end());
        std::sort(wallErr.begin(), wallErr.end());
        const auto mapped = cal.outlineToProjector(outline);
        double worst = 0;
        for (size_t i = 0; i < want.size(); ++i) worst = std::max(worst, double(cv::norm(mapped[i] - want[i])));
        err[legacy] = worst;
        // Projector cells on the box look at the box, not the wall.
        double inv = 0;
        int n = 0;
        for (int y = boxP.y + 20; y < boxP.br().y - 20; y += 11)
            for (int x = boxP.x + 20; x < boxP.br().x - 20; x += 11) {
                std::vector<cv::Point2f> t;
                cv::perspectiveTransform(std::vector<cv::Point2f>{{x + 0.5f, y + 0.5f}}, t, Hbox);
                inv += std::hypot(cal.projectorToCameraX().at<float>(y, x) - t[0].x, cal.projectorToCameraY().at<float>(y, x) - t[0].y);
                ++n;
            }
        std::printf("  %s: box median %.1f px, wall median %.1f px, box outline worst %.1f px, box cells -> camera %.2f px, dropped %.1f%%\n",
                    legacy ? "old rule" : "new rule", boxErr[boxErr.size() / 2], wallErr[wallErr.size() / 2], worst, inv / n,
                    100 * cal.rejected());
        if (!legacy) {
            CHECK(boxErr[boxErr.size() / 2] < 3, "box median %.1f", boxErr[boxErr.size() / 2]);
            CHECK(boxErr[boxErr.size() * 95 / 100] < 8, "box p95 %.1f", boxErr[boxErr.size() * 95 / 100]);
            CHECK(wallErr[wallErr.size() / 2] < 3, "wall median %.1f", wallErr[wallErr.size() / 2]);
            CHECK(worst < 6, "box outline off by %.1f projector px", worst);
            CHECK(inv / n < 1.5, "box cells map %.2f camera px off", inv / n);
            CHECK(cal.rejected() > 0.001, "noise not dropped");
            // The lit region reaches the box.
            const auto lit = cal.litOutline();
            CHECK(lit.size() >= 3 && cv::pointPolygonTest(lit, boxCam[2] + (mid - boxCam[2]) * 0.05f, false) >= 0,
                  "lit outline misses the box");
            // Saved and loaded, the box is still its own surface.
            const std::string path = "pm_test_parallax.bin";
            CHECK(cal.save(path), "save");
            pm::Calibration loaded;
            CHECK(loaded.load(path), "load");
            const auto again = loaded.outlineToProjector(outline);
            double w2 = 0;
            for (size_t i = 0; i < want.size(); ++i) w2 = std::max(w2, double(cv::norm(again[i] - want[i])));
            CHECK(w2 < 6, "after load, box outline off by %.1f", w2);
            CHECK(cv::countNonZero(loaded.litMask()) == cv::countNonZero(cal.litMask()), "lit mask not saved");
            std::remove(path.c_str());
        }
    }
    CHECK(err[1] > 30, "the old rule should miss the box (%.1f px)", err[1]);
}

static bool hasHint(const pm::PlacementReport& r, pm::HintKind k) {
    for (auto& h : r.hints)
        if (h.kind == k) return true;
    return false;
}

static void testPlacement() {
    const cv::Size proj(1280, 720), cam(960, 720);
    const float W = 960, H = 720;
    cv::Mat pattern = pm::placementPattern(proj);

    Scene good = makeScene(proj, cam, {{0.12f * W, 0.13f * H}, {0.9f * W, 0.1f * H}, {0.9f * W, 0.88f * H},
                                       {0.1f * W, 0.86f * H}});
    auto r = pm::analyzePlacement(good.capture(pattern));
    std::printf("  good: found=%d ready=%d area=%.2f sharp=%.2f bright=%.0f hint='%s'\n", r.found, r.ready,
                r.areaShare, r.sharpness, r.brightness, r.hints[0].text.c_str());
    CHECK(r.ready, "expected ready");
    CHECK(r.corners.size() == 4 && std::abs(r.corners[0].x - 0.12f * W) < 12 && std::abs(r.corners[0].y - 0.13f * H) < 12,
          "corner TL (%.0f, %.0f)", r.corners.empty() ? -1.f : r.corners[0].x, r.corners.empty() ? -1.f : r.corners[0].y);

    Scene cutLeft = makeScene(proj, cam, {{-0.2f * W, 0.13f * H}, {0.7f * W, 0.1f * H}, {0.7f * W, 0.88f * H},
                                          {-0.2f * W, 0.86f * H}});
    r = pm::analyzePlacement(cutLeft.capture(pattern));
    CHECK(hasHint(r, pm::HintKind::TurnLeft) && !r.ready, "expected TurnLeft, got '%s'", r.hints[0].text.c_str());

    Scene cutTop = makeScene(proj, cam, {{0.1f * W, -0.2f * H}, {0.9f * W, -0.2f * H}, {0.9f * W, 0.7f * H},
                                         {0.1f * W, 0.7f * H}});
    r = pm::analyzePlacement(cutTop.capture(pattern));
    CHECK(hasHint(r, pm::HintKind::TiltUp), "expected TiltUp, got '%s'", r.hints[0].text.c_str());

    Scene tooClose = makeScene(proj, cam, {{-0.1f * W, -0.1f * H}, {1.1f * W, -0.1f * H}, {1.1f * W, 1.1f * H},
                                           {-0.1f * W, 1.1f * H}});
    r = pm::analyzePlacement(tooClose.capture(pattern));
    CHECK(hasHint(r, pm::HintKind::MoveBack), "expected MoveBack, got '%s'", r.hints[0].text.c_str());

    Scene small = makeScene(proj, cam, {{0.4f * W, 0.4f * H}, {0.6f * W, 0.4f * H}, {0.6f * W, 0.6f * H},
                                        {0.4f * W, 0.6f * H}});
    r = pm::analyzePlacement(small.capture(pattern));
    CHECK(hasHint(r, pm::HintKind::MoveCloser), "expected MoveCloser, got '%s'", r.hints[0].text.c_str());

    Scene soft = good;
    soft.blur = 1.5;
    r = pm::analyzePlacement(soft.capture(pattern));
    std::printf("  slightly soft: sharpness %.2f\n", r.sharpness);
    CHECK(r.ready, "slightly soft image should still pass, got '%s'", r.hints[0].text.c_str());

    Scene blurry = good;
    blurry.blur = 4;
    r = pm::analyzePlacement(blurry.capture(pattern));
    std::printf("  blurry: sharpness %.2f\n", r.sharpness);
    CHECK(hasHint(r, pm::HintKind::Focus), "expected Focus, sharpness %.1f, got '%s'", r.sharpness, r.hints[0].text.c_str());

    cv::Mat dark(cam, CV_8U, cv::Scalar(15));
    r = pm::analyzePlacement(dark);
    CHECK(hasHint(r, pm::HintKind::NotFound), "expected NotFound, got '%s'", r.hints[0].text.c_str());

    // Projector not showing our window: the "grid" frame equals the "black" frame.
    cv::Mat desktop = good.capture(cv::Mat(proj, CV_8U, cv::Scalar(200)));
    r = pm::analyzePlacement(desktop, desktop);
    CHECK(hasHint(r, pm::HintKind::NotFound) && r.hints[0].text.find("isn't showing the grid") != std::string::npos,
          "expected the not-showing hint, got '%s'", r.hints[0].text.c_str());
    // With a real black reference the grid is still found.
    r = pm::analyzePlacement(good.capture(pattern), good.capture(cv::Mat::zeros(proj, CV_8U)));
    CHECK(r.ready, "expected ready with ambient, got '%s'", r.hints[0].text.c_str());
}

static void testOutlines() {
    const cv::Size image(1280, 720);
    const cv::Rect box(300, 200, 400, 300);

    // A box-sized mask at lower resolution, as a model returns it: an ellipse plus a stray speck.
    cv::Mat mask(150, 200, CV_8U, cv::Scalar(0));
    cv::ellipse(mask, {100, 75}, {80, 55}, 0, 0, 360, 255, -1);
    cv::circle(mask, {5, 5}, 2, 255, -1);
    const pm::Outline o = pm::maskToOutline(mask, box, image);
    const pm::Outline truth = [] {
        pm::Outline t;
        for (int i = 0; i < 360; i += 2)
            t.emplace_back(float(500 + 160 * std::cos(i * CV_PI / 180)), float(350 + 110 * std::sin(i * CV_PI / 180)));
        return t;
    }();
    const double iou = pm::outlineOverlap(o, truth, image);
    std::printf("  ellipse mask: %d points, overlap with truth %.3f\n", int(o.size()), iou);
    CHECK(o.size() >= 8 && o.size() < 80, "points %d", int(o.size()));
    CHECK(iou > 0.96, "overlap %.3f", iou);

    // A mask the size of the image ignores the box.
    cv::Mat full(image, CV_8U, cv::Scalar(0));
    cv::rectangle(full, box, 255, -1);
    const pm::Outline r = pm::maskToOutline(full, cv::Rect(0, 0, 10, 10), image);
    CHECK(r.size() == 4 && cv::boundingRect(r).tl() == box.tl(), "rectangle has %d points", int(r.size()));

    // A box hanging off the image is clipped, not shifted.
    const pm::Outline clipped = pm::maskToOutline(cv::Mat(50, 50, CV_8U, cv::Scalar(255)), {-100, 600, 300, 300}, image);
    CHECK(!clipped.empty() && cv::boundingRect(clipped) == cv::Rect(0, 600, 200, 120), "clipped outline is wrong");

    // Nothing useful in, nothing out.
    CHECK(pm::maskToOutline(cv::Mat(50, 50, CV_8U, cv::Scalar(0)), box, image).empty(), "empty mask");
    CHECK(pm::maskToOutline(cv::Mat(50, 50, CV_8U, cv::Scalar(255)), {10, 10, 5, 5}, image).empty(), "tiny mask");
    CHECK(pm::maskToOutline(cv::Mat(), box, image).empty(), "missing mask");
    CHECK(pm::polygonToOutline({{1, 1}, {50, 50}}, image).empty(), "two-point polygon");

    const pm::Outline poly = pm::polygonToOutline({{100, 100}, {400, 100}, {400, 300}, {100, 300}}, image);
    CHECK(poly.size() == 4, "polygon has %d points", int(poly.size()));

    // Without calibration the image is stretched over the projector.
    const pm::Outline stretched = pm::outlineToProjector(poly, image, pm::Calibration(), {1920, 1080});
    CHECK(stretched.size() == 4 && cv::boundingRect(stretched).tl() == cv::Point(150, 150), "stretch is wrong");

    // With calibration it lands where the projector would have to draw it.
    Scene s = makeScene({1920, 1080}, image, {{150, 95}, {1150, 70}, {1185, 650}, {105, 620}});
    pm::GrayCode gc(1920, 1080);
    std::vector<cv::Mat> caps;
    for (int i = 0; i < gc.patternCount(); ++i) caps.push_back(s.capture(gc.pattern(i)));
    pm::Calibration cal;
    CHECK(cal.build(gc.decode(caps), {1920, 1080}), "build failed");
    pm::Outline expected;
    cv::perspectiveTransform(truth, expected, s.Hpc.inv());
    const double mapped = pm::outlineOverlap(pm::outlineToProjector(o, image, cal, {1920, 1080}), expected, {1920, 1080});
    // The same outline found in a half-size photo maps to the same place.
    pm::Outline half;
    for (const auto& p : o) half.push_back(p * 0.5f);
    const double mappedHalf =
        pm::outlineOverlap(pm::outlineToProjector(half, {640, 360}, cal, {1920, 1080}), expected, {1920, 1080});
    std::printf("  mapped to projector: overlap %.3f, from half-size image %.3f\n", mapped, mappedHalf);
    CHECK(mapped > 0.95, "mapped overlap %.3f", mapped);
    CHECK(mappedHalf > 0.95, "mapped overlap (half) %.3f", mappedHalf);

    const cv::Mat drawn = pm::renderOutlines({poly}, {cv::Scalar(0, 0, 255)}, image, 3);
    CHECK(drawn.at<cv::Vec3b>(100, 250)[2] > 200, "outline not drawn");
    CHECK(drawn.at<cv::Vec3b>(200, 250)[2] > 20 && drawn.at<cv::Vec3b>(200, 250)[2] < 100, "fill not faint");
    CHECK(drawn.at<cv::Vec3b>(500, 900) == cv::Vec3b(0, 0, 0), "background not black");
}

static void testStillCamera() {
    const std::string path = "pm_test_still.PNG";
    cv::Mat img(48, 64, CV_8UC3, cv::Scalar(10, 120, 240));
    std::vector<uchar> png;
    cv::imencode(".png", img, png);
    std::FILE* f = std::fopen(path.c_str(), "wb");
    CHECK(f != nullptr, "could not write the test image");
    if (!f) return;
    std::fwrite(png.data(), 1, png.size(), f);
    std::fclose(f);

    pm::Camera cam;
    cv::Mat got;
    uint64_t id = 0;
    CHECK(cam.open(path), "open still: %s", cam.lastError().c_str());
    CHECK(cam.isOpen() && cam.latest(got, &id) && id > 0, "no frame from still");
    CHECK(got.size() == img.size() && cv::norm(got, img, cv::NORM_INF) == 0, "still differs");
    CHECK(!cam.open("pm_no_such_file.jpg"), "missing file should fail");
    CHECK(!cam.lastError().empty() && !cam.isOpen(), "missing file should report an error");
    CHECK(!cam.latest(got), "old frame survived a failed open");
    std::remove(path.c_str());
}

// Distance beyond an object (for effects that spread) and the soft projectable-area mask.
static void testSpread() {
    const pm::Outline square = {{100, 100}, {200, 100}, {200, 200}, {100, 200}};
    cv::Rect box;
    double maxD = 0;
    cv::Mat d = pm::outsideDistance(square, 50, 1024, &box, &maxD);
    CHECK(!d.empty() && d.type() == CV_32F, "outside distance type");
    CHECK(box == cv::Rect(50, 50, 201, 201), "grown box (boundingRect counts both ends) %d %d %d %d", box.x, box.y, box.width, box.height);
    auto at = [&](double x, double y) { return d.at<float>(int(y - box.y), int(x - box.x)) * maxD; };
    CHECK(at(150, 150) < 0.5, "inside is 0: %.2f", at(150, 150));
    CHECK(std::abs(at(150, 70) - 30) < 2, "30 px above: %.2f", at(150, 70));
    CHECK(std::abs(at(230, 150) - 30) < 2, "30 px right: %.2f", at(230, 150));
    CHECK(std::abs(maxD - 50 * std::sqrt(2.0)) < 3, "max is the corner: %.1f", maxD);
    // Downscaled for big objects, still in pixels.
    cv::Mat small = pm::outsideDistance(square, 50, 64, &box, &maxD);
    CHECK(small.cols == 64 && std::abs(maxD - 50 * std::sqrt(2.0)) < 6, "scaled %d %.1f", small.cols, maxD);

    cv::Mat m = pm::polygonMask(square, {300, 300}, 10);
    CHECK(m.at<uchar>(150, 150) == 255, "mask centre");
    CHECK(m.at<uchar>(150, 95) == 0 && m.at<uchar>(150, 205) == 0, "nothing past the polygon");
    CHECK(m.at<uchar>(150, 104) > 0 && m.at<uchar>(150, 104) < 200, "soft edge %d", m.at<uchar>(150, 104));
}

int main() {
    std::printf("Gray code identity\n");
    testGrayIdentity();
    std::printf("Simulated calibration (small)\n");
    testSimulatedCalibration({1280, 720}, {960, 720});
    std::printf("Simulated calibration (1080p projector, 720p camera)\n");
    testSimulatedCalibration({1920, 1080}, {1280, 720});
    std::printf("Box in front of the wall\n");
    testParallax();
    std::printf("Placement guidance\n");
    testPlacement();
    std::printf("Object outlines\n");
    testOutlines();
    std::printf("Still image as camera\n");
    testStillCamera();
    std::printf("Spread beyond an object\n");
    testSpread();
    std::printf(failures ? "\n%d FAILURE(S)\n" : "\nALL PASSED\n", failures);
    return failures ? 1 : 0;
}
