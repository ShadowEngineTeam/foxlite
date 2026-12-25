#include "FoxPhysics.h"
#include "FoxSoftMesh.h"

#include <btBulletDynamicsCommon.h>
#include <BulletCollision/CollisionDispatch/btCompoundCompoundCollisionAlgorithm.h>
#include <BulletCollision/CollisionDispatch/btInternalEdgeUtility.h>
#include <BulletCollision/CollisionShapes/btEmptyShape.h>
#include <BulletCollision/CollisionShapes/btShapeHull.h>
#include <BulletCollision/CollisionShapes/btTriangleShape.h>
#include <BulletSoftBody/btSoftBodyRigidBodyCollisionConfiguration.h>
#include <BulletSoftBody/btSoftRigidDynamicsWorld.h>
#include <LinearMath/btConvexHullComputer.h>
#include <algorithm>
#include <cmath>
#include <iterator>
#include <memory>
#include <tuple>
#include <vector>

enum { STATIC, KINEMATIC, DYNAMIC };

static const float hitSpeed = 1; // Slower contacts aren't hits
static const float touchDistance = 0.005f;

static btVector3 toVector(const float *v) { return btVector3(v[0], v[1], v[2]); }

static btTransform toTransform(const float *pose)
{
	btQuaternion rotation(pose[3], pose[4], pose[5], pose[6]);
	return btTransform(rotation.length2() > 0 ? rotation.normalized() : btQuaternion::getIdentity(), toVector(pose));
}

static void write(float *output, const btVector3 &v)
{
	for (int i = 0; i < 3; ++i)
		output[i] = v[i];
}

// Other files have structures with the same names
namespace
{
struct World;

struct Shape
{
	BT_DECLARE_ALIGNED_ALLOCATOR();

	// Shapes are around their center of mass, with their principal axes
	std::unique_ptr<btCollisionShape> shape;
	btTransform local = btTransform::getIdentity();
	btVector3 inertia = btVector3(0, 0, 0);
	float mass = 0, friction, restitution, rolling, inner = 0;
	int category, mask;
	bool sensor;

	// Only for meshes
	std::vector<float> points;
	std::vector<int> indices;
	std::unique_ptr<btTriangleIndexVertexArray> triangles;
	std::unique_ptr<btTriangleInfoMap> edges;
	std::unique_ptr<btRigidBody> mesh;

	bool touches(const Shape &other) const { return (category & other.mask) && (other.category & mask); }
};

struct Body
{
	BT_DECLARE_ALIGNED_ALLOCATOR();

	World *world;
	int id, type;
	bool enabled = true, bullet = false;
	float gravityScale = 1, linearDamping = 0, angularDamping = 0;
	btVector3 linearFactor = btVector3(1, 1, 1), angularFactor = btVector3(1, 1, 1);
	btVector3 velocity = btVector3(0, 0, 0), spin = btVector3(0, 0, 0); // Of kinematic bodies

	std::vector<std::unique_ptr<Shape>> shapes;
	btEmptyShape empty;
	std::unique_ptr<btCompoundShape> solids, sensors;
	std::unique_ptr<btRigidBody> body;
	std::unique_ptr<btCollisionObject> sensor;
	btTransform center = btTransform::getIdentity(); // Where the center of mass is
	btTransform reported;

	btTransform getPose() const { return body->getWorldTransform() * center.inverse(); }
	bool isMoving() const { return type == KINEMATIC && (!velocity.isZero() || !spin.isZero()); }
};

struct Soft
{
	World *world;
	FoxSoftMesh mesh;
	std::vector<btVector3> previous;
	float damping, nodeMass;

	btVector3 getPlace(int node, float amount) const { return previous[node].lerp(mesh.body->m_nodes[node].m_x, amount); }
};

struct Contact
{
	int a, b;
	bool sensor;
	bool operator<(const Contact &other) const { return std::tie(a, b, sensor) < std::tie(other.a, other.b, other.sensor); }
};

struct Event
{
	int a, b;
	float data[7];
};

static Body *getBody(const btCollisionObject *object) { return (Body *)object->getUserPointer(); }

static bool isSensor(const btCollisionObject *object)
{
	Body *body = getBody(object);
	return body != nullptr && body->sensor.get() == object;
}

// How fast they get closer
static float getSpeed(const btManifoldPoint &point, const btRigidBody *a, const btRigidBody *b)
{
	if (a == nullptr || b == nullptr)
		return 0;
	btVector3 place = point.getPositionWorldOnB();
	btVector3 velocity = b->getVelocityInLocalPoint(place - b->getWorldTransform().getOrigin()) - a->getVelocityInLocalPoint(place - a->getWorldTransform().getOrigin());
	return velocity.dot(point.m_normalWorldOnB);
}

struct Dispatcher : btCollisionDispatcher
{
	bool isSweeping = false;

	using btCollisionDispatcher::btCollisionDispatcher;

	bool needsCollision(const btCollisionObject *a, const btCollisionObject *b) override
	{
		Body *bodyA = getBody(a), *bodyB = getBody(b);
		if (bodyA != nullptr && bodyA == bodyB)
			return false;
		bool sensorA = isSensor(a), sensorB = isSensor(b);
		if (sensorA || sensorB)
		{
			const Body *other = sensorA ? bodyB : bodyA;
			if (sensorA == sensorB || other == nullptr || other->type == STATIC)
				return false;
		}
		if (isSweeping && bodyA != nullptr && !bodyA->bullet && !b->isStaticOrKinematicObject())
			return false;
		return btCollisionDispatcher::needsCollision(a, b);
	}
};

struct DynamicsWorld : btSoftRigidDynamicsWorld
{
	using btSoftRigidDynamicsWorld::btSoftRigidDynamicsWorld;

	// Forces are the same in all the substeps
	void applyGravity() override {}
	void clearForces() override {}

	// They would take the speed out of fast things that bounce, clamping their movement is enough
	void createPredictiveContacts(btScalar) override {}

