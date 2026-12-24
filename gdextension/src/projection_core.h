// Godot-facing wrapper around pm_core: camera, placement guidance and calibration.
#pragma once

#include "pm/calibration.hpp"
#include "pm/camera.hpp"
#include "pm/graycode.hpp"
#include "pm/outline.hpp"

#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_color_array.hpp>
#include <godot_cpp/variant/packed_float64_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/packed_vector2_array.hpp>
#include <godot_cpp/variant/rect2i.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector2.hpp>
#include <godot_cpp/variant/vector2i.hpp>

#include <memory>
#include <vector>

namespace godot {

class ProjectionCore : public RefCounted {
    GDCLASS(ProjectionCore, RefCounted)

public:
    ProjectionCore();
    ~ProjectionCore() override;

    // Camera. list_cameras()[N] is the name of the local camera opened with source "N" (empty: none).
    PackedStringArray list_cameras() const;

    // Monitors in real desktop pixels (Rect2i), OS order. Godot's own screen sizes can be scaled.
    Array monitor_rects() const;
    // Same order: [{"rect": Rect2i, "name", "id", "device", "mirrors": int}]. id identifies the
    // monitor model (EDID), mirrors >= 2 means Windows duplicates that picture on several displays.
    Array monitors() const;
    // A native window's real state: {"valid", "visible", "minimized", "rect": Rect2i}.
    Dictionary window_state(int64_t native_handle) const;
    // Local cameras: [{"name", "id"}], position N is source "N". id is the OS device path.
    Array list_camera_devices() const;

    bool open_camera(const String& source, int width, int height);
    void close_camera();
    bool is_camera_open() const;
    String camera_error() const;
    int get_frame_id() const;
    Ref<Image> get_camera_frame() const;
    bool set_auto_exposure(bool enabled);

    // Simulated camera ("sim" source): the newest projected image, seen through a fixed
    // perspective with ambient light and noise. Lets the whole flow run without hardware.
    void sim_set_projected(const Ref<Image>& image);

    // Placement guidance
    Ref<Image> placement_pattern(int projector_width, int projector_height) const;
    void capture_ambient();  // store the current camera frame as the "projector black" reference
    Dictionary analyze_placement();

    // Structured light calibration
    void calibration_begin(int projector_width, int projector_height);
    int calibration_pattern_count() const;
    Ref<Image> calibration_pattern(int index) const;
    bool calibration_capture(int min_frame_id);  // store the newest camera frame if its id >= min_frame_id
    int calibration_captured_count() const;
    Dictionary calibration_solve();
    void set_capture_dump_dir(const String& dir);

    bool has_calibration() const;
    Dictionary calibration_info() const;
    bool save_calibration(const String& path) const;
    bool load_calibration(const String& path);
    Ref<Image> calibration_coverage_image() const;
    Ref<Image> warp_camera_image_to_projector(const Ref<Image>& camera_image) const;
    // Camera -> projector homography of the calibration (row-major 3x3, calibration camera
    // pixels to projector pixels). Empty without a calibration.
    PackedFloat64Array calibration_homography() const;
    PackedVector2Array calibration_lit_outline() const;
    Ref<Image> warp_perspective_masked(const Ref<Image>& image, const PackedFloat64Array& homography,
                                       const Vector2i& out_size, const PackedVector2Array& keep) const;
    // Perspective warp of any image with a row-major 3x3 homography (source -> output pixels).
    Ref<Image> warp_perspective(const Ref<Image>& image, const PackedFloat64Array& homography, const Vector2i& out_size) const;
    Vector2 camera_to_projector(const Vector2& camera_point) const;

    // Object outlines. Inputs and outputs are in camera image pixels unless the name says otherwise.
    // A mask with transparency uses its alpha channel, any other mask its brightness.
    PackedVector2Array mask_to_outline(const Ref<Image>& mask, const Rect2i& box, const Vector2i& image_size) const;
    PackedVector2Array polygon_to_outline(const PackedVector2Array& polygon, const Vector2i& image_size) const;
    PackedVector2Array outline_to_projector(const PackedVector2Array& outline, const Vector2i& image_size,
                                            const Vector2i& projector_size) const;
    double outline_overlap(const PackedVector2Array& a, const PackedVector2Array& b, const Vector2i& image_size) const;
    // Distance to the outline's edge over its bounding box: {"image", "box": Rect2i, "max_distance"}.
    // Brightness 255 in the image is max_distance pixels. Empty if the outline is unusable.
    Dictionary outside_distance(const PackedVector2Array& outline, int margin, int max_side) const;
    Ref<Image> polygon_mask(const PackedVector2Array& polygon, const Vector2i& size, double feather) const;
    Dictionary edge_distance(const PackedVector2Array& outline, int max_side) const;
    Ref<Image> render_outlines(const Array& outlines, const PackedColorArray& colors, const Vector2i& size,
                               int thickness) const;

protected:
    static void _bind_methods();

private:
    bool latestFrame(cv::Mat& out, uint64_t* id = nullptr) const;

    pm::Camera camera_;
    bool sim_ = false;
    cv::Mat simProjected_;
    mutable cv::RNG simRng_{42};
    cv::Mat ambient_;
    std::unique_ptr<pm::GrayCode> gray_;
    std::vector<cv::Mat> captures_;
    std::string capture_dump_dir_;  // when set, calibration_solve() writes the raw captures here
    pm::Calibration calibration_;
};

}  // namespace godot
