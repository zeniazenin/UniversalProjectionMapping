#include "pm/graycode.hpp"

#include <opencv2/imgproc.hpp>
#include <stdexcept>

namespace pm {
namespace {

constexpr int kFineBits = 3;

int bitsFor(int n) {
    int bits = 0;
    while ((1 << bits) < n) ++bits;
    return bits;
}

cv::Mat toGray8(const cv::Mat& img) {
    if (img.type() == CV_8UC1) return img;
    cv::Mat gray;
    if (img.channels() == 3) cv::cvtColor(img, gray, cv::COLOR_BGR2GRAY);
    else if (img.channels() == 4) cv::cvtColor(img, gray, cv::COLOR_BGRA2GRAY);
    else throw std::invalid_argument("GrayCode::decode: unsupported capture format");
    return gray;
}

}  // namespace

GrayCode::GrayCode(int projectorWidth, int projectorHeight)
    : width_(projectorWidth), height_(projectorHeight),
      bitsX_(bitsFor(projectorWidth)), bitsY_(bitsFor(projectorHeight)) {
    if (width_ < 2 || height_ < 2) throw std::invalid_argument("GrayCode: projector size too small");
}

cv::Mat GrayCode::pattern(int index) const {
    if (index < 0 || index >= patternCount()) throw std::out_of_range("GrayCode::pattern: bad index");
    if (index == 0) return cv::Mat(height_, width_, CV_8UC1, cv::Scalar(255));
    if (index == 1) return cv::Mat(height_, width_, CV_8UC1, cv::Scalar(0));

    const int k = index - 2;
    const bool inverse = (k % 2) == 1;
    int bit = k / 2;
    const bool vertical = bit < bitsX_;  // x bits make vertical stripes
    if (!vertical) bit -= bitsX_;
    const int bits = vertical ? bitsX_ : bitsY_;
    const int shift = bits - 1 - bit;  // MSB first

    cv::Mat out(height_, width_, CV_8UC1);
    if (vertical) {
        cv::Mat row(1, width_, CV_8UC1);
        for (int x = 0; x < width_; ++x) {
            bool on = (toGray(x) >> shift) & 1;
            row.at<uchar>(0, x) = (on != inverse) ? 255 : 0;
        }
        for (int y = 0; y < height_; ++y) row.copyTo(out.row(y));
    } else {
        for (int y = 0; y < height_; ++y) {
            bool on = (toGray(y) >> shift) & 1;
            out.row(y).setTo((on != inverse) ? 255 : 0);
        }
    }
    return out;
}

DecodeResult GrayCode::decode(const std::vector<cv::Mat>& captures, int minContrast, int minBitContrast) const {
    if (static_cast<int>(captures.size()) != patternCount())
        throw std::invalid_argument("GrayCode::decode: wrong number of captures");

    std::vector<cv::Mat> gray;
    gray.reserve(captures.size());
    for (const auto& c : captures) gray.push_back(toGray8(c));
    const cv::Size size = gray[0].size();
    for (const auto& g : gray)
        if (g.size() != size) throw std::invalid_argument("GrayCode::decode: capture sizes differ");

    cv::Mat codeX(size, CV_32S, cv::Scalar(0));
    cv::Mat codeY(size, CV_32S, cv::Scalar(0));
    cv::Mat ok(size, CV_8U, cv::Scalar(0));

    // Lit pixels: white frame clearly brighter than black frame.
    for (int y = 0; y < size.height; ++y) {
        const uchar* w = gray[0].ptr<uchar>(y);
        const uchar* b = gray[1].ptr<uchar>(y);
        uchar* o = ok.ptr<uchar>(y);
        for (int x = 0; x < size.width; ++x) o[x] = (int(w[x]) - int(b[x]) >= minContrast) ? 255 : 0;
    }
    const cv::Mat lit = ok.clone();

    // The finest stripes are often narrower than a camera pixel and wash out. Low contrast on
    // the last few bits is tolerated (the sign is still the best guess, error stays within a few
    // projector pixels); low contrast on a coarse bit means the pixel is unreliable.
    const int totalBits = bitsX_ + bitsY_;
    for (int bit = 0; bit < totalBits; ++bit) {
        const cv::Mat& pos = gray[2 + 2 * bit];
        const cv::Mat& neg = gray[3 + 2 * bit];
        const bool isX = bit < bitsX_;
        cv::Mat& code = isX ? codeX : codeY;
        const int bitsInAxis = isX ? bitsX_ : bitsY_;
        const int indexInAxis = isX ? bit : bit - bitsX_;
        const bool fine = indexInAxis >= bitsInAxis - kFineBits;
        for (int y = 0; y < size.height; ++y) {
            const uchar* p = pos.ptr<uchar>(y);
            const uchar* n = neg.ptr<uchar>(y);
            int* c = code.ptr<int>(y);
            uchar* o = ok.ptr<uchar>(y);
            for (int x = 0; x < size.width; ++x) {
                if (!o[x]) continue;
                const int d = int(p[x]) - int(n[x]);
                if (!fine && d > -minBitContrast && d < minBitContrast) { o[x] = 0; continue; }
                c[x] = (c[x] << 1) | (d > 0 ? 1 : 0);
            }
        }
    }

    DecodeResult r;
    r.lit = lit;
    r.projX = cv::Mat(size, CV_32S, cv::Scalar(-1));
    r.projY = cv::Mat(size, CV_32S, cv::Scalar(-1));
    r.valid = cv::Mat(size, CV_8U, cv::Scalar(0));
    long count = 0;
    for (int y = 0; y < size.height; ++y) {
        const int* cx = codeX.ptr<int>(y);
        const int* cy = codeY.ptr<int>(y);
        const uchar* o = ok.ptr<uchar>(y);
        int* px = r.projX.ptr<int>(y);
        int* py = r.projY.ptr<int>(y);
        uchar* v = r.valid.ptr<uchar>(y);
        for (int x = 0; x < size.width; ++x) {
            if (!o[x]) continue;
            const int vx = fromGray(cx[x]);
            const int vy = fromGray(cy[x]);
            if (vx >= width_ || vy >= height_) continue;
            px[x] = vx;
            py[x] = vy;
            v[x] = 255;
            ++count;
        }
    }
    r.validFraction = double(count) / double(size.area());
    return r;
}

}  // namespace pm