	// Contacts start before things touch, they must bounce only when they do
	void solveConstraints(btContactSolverInfo &info) override
	{
		std::vector<std::pair<btManifoldPoint *, btScalar>> waiting;
		for (int i = 0; i < getDispatcher()->getNumManifolds(); ++i)
		{
			btPersistentManifold *manifold = getDispatcher()->getManifoldByIndexInternal(i);
			for (int k = 0; k < manifold->getNumContacts(); ++k)
			{
				btManifoldPoint &point = manifold->getContactPoint(k);
				if (!(point.m_combinedRestitution > 0))
					continue;
				float speed = getSpeed(point, btRigidBody::upcast(manifold->getBody0()), btRigidBody::upcast(manifold->getBody1()));
				if (!(speed > info.m_restitutionVelocityThreshold))
					continue;
				if (speed * info.m_timeStep > point.getDistance())
					point.setDistance(0); // Getting out of others would make it faster
				else
				{
					waiting.emplace_back(&point, point.m_combinedRestitution);
					point.m_combinedRestitution = 0;
				}
			}
		}
		btSoftRigidDynamicsWorld::solveConstraints(info);
		for (auto &contact : waiting)
			contact.first->m_combinedRestitution = contact.second;
	}

	void integrateTransforms(btScalar time) override
	{
		Dispatcher *dispatcher = (Dispatcher *)getDispatcher();
		dispatcher->isSweeping = true;
		btSoftRigidDynamicsWorld::integrateTransforms(time);
		dispatcher->isSweeping = false;
	}
};

struct World
{
	BT_DECLARE_ALIGNED_ALLOCATOR();

	btSoftBodyRigidBodyCollisionConfiguration configuration;
	Dispatcher dispatcher;
	btDbvtBroadphase broadphase;
	btSequentialImpulseConstraintSolver solver;
	DynamicsWorld world;
	std::vector<Body *> bodies;
	std::vector<Soft *> softs;
	std::vector<Contact> contacts, current;
	std::vector<Event> events[6];
	size_t firstHit = 0; // Of the substep

	World() : dispatcher(&configuration), world(&dispatcher, &broadphase, &solver, &configuration) {}
};

} // namespace

template <class Type>
static Type &get(uint64_t pointer) { return *(Type *)(uintptr_t)pointer; }
template <class Type>
static uint64_t toPointer(Type *value) { return (uint64_t)(uintptr_t)value; }

// ------------- Contacts -------------

static bool shouldTouch(const btCollisionShape *a, const btCollisionShape *b)
{
	const Shape *shapeA = (Shape *)a->getUserPointer(), *shapeB = (Shape *)b->getUserPointer();
	return shapeA == nullptr || shapeB == nullptr || shapeA->touches(*shapeB);
}

static const Shape *getShape(const btCollisionObjectWrapper *wrapper)
{
	void *shape = wrapper->getCollisionShape()->getUserPointer();
	return (Shape *)(shape != nullptr ? shape : wrapper->getCollisionObject()->getCollisionShape()->getUserPointer());
}

static bool addedContact(btManifoldPoint &point, const btCollisionObjectWrapper *a, int, int, const btCollisionObjectWrapper *b, int partB, int indexB)
{
	const Shape *shapeA = getShape(a), *shapeB = getShape(b);
	if (shapeA == nullptr || shapeB == nullptr || shapeA->sensor || shapeB->sensor)
		return false;
	point.m_combinedFriction = std::sqrt(shapeA->friction * shapeB->friction);
	point.m_combinedRestitution = std::max(shapeA->restitution, shapeB->restitution);
	point.m_combinedRollingFriction = std::max(shapeA->rolling, shapeB->rolling);
	// So things don't hit the edges between triangles when they slide
	if (shapeB->edges != nullptr)
		btAdjustInternalEdgeContacts(point, b, a, partB, indexB);

	if (point.getLifeTime() > 0)
		return true;
	const btRigidBody *bodyA = btRigidBody::upcast(a->getCollisionObject()), *bodyB = btRigidBody::upcast(b->getCollisionObject());
	float speed = getSpeed(point, bodyA, bodyB);
	if (!(speed > hitSpeed))
		return true;

	// Only the fastest point of each two bodies
	int idA = getBody(bodyA)->id, idB = getBody(bodyB)->id;
	World &world = *getBody(bodyA)->world;
	std::vector<Event> &hits = world.events[FOX_HIT];
	Event *hit = nullptr;
	for (size_t i = world.firstHit; i < hits.size() && hit == nullptr; ++i)
		if (hits[i].a == idA && hits[i].b == idB)
			hit = &hits[i];
	if (hit == nullptr)
	{
		hits.push_back({idA, idB, {}});
		hit = &hits.back();
	}
	if (speed > hit->data[3])
	{
		write(hit->data, point.getPositionWorldOnB());
		hit->data[3] = speed;
	}
	return true;
}

static void findContacts(World &world)
{
	std::vector<Contact> &current = world.current;
	current.clear();
	for (int i = 0; i < world.dispatcher.getNumManifolds(); ++i)
	{
		const btPersistentManifold *manifold = world.dispatcher.getManifoldByIndexInternal(i);
		const Body *a = getBody(manifold->getBody0()), *b = getBody(manifold->getBody1());
		int count = manifold->getNumContacts();
		if (a == nullptr || b == nullptr || count == 0)
			continue;
		bool sensorA = isSensor(manifold->getBody0()), sensorB = isSensor(manifold->getBody1());
		if (sensorB || (!sensorA && a->id > b->id))
			std::swap(a, b);
		Contact contact = {a->id, b->id, sensorA || sensorB};
		// They stop when they are farther than where they start, so they don't flicker
		bool touches = std::binary_search(world.contacts.begin(), world.contacts.end(), contact);
		for (int k = 0; k < count && !touches; ++k)
			touches = manifold->getContactPoint(k).getDistance() <= (contact.sensor ? 0 : touchDistance);
		if (touches)
			current.push_back(contact);
	}
	std::sort(current.begin(), current.end());
	current.erase(std::unique(current.begin(), current.end(), [](const Contact &a, const Contact &b) { return !(a < b) && !(b < a); }), current.end());

	auto report = [&](const std::vector<Contact> &from, const std::vector<Contact> &without, int event) {
		std::vector<Contact> changed;
		std::set_difference(from.begin(), from.end(), without.begin(), without.end(), std::back_inserter(changed));
		for (const Contact &contact : changed)
			world.events[contact.sensor ? event + FOX_SENSOR_BEGIN : event].push_back({contact.a, contact.b, {}});
	};
	report(current, world.contacts, FOX_CONTACT_BEGIN);
	report(world.contacts, current, FOX_CONTACT_END);
	std::swap(world.contacts, current);
}

