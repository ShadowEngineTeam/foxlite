#pragma once

#include <stdint.h>

// The physics of the models of MikuMikuDance, made with Bullet as they're for it.
// Everything here is in meters, poses are 3 values for the position and 4 for the rotation, and bodies are used by the order they were added in.

uint64_t foxbt_createWorld();
void foxbt_destroyWorld(uint64_t world);
void foxbt_step(uint64_t world, float time, int steps, float x, float y, float z);

// type: 0 follows its target, others move. shape: 0 is a sphere, 1 a box and 2 a capsule. values: mass, damping, damping of the rotation, restitution and friction
void foxbt_addBody(uint64_t world, int type, int shape, const float *size, const float *pose, const float *values, int group, int mask);
// limits: the lowest and highest positions and angles, 3 for each one. springs: the stiffness of each position and angle
void foxbt_addJoint(uint64_t world, int a, int b, const float *pose, const float *limits, const float *springs);
void foxbt_push(uint64_t world, int body, const float *velocity, const float *torque, float amount);
void foxbt_stop(uint64_t world, int body);

// positions: 3 for each vertex. settings: mass, margin and the ones of the file (12 of the shape, 6 of the clusters and 3 of the material).
// options: if it only has lines, the distance of the bending links or 0, how many clusters, if the links are mixed, the aerodynamics and 4 of the iterations
void foxbt_addSoftBody(uint64_t world, const float *positions, int numVertices, const int *indices, int numIndices, const float *settings, const int *options, int group, int mask);
// Joins a vertex to a rigid body, or to its target if the body is -1, those go first
void foxbt_attach(uint64_t world, int softBody, int vertex, int body);
void foxbt_setSoftTarget(uint64_t world, int softBody, const float *positions);
// They are from the pose
void foxbt_getSoftBody(uint64_t world, int softBody, const float *pose, float *positions, float *normals);

// For all the bodies at once
void foxbt_setTargets(uint64_t world, const float *poses);
void foxbt_getPoses(uint64_t world, float *poses);
// Moves everything to its target
void foxbt_reset(uint64_t world);
