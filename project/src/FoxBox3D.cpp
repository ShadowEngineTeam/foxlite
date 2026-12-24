#include "FoxBox3D.h"

#include "box3d/box3d.h"

#include <math.h>
#include <vector>

static b3ShapeDef shapeDef;

static b3Vec3 toVector(const float *v)
{
	return {v[0], v[1], v[2]};
}

static b3Pos toPosition(const float *v)
{
	return b3ToPos(toVector(v));
}

static b3Quat toRotation(const float *v)
{
	return b3NormalizeQuat({{v[0], v[1], v[2]}, v[3]});
}

static void write(float *output, b3Vec3 v)
{
	output[0] = v.x;
	output[1] = v.y;
	output[2] = v.z;
}

static int userID(b3ShapeId shape)
{
	return b3Shape_IsValid(shape) ? (int)(intptr_t)b3Body_GetUserData(b3Shape_GetBody(shape)) : 0;
}

uint32_t foxb3_createWorld(float gravityX, float gravityY, float gravityZ)
{
	b3WorldDef def = b3DefaultWorldDef();
	def.gravity = {gravityX, gravityY, gravityZ};
	return b3StoreWorldId(b3CreateWorld(&def));
}

void foxb3_destroyWorld(uint32_t world)
{
	b3DestroyWorld(b3LoadWorldId(world));
}

void foxb3_setGravity(uint32_t world, float x, float y, float z)
{
	b3World_SetGravity(b3LoadWorldId(world), {x, y, z});
}

void foxb3_step(uint32_t world, float time, int subSteps)
{
	b3World_Step(b3LoadWorldId(world), time, subSteps);
}

int foxb3_countEvents(uint32_t world, int type)
{
	b3WorldId id = b3LoadWorldId(world);
	switch (type)
	{
		case FOX_CONTACT_BEGIN: return b3World_GetContactEvents(id).beginCount;
		case FOX_CONTACT_END: return b3World_GetContactEvents(id).endCount;
		case FOX_SENSOR_BEGIN: return b3World_GetSensorEvents(id).beginCount;
		case FOX_SENSOR_END: return b3World_GetSensorEvents(id).endCount;
		case FOX_HIT: return b3World_GetContactEvents(id).hitCount;
		case FOX_MOVE: return b3World_GetBodyEvents(id).moveCount;
	}
	return 0;
}

bool foxb3_getEvent(uint32_t world, int type, int index, int *ids, float *data)
{
	b3WorldId id = b3LoadWorldId(world);
	b3ShapeId a, b;
	switch (type)
	{
		case FOX_CONTACT_BEGIN:
		{
			b3ContactBeginTouchEvent &event = b3World_GetContactEvents(id).beginEvents[index];
			a = event.shapeIdA;
			b = event.shapeIdB;
			break;
		}
		case FOX_CONTACT_END:
		{
			b3ContactEndTouchEvent &event = b3World_GetContactEvents(id).endEvents[index];
			a = event.shapeIdA;
			b = event.shapeIdB;
			break;
		}
		case FOX_SENSOR_BEGIN:
		{
			b3SensorBeginTouchEvent &event = b3World_GetSensorEvents(id).beginEvents[index];
			a = event.sensorShapeId;
			b = event.visitorShapeId;
			break;
		}
		case FOX_SENSOR_END:
		{
			b3SensorEndTouchEvent &event = b3World_GetSensorEvents(id).endEvents[index];
			a = event.sensorShapeId;
			b = event.visitorShapeId;
			break;
		}
		case FOX_HIT:
		{
			b3ContactHitEvent &event = b3World_GetContactEvents(id).hitEvents[index];
			a = event.shapeIdA;
			b = event.shapeIdB;
			write(data, b3ToVec3(event.point));
			write(data + 3, event.normal);
			data[6] = event.approachSpeed;
			break;
		}
		default:
		{
			b3BodyMoveEvent &event = b3World_GetBodyEvents(id).moveEvents[index];
			ids[0] = (int)(intptr_t)event.userData;
			write(data, b3ToVec3(event.transform.p));
			write(data + 3, event.transform.q.v);
			data[6] = event.transform.q.s;
			return true;
		}
	}
	ids[0] = userID(a);
	ids[1] = userID(b);
	return ids[0] != 0 && ids[1] != 0;
}

