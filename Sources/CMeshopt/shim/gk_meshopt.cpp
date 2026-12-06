#include "gk_meshopt.h"

#include "meshoptimizer.h"

extern "C" {

int gk_meshopt_decode_vertex_buffer(void *destination, size_t count, size_t stride,
                                    const unsigned char *buffer, size_t buffer_size) {
    return meshopt_decodeVertexBuffer(destination, count, stride, buffer, buffer_size);
}

int gk_meshopt_decode_index_buffer(void *destination, size_t count, size_t index_size,
                                   const unsigned char *buffer, size_t buffer_size) {
    return meshopt_decodeIndexBuffer(destination, count, index_size, buffer, buffer_size);
}

int gk_meshopt_decode_index_sequence(void *destination, size_t count, size_t index_size,
                                     const unsigned char *buffer, size_t buffer_size) {
    return meshopt_decodeIndexSequence(destination, count, index_size, buffer, buffer_size);
}

void gk_meshopt_decode_filter_oct(void *buffer, size_t count, size_t stride) {
    meshopt_decodeFilterOct(buffer, count, stride);
}

void gk_meshopt_decode_filter_quat(void *buffer, size_t count, size_t stride) {
    meshopt_decodeFilterQuat(buffer, count, stride);
}

void gk_meshopt_decode_filter_exp(void *buffer, size_t count, size_t stride) {
    meshopt_decodeFilterExp(buffer, count, stride);
}

}  // extern "C"
