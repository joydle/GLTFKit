#include "gk_basisu.h"

#include "transcoder/basisu_transcoder.h"

#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>

namespace {

thread_local std::string g_last_error;

void SetError(const char *msg) { g_last_error = msg ? msg : ""; }

// basisu_transcoder_init() builds global lookup tables and must run exactly once
// before any transcode, on any thread.
void EnsureInit() {
    static std::once_flag once;
    std::call_once(once, [] { basist::basisu_transcoder_init(); });
}

}  // namespace

extern "C" {

int gk_basisu_transcode_rgba(const void *data, size_t length, GKBasisuImage *out) {
    SetError("");
    if (data == nullptr || length == 0 || out == nullptr) {
        SetError("empty KTX2 buffer");
        return 0;
    }
    EnsureInit();

    basist::ktx2_transcoder transcoder;
    if (!transcoder.init(data, static_cast<uint32_t>(length))) {
        SetError("not a readable KTX2 container");
        return 0;
    }
    if (!transcoder.start_transcoding()) {
        SetError("KTX2 start_transcoding failed");
        return 0;
    }

    basist::ktx2_image_level_info info;
    if (!transcoder.get_image_level_info(info, 0, 0, 0)) {
        SetError("KTX2 has no level 0");
        return 0;
    }
    const uint32_t width = info.m_orig_width;
    const uint32_t height = info.m_orig_height;
    if (width == 0 || height == 0) {
        SetError("KTX2 level 0 is empty");
        return 0;
    }

    const size_t pixel_count = static_cast<size_t>(width) * height;
    auto *pixels = static_cast<uint8_t *>(std::malloc(pixel_count * 4));
    if (pixels == nullptr) {
        SetError("out of memory");
        return 0;
    }
    // cTFRGBA32 counts its output in PIXELS, not blocks — passing a block count
    // here silently transcodes a fraction of the image.
    if (!transcoder.transcode_image_level(
            0, 0, 0, pixels, static_cast<uint32_t>(pixel_count),
            basist::transcoder_texture_format::cTFRGBA32)) {
        std::free(pixels);
        SetError("KTX2 transcode to RGBA32 failed");
        return 0;
    }

    out->pixels = pixels;
    out->width = width;
    out->height = height;
    return 1;
}

void gk_basisu_free(GKBasisuImage *image) {
    if (image == nullptr) return;
    std::free(image->pixels);
    image->pixels = nullptr;
    image->width = 0;
    image->height = 0;
}

const char *gk_basisu_last_error(void) { return g_last_error.c_str(); }

}  // extern "C"