int foxb3_raycast(uint32_t world, const float *from, const float *to, int mask, float *result)
{
	b3QueryFilter filter = b3DefaultQueryFilter();
	filter.maskBits = (uint32_t)mask;
	b3RayResult ray = b3World_CastRayClosest(b3LoadWorldId(world), toPosition(from), {to[0] - from[0], to[1] - from[1], to[2] - from[2]}, filter);
	if (!ray.hit)
		return 0;
	write(result, b3ToVec3(ray.point));
	write(result + 3, ray.normal);
	result[6] = ray.fraction;
	return userID(ray.shapeId);
}

uint64_t foxb3_createBody(uint32_t world, int type, const float *pose, int id)
{
	b3BodyDef def = b3DefaultBodyDef();
	def.type = (b3BodyType)type;
	def.position = toPosition(pose);
	def.rotation = toRotation(pose + 3);
	def.userData = (void *)(intptr_t)id;
	return b3StoreBodyId(b3CreateBody(b3LoadWorldId(world), &def));
}

void foxb3_destroyBody(uint64_t body)
{
	b3BodyId id = b3LoadBodyId(body);
	std::vector<b3ShapeId> shapes(b3Body_GetShapeCount(id));
	b3Body_GetShapes(id, shapes.data(), (int)shapes.size());
	// Shapes only keep a reference to their mesh
	std::vector<const b3MeshData *> meshes;
	for (b3ShapeId shape : shapes)
		if (b3Shape_GetType(shape) == b3_meshShape)
			meshes.push_back(b3Shape_GetMesh(shape).data);
	b3DestroyBody(id);
	for (const b3MeshData *mesh : meshes)
		b3DestroyMesh((b3MeshData *)mesh);
}

void foxb3_setType(uint64_t body, int type)
{
	b3Body_SetType(b3LoadBodyId(body), (b3BodyType)type);
}

void foxb3_setPose(uint64_t body, const float *pose)
{
	b3BodyId id = b3LoadBodyId(body);
	b3Body_SetTransform(id, toPosition(pose), toRotation(pose + 3));
	b3Body_SetAwake(id, true);
}

void foxb3_moveTo(uint64_t body, const float *pose, float time)
{
	b3WorldTransform target;
	target.p = toPosition(pose);
	target.q = toRotation(pose + 3);
	b3Body_SetTargetTransform(b3LoadBodyId(body), target, time, true);
}

void foxb3_setEnabled(uint64_t body, bool enabled)
{
	if (enabled)
		b3Body_Enable(b3LoadBodyId(body));
	else
		b3Body_Disable(b3LoadBodyId(body));
}

void foxb3_setAwake(uint64_t body, bool awake)
{
	b3Body_SetAwake(b3LoadBodyId(body), awake);
}

bool foxb3_isAwake(uint64_t body)
{
	return b3Body_IsAwake(b3LoadBodyId(body));
}

void foxb3_setBullet(uint64_t body, bool bullet)
{
	b3Body_SetBullet(b3LoadBodyId(body), bullet);
}

void foxb3_setLocks(uint64_t body, bool x, bool y, bool z, bool rotationX, bool rotationY, bool rotationZ)
{
	b3Body_SetMotionLocks(b3LoadBodyId(body), {x, y, z, rotationX, rotationY, rotationZ});
}

void foxb3_setTuning(uint64_t body, float gravityScale, float linearDamping, float angularDamping)
{
	b3BodyId id = b3LoadBodyId(body);
	b3Body_SetGravityScale(id, gravityScale);
	b3Body_SetLinearDamping(id, linearDamping);
	b3Body_SetAngularDamping(id, angularDamping);
}

float foxb3_getMass(uint64_t body)
{
	return b3Body_GetMass(b3LoadBodyId(body));
}

void foxb3_getVelocity(uint64_t body, bool angular, float *result)
{
	b3BodyId id = b3LoadBodyId(body);
	write(result, angular ? b3Body_GetAngularVelocity(id) : b3Body_GetLinearVelocity(id));
}

void foxb3_setVelocity(uint64_t body, bool angular, float x, float y, float z)
{
	b3BodyId id = b3LoadBodyId(body);
	if (angular)
		b3Body_SetAngularVelocity(id, {x, y, z});
	else
		b3Body_SetLinearVelocity(id, {x, y, z});
}

void foxb3_applyForce(uint64_t body, bool impulse, float x, float y, float z)
{
	b3BodyId id = b3LoadBodyId(body);
	if (impulse)
		b3Body_ApplyLinearImpulseToCenter(id, {x, y, z}, true);
	else
		b3Body_ApplyForceToCenter(id, {x, y, z}, true);
}