// ------------- World -------------

static void applyGravity(Body &body)
{
	body.body->setGravity(body.world->world.getGravity() * body.gravityScale);
}

uint64_t foxphysics_createWorld(float gravityX, float gravityY, float gravityZ)
{
	gContactAddedCallback = addedContact;
	gCompoundChildShapePairCallback = shouldTouch;
	gCompoundCompoundChildShapePairCallback = shouldTouch;
	World *world = new World();
	world->world.setForceUpdateAllAabbs(false);
	world->world.getSolverInfo().m_numIterations = 5; // In each substep
	foxphysics_setGravity(toPointer(world), gravityX, gravityY, gravityZ);
	return toPointer(world);
}

void foxphysics_destroyWorld(uint64_t world) { delete &get<World>(world); }

void foxphysics_setGravity(uint64_t pointer, float x, float y, float z)
{
	World &world = get<World>(pointer);
	world.world.setGravity(btVector3(x, y, z));
	world.world.getWorldInfo().m_gravity = btVector3(x, y, z);
	for (Body *body : world.bodies)
		applyGravity(*body);
}

static void followBody(Body &body)
{
	if (body.sensor != nullptr)
		body.sensor->setWorldTransform(body.getPose());
}

void foxphysics_step(uint64_t pointer, float time, int subSteps)
{
	World &world = get<World>(pointer);
	for (auto &events : world.events)
		events.clear();
	if (!(time > 0))
		return;
	subSteps = std::max(subSteps, 1);
	float dt = time / subSteps;
	for (Soft *soft : world.softs)
	{
		for (size_t i = 0; i < soft->previous.size(); ++i)
			soft->previous[i] = soft->mesh.body->m_nodes[(int)i].m_x;
		soft->mesh.body->m_cfg.kDP = 1 - std::exp(-soft->damping * dt);
	}

	world.world.btDiscreteDynamicsWorld::applyGravity();
	for (int i = 0; i < subSteps; ++i)
	{
		for (Body *body : world.bodies)
		{
			if (body->type != KINEMATIC)
				continue;
			// They would keep others awake
			body->body->forceActivationState(body->isMoving() ? DISABLE_DEACTIVATION : ISLAND_SLEEPING);
			if (!body->isMoving() || !body->enabled)
				continue;
			btTransform next;
			btTransformUtil::integrateTransform(body->body->getWorldTransform(), body->velocity, body->spin, dt, next);
			body->body->setWorldTransform(next);
		}
		world.firstHit = world.events[FOX_HIT].size();
		world.world.stepSimulation(dt, 0);
		for (Body *body : world.bodies)
			followBody(*body);
		findContacts(world);
	}
	world.world.btDiscreteDynamicsWorld::clearForces();
	world.world.getWorldInfo().m_sparsesdf.GarbageCollect();

	for (Body *body : world.bodies)
	{
		const btTransform &transform = body->body->getWorldTransform();
		if (body->type == STATIC || body->reported == transform)
			continue;
		body->reported = transform;
		btTransform pose = body->getPose();
		btQuaternion rotation = pose.getRotation();
		Event event = {body->id, 0, {}};
		write(event.data, pose.getOrigin());
		for (int k = 0; k < 4; ++k)
			event.data[3 + k] = rotation[k];
		world.events[FOX_MOVE].push_back(event);
	}
}

int foxphysics_countEvents(uint64_t world, int type) { return (int)get<World>(world).events[type].size(); }

void foxphysics_getEvent(uint64_t world, int type, int index, int *ids, float *data)
{
	const Event &event = get<World>(world).events[type][index];
	ids[0] = event.a;
	ids[1] = event.b;
	std::copy(event.data, event.data + 7, data);
}

namespace
{
struct Ray : btCollisionWorld::ClosestRayResultCallback
{
	int mask;

	Ray(const btVector3 &from, const btVector3 &to, int mask) : ClosestRayResultCallback(from, to), mask(mask) {}

	bool needsCollision(btBroadphaseProxy *proxy) const override
	{
		const btCollisionObject *object = (btCollisionObject *)proxy->m_clientObject;
		return getBody(object) != nullptr && !isSensor(object) && (proxy->m_collisionFilterGroup & mask);
	}

	btScalar addSingleResult(btCollisionWorld::LocalRayResult &result, bool isWorldNormal) override
	{
		const btCollisionShape *shape = result.m_collisionObject->getCollisionShape();
		if (shape->isCompound() && result.m_localShapeInfo != nullptr)
			shape = ((const btCompoundShape *)shape)->getChildShape(result.m_localShapeInfo->m_triangleIndex);
		const Shape *hit = (Shape *)shape->getUserPointer();
		if (hit != nullptr && !(hit->category & mask))
			return m_closestHitFraction;
		return ClosestRayResultCallback::addSingleResult(result, isWorldNormal);
	}
};
} // namespace

int foxphysics_raycast(uint64_t world, const float *from, const float *to, int mask, float *result)
{
	Ray ray(toVector(from), toVector(to), mask);
	get<World>(world).world.rayTest(ray.m_rayFromWorld, ray.m_rayToWorld, ray);
	if (!ray.hasHit())
		return 0;
	write(result, ray.m_hitPointWorld);
	write(result + 3, ray.m_hitNormalWorld);
	result[6] = ray.m_closestHitFraction;
	return getBody(ray.m_collisionObject)->id;
}

// ------------- Bodies -------------

