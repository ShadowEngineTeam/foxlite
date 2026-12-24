#pragma once

#include <stdint.h>

// What foxlite uses of box3d, bodies are 0 when they don't exist
enum FoxBox3DEvent
{
	FOX_CONTACT_BEGIN,
	FOX_CONTACT_END,
	FOX_SENSOR_BEGIN,
	FOX_SENSOR_END,
	FOX_HIT, // data: point, normal, speed
	FOX_MOVE // data: position, rotation
};

uint32_t foxb3_createWorld(float gravityX, float gravityY, float gravityZ);
void foxb3_destroyWorld(uint32_t world);
void foxb3_setGravity(uint32_t world, float x, float y, float z);
void foxb3_step(uint32_t world, float time, int subSteps);

int foxb3_countEvents(uint32_t world, int type);
// ids: the user ids of the two bodies. False if one doesn't exist anymore
bool foxb3_getEvent(uint32_t world, int type, int index, int *ids, float *data);

// result: point, normal, fraction. Returns the user id of the body, 0 if there wasn't any
int foxb3_raycast(uint32_t world, const float *from, const float *to, int mask, float *result);

// pose: position, rotation
uint64_t foxb3_createBody(uint32_t world, int type, const float *pose, int userID);
void foxb3_destroyBody(uint64_t body);
void foxb3_setType(uint64_t body, int type);
void foxb3_setPose(uint64_t body, const float *pose);
void foxb3_moveTo(uint64_t body, const float *pose, float time);
void foxb3_setEnabled(uint64_t body, bool enabled);
void foxb3_setAwake(uint64_t body, bool awake);
bool foxb3_isAwake(uint64_t body);
void foxb3_setBullet(uint64_t body, bool bullet);
void foxb3_setLocks(uint64_t body, bool x, bool y, bool z, bool rotationX, bool rotationY, bool rotationZ);
void foxb3_setTuning(uint64_t body, float gravityScale, float linearDamping, float angularDamping);
float foxb3_getMass(uint64_t body);

void foxb3_getVelocity(uint64_t body, bool angular, float *result);
void foxb3_setVelocity(uint64_t body, bool angular, float x, float y, float z);
void foxb3_applyForce(uint64_t body, bool impulse, float x, float y, float z);
void foxb3_applyForceAt(uint64_t body, bool impulse, float x, float y, float z, float pointX, float pointY, float pointZ);
void foxb3_applyTorque(uint64_t body, bool impulse, float x, float y, float z);

// material: density, friction, restitution, rolling resistance
void foxb3_setShape(const float *material, bool sensor, int category, int mask);
// These use what was set with foxb3_setShape(), offset: position, rotation. False if the shape is invalid
bool foxb3_addBox(uint64_t body, float width, float height, float depth, const float *offset);
bool foxb3_addSphere(uint64_t body, float radius, const float *offset);
bool foxb3_addCapsule(uint64_t body, float radius, float height, const float *offset);
bool foxb3_addHull(uint64_t body, const float *points, int count, const float *offset);
bool foxb3_addMesh(uint64_t body, const float *points, int pointCount, const int *indices, int indexCount);
