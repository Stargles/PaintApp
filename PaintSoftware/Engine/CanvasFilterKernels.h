#ifndef CanvasFilterKernels_h
#define CanvasFilterKernels_h

#include <stddef.h>
#include <stdint.h>

/// The two pixel loops of `CanvasFilter` (Engine/CanvasFilter.swift), in C so they are compiled
/// optimised in every build configuration (`-O3` on this one file in project.pbxproj): a Swift loop
/// at `-Onone` took 800-900 ms a 1620x2160 window where `-O` took 25-31 ms (MEASURED, macOS, 2026-12-05),
/// and the UI suite and the playcheck run a Debug app.
///
/// Both read and write 8-bit, 4-channel, premultiplied pixels, and treat every channel alike, so
/// the channel order is the caller's (RGBA or BGRA).
///
/// On arm64 (the iPad and the simulator) the box and the unturned bilinear run in NEON, which is what
/// brought a full window under CoreGraphics' `.medium` (11.6 against 14.5 ms for the 2500² bake at
/// 0.65, 19.2 against 24.8 for a 5000² picture at level 1; macOS arm64, -O3, MEASURED 2026-12-05);
/// the scalar code is the definition, and `-DCANVAS_FILTER_SCALAR` builds it alone. The two were
/// compared bit for bit over forty random pictures, maps and edges the same day.

/// One box level down: each destination pixel is the mean of the 2x2 source block whose top-left is
/// `(2x, 2y)`, rounded to nearest (`(sum + 2) >> 2`), with source pixels past `srcWidth`/`srcHeight`
/// counted as transparent. The destination is `(srcWidth + 1) / 2` by `(srcHeight + 1) / 2`.
void canvas_filter_halve(const uint8_t *src, size_t srcStride, int srcWidth, int srcHeight,
                         uint8_t *dst, size_t dstStride);

/// Bilinear sampling as the GPU does it: destination pixel `(x, y)`'s centre `(x + 0.5, y + 0.5)` is
/// mapped by `(a, b, c, d, tx, ty)` (`u = a*X + c*Y + tx`, `v = b*X + d*Y + ty`) into the source, where
/// texel `i` spans `[i, i + 1)`; the four texels round `(u - 0.5, v - 0.5)` are weighted by its
/// fraction rounded to 1/256, and anything outside the source is transparent. Rows `[row0, row1)`,
/// stored — or, with `over`, composited source-over onto what the destination already holds (the
/// bake over its backdrop), `v + d·(255 − α)/255` a channel; alpha is the pixel's last byte in memory
/// (BGRA or RGBA), which is all `CanvasFilter` composites.
void canvas_filter_bilinear(const uint8_t *src, size_t srcStride, int srcWidth, int srcHeight,
                            double a, double b, double c, double d, double tx, double ty,
                            uint8_t *dst, size_t dstStride, int dstWidth, int row0, int row1, int over);

#endif