static void wakeTouching(Body &body)
{
	for (int i = 0; i < body.world->dispatcher.getNumManifolds(); ++i)
	{
		const btPersistentManifold *manifold = body.world->dispatcher.getManifoldByIndexInternal(i);
		const btCollisionObject *a = manifold->getBody0(), *b = manifold->getBody1();
		if (getBody(a) == &body || getBody(b) == &body)
			(getBody(a) == &body ? b : a)->activate();
	}
}

static void removeObject(Body &body, btCollisionObject *object)
{
	if (object != nullptr && object->getBroadphaseHandle() != nullptr)
		body.world->world.removeCollisionObject(object);
}

static void leaveWorld(Body &body)
{
	wakeTouching(body);
	removeObject(body, body.body.get());
	removeObject(body, body.sensor.get());
	for (auto &shape : body.shapes)
		removeObject(body, shape->mesh.get());
}

static void enterWorld(Body &body)
{
	if (!body.enabled)
		return;
	DynamicsWorld &world = body.world->world;
	int groups[2] = {0, 0}, masks[2] = {0, 0};
	for (auto &shape : body.shapes)
	{
		if (shape->mesh != nullptr)
		{
			if (body.type == STATIC)
				world.addRigidBody(shape->mesh.get(), shape->category, shape->mask);
			continue;
		}
		groups[shape->sensor] |= shape->category;
		masks[shape->sensor] |= shape->mask;
	}
	// Without shapes it can still move
	if (groups[0] != 0 || body.type == DYNAMIC)
		world.addRigidBody(body.body.get(), groups[0], masks[0]);
	if (body.sensor != nullptr)
		world.addCollisionObject(body.sensor.get(), groups[1], masks[1]);
}

static void place(Body &body, const btTransform &pose)
{
	btTransform transform = pose * body.center;
	std::vector<btCollisionObject *> objects = {body.body.get()};
	body.body->setWorldTransform(transform);
	body.body->setInterpolationWorldTransform(transform);
	body.body->updateInertiaTensor();
	followBody(body);
	if (body.sensor != nullptr)
		objects.push_back(body.sensor.get());
	for (auto &shape : body.shapes)
		if (shape->mesh != nullptr)
		{
			shape->mesh->setWorldTransform(pose);
			shape->mesh->setInterpolationWorldTransform(pose);
			objects.push_back(shape->mesh.get());
		}
	for (btCollisionObject *object : objects)
		if (object->getBroadphaseHandle() != nullptr)
			body.world->world.updateSingleAabb(object);
}

static btMatrix3x3 outerProduct(const btVector3 &v) { return btMatrix3x3(v * v.x(), v * v.y(), v * v.z()); }

// Of something that is away from its center of mass
static btMatrix3x3 getInertia(float mass, const btMatrix3x3 &tensor, const btVector3 &distance)
{
	btScalar length = distance.length2() * mass;
	return tensor + btMatrix3x3(length, 0, 0, 0, length, 0, 0, 0, length) - outerProduct(distance) * mass;
}

static void forgetShape(Body &body, btCollisionShape *shape)
{
	if (shape != nullptr)
		body.world->world.getWorldInfo().m_sparsesdf.RemoveReferences(shape);
}

// After changing its type or its shapes
static void rebuild(Body &body)
{
	btTransform pose = body.getPose(), previousCenter = body.center;
	leaveWorld(body);
	btRigidBody &rigid = *body.body;

	std::vector<Shape *> solids, all;
	for (auto &shape : body.shapes)
	{
		if (shape->mesh != nullptr)
			continue;
		all.push_back(shape.get());
		if (!shape->sensor)
			solids.push_back(shape.get());
	}

	float mass = 0;
	btVector3 inertia(0, 0, 0), middle(0, 0, 0);
	for (Shape *shape : all)
	{
		mass += shape->mass;
		middle += shape->local.getOrigin() * shape->mass;
	}
	body.center.setIdentity();
	bool isSingle = all.size() == 1 && solids.size() == 1;
	if (isSingle)
	{
		body.center = solids[0]->local;
		inertia = solids[0]->inertia;
	}
	else if (mass > 0)
	{
		body.center.setOrigin(middle / mass);
		btMatrix3x3 tensor(0, 0, 0, 0, 0, 0, 0, 0, 0);
		for (Shape *shape : all)
		{
			const btMatrix3x3 &basis = shape->local.getBasis();
			tensor += getInertia(shape->mass, basis.scaled(shape->inertia) * basis.transpose(), shape->local.getOrigin() - body.center.getOrigin());
		}
		tensor.diagonalize(body.center.getBasis(), 0.00001f, 20);
		inertia.setValue(tensor[0][0], tensor[1][1], tensor[2][2]);
	}

	forgetShape(body, body.solids.get());
	rigid.setCollisionShape(&body.empty);
	body.solids.reset();
	if (isSingle)
		rigid.setCollisionShape(solids[0]->shape.get());
	else if (!solids.empty())
	{
		body.solids.reset(new btCompoundShape(true, (int)solids.size()));
		btTransform inverse = body.center.inverse();
		for (Shape *shape : solids)
			body.solids->addChildShape(inverse * shape->local, shape->shape.get());
		rigid.setCollisionShape(body.solids.get());
	}
	body.sensor.reset();
	body.sensors.reset();
	if (all.size() > solids.size())
	{
		body.sensors.reset(new btCompoundShape(true, (int)all.size()));
		for (Shape *shape : all)
			if (shape->sensor)
				body.sensors->addChildShape(shape->local, shape->shape.get());
		body.sensor.reset(new btCollisionObject());
		body.sensor->setCollisionShape(body.sensors.get());
		body.sensor->setCollisionFlags(btCollisionObject::CF_STATIC_OBJECT | btCollisionObject::CF_NO_CONTACT_RESPONSE);
		body.sensor->setActivationState(DISABLE_DEACTIVATION);
		body.sensor->setUserPointer(&body);
	}

	bool isDynamic = body.type == DYNAMIC && mass > 0;
	rigid.setMassProps(isDynamic ? mass : 0, isDynamic ? inertia : btVector3(0, 0, 0));
	int flags = btCollisionObject::CF_CUSTOM_MATERIAL_CALLBACK;
	if (!isDynamic)
	{
		flags |= body.type == KINEMATIC ? btCollisionObject::CF_KINEMATIC_OBJECT : btCollisionObject::CF_STATIC_OBJECT;
		rigid.setLinearVelocity(btVector3(0, 0, 0));
		rigid.setAngularVelocity(btVector3(0, 0, 0));
	}
	rigid.setCollisionFlags(flags);
	rigid.forceActivationState(isDynamic ? ACTIVE_TAG : ISLAND_SLEEPING);
	rigid.setDeactivationTime(0);
	rigid.setLinearFactor(body.linearFactor);
	rigid.setAngularFactor(body.angularFactor);
	applyGravity(body);
	// Fast things stop at what they would go through.
	// shortcut: only the ones with a single shape, sweep each shape if others need it
	float inner = isSingle ? solids[0]->inner : 0;
	rigid.setCcdMotionThreshold(inner);
	rigid.setCcdSweptSphereRadius(inner * 0.5f);
	if (!solids.empty())
		rigid.setFriction(solids[0]->friction); // For soft bodies

	// What is attached to it stays in the same place
	btTransform change = body.center.inverse() * previousCenter;
	for (Soft *soft : body.world->softs)
		for (int i = 0; i < soft->mesh.body->m_anchors.size(); ++i)
			if (soft->mesh.body->m_anchors[i].m_body == &rigid)
				soft->mesh.body->m_anchors[i].m_local = change * soft->mesh.body->m_anchors[i].m_local;

	place(body, pose);
	enterWorld(body);
}

