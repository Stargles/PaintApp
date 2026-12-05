#include "CanvasFilterKernels.h"
#include <math.h>
#include <string.h>
#if defined(__ARM_NEON) && !defined(CANVAS_FILTER_SCALAR)
#include <arm_neon.h>
#endif

void canvas_filter_halve(const uint8_t *src, size_t srcStride, int srcWidth, int srcHeight,
                         uint8_t *dst, size_t dstStride) {
    const int dstWidth = (srcWidth + 1) / 2, dstHeight = (srcHeight + 1) / 2;
    for (int y = 0; y < dstHeight; y++) {
        const uint8_t *top = src + (size_t)(2 * y) * srcStride;
        const uint8_t *bottom = 2 * y + 1 < srcHeight ? top + srcStride : NULL;
        uint8_t *out = dst + (size_t)y * dstStride;
        int x = 0;
#if defined(__ARM_NEON) && !defined(CANVAS_FILTER_SCALAR)
        if (bottom) {
            // Four destination pixels a step: eight source pixels of each row, split into even and odd
            // pixels, summed per channel in 16 bits, rounded, halved twice.
            const uint16x8_t two = vdupq_n_u16(2);
            for (; 2 * (x + 4) <= srcWidth; x += 4) {
                const uint32x4x2_t t = vld2q_u32((const uint32_t *)(top + 8 * x));
                const uint32x4x2_t b = vld2q_u32((const uint32_t *)(bottom + 8 * x));
                uint16x8_t lo = vaddl_u8(vget_low_u8(vreinterpretq_u8_u32(t.val[0])), vget_low_u8(vreinterpretq_u8_u32(t.val[1])));
                uint16x8_t hi = vaddl_u8(vget_high_u8(vreinterpretq_u8_u32(t.val[0])), vget_high_u8(vreinterpretq_u8_u32(t.val[1])));
                lo = vaddw_u8(vaddw_u8(lo, vget_low_u8(vreinterpretq_u8_u32(b.val[0]))), vget_low_u8(vreinterpretq_u8_u32(b.val[1])));
                hi = vaddw_u8(vaddw_u8(hi, vget_high_u8(vreinterpretq_u8_u32(b.val[0]))), vget_high_u8(vreinterpretq_u8_u32(b.val[1])));
                vst1q_u8(out + 4 * x, vcombine_u8(vshrn_n_u16(vaddq_u16(lo, two), 2), vshrn_n_u16(vaddq_u16(hi, two), 2)));
            }
        }
#endif
        for (; x < dstWidth; x++) {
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

/// Both weights of one pixel's four texels, already fetched: the blend the general and the separable
/// paths share, so the two cannot round differently.
static inline uint32_t blend(uint32_t p00, uint32_t p10, uint32_t p01, uint32_t p11, uint32_t wu, uint32_t wv) {
    // Horizontal pass in 16-bit lanes (at most 255 * 256 each), then vertical in 64 bits.
    const uint32_t topEven = lerpEven(p00, p10, wu), topOdd = lerpEven(p00 >> 8, p10 >> 8, wu);
    const uint32_t botEven = lerpEven(p01, p11, wu), botOdd = lerpEven(p01 >> 8, p11 >> 8, wu);
    const uint64_t gv = 256 - wv;
    const uint32_t c0 = (uint32_t)(((topEven & 0xFFFF) * gv + (botEven & 0xFFFF) * wv + 32768) >> 16);
    const uint32_t c2 = (uint32_t)(((topEven >> 16) * gv + (botEven >> 16) * wv + 32768) >> 16);
    const uint32_t c1 = (uint32_t)(((topOdd & 0xFFFF) * gv + (botOdd & 0xFFFF) * wv + 32768) >> 16);
    const uint32_t c3 = (uint32_t)(((topOdd >> 16) * gv + (botOdd >> 16) * wv + 32768) >> 16);
    return c0 | (c1 << 8) | (c2 << 16) | (c3 << 24);
}

/// One destination pixel written: stored, or with `over` composited source-over onto what is there
/// (`v + d·(255 − α)/255` a channel, rounded; alpha is the last byte in memory, BGRA or RGBA).
static inline void put(uint32_t *o, uint32_t v, int over) {
    if (!over) { *o = v; return; }
    const uint32_t a = v >> 24;
    if (a == 255) { *o = v; return; }
    if (a == 0 && v == 0) return;
    const uint32_t d = *o, inverse = 255 - a;
    uint32_t r = 0;
    for (int k = 0; k < 32; k += 8) {
        uint32_t c = ((v >> k) & 255) + (((d >> k) & 255) * inverse + 127) / 255;
        r |= (c > 255 ? 255 : c) << k;
    }
    *o = r;
}

/// One sample position split into its texel and its weight to 1/256, as the general path splits it.
static inline void split(double u, int *texelIndex, uint32_t *weight) {
    const double f = floor(u);
    *texelIndex = (int)f;
    *weight = (uint32_t)lround((u - f) * 256.0);
}

/// An unturned, unsheared map: each column's texel and weight are the same on every row, and each row's
/// on every column, so both are worked out once rather than once a pixel.
static void bilinear_separable(const uint8_t *src, size_t srcStride, int srcWidth, int srcHeight,
                               double a, double d, double tx, double ty,
                               uint8_t *dst, size_t dstStride, int dstWidth, int row0, int row1, int over) {
    enum { chunk = 512 };
    int columns[chunk];
    uint32_t weights[chunk];
    for (int x0 = 0; x0 < dstWidth; x0 += chunk) {
        const int count = dstWidth - x0 < chunk ? dstWidth - x0 : chunk;
        int inside0 = count, inside1 = 0;  // the columns whose two texels are both inside
        for (int i = 0; i < count; i++) {
            split(a * (x0 + i + 0.5) + tx - 0.5, &columns[i], &weights[i]);
            if (columns[i] >= 0 && columns[i] + 1 < srcWidth) {
                if (i < inside0) inside0 = i;
                inside1 = i + 1;
            }
        }
        for (int y = row0; y < row1; y++) {
            int y0; uint32_t wv;
            split(d * (y + 0.5) + ty - 0.5, &y0, &wv);
            uint32_t *out = (uint32_t *)(dst + (size_t)y * dstStride) + x0;
            if (y0 + 1 < 0 || y0 >= srcHeight) { if (!over) memset(out, 0, (size_t)count * 4); continue; }
            const int rowsInside = y0 >= 0 && y0 + 1 < srcHeight;
            for (int i = 0; i < count; i++) {
                const int x = columns[i];
                uint32_t p00, p10, p01, p11;
                if (rowsInside && i >= inside0 && i < inside1) {
                    const uint8_t *row = src + (size_t)y0 * srcStride + 4 * (size_t)x;
#if defined(__ARM_NEON) && !defined(CANVAS_FILTER_SCALAR)
                    // `blend`'s arithmetic, four channels a lane: both texels of a row in one load,
                    // weighted (exact in 16 bits), summed, then the rows weighted and rounded in 32.
                    const uint16x8_t w = vcombine_u16(vdup_n_u16((uint16_t)(256 - weights[i])), vdup_n_u16((uint16_t)weights[i]));
                    const uint16x8_t t = vmulq_u16(vmovl_u8(vld1_u8(row)), w);
                    const uint16x8_t b = vmulq_u16(vmovl_u8(vld1_u8(row + srcStride)), w);
                    const uint16x4_t th = vadd_u16(vget_low_u16(t), vget_high_u16(t));
                    const uint16x4_t bh = vadd_u16(vget_low_u16(b), vget_high_u16(b));
                    uint32x4_t sum = vmlal_n_u16(vmull_n_u16(th, (uint16_t)(256 - wv)), bh, (uint16_t)wv);
                    sum = vaddq_u32(sum, vdupq_n_u32(32768));
                    const uint8x8_t px = vmovn_u16(vcombine_u16(vshrn_n_u32(sum, 16), vdup_n_u16(0)));
                    put(&out[i], vget_lane_u32(vreinterpret_u32_u8(px), 0), over);
                    continue;
#else
                    memcpy(&p00, row, 4); memcpy(&p10, row + 4, 4);
                    memcpy(&p01, row + srcStride, 4); memcpy(&p11, row + srcStride + 4, 4);
#endif
                } else {
                    if (x + 1 < 0 || x >= srcWidth) { if (!over) out[i] = 0; continue; }
                    p00 = texel(src, srcStride, srcWidth, srcHeight, x, y0);
                    p10 = texel(src, srcStride, srcWidth, srcHeight, x + 1, y0);
                    p01 = texel(src, srcStride, srcWidth, srcHeight, x, y0 + 1);
                    p11 = texel(src, srcStride, srcWidth, srcHeight, x + 1, y0 + 1);
                }
                put(&out[i], blend(p00, p10, p01, p11, weights[i], wv), over);
            }
        }
    }
}

void canvas_filter_bilinear(const uint8_t *src, size_t srcStride, int srcWidth, int srcHeight,
                            double a, double b, double c, double d, double tx, double ty,
                            uint8_t *dst, size_t dstStride, int dstWidth, int row0, int row1, int over) {
    if (b == 0 && c == 0) {
        bilinear_separable(src, srcStride, srcWidth, srcHeight, a, d, tx, ty, dst, dstStride, dstWidth, row0, row1, over);
        return;
    }
    for (int y = row0; y < row1; y++) {
        const double Y = y + 0.5;
        uint32_t *out = (uint32_t *)(dst + (size_t)y * dstStride);
        for (int x = 0; x < dstWidth; x++) {
            // Each pixel's position from its own index, as the separable path finds it, so a turn of
            // exactly zero and the unturned path agree to the bit.
            const double X = x + 0.5;
            int x0, y0; uint32_t wu, wv;
            split(a * X + c * Y + tx - 0.5, &x0, &wu);
            split(b * X + d * Y + ty - 0.5, &y0, &wv);
            uint32_t p00, p10, p01, p11;
            if (x0 >= 0 && y0 >= 0 && x0 + 1 < srcWidth && y0 + 1 < srcHeight) {
                const uint8_t *row = src + (size_t)y0 * srcStride + 4 * (size_t)x0;
                memcpy(&p00, row, 4); memcpy(&p10, row + 4, 4);
                memcpy(&p01, row + srcStride, 4); memcpy(&p11, row + srcStride + 4, 4);
            } else {
                if (x0 + 1 < 0 || y0 + 1 < 0 || x0 >= srcWidth || y0 >= srcHeight) { if (!over) out[x] = 0; continue; }
                p00 = texel(src, srcStride, srcWidth, srcHeight, x0, y0);
                p10 = texel(src, srcStride, srcWidth, srcHeight, x0 + 1, y0);
                p01 = texel(src, srcStride, srcWidth, srcHeight, x0, y0 + 1);
                p11 = texel(src, srcStride, srcWidth, srcHeight, x0 + 1, y0 + 1);
            }
            put(&out[x], blend(p00, p10, p01, p11, wu, wv), over);
        }
    }
}
