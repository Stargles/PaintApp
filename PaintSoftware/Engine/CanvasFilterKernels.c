#include "CanvasFilterKernels.h"
#include <math.h>
#include <string.h>

void canvas_filter_halve(const uint8_t *src, size_t srcStride, int srcWidth, int srcHeight,
                         uint8_t *dst, size_t dstStride) {
    const int dstWidth = (srcWidth + 1) / 2, dstHeight = (srcHeight + 1) / 2;
    for (int y = 0; y < dstHeight; y++) {
        const uint8_t *top = src + (size_t)(2 * y) * srcStride;
        const uint8_t *bottom = 2 * y + 1 < srcHeight ? top + srcStride : NULL;
        uint8_t *out = dst + (size_t)y * dstStride;
        for (int x = 0; x < dstWidth; x++) {
            const int left = 8 * x;
            const int hasRight = 2 * x + 1 < srcWidth;
            for (int k = 0; k < 4; k++) {
                unsigned sum = top[left + k];
                if (hasRight) sum += top[left + 4 + k];
                if (bottom) {
                    sum += bottom[left + k];
                    if (hasRight) sum += bottom[left + 4 + k];
                }
                out[4 * x + k] = (uint8_t)((sum + 2) >> 2);
            }
        }
    }
}

static inline uint32_t texel(const uint8_t *src, size_t stride, int width, int height, int x, int y) {
    if (x < 0 || y < 0 || x >= width || y >= height) return 0;
    uint32_t value;
    memcpy(&value, src + (size_t)y * stride + 4 * (size_t)x, 4);
    return value;
}

/// Two channels at once: the even bytes of `p` and `q` blended by `w` out of 256, in 16-bit lanes.
static inline uint32_t lerpEven(uint32_t p, uint32_t q, uint32_t w) {
    return (p & 0x00FF00FFu) * (256 - w) + (q & 0x00FF00FFu) * w;
}

void canvas_filter_bilinear(const uint8_t *src, size_t srcStride, int srcWidth, int srcHeight,
                            double a, double b, double c, double d, double tx, double ty,
                            uint8_t *dst, size_t dstStride, int dstWidth, int row0, int row1) {
    for (int y = row0; y < row1; y++) {
        const double Y = y + 0.5;
        uint32_t *out = (uint32_t *)(dst + (size_t)y * dstStride);
        double u = a * 0.5 + c * Y + tx - 0.5, v = b * 0.5 + d * Y + ty - 0.5;
        for (int x = 0; x < dstWidth; x++, u += a, v += b) {
            const double fx = floor(u), fy = floor(v);
            const int x0 = (int)fx, y0 = (int)fy;
            const uint32_t wu = (uint32_t)lround((u - fx) * 256.0), wv = (uint32_t)lround((v - fy) * 256.0);
            uint32_t p00, p10, p01, p11;
            if (x0 >= 0 && y0 >= 0 && x0 + 1 < srcWidth && y0 + 1 < srcHeight) {
                const uint8_t *row = src + (size_t)y0 * srcStride + 4 * (size_t)x0;
                memcpy(&p00, row, 4); memcpy(&p10, row + 4, 4);
                memcpy(&p01, row + srcStride, 4); memcpy(&p11, row + srcStride + 4, 4);
            } else {
                if (x0 + 1 < 0 || y0 + 1 < 0 || x0 >= srcWidth || y0 >= srcHeight) { out[x] = 0; continue; }
                p00 = texel(src, srcStride, srcWidth, srcHeight, x0, y0);
                p10 = texel(src, srcStride, srcWidth, srcHeight, x0 + 1, y0);
                p01 = texel(src, srcStride, srcWidth, srcHeight, x0, y0 + 1);
                p11 = texel(src, srcStride, srcWidth, srcHeight, x0 + 1, y0 + 1);
            }
            // Horizontal pass in 16-bit lanes (at most 255 * 256 each), then vertical in 64 bits.
            const uint32_t topEven = lerpEven(p00, p10, wu), topOdd = lerpEven(p00 >> 8, p10 >> 8, wu);
            const uint32_t botEven = lerpEven(p01, p11, wu), botOdd = lerpEven(p01 >> 8, p11 >> 8, wu);
            const uint64_t gv = 256 - wv;
            const uint32_t c0 = (uint32_t)(((topEven & 0xFFFF) * gv + (botEven & 0xFFFF) * wv + 32768) >> 16);
            const uint32_t c2 = (uint32_t)(((topEven >> 16) * gv + (botEven >> 16) * wv + 32768) >> 16);
            const uint32_t c1 = (uint32_t)(((topOdd & 0xFFFF) * gv + (botOdd & 0xFFFF) * wv + 32768) >> 16);
            const uint32_t c3 = (uint32_t)(((topOdd >> 16) * gv + (botOdd >> 16) * wv + 32768) >> 16);
            out[x] = c0 | (c1 << 8) | (c2 << 16) | (c3 << 24);
        }
    }
}
