// Godot-facing wrapper around pm_core: camera, placement guidance and calibration.
#pragma once

#include "pm/calibration.hpp"
#include "pm/camera.hpp"
#include "pm/graycode.hpp"

#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/string.hpp>
#include <godot_cpp/variant/vector2.hpp>

#include <memory>
#include <vector>

namespace godot {

class ProjectionCore : public RefCounted {
    GDCLASS(ProjectionCore, RefCounted)

public:
    ProjectionCore();
    ~ProjectionCore() override;

    // Camera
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

    bool has_calibration() const;
    Dictionary calibration_info() const;
    bool save_calibration(const String& path) const;
    bool load_calibration(const String& path);
    Ref<Image> calibration_coverage_image() const;
    Ref<Image> warp_camera_image_to_projector(const Ref<Image>& camera_image) const;
    Vector2 camera_to_projector(const Vector2& camera_point) const;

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
    pm::Calibration calibration_;
};

}  // namespace godot