uint64_t foxphysics_createBody(uint64_t world, int type, const float *pose, int id)
{
	Body *body = new Body();
	body->world = &get<World>(world);
	body->type = type;
	body->id = id;
	btRigidBody::btRigidBodyConstructionInfo info(0, nullptr, &body->empty);
	info.m_startWorldTransform = toTransform(pose);
	body->body.reset(new btRigidBody(info));
	body->body->setUserPointer(body);
	body->body->setFlags(body->body->getFlags() | BT_DISABLE_WORLD_GRAVITY);
	body->body->setSleepingThresholds(0.2f, 0.3f);
	rebuild(*body);
	body->reported = body->body->getWorldTransform();
	body->world->bodies.push_back(body);
	return toPointer(body);
}

static void detach(btSoftBody &soft, const btRigidBody *body)
{
	for (int i = soft.m_anchors.size() - 1; i >= 0; --i)
		if (body == nullptr || soft.m_anchors[i].m_body == body)
		{
			soft.m_anchors[i].m_node->m_battach = 0;
			soft.m_collisionDisabledObjects.remove(soft.m_anchors[i].m_body);
			soft.m_anchors.swap(i, soft.m_anchors.size() - 1);
			soft.m_anchors.pop_back();
		}
}

void foxphysics_destroyBody(uint64_t pointer)
{
	Body &body = get<Body>(pointer);
	leaveWorld(body);
	for (Soft *soft : body.world->softs)
		detach(*soft->mesh.body, body.body.get());
	for (auto &shape : body.shapes)
		forgetShape(body, shape->shape.get());
	std::vector<Body *> &bodies = body.world->bodies;
	bodies.erase(std::find(bodies.begin(), bodies.end(), &body));
	delete &body;
}

void foxphysics_setType(uint64_t pointer, int type)
{
	Body &body = get<Body>(pointer);
	body.type = type;
	body.velocity.setZero();
	body.spin.setZero();
	rebuild(body);
}

void foxphysics_setPose(uint64_t pointer, const float *pose)
{
	Body &body = get<Body>(pointer);
	wakeTouching(body);
	place(body, toTransform(pose));
	body.reported = body.body->getWorldTransform();
	body.body->activate();
}

void foxphysics_moveTo(uint64_t pointer, const float *pose, float time)
{
	Body &body = get<Body>(pointer);
	if (body.type == STATIC || !(time > 0))
		return;
	btVector3 velocity, spin;
	btTransformUtil::calculateVelocity(body.body->getWorldTransform(), toTransform(pose) * body.center, time, velocity, spin);
	foxphysics_setVelocity(pointer, false, velocity.x(), velocity.y(), velocity.z());
	foxphysics_setVelocity(pointer, true, spin.x(), spin.y(), spin.z());
}

void foxphysics_setEnabled(uint64_t pointer, bool enabled)
{
	Body &body = get<Body>(pointer);
	if (body.enabled == enabled)
		return;
	leaveWorld(body);
	body.enabled = enabled;
	enterWorld(body);
	body.body->activate();
}

void foxphysics_setAwake(uint64_t pointer, bool awake)
{
	Body &body = get<Body>(pointer);
	if (body.body->isStaticOrKinematicObject())
		return;
	if (awake)
		body.body->activate();
	else
		body.body->forceActivationState(ISLAND_SLEEPING);
}

bool foxphysics_isAwake(uint64_t pointer)
{
	const Body &body = get<Body>(pointer);
	return body.enabled && (body.isMoving() || (!body.body->isStaticOrKinematicObject() && body.body->isActive()));
}

void foxphysics_setBullet(uint64_t body, bool bullet) { get<Body>(body).bullet = bullet; }

void foxphysics_setLocks(uint64_t pointer, bool x, bool y, bool z, bool rotationX, bool rotationY, bool rotationZ)
{
	Body &body = get<Body>(pointer);
	body.linearFactor.setValue(!x, !y, !z);
	body.angularFactor.setValue(!rotationX, !rotationY, !rotationZ);
	btRigidBody &rigid = *body.body;
	rigid.setLinearFactor(body.linearFactor);
	rigid.setAngularFactor(body.angularFactor);
	rigid.setLinearVelocity(rigid.getLinearVelocity() * body.linearFactor);
	rigid.setAngularVelocity(rigid.getAngularVelocity() * body.angularFactor);
}

