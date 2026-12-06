// Normally emitted by Draco's CMake. We compile with cc, so provide the minimal
// feature set: mesh + point-cloud encoding, no transcoder, no JS.
#ifndef DRACO_FEATURES_H_
#define DRACO_FEATURES_H_
#define DRACO_MESH_COMPRESSION_SUPPORTED
#define DRACO_NORMAL_ENCODING_SUPPORTED
#define DRACO_STANDARD_EDGEBREAKER_SUPPORTED
#define DRACO_PREDICTIVE_EDGEBREAKER_SUPPORTED
#define DRACO_POINT_CLOUD_COMPRESSION_SUPPORTED
#endif  // DRACO_FEATURES_H_
