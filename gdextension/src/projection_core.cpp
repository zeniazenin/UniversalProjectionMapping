#include "projection_core.h"

#include "pm/display.hpp"
#include "pm/placement.hpp"

#include <godot_cpp/classes/project_settings.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/utility_functions.hpp>

#include <opencv2/imgcodecs.hpp>
#include <opencv2/imgproc.hpp>

#include <chrono>
#include <cstdio>
#include <cstring>

namespace godot {
namespace {

// cv::Mat (8-bit gray, BGR or BGRA) -> Godot RGB8 image.
Ref<Image> matToImage(const cv::Mat& mat) {
    if (mat.empty()) return Ref<Image>();
    cv::Mat rgb;
    switch (mat.channels()) {
        case 1: cv::cvtColor(mat, rgb, cv::COLOR_GRAY2RGB); break;
        case 3: cv::cvtColor(mat, rgb, cv::COLOR_BGR2RGB); break;
        case 4: cv::cvtColor(mat, rgb, cv::COLOR_BGRA2RGB); break;
        default: return Ref<Image>();
    }
    PackedByteArray bytes;
    bytes.resize(int64_t(rgb.total() * 3));
    if (rgb.isContinuous()) {
        std::memcpy(bytes.ptrw(), rgb.data, rgb.total() * 3);
    } else {
        for (int y = 0; y < rgb.rows; ++y)
            std::memcpy(bytes.ptrw() + size_t(y) * rgb.cols * 3, rgb.ptr(y), size_t(rgb.cols) * 3);
    }
    return Image::create_from_data(rgb.cols, rgb.rows, false, Image::FORMAT_RGB8, bytes);
}

// Godot image -> cv::Mat (BGR, 8-bit). Copies.
cv::Mat imageToMat(const Ref<Image>& image) {
    if (image.is_null() || image->is_empty()) return cv::Mat();
    Ref<Image> img = image->duplicate();
    if (img->is_compressed()) img->decompress();
    img->convert(Image::FORMAT_RGB8);
    PackedByteArray data = img->get_data();
    cv::Mat rgb(img->get_height(), img->get_width(), CV_8UC3, const_cast<uint8_t*>(data.ptr()));
    cv::Mat bgr;
    cv::cvtColor(rgb, bgr, cv::COLOR_RGB2BGR);  // copies out of the Godot buffer
    return bgr;
}

pm::Outline toOutline(const PackedVector2Array& pts) {
    pm::Outline out;
    out.reserve(size_t(pts.size()));
    for (int64_t i = 0; i < pts.size(); ++i) out.emplace_back(float(pts[i].x), float(pts[i].y));
    return out;
}

PackedVector2Array fromOutline(const pm::Outline& outline) {
    PackedVector2Array out;
    for (const auto& p : outline) out.push_back(Vector2(p.x, p.y));
    return out;
}

cv::Size toSize(const Vector2i& v) { return cv::Size(v.x, v.y); }

std::string toStd(const String& s) { return std::string(s.utf8().get_data()); }

std::string globalizePath(const String& path) {
    return toStd(ProjectSettings::get_singleton()->globalize_path(path));
}

const char* hintName(pm::HintKind k) {
    switch (k) {
        case pm::HintKind::NotFound: return "not_found";
        case pm::HintKind::TurnLeft: return "turn_left";
        case pm::HintKind::TurnRight: return "turn_right";
        case pm::HintKind::TiltUp: return "tilt_up";
        case pm::HintKind::TiltDown: return "tilt_down";
        case pm::HintKind::MoveBack: return "move_back";
        case pm::HintKind::MoveCloser: return "move_closer";
        case pm::HintKind::Focus: return "focus";
        case pm::HintKind::TooBright: return "too_bright";
        case pm::HintKind::TooDark: return "too_dark";
        case pm::HintKind::Good: return "good";
    }
    return "unknown";
}

}  // namespace

ProjectionCore::ProjectionCore() = default;
ProjectionCore::~ProjectionCore() { camera_.close(); }

namespace {
uint64_t simFrameClock() {
    using namespace std::chrono;
    return uint64_t(duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count() / 33);
}
}  // namespace

bool ProjectionCore::open_camera(const String& source, int width, int height) {
    camera_.close();
    sim_ = (source == "sim");
    if (sim_) return true;
    return camera_.open(toStd(source), width, height);
}

PackedStringArray ProjectionCore::list_cameras() const {
    PackedStringArray out;
    for (const std::string& n : pm::listCameras()) out.push_back(String::utf8(n.c_str()));
    return out;
}

Array ProjectionCore::monitor_rects() const {
    Array out;
    for (const cv::Rect& r : pm::monitorRects()) out.push_back(Rect2i(r.x, r.y, r.width, r.height));
    return out;
}

Array ProjectionCore::monitors() const {
    Array out;
    for (const pm::MonitorInfo& m : pm::monitors()) {
        Dictionary d;
        d["rect"] = Rect2i(m.rect.x, m.rect.y, m.rect.width, m.rect.height);
        d["name"] = String::utf8(m.name.c_str());
        d["id"] = String::utf8(m.id.c_str());
        d["device"] = String::utf8(m.device.c_str());
        d["mirrors"] = m.mirrors;
        out.push_back(d);
    }
    return out;
}

Dictionary ProjectionCore::window_state(int64_t native_handle) const {
    const pm::WindowState s = pm::windowState(native_handle);
    Dictionary d;
    d["valid"] = s.valid;
    d["visible"] = s.visible;
    d["minimized"] = s.minimized;
    d["rect"] = Rect2i(s.rect.x, s.rect.y, s.rect.width, s.rect.height);
    return d;
}

Array ProjectionCore::list_camera_devices() const {
    Array out;
    for (const pm::CameraDevice& c : pm::listCameraDevices()) {
        Dictionary d;
        d["name"] = String::utf8(c.name.c_str());
        d["id"] = String::utf8(c.id.c_str());
        out.push_back(d);
    }
    return out;
}

void ProjectionCore::close_camera() {
    camera_.close();
    sim_ = false;
}
bool ProjectionCore::is_camera_open() const { return sim_ || camera_.isOpen(); }
String ProjectionCore::camera_error() const { return String::utf8(camera_.lastError().c_str()); }
int ProjectionCore::get_frame_id() const { return int(sim_ ? simFrameClock() : camera_.frameCount()); }

bool ProjectionCore::latestFrame(cv::Mat& out, uint64_t* id) const {
    if (!sim_) return camera_.latest(out, id);
    const cv::Size cam(1280, 720);
    cv::Mat projected = simProjected_.empty() ? cv::Mat(720, 1280, CV_8UC1, cv::Scalar(0)) : simProjected_;
    const float w = float(projected.cols), h = float(projected.rows);
    const std::vector<cv::Point2f> src = {{0, 0}, {w, 0}, {w, h}, {0, h}};
    const std::vector<cv::Point2f> dst = {{150, 95}, {1150, 70}, {1185, 650}, {105, 620}};
    cv::Mat warped, f;
    cv::warpPerspective(projected, warped, cv::getPerspectiveTransform(src, dst), cam, cv::INTER_AREA);
    warped.convertTo(f, CV_32F, 200.0 / 255.0, 18.0);
    cv::GaussianBlur(f, f, cv::Size(0, 0), 0.8);
    cv::Mat noise(cam, CV_32F);
    simRng_.fill(noise, cv::RNG::NORMAL, 0, 3);
    f += noise;
    cv::Mat gray;
    f.convertTo(gray, CV_8U);
    cv::cvtColor(gray, out, cv::COLOR_GRAY2BGR);
    if (id) *id = simFrameClock();
    return true;
}

void ProjectionCore::sim_set_projected(const Ref<Image>& image) {
    cv::Mat bgr = imageToMat(image);
    if (bgr.empty()) {
        simProjected_.release();
        return;
    }
    cv::cvtColor(bgr, simProjected_, cv::COLOR_BGR2GRAY);
}

Ref<Image> ProjectionCore::get_camera_frame() const {
    cv::Mat f;
    if (!latestFrame(f)) return Ref<Image>();
    return matToImage(f);
}

bool ProjectionCore::set_auto_exposure(bool enabled) { return sim_ || camera_.setAutoExposure(enabled); }

Ref<Image> ProjectionCore::placement_pattern(int w, int h) const {
    return matToImage(pm::placementPattern(cv::Size(w, h)));
}

void ProjectionCore::capture_ambient() {
    cv::Mat f;
    if (latestFrame(f)) ambient_ = f;
}

Dictionary ProjectionCore::analyze_placement() {
    Dictionary out;
    cv::Mat f;
    if (!latestFrame(f)) {
        out["found"] = false;
        out["ready"] = false;
        Array hints;
        Dictionary h;
        h["kind"] = "no_camera";
        h["text"] = "Waiting for the camera";
        hints.push_back(h);
        out["hints"] = hints;
        return out;
    }
    const pm::PlacementReport r = pm::analyzePlacement(f, ambient_);
    out["found"] = r.found;
    out["ready"] = r.ready;
    out["area_share"] = r.areaShare;
    out["sharpness"] = r.sharpness;
    out["brightness"] = r.brightness;
    Array corners;
    for (const auto& c : r.corners) corners.push_back(Vector2(c.x, c.y));
    out["corners"] = corners;
    out["camera_size"] = Vector2(f.cols, f.rows);
    Array hints;
    for (const auto& hint : r.hints) {
        Dictionary h;
        h["kind"] = hintName(hint.kind);
        h["text"] = String::utf8(hint.text.c_str());
        hints.push_back(h);
    }
    out["hints"] = hints;
    return out;
}

void ProjectionCore::calibration_begin(int w, int h) {
    gray_ = std::make_unique<pm::GrayCode>(w, h);
    captures_.clear();
}

int ProjectionCore::calibration_pattern_count() const { return gray_ ? gray_->patternCount() : 0; }

Ref<Image> ProjectionCore::calibration_pattern(int index) const {
    if (!gray_ || index < 0 || index >= gray_->patternCount()) return Ref<Image>();
    return matToImage(gray_->pattern(index));
}

bool ProjectionCore::calibration_capture(int min_frame_id) {
    cv::Mat f;
    uint64_t id = 0;
    if (!latestFrame(f, &id) || id < uint64_t(min_frame_id)) return false;
    cv::Mat g;
    cv::cvtColor(f, g, cv::COLOR_BGR2GRAY);
    captures_.push_back(g);
    return true;
}

int ProjectionCore::calibration_captured_count() const { return int(captures_.size()); }

Dictionary ProjectionCore::calibration_solve() {
    Dictionary out;
    out["ok"] = false;
    if (!gray_ || int(captures_.size()) != gray_->patternCount()) {
        out["error"] = "Not all calibration patterns were captured";
        return out;
    }
    if (!capture_dump_dir_.empty()) {
        for (size_t i = 0; i < captures_.size(); ++i) {
            char name[32];
            std::snprintf(name, sizeof(name), "/cap_%02d.png", int(i));
            cv::imwrite(capture_dump_dir_ + name, captures_[i]);
        }
    }
    const pm::DecodeResult d = gray_->decode(captures_);
    out["decoded_share"] = d.validFraction;
    pm::Calibration cal;
    if (!cal.build(d, cv::Size(gray_->projectorWidth(), gray_->projectorHeight()))) {
        out["error"] = "Too few camera pixels decoded. Check that the camera sees the projection and the room is dark enough.";
        return out;
    }
    calibration_ = std::move(cal);
    captures_.clear();
    out["ok"] = true;
    out["rms_error"] = calibration_.rmsError();
    out["coverage"] = calibration_.coverage();
    out["filled"] = calibration_.filled();
    out["rejected"] = calibration_.rejected();
    return out;
}

void ProjectionCore::set_capture_dump_dir(const String& dir) { capture_dump_dir_ = dir.is_empty() ? std::string() : globalizePath(dir); }

bool ProjectionCore::has_calibration() const { return calibration_.isValid(); }

Dictionary ProjectionCore::calibration_info() const {
    Dictionary out;
    out["valid"] = calibration_.isValid();
    if (!calibration_.isValid()) return out;
    out["projector_size"] = Vector2(calibration_.projectorSize().width, calibration_.projectorSize().height);
    out["camera_size"] = Vector2(calibration_.cameraSize().width, calibration_.cameraSize().height);
    out["rms_error"] = calibration_.rmsError();
    out["coverage"] = calibration_.coverage();
    out["filled"] = calibration_.filled();
    out["rejected"] = calibration_.rejected();
    return out;
}

PackedVector2Array ProjectionCore::calibration_lit_outline() const {
    PackedVector2Array out;
    if (!calibration_.isValid()) return out;
    for (const auto& p : calibration_.litOutline()) out.push_back(Vector2(p.x, p.y));
    return out;
}

bool ProjectionCore::save_calibration(const String& path) const { return calibration_.save(globalizePath(path)); }
bool ProjectionCore::load_calibration(const String& path) { return calibration_.load(globalizePath(path)); }

Ref<Image> ProjectionCore::calibration_coverage_image() const { return matToImage(calibration_.coverageImage()); }

Ref<Image> ProjectionCore::warp_camera_image_to_projector(const Ref<Image>& camera_image) const {
    return matToImage(calibration_.warpCameraToProjector(imageToMat(camera_image)));
}

PackedFloat64Array ProjectionCore::calibration_homography() const {
    PackedFloat64Array out;
    const cv::Mat& H = calibration_.homography();
    if (!calibration_.isValid() || H.empty()) return out;
    cv::Mat h;
    H.convertTo(h, CV_64F);
    for (int r = 0; r < 3; ++r)
        for (int c = 0; c < 3; ++c) out.push_back(h.at<double>(r, c));
    return out;
}

Ref<Image> ProjectionCore::warp_perspective(const Ref<Image>& image, const PackedFloat64Array& homography,
                                            const Vector2i& out_size) const {
    if (image.is_null() || image->is_empty() || homography.size() != 9 || out_size.x <= 0 || out_size.y <= 0)
        return Ref<Image>();
    cv::Mat H(3, 3, CV_64F);
    for (int i = 0; i < 9; ++i) H.at<double>(i / 3, i % 3) = homography[i];
    cv::Mat out;
    cv::warpPerspective(imageToMat(image), out, H, cv::Size(out_size.x, out_size.y), cv::INTER_CUBIC,
                        cv::BORDER_CONSTANT, cv::Scalar::all(0));
    return matToImage(out);
}

Ref<Image> ProjectionCore::warp_perspective_masked(const Ref<Image>& image, const PackedFloat64Array& homography,
                                                   const Vector2i& out_size, const PackedVector2Array& keep) const {
    Ref<Image> warped = warp_perspective(image, homography, out_size);
    if (warped.is_null() || keep.size() < 3) return warped;
    // Blank everything outside `keep` (given in source pixels), in the warped picture.
    cv::Mat H(3, 3, CV_64F);
    for (int i = 0; i < 9; ++i) H.at<double>(i / 3, i % 3) = homography[i];
    std::vector<cv::Point2f> src, dst;
    for (int i = 0; i < keep.size(); ++i) src.emplace_back(keep[i].x, keep[i].y);
    cv::perspectiveTransform(src, dst, H);
    std::vector<cv::Point> poly;
    for (const auto& p : dst) poly.emplace_back(int(std::lround(p.x)), int(std::lround(p.y)));
    cv::Mat out = imageToMat(warped), mask(out.size(), CV_8U, cv::Scalar(0));
    cv::fillPoly(mask, std::vector<std::vector<cv::Point>>{poly}, cv::Scalar(255), cv::LINE_AA);
    out.setTo(cv::Scalar::all(0), mask == 0);
    return matToImage(out);
}

Vector2 ProjectionCore::camera_to_projector(const Vector2& p) const {
    const cv::Point2f q = calibration_.cameraToProjector({p.x, p.y});
    return Vector2(q.x, q.y);
}

PackedVector2Array ProjectionCore::mask_to_outline(const Ref<Image>& mask, const Rect2i& box,
                                                   const Vector2i& image_size) const {
    if (mask.is_null() || mask->is_empty()) return PackedVector2Array();
    Ref<Image> img = mask->duplicate();
    if (img->is_compressed()) img->decompress();
    cv::Mat gray;
    if (img->detect_alpha() != Image::ALPHA_NONE) {
        img->convert(Image::FORMAT_RGBA8);
        const PackedByteArray data = img->get_data();
        const cv::Mat rgba(img->get_height(), img->get_width(), CV_8UC4, const_cast<uint8_t*>(data.ptr()));
        cv::extractChannel(rgba, gray, 3);
    } else {
        cv::cvtColor(imageToMat(img), gray, cv::COLOR_BGR2GRAY);
    }
    return fromOutline(pm::maskToOutline(
        gray, cv::Rect(box.position.x, box.position.y, box.size.x, box.size.y), toSize(image_size)));
}

PackedVector2Array ProjectionCore::polygon_to_outline(const PackedVector2Array& polygon,
                                                      const Vector2i& image_size) const {
    return fromOutline(pm::polygonToOutline(toOutline(polygon), toSize(image_size)));
}

PackedVector2Array ProjectionCore::outline_to_projector(const PackedVector2Array& outline, const Vector2i& image_size,
                                                        const Vector2i& projector_size) const {
    return fromOutline(
        pm::outlineToProjector(toOutline(outline), toSize(image_size), calibration_, toSize(projector_size)));
}

double ProjectionCore::outline_overlap(const PackedVector2Array& a, const PackedVector2Array& b,
                                       const Vector2i& image_size) const {
    return pm::outlineOverlap(toOutline(a), toOutline(b), toSize(image_size));
}

Dictionary ProjectionCore::edge_distance(const PackedVector2Array& outline, int max_side) const {
    Dictionary out;
    cv::Rect box;
    double maxDistance = 0;
    cv::Mat d = pm::edgeDistance(toOutline(outline), max_side, &box, &maxDistance);
    if (d.empty()) return out;
    out["image"] = matToImage(d);
    out["box"] = Rect2i(box.x, box.y, box.width, box.height);
    out["max_distance"] = maxDistance;
    return out;
}

Dictionary ProjectionCore::outside_distance(const PackedVector2Array& outline, int margin, int max_side) const {
    Dictionary out;
    cv::Rect box;
    double maxDistance = 0;
    cv::Mat d = pm::outsideDistance(toOutline(outline), margin, max_side, &box, &maxDistance);
    if (d.empty()) return out;
    PackedByteArray bytes;
    bytes.resize(int64_t(d.total() * sizeof(float)));
    for (int y = 0; y < d.rows; ++y)
        std::memcpy(bytes.ptrw() + size_t(y) * d.cols * sizeof(float), d.ptr(y), size_t(d.cols) * sizeof(float));
    out["image"] = Image::create_from_data(d.cols, d.rows, false, Image::FORMAT_RF, bytes);
    out["box"] = Rect2i(box.x, box.y, box.width, box.height);
    out["max_distance"] = maxDistance;
    return out;
}

Ref<Image> ProjectionCore::polygon_mask(const PackedVector2Array& polygon, const Vector2i& size, double feather) const {
    return matToImage(pm::polygonMask(toOutline(polygon), toSize(size), feather));
}

Ref<Image> ProjectionCore::render_outlines(const Array& outlines, const PackedColorArray& colors, const Vector2i& size,
                                           int thickness) const {
    if (size.x < 1 || size.y < 1) return Ref<Image>();
    std::vector<pm::Outline> shapes;
    std::vector<cv::Scalar> bgr;
    for (int64_t i = 0; i < outlines.size(); ++i) {
        shapes.push_back(toOutline(outlines[i]));
        const Color c = i < colors.size() ? colors[i] : Color(1, 1, 1);
        bgr.emplace_back(c.b * 255.0, c.g * 255.0, c.r * 255.0);
    }
    return matToImage(pm::renderOutlines(shapes, bgr, toSize(size), thickness));
}

void ProjectionCore::_bind_methods() {
    ClassDB::bind_method(D_METHOD("list_cameras"), &ProjectionCore::list_cameras);
    ClassDB::bind_method(D_METHOD("monitor_rects"), &ProjectionCore::monitor_rects);
    ClassDB::bind_method(D_METHOD("monitors"), &ProjectionCore::monitors);
    ClassDB::bind_method(D_METHOD("calibration_homography"), &ProjectionCore::calibration_homography);
    ClassDB::bind_method(D_METHOD("calibration_lit_outline"), &ProjectionCore::calibration_lit_outline);
    ClassDB::bind_method(D_METHOD("warp_perspective_masked", "image", "homography", "out_size", "keep"), &ProjectionCore::warp_perspective_masked);
    ClassDB::bind_method(D_METHOD("warp_perspective", "image", "homography", "out_size"), &ProjectionCore::warp_perspective);
    ClassDB::bind_method(D_METHOD("window_state", "native_handle"), &ProjectionCore::window_state);
    ClassDB::bind_method(D_METHOD("list_camera_devices"), &ProjectionCore::list_camera_devices);
    ClassDB::bind_method(D_METHOD("open_camera", "source", "width", "height"), &ProjectionCore::open_camera, DEFVAL(0), DEFVAL(0));
    ClassDB::bind_method(D_METHOD("close_camera"), &ProjectionCore::close_camera);
    ClassDB::bind_method(D_METHOD("is_camera_open"), &ProjectionCore::is_camera_open);
    ClassDB::bind_method(D_METHOD("camera_error"), &ProjectionCore::camera_error);
    ClassDB::bind_method(D_METHOD("get_frame_id"), &ProjectionCore::get_frame_id);
    ClassDB::bind_method(D_METHOD("get_camera_frame"), &ProjectionCore::get_camera_frame);
    ClassDB::bind_method(D_METHOD("set_auto_exposure", "enabled"), &ProjectionCore::set_auto_exposure);
    ClassDB::bind_method(D_METHOD("sim_set_projected", "image"), &ProjectionCore::sim_set_projected);

    ClassDB::bind_method(D_METHOD("placement_pattern", "projector_width", "projector_height"), &ProjectionCore::placement_pattern);
    ClassDB::bind_method(D_METHOD("capture_ambient"), &ProjectionCore::capture_ambient);
    ClassDB::bind_method(D_METHOD("analyze_placement"), &ProjectionCore::analyze_placement);

    ClassDB::bind_method(D_METHOD("calibration_begin", "projector_width", "projector_height"), &ProjectionCore::calibration_begin);
    ClassDB::bind_method(D_METHOD("calibration_pattern_count"), &ProjectionCore::calibration_pattern_count);
    ClassDB::bind_method(D_METHOD("calibration_pattern", "index"), &ProjectionCore::calibration_pattern);
    ClassDB::bind_method(D_METHOD("calibration_capture", "min_frame_id"), &ProjectionCore::calibration_capture);
    ClassDB::bind_method(D_METHOD("calibration_captured_count"), &ProjectionCore::calibration_captured_count);
    ClassDB::bind_method(D_METHOD("calibration_solve"), &ProjectionCore::calibration_solve);
    ClassDB::bind_method(D_METHOD("set_capture_dump_dir", "dir"), &ProjectionCore::set_capture_dump_dir);

    ClassDB::bind_method(D_METHOD("has_calibration"), &ProjectionCore::has_calibration);
    ClassDB::bind_method(D_METHOD("calibration_info"), &ProjectionCore::calibration_info);
    ClassDB::bind_method(D_METHOD("save_calibration", "path"), &ProjectionCore::save_calibration);
    ClassDB::bind_method(D_METHOD("load_calibration", "path"), &ProjectionCore::load_calibration);
    ClassDB::bind_method(D_METHOD("calibration_coverage_image"), &ProjectionCore::calibration_coverage_image);
    ClassDB::bind_method(D_METHOD("warp_camera_image_to_projector", "camera_image"), &ProjectionCore::warp_camera_image_to_projector);
    ClassDB::bind_method(D_METHOD("camera_to_projector", "camera_point"), &ProjectionCore::camera_to_projector);

    ClassDB::bind_method(D_METHOD("mask_to_outline", "mask", "box", "image_size"), &ProjectionCore::mask_to_outline);
    ClassDB::bind_method(D_METHOD("edge_distance", "outline", "max_side"), &ProjectionCore::edge_distance, DEFVAL(512));
    ClassDB::bind_method(D_METHOD("outside_distance", "outline", "margin", "max_side"), &ProjectionCore::outside_distance, DEFVAL(512));
    ClassDB::bind_method(D_METHOD("polygon_mask", "polygon", "size", "feather"), &ProjectionCore::polygon_mask);
    ClassDB::bind_method(D_METHOD("polygon_to_outline", "polygon", "image_size"), &ProjectionCore::polygon_to_outline);
    ClassDB::bind_method(D_METHOD("outline_to_projector", "outline", "image_size", "projector_size"), &ProjectionCore::outline_to_projector);
    ClassDB::bind_method(D_METHOD("outline_overlap", "a", "b", "image_size"), &ProjectionCore::outline_overlap);
    ClassDB::bind_method(D_METHOD("render_outlines", "outlines", "colors", "size", "thickness"), &ProjectionCore::render_outlines);
}

}  // namespace godot