void foxphysics_setTuning(uint64_t pointer, float gravityScale, float linearDamping, float angularDamping)
{
	Body &body = get<Body>(pointer);
	body.gravityScale = gravityScale;
	applyGravity(body);
	body.body->setDamping(1 - std::exp(-linearDamping), 1 - std::exp(-angularDamping));
	body.body->activate();
}

float foxphysics_getMass(uint64_t body)
{
	float inverse = get<Body>(body).body->getInvMass();
	return inverse > 0 ? 1 / inverse : 0;
}

void foxphysics_getVelocity(uint64_t pointer, bool angular, float *result)
{
	const Body &body = get<Body>(pointer);
	if (body.type == KINEMATIC)
		write(result, angular ? body.spin : body.velocity);
	else
		write(result, angular ? body.body->getAngularVelocity() : body.body->getLinearVelocity());
}

void foxphysics_setVelocity(uint64_t pointer, bool angular, float x, float y, float z)
{
	Body &body = get<Body>(pointer);
	btVector3 velocity(x, y, z);
	if (body.type == KINEMATIC)
	{
		(angular ? body.spin : body.velocity) = velocity;
		if (!body.isMoving())
		{
			body.body->setLinearVelocity(btVector3(0, 0, 0));
			body.body->setAngularVelocity(btVector3(0, 0, 0));
		}
		return;
	}
	if (body.type == STATIC)
		return;
	if (angular)
		body.body->setAngularVelocity(velocity * body.angularFactor);
	else
		body.body->setLinearVelocity(velocity * body.linearFactor);
	body.body->activate();
}

static void push(Body &body, bool impulse, const btVector3 &amount, const btVector3 &place)
{
	body.body->activate();
	if (impulse)
		body.body->applyImpulse(amount, place);
	else
		body.body->applyForce(amount, place);
}

void foxphysics_applyForce(uint64_t body, bool impulse, float x, float y, float z)
{
	push(get<Body>(body), impulse, btVector3(x, y, z), btVector3(0, 0, 0));
}

void foxphysics_applyForceAt(uint64_t pointer, bool impulse, float x, float y, float z, float pointX, float pointY, float pointZ)
{
	Body &body = get<Body>(pointer);
	push(body, impulse, btVector3(x, y, z), btVector3(pointX, pointY, pointZ) - body.body->getWorldTransform().getOrigin());
}

void foxphysics_applyTorque(uint64_t pointer, bool impulse, float x, float y, float z)
{
	btRigidBody &body = *get<Body>(pointer).body;
	body.activate();
	if (impulse)
		body.applyTorqueImpulse(btVector3(x, y, z));
	else
		body.applyTorque(btVector3(x, y, z));
}

// ------------- Shapes -------------

static struct
{
	float density, friction, restitution, rolling;
	bool sensor;
	int category, mask;
} settings;

void foxphysics_setShape(const float *material, bool sensor, int category, int mask)
{
	settings = {material[0], material[1], material[2], material[3], sensor, category, mask};
}

static bool addShape(uint64_t body, std::unique_ptr<Shape> shape, btCollisionShape *collision, float rollingRadius)
{
	shape->shape.reset(collision);
	shape->friction = std::max(settings.friction, 0.f);
	shape->restitution = settings.restitution;
	shape->rolling = settings.rolling * rollingRadius;
	shape->sensor = settings.sensor;
	shape->category = settings.category;
	shape->mask = settings.mask;
	collision->setUserPointer(shape.get());
	get<Body>(body).shapes.push_back(std::move(shape));
	rebuild(get<Body>(body));
	return true;
}

bool foxphysics_addBox(uint64_t body, float width, float height, float depth, const float *offset)
{
	if (!(width > 0 && height > 0 && depth > 0))
		return false;
	std::unique_ptr<Shape> shape(new Shape());
	shape->local = toTransform(offset);
	shape->mass = settings.density * width * height * depth;
	shape->inertia = btVector3(height * height + depth * depth, width * width + depth * depth, width * width + height * height) * (shape->mass / 12);
	shape->inner = std::min(std::min(width, height), depth) / 2;
	return addShape(body, std::move(shape), new btBoxShape(btVector3(width, height, depth) / 2), 0);
}

bool foxphysics_addSphere(uint64_t body, float radius, const float *offset)
{
	if (!(radius > 0))
		return false;
	std::unique_ptr<Shape> shape(new Shape());
	shape->local = toTransform(offset);
	shape->mass = settings.density * 4 / 3 * SIMD_PI * radius * radius * radius;
	float inertia = shape->mass * 0.4f * radius * radius;
	shape->inertia.setValue(inertia, inertia, inertia);
	shape->inner = radius;
	return addShape(body, std::move(shape), new btSphereShape(radius), radius);
}

bool foxphysics_addCapsule(uint64_t body, float radius, float height, const float *offset)
{
	if (!(radius > 0))
		return false;
	float h = height - radius * 2, r2 = radius * radius;
	if (!(h > 0.02f * radius))
		return foxphysics_addSphere(body, radius, offset);
	std::unique_ptr<Shape> shape(new Shape());
	shape->local = toTransform(offset);
	float tube = settings.density * SIMD_PI * r2 * h, ends = settings.density * 4 / 3 * SIMD_PI * r2 * radius;
	shape->mass = tube + ends;
	float side = tube * (h * h / 12 + r2 / 4) + ends * (0.4f * r2 + h * h / 4 + 0.375f * h * radius);
	shape->inertia.setValue(side, tube * r2 / 2 + ends * 0.4f * r2, side);
	shape->inner = radius;
	return addShape(body, std::move(shape), new btCapsuleShape(radius, h), radius);
}

