// C ABI over Google Draco's MESH DECODER.
//
// Draco ships no C API and its headers are C++17, so Swift cannot import it
// directly. This wall keeps every C++ type out of the Swift-visible surface:
// the decoded mesh is an opaque handle and attributes are copied out into
// caller-owned buffers.
//
// Ownership: gk_draco_decode returns a handle the caller MUST release with
// gk_draco_free. Every accessor is read-only and safe to call from any thread,
// but a single handle is not synchronised — do not share one across threads.
#ifndef GK_DRACO_H
#define GK_DRACO_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// An opaque decoded Draco mesh.
typedef struct GKDracoMesh GKDracoMesh;

/// Decode a Draco-compressed mesh. Returns NULL on failure; call
/// gk_draco_last_error for a human-readable reason.
GKDracoMesh *gk_draco_decode(const void *data, size_t length);

/// Release a handle from gk_draco_decode. NULL is a no-op.
void gk_draco_free(GKDracoMesh *mesh);

/// Decoded point count. Draco SPLITS points whose attributes disagree across a
/// seam, so this can exceed the count the encoder was handed — and it is the
/// count every attribute below is indexed by, which is why the glTF accessor's
/// own `count` must not be trusted for a Draco primitive.
uint32_t gk_draco_num_points(const GKDracoMesh *mesh);

/// Decoded triangle count.
uint32_t gk_draco_num_faces(const GKDracoMesh *mesh);

/// Copy triangle indices as uint32. `out_count` must be >= num_faces * 3.
/// Returns 1 on success, 0 on failure.
int gk_draco_copy_indices(const GKDracoMesh *mesh, uint32_t *out, size_t out_count);

/// Components per value for the attribute with this glTF-declared Draco unique
/// id, or -1 when the attribute is absent.
int gk_draco_attribute_components(const GKDracoMesh *mesh, uint32_t unique_id);

/// Copy an attribute as float, one value per POINT (not per attribute value —
/// the point->value mapping is resolved here). `out_count` must be >=
/// num_points * components. Integer source attributes are converted, and
/// normalised ones are scaled per the glTF spec by the caller, not here.
/// Returns 1 on success, 0 on failure.
int gk_draco_copy_attribute_f32(const GKDracoMesh *mesh, uint32_t unique_id,
                                float *out, size_t out_count);

/// Same as above but as uint32 — for JOINTS_0, where a float round-trip would
/// silently lose joint indices above 2^24.
int gk_draco_copy_attribute_u32(const GKDracoMesh *mesh, uint32_t unique_id,
                                uint32_t *out, size_t out_count);

/// Reason for the most recent failure on this thread. Never NULL.
const char *gk_draco_last_error(void);

#ifdef __cplusplus
}
#endif

#endif  // GK_DRACO_H
