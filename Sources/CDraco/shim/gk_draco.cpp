#include "gk_draco.h"

#include "draco/compression/decode.h"
#include "draco/mesh/mesh.h"
#include "draco/attributes/point_attribute.h"

#include <memory>
#include <string>
#include <vector>

namespace {

// Per-thread so a decode failing on a background queue cannot overwrite the
// message another thread is about to read.
thread_local std::string g_last_error;

void SetError(const char *msg) { g_last_error = msg ? msg : ""; }

}  // namespace

struct GKDracoMesh {
    std::unique_ptr<draco::Mesh> mesh;
};

namespace {

// Shared body for the typed copies: walk POINTS (resolving the point->value
// mapping) and convert each value into the caller's buffer.
template <typename T>
int CopyAttribute(const GKDracoMesh *mesh, uint32_t unique_id, T *out, size_t out_count) {
    if (mesh == nullptr || out == nullptr) return 0;
    const draco::PointAttribute *att = mesh->mesh->GetAttributeByUniqueId(unique_id);
    if (att == nullptr) {
        SetError("no Draco attribute with that unique id");
        return 0;
    }
    const int8_t comps = static_cast<int8_t>(att->num_components());
    const uint32_t points = static_cast<uint32_t>(mesh->mesh->num_points());
    if (out_count < static_cast<size_t>(points) * static_cast<size_t>(comps)) {
        SetError("attribute buffer too small");
        return 0;
    }
    for (draco::PointIndex p(0); p < mesh->mesh->num_points(); ++p) {
        T *dst = out + static_cast<size_t>(p.value()) * static_cast<size_t>(comps);
        if (!att->ConvertValue<T>(att->mapped_index(p), comps, dst)) {
            SetError("Draco attribute value conversion failed");
            return 0;
        }
    }
    return 1;
}

}  // namespace

extern "C" {

GKDracoMesh *gk_draco_decode(const void *data, size_t length) {
    SetError("");
    if (data == nullptr || length == 0) {
        SetError("empty Draco buffer");
        return nullptr;
    }
    draco::DecoderBuffer buffer;
    buffer.Init(static_cast<const char *>(data), length);

    auto type_or = draco::Decoder::GetEncodedGeometryType(&buffer);
    if (!type_or.ok()) {
        SetError(type_or.status().error_msg());
        return nullptr;
    }
    if (type_or.value() != draco::TRIANGULAR_MESH) {
        // Point clouds are valid Draco but cannot back a glTF primitive that
        // declares POSITION + indices; reject rather than half-render.
        SetError("Draco payload is not a triangular mesh");
        return nullptr;
    }

    draco::Decoder decoder;
    auto mesh_or = decoder.DecodeMeshFromBuffer(&buffer);
    if (!mesh_or.ok()) {
        SetError(mesh_or.status().error_msg());
        return nullptr;
    }
    auto *handle = new (std::nothrow) GKDracoMesh();
    if (handle == nullptr) {
        SetError("out of memory");
        return nullptr;
    }
    handle->mesh = std::move(mesh_or).value();
    if (handle->mesh == nullptr) {
        delete handle;
        SetError("decoder returned no mesh");
        return nullptr;
    }
    return handle;
}

void gk_draco_free(GKDracoMesh *mesh) { delete mesh; }

uint32_t gk_draco_num_points(const GKDracoMesh *mesh) {
    return mesh ? static_cast<uint32_t>(mesh->mesh->num_points()) : 0;
}

uint32_t gk_draco_num_faces(const GKDracoMesh *mesh) {
    return mesh ? static_cast<uint32_t>(mesh->mesh->num_faces()) : 0;
}

int gk_draco_copy_indices(const GKDracoMesh *mesh, uint32_t *out, size_t out_count) {
    if (mesh == nullptr || out == nullptr) return 0;
    const uint32_t faces = static_cast<uint32_t>(mesh->mesh->num_faces());
    if (out_count < static_cast<size_t>(faces) * 3) {
        SetError("index buffer too small");
        return 0;
    }
    size_t w = 0;
    for (draco::FaceIndex f(0); f < mesh->mesh->num_faces(); ++f) {
        const auto &face = mesh->mesh->face(f);
        out[w++] = face[0].value();
        out[w++] = face[1].value();
        out[w++] = face[2].value();
    }
    return 1;
}

int gk_draco_attribute_components(const GKDracoMesh *mesh, uint32_t unique_id) {
    if (mesh == nullptr) return -1;
    const draco::PointAttribute *att = mesh->mesh->GetAttributeByUniqueId(unique_id);
    return att ? static_cast<int>(att->num_components()) : -1;
}


int gk_draco_copy_attribute_f32(const GKDracoMesh *mesh, uint32_t unique_id,
                                float *out, size_t out_count) {
    return CopyAttribute<float>(mesh, unique_id, out, out_count);
}

int gk_draco_copy_attribute_u32(const GKDracoMesh *mesh, uint32_t unique_id,
                                uint32_t *out, size_t out_count) {
    return CopyAttribute<uint32_t>(mesh, unique_id, out, out_count);
}

const char *gk_draco_last_error(void) { return g_last_error.c_str(); }

}  // extern "C"