bool foxphysics_addHull(uint64_t body, const float *points, int count, const float *offset)
{
	std::vector<btVector3> vertices;
	for (int i = 0; i < count; ++i)
		vertices.push_back(toVector(points + i * 3));
	btConvexHullComputer hull;
	hull.compute((const btScalar *)vertices.data(), sizeof(btVector3), count, 0, 0);
	if (hull.vertices.size() > 64)
	{
		btConvexHullShape complete((const btScalar *)&hull.vertices[0], hull.vertices.size(), sizeof(btVector3));
		complete.setMargin(0);
		btShapeHull simple(&complete);
		if (simple.buildHull(0))
			hull.compute((const btScalar *)simple.getVertexPointer(), sizeof(btVector3), simple.numVertices(), 0, 0);
	}
	if (hull.vertices.size() < 4)
		return false;

	// Adds the tetrahedrons between a point and each triangle
	btVector3 origin = hull.vertices[0], middle(0, 0, 0);
	btMatrix3x3 squares(0, 0, 0, 0, 0, 0, 0, 0, 0);
	btScalar volume = 0;
	for (int i = 0; i < hull.faces.size(); ++i)
	{
		const btConvexHullComputer::Edge *first = &hull.edges[hull.faces[i]], *edge = first->getNextEdgeOfFace();
		btVector3 a = hull.vertices[first->getSourceVertex()] - origin;
		for (; edge->getTargetVertex() != first->getSourceVertex(); edge = edge->getNextEdgeOfFace())
		{
			btVector3 b = hull.vertices[edge->getSourceVertex()] - origin, c = hull.vertices[edge->getTargetVertex()] - origin;
			btScalar size = a.dot(b.cross(c)) / 6;
			volume += size;
			middle += (a + b + c) * (size / 4);
			squares += (outerProduct(a) + outerProduct(b) + outerProduct(c) + outerProduct(a + b + c)) * (size / 20);
		}
	}
	if (volume < 0)
	{
		volume = -volume;
		middle = -middle;
		squares = squares * -1;
	}
	btVector3 low = hull.vertices[0], high = low;
	for (int i = 0; i < hull.vertices.size(); ++i)
	{
		low.setMin(hull.vertices[i]);
		high.setMax(hull.vertices[i]);
	}
	btScalar size = (high - low).length();
	if (!(volume > size * size * size * 1e-6f))
		return false;
	middle /= volume;
	squares = squares + outerProduct(middle) * -volume;
	btScalar sum = squares[0][0] + squares[1][1] + squares[2][2];
	btMatrix3x3 tensor = btMatrix3x3(sum, 0, 0, 0, sum, 0, 0, 0, sum) - squares;
	btTransform principal(btMatrix3x3::getIdentity(), origin + middle);
	tensor.diagonalize(principal.getBasis(), 0.00001f, 20);

	std::unique_ptr<Shape> shape(new Shape());
	shape->local = toTransform(offset) * principal;
	shape->mass = settings.density * volume;
	shape->inertia = btVector3(tensor[0][0], tensor[1][1], tensor[2][2]) * settings.density;

	// The margin goes around it, so it's made smaller first
	std::vector<btVector3> smaller;
	for (int i = 0; i < hull.vertices.size(); ++i)
		smaller.push_back(principal.invXform(hull.vertices[i]));
	btScalar margin = hull.compute((const btScalar *)smaller.data(), sizeof(btVector3), (int)smaller.size(), 0.04f, 0.1f);
	btConvexHullShape *collision = new btConvexHullShape();
	if (margin > 0 && hull.vertices.size() >= 4)
		for (int i = 0; i < hull.vertices.size(); ++i)
			collision->addPoint(hull.vertices[i], false);
	else
	{
		margin = 0;
		for (const btVector3 &vertex : smaller)
			collision->addPoint(vertex, false);
	}
	collision->setMargin(margin);
	collision->recalcLocalAabb();
	shape->inner = std::min(std::min(high.x() - low.x(), high.y() - low.y()), high.z() - low.z()) / 4;
	return addShape(body, std::move(shape), collision, 0);
}

bool foxphysics_addMesh(uint64_t pointer, const float *points, int pointCount, const int *indices, int indexCount)
{
	for (int i = 0; i < indexCount; ++i)
		if (indices[i] < 0 || indices[i] >= pointCount)
			return false;
	Body &body = get<Body>(pointer);
	std::unique_ptr<Shape> shape(new Shape());
	shape->points.assign(points, points + pointCount * 3);
	for (int i = 0; i + 2 < indexCount; i += 3)
	{
		btVector3 a = toVector(points + indices[i] * 3), b = toVector(points + indices[i + 1] * 3), c = toVector(points + indices[i + 2] * 3);
		if ((b - a).cross(c - a).length2() > 0)
			shape->indices.insert(shape->indices.end(), indices + i, indices + i + 3);
	}
	if (shape->indices.empty())
		return false;
	shape->triangles.reset(new btTriangleIndexVertexArray((int)shape->indices.size() / 3, shape->indices.data(), 3 * sizeof(int), pointCount, shape->points.data(), 3 * sizeof(float)));
	btBvhTriangleMeshShape *collision = new btBvhTriangleMeshShape(shape->triangles.get(), true);
	shape->edges.reset(new btTriangleInfoMap());
	btGenerateInternalEdgeInfo(collision, shape->edges.get());

	btRigidBody::btRigidBodyConstructionInfo info(0, nullptr, collision);
	info.m_friction = std::max(settings.friction, 0.f);
	shape->mesh.reset(new btRigidBody(info));
	shape->mesh->setCollisionFlags(btCollisionObject::CF_STATIC_OBJECT | btCollisionObject::CF_CUSTOM_MATERIAL_CALLBACK);
	shape->mesh->setUserPointer(&body);
	return addShape(pointer, std::move(shape), collision, 0);
}

// ------------- Soft bodies -------------

