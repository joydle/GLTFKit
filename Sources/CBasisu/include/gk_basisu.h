// C ABI over Binomial's Basis Universal TRANSCODER, for `KHR_texture_basisu`.
//
// Those images are KTX2 containers wrapping a Basis payload (BasisLZ/ETC1S or
// UASTC). ImageIO cannot read them at all, so without this every basisu-textured
// model renders with flat base colours — and does so SILENTLY, since a texture
// that fails to decode is indistinguishable from a material that never had one.
//
// Output is straight RGBA8, not a GPU-compressed format: SceneKit takes a
// CGImage without any Metal plumbing, and these are preview-sized assets where
// the memory saving is not worth a second code path.
#ifndef GK_BASISU_H
#define GK_BASISU_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Decoded RGBA8 image. `pixels` is `width * height * 4` bytes, owned by the
/// struct and freed by gk_basisu_free.
typedef struct {
    uint8_t *pixels;
    uint32_t width;
    uint32_t height;
} GKBasisuImage;

/// Transcode the first mip of the first image in a KTX2/Basis container to RGBA8.
/// Returns 1 on success (and fills `out`), 0 on failure.
int gk_basisu_transcode_rgba(const void *data, size_t length, GKBasisuImage *out);

/// Release the pixels of an image filled by gk_basisu_transcode_rgba.
void gk_basisu_free(GKBasisuImage *image);

/// Reason for the most recent failure on this thread. Never NULL.
const char *gk_basisu_last_error(void);

#ifdef __cplusplus
}
#endif

#endif  // GK_BASISU_H