void foxb3_applyForceAt(uint64_t body, bool impulse, float x, float y, float z, float pointX, float pointY, float pointZ)
{
	b3BodyId id = b3LoadBodyId(body);
	b3Pos point = b3ToPos({pointX, pointY, pointZ});
	if (impulse)
		b3Body_ApplyLinearImpulse(id, {x, y, z}, point, true);
	else
		b3Body_ApplyForce(id, {x, y, z}, point, true);
}

void foxb3_applyTorque(uint64_t body, bool impulse, float x, float y, float z)
{
	b3BodyId id = b3LoadBodyId(body);
	if (impulse)
		b3Body_ApplyAngularImpulse(id, {x, y, z}, true);
	else
		b3Body_ApplyTorque(id, {x, y, z}, true);
}

void foxb3_setShape(const float *material, bool sensor, int category, int mask)
{
	shapeDef = b3DefaultShapeDef();
	shapeDef.density = material[0];
	shapeDef.baseMaterial.friction = material[1];
	shapeDef.baseMaterial.restitution = material[2];
	shapeDef.baseMaterial.rollingResistance = material[3];
	shapeDef.isSensor = sensor;
	shapeDef.filter.categoryBits = (uint32_t)category;
	shapeDef.filter.maskBits = (uint32_t)mask;
	shapeDef.enableSensorEvents = true;
	shapeDef.enableContactEvents = true;
	shapeDef.enableHitEvents = true;
}

static b3Transform toTransform(const float *offset)
{
	b3Transform transform;
	transform.p = toVector(offset);
	transform.q = toRotation(offset + 3);
	return transform;
}

bool foxb3_addBox(uint64_t body, float width, float height, float depth, const float *offset)
{
	if (!(width > 0 && height > 0 && depth > 0))
		return false;
	b3BoxHull box = b3MakeTransformedBoxHull(width / 2, height / 2, depth / 2, toTransform(offset));
	return B3_IS_NON_NULL(b3CreateHullShape(b3LoadBodyId(body), &shapeDef, &box.base));
}

bool foxb3_addSphere(uint64_t body, float radius, const float *offset)
{
	if (!(radius > 0))
		return false;
	b3Sphere sphere = {toVector(offset), radius};
	return B3_IS_NON_NULL(b3CreateSphereShape(b3LoadBodyId(body), &shapeDef, &sphere));
}

bool foxb3_addCapsule(uint64_t body, float radius, float height, const float *offset)
{
	if (!(radius > 0))
		return false;
	float half = height / 2 - radius;
	if (!(half > 0.01f * radius))
		return foxb3_addSphere(body, radius, offset);
	b3Transform transform = toTransform(offset);
	b3Capsule capsule = {b3TransformPoint(transform, {0, -half, 0}), b3TransformPoint(transform, {0, half, 0}), radius};
	return B3_IS_NON_NULL(b3CreateCapsuleShape(b3LoadBodyId(body), &shapeDef, &capsule));
}

bool foxb3_addHull(uint64_t body, const float *points, int count, const float *offset)
{
	b3Transform transform = toTransform(offset);
	std::vector<b3Vec3> vertices(count);
	for (int i = 0; i < count; ++i)
		vertices[i] = b3TransformPoint(transform, toVector(points + i * 3));
	b3HullData *hull = b3CreateHull(vertices.data(), count, 64);
	if (hull == nullptr)
		return false;
	bool added = B3_IS_NON_NULL(b3CreateHullShape(b3LoadBodyId(body), &shapeDef, hull));
	b3DestroyHull(hull);
	return added;
}

bool foxb3_addMesh(uint64_t body, const float *points, int pointCount, const int *indices, int indexCount)
{
	b3MeshDef def = {};
	std::vector<b3Vec3> vertices(pointCount);
	for (int i = 0; i < pointCount; ++i)
		vertices[i] = toVector(points + i * 3);
	std::vector<int32_t> triangles(indices, indices + indexCount);
	def.vertices = vertices.data();
	def.indices = triangles.data();
	def.vertexCount = pointCount;
	def.triangleCount = indexCount / 3;
	def.weldVertices = true;
	def.weldTolerance = 0.0001f;
	def.identifyEdges = true;
	b3MeshData *mesh = b3CreateMesh(&def, nullptr, 0);
	if (mesh == nullptr)
		return false;
	if (B3_IS_NON_NULL(b3CreateMeshShape(b3LoadBodyId(body), &shapeDef, mesh, {1, 1, 1})))
		return true;
	b3DestroyMesh(mesh);
	return false;
}
