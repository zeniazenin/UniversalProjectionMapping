// Gray code structured light: pattern generation and decoding.
//
// The projector shows a white frame, a black frame, then for every bit of the
// x and y projector coordinate a Gray code stripe pattern followed by its
// inverse. Comparing each pattern with its inverse makes decoding robust to
// surface colour and ambient light.
#pragma once

#include <opencv2/core.hpp>
#include <vector>

namespace pm {

struct DecodeResult {
    cv::Mat projX;   // CV_32S, camera sized, projector column seen by each camera pixel (-1 = unknown)
    cv::Mat projY;   // CV_32S, camera sized, projector row (-1 = unknown)
    cv::Mat valid;   // CV_8U, 255 where both projX and projY decoded
    cv::Mat lit;     // CV_8U, 255 where the white frame was clearly brighter than the black one
    double validFraction = 0.0;  // share of camera pixels that decoded
};

class GrayCode {
public:
    GrayCode(int projectorWidth, int projectorHeight);

    int projectorWidth() const { return width_; }
    int projectorHeight() const { return height_; }
    int bitsX() const { return bitsX_; }
    int bitsY() const { return bitsY_; }

    // Total number of frames to project and capture, in order.
    int patternCount() const { return 2 + 2 * (bitsX_ + bitsY_); }

    // Pattern i as an 8-bit single channel image of projector size.
    // 0 = white, 1 = black, then pairs of (pattern, inverse): x bits MSB first, then y bits.
    cv::Mat pattern(int index) const;

    // Decode captured camera frames (same order as pattern(), any channel count, 8-bit).
    // minContrast: minimum white-black difference for a pixel to count as lit.
    // minBitContrast: minimum |pattern - inverse| for a bit to be trusted.
    DecodeResult decode(const std::vector<cv::Mat>& captures,
                        int minContrast = 25,
                        int minBitContrast = 6) const;

    static int toGray(int v) { return v ^ (v >> 1); }
    static int fromGray(int g) {
        int v = g;
        for (int shift = g >> 1; shift; shift >>= 1) v ^= shift;
        return v;
    }

private:
    int width_;
    int height_;
    int bitsX_;
    int bitsY_;
};

}  // namespace pm