static uint64_t addSoft(World &world, const std::vector<btVector3> &positions, const int *indices, int numIndices, bool isRope, const float *values, int category, int mask)
{
	std::unique_ptr<Soft> soft(new Soft());
	soft->world = &world;
	soft->mesh.build(world.world.getWorldInfo(), positions.data(), (int)positions.size(), indices, numIndices, isRope);
	btSoftBody &body = *soft->mesh.body;
	if (body.m_links.size() == 0)
		return 0;
	body.getCollisionShape()->setMargin(std::max(values[1], 0.001f));
	body.setTotalMass(std::max(values[0], 0.001f));
	soft->nodeMass = 1 / body.m_nodes[0].m_im;
	soft->damping = values[5];
	btSoftBody::Config &config = body.m_cfg;
	config.kDF = std::min(std::max(values[4], 0.f), 1.f);
	// Lines of many points stretch more
	config.piterations = isRope ? 20 : 8;
	btSoftBody::Material *material = body.m_materials[0];
	material->m_kLST = std::min(std::max(values[2], 0.001f), 1.f);
	if (values[3] > 0)
	{
		btSoftBody::Material *bending = body.appendMaterial();
		bending->m_kLST = std::min(values[3], 1.f);
		body.generateBendingConstraints(2, bending);
	}
	body.randomizeConstraints();
	if (values[6] > 0)
	{
		config.kMT = std::min(values[6], 1.f);
		body.setPose(false, true);
	}
	body.setActivationState(DISABLE_DEACTIVATION);
	soft->previous.assign(soft->mesh.places.begin(), soft->mesh.places.end());
	world.world.addSoftBody(&body, category, mask);
	world.softs.push_back(soft.get());
	return toPointer(soft.release());
}

uint64_t foxphysics_createSoft(uint64_t world, const float *positions, int numVertices, const int *indices, int numIndices, const float *values, int category, int mask)
{
	for (int i = 0; i < numIndices; ++i)
		if (indices[i] < 0 || indices[i] >= numVertices)
			return 0;
	std::vector<btVector3> places;
	for (int i = 0; i < numVertices; ++i)
		places.push_back(toVector(positions + i * 3));
	return addSoft(get<World>(world), places, indices, numIndices, false, values, category, mask);
}

uint64_t foxphysics_createRope(uint64_t world, const float *from, const float *to, int segments, const float *values, int category, int mask)
{
	std::vector<btVector3> places;
	std::vector<int> indices;
	for (int i = 0; i <= segments; ++i)
	{
		places.push_back(toVector(from).lerp(toVector(to), btScalar(i) / segments));
		if (i > 0)
			indices.insert(indices.end(), {i - 1, i, i});
	}
	return addSoft(get<World>(world), places, indices.data(), (int)indices.size(), true, values, category, mask);
}

void foxphysics_destroySoft(uint64_t pointer)
{
	Soft &soft = get<Soft>(pointer);
	soft.world->world.removeSoftBody(soft.mesh.body.get());
	std::vector<Soft *> &softs = soft.world->softs;
	softs.erase(std::find(softs.begin(), softs.end(), &soft));
	delete &soft;
}

int foxphysics_attachSoft(uint64_t pointer, float x, float y, float z, float radius, uint64_t body)
{
	btSoftBody &soft = *get<Soft>(pointer).mesh.body;
	btVector3 point(x, y, z);
	int count = 0;
	for (int i = 0; i < soft.m_nodes.size(); ++i)
	{
		btSoftBody::Node &node = soft.m_nodes[i];
		if ((node.m_x - point).length2() > radius * radius)
			continue;
		count++;
		if (node.m_battach)
			continue;
		if (body == 0)
		{
			soft.setMass(i, 0);
			node.m_v.setZero();
		}
		else if (node.m_im > 0)
			soft.appendAnchor(i, get<Body>(body).body.get(), true);
	}
	return count;
}

void foxphysics_detachSoft(uint64_t pointer)
{
	Soft &soft = get<Soft>(pointer);
	detach(*soft.mesh.body, nullptr);
	for (int i = 0; i < soft.mesh.body->m_nodes.size(); ++i)
		soft.mesh.body->setMass(i, soft.nodeMass);
}

void foxphysics_pushSoft(uint64_t pointer, float x, float y, float z)
{
	Soft &soft = get<Soft>(pointer);
	soft.mesh.body->addVelocity(btVector3(x, y, z) / (soft.nodeMass * soft.mesh.body->m_nodes.size()));
}

static btTransform toModel(const float *matrix)
{
	btTransform transform;
	transform.setBasis(btMatrix3x3(matrix[0], matrix[4], matrix[8], matrix[1], matrix[5], matrix[9], matrix[2], matrix[6], matrix[10]));
	transform.setOrigin(toVector(matrix + 12));
	return transform;
}

void foxphysics_getSoft(uint64_t pointer, float amount, const float *matrix, float *positions, float *normals)
{
	Soft &soft = get<Soft>(pointer);
	btTransform transform = toModel(matrix);
	soft.mesh.write([&](int node) { return transform * soft.getPlace(node, amount); }, positions, normals);
}

void foxphysics_getRope(uint64_t pointer, float amount, const float *matrix, float radius, int sides, float *positions, float *normals)
{
	Soft &soft = get<Soft>(pointer);
	btTransform transform = toModel(matrix);
	int count = (int)soft.previous.size();
	std::vector<btVector3> places;
	for (int i = 0; i < count; ++i)
		places.push_back(soft.getPlace(i, amount));

	btVector3 direction(0, 1, 0), side(0, 0, 0);
	for (int ring = 0; ring < count + 2; ++ring)
	{
		bool isEnd = ring == 0 || ring == count + 1;
		int i = std::min(std::max(ring - 1, 0), count - 1);
		btVector3 next = places[std::min(i + 1, count - 1)] - places[std::max(i - 1, 0)];
		if (next.length2() > 1e-12f)
			direction = next.normalized();
		// The previous one, so it doesn't twist
		side -= direction * side.dot(direction);
		if (side.length2() < 1e-6f)
		{
			btVector3 other;
			btPlaneSpace1(direction, side, other);
		}
		side.normalize();
		btVector3 up = direction.cross(side);
		for (int k = 0; k <= sides; ++k)
		{
			btScalar angle = SIMD_2_PI * k / sides;
			btVector3 around = side * std::cos(angle) + up * std::sin(angle);
			btVector3 normal = isEnd ? (ring == 0 ? -direction : direction) : around;
			write(positions, transform * (places[i] + around * (isEnd ? 0 : radius)));
			// shortcut: a rope in a model that is stretched has the wrong light, use the inverse of the matrix if it's needed
			write(normals, (transform.getBasis() * normal).normalized());
			positions += 3;
			normals += 3;
		}
	}
}
