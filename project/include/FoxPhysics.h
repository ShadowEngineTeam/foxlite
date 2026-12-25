#pragma once

#include <stdint.h>

// The physics of scenes, made with Bullet. Poses are 3 values for the position and 4 for the rotation

enum FoxPhysicsEvent
{
	FOX_CONTACT_BEGIN,
	FOX_CONTACT_END,
	FOX_SENSOR_BEGIN,
	FOX_SENSOR_END,
	FOX_HIT, // data: point, speed
	FOX_MOVE // data: pose
};

uint64_t foxphysics_createWorld(float gravityX, float gravityY, float gravityZ);
// Its bodies must be destroyed first
void foxphysics_destroyWorld(uint64_t world);
void foxphysics_setGravity(uint64_t world, float x, float y, float z);
void foxphysics_step(uint64_t world, float time, int subSteps);

// ids: the user ids of the two bodies
int foxphysics_countEvents(uint64_t world, int type);
void foxphysics_getEvent(uint64_t world, int type, int index, int *ids, float *data);

// result: point, normal, fraction. Returns the user id of the body, 0 if there wasn't any
int foxphysics_raycast(uint64_t world, const float *from, const float *to, int mask, float *result);

uint64_t foxphysics_createBody(uint64_t world, int type, const float *pose, int userID);
void foxphysics_destroyBody(uint64_t body);
void foxphysics_setType(uint64_t body, int type);
void foxphysics_setPose(uint64_t body, const float *pose);
void foxphysics_moveTo(uint64_t body, const float *pose, float time);
void foxphysics_setEnabled(uint64_t body, bool enabled);
void foxphysics_setAwake(uint64_t body, bool awake);
bool foxphysics_isAwake(uint64_t body);
void foxphysics_setBullet(uint64_t body, bool bullet);
void foxphysics_setLocks(uint64_t body, bool x, bool y, bool z, bool rotationX, bool rotationY, bool rotationZ);
void foxphysics_setTuning(uint64_t body, float gravityScale, float linearDamping, float angularDamping);
float foxphysics_getMass(uint64_t body);

void foxphysics_getVelocity(uint64_t body, bool angular, float *result);
void foxphysics_setVelocity(uint64_t body, bool angular, float x, float y, float z);
void foxphysics_applyForce(uint64_t body, bool impulse, float x, float y, float z);
void foxphysics_applyForceAt(uint64_t body, bool impulse, float x, float y, float z, float pointX, float pointY, float pointZ);
void foxphysics_applyTorque(uint64_t body, bool impulse, float x, float y, float z);

// material: density, friction, restitution, rolling resistance
void foxphysics_setShape(const float *material, bool sensor, int category, int mask);
// These use what was set with foxphysics_setShape(), offset is a pose. False if the shape is invalid
bool foxphysics_addBox(uint64_t body, float width, float height, float depth, const float *offset);
bool foxphysics_addSphere(uint64_t body, float radius, const float *offset);
bool foxphysics_addCapsule(uint64_t body, float radius, float height, const float *offset);
bool foxphysics_addHull(uint64_t body, const float *points, int count, const float *offset);
bool foxphysics_addMesh(uint64_t body, const float *points, int pointCount, const int *indices, int indexCount);

// values: mass, thickness, stiffness, bending, friction, damping, how much it keeps its shape. 0 if it's invalid
uint64_t foxphysics_createSoft(uint64_t world, const float *positions, int numVertices, const int *indices, int numIndices, const float *values, int category, int mask);
uint64_t foxphysics_createRope(uint64_t world, const float *from, const float *to, int segments, const float *values, int category, int mask);
void foxphysics_destroySoft(uint64_t soft);
// Joins what is around a point to a body, or to the world if it's 0. Returns how much was joined
int foxphysics_attachSoft(uint64_t soft, float x, float y, float z, float radius, uint64_t body);
void foxphysics_detachSoft(uint64_t soft);
void foxphysics_pushSoft(uint64_t soft, float x, float y, float z);
// amount: from the previous step to the current one. matrix: from the world to the model
void foxphysics_getSoft(uint64_t soft, float amount, const float *matrix, float *positions, float *normals);
// A tube with a ring of sides + 1 vertices for each point of the rope, and one more for each end
void foxphysics_getRope(uint64_t soft, float amount, const float *matrix, float radius, int sides, float *positions, float *normals);
