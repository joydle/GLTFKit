// C ABI over meshoptimizer's DECODERS (EXT_meshopt_compression).
//
// meshoptimizer.h is ~2,400 lines with C++-only overloads and templates, which
// makes for a noisy Swift import. This narrows it to the six entry points the
// glTF extension actually needs.
#ifndef GK_MESHOPT_H
#define GK_MESHOPT_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Decode a vertex buffer. Returns 0 on success, non-zero on failure.
/// `destination` must hold `count * stride` bytes.
int gk_meshopt_decode_vertex_buffer(void *destination, size_t count, size_t stride,
                                    const unsigned char *buffer, size_t buffer_size);

/// Decode a triangle index buffer. `index_size` is 2 or 4.
int gk_meshopt_decode_index_buffer(void *destination, size_t count, size_t index_size,
                                   const unsigned char *buffer, size_t buffer_size);

/// Decode an index SEQUENCE — the extension's `mode: "INDICES"`, which is a
/// different codec from `mode: "TRIANGLES"` above, not a variant of it.
int gk_meshopt_decode_index_sequence(void *destination, size_t count, size_t index_size,
                                     const unsigned char *buffer, size_t buffer_size);

/// In-place attribute filters, applied after the vertex decode when the
/// extension names one.
void gk_meshopt_decode_filter_oct(void *buffer, size_t count, size_t stride);
void gk_meshopt_decode_filter_quat(void *buffer, size_t count, size_t stride);
void gk_meshopt_decode_filter_exp(void *buffer, size_t count, size_t stride);

#ifdef __cplusplus
}
#endif

#endif  // GK_MESHOPT_H
