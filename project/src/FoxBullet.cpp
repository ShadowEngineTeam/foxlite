#include "FoxBullet.h"
#include "FoxSoftMesh.h"

#include <btBulletDynamicsCommon.h>
#include <BulletSoftBody/btSoftBodyRigidBodyCollisionConfiguration.h>
#include <BulletSoftBody/btSoftRigidDynamicsWorld.h>
#include <algorithm>
#include <memory>
#include <vector>

// Models are made for these units, the margins and tolerances of Bullet depend on them
static const float unit = 12.5f;

static btVector3 toVector(const float *v) { return btVector3(v[0], v[1], v[2]); }
static btVector3 toPosition(const float *v) { return toVector(v) * unit; }
static btTransform toTransform(const float *pose) { return btTransform(btQuaternion(pose[3], pose[4], pose[5], pose[6]).normalized(), toPosition(pose)); }

// Other files have structures with the same names
namespace
{
struct Body
{
	std::unique_ptr<btCollisionShape> shape;
	std::unique_ptr<btMotionState> motion;
	std::unique_ptr<btRigidBody> body;
	btTransform target;
};

struct SoftBody
{
	FoxSoftMesh mesh;
	std::vector<btVector3> targets;
	std::vector<bool> pinned;
};

struct World
{
	btSoftBodyRigidBodyCollisionConfiguration configuration;
	btCollisionDispatcher dispatcher;
	btDbvtBroadphase broadphase;
	btSequentialImpulseConstraintSolver solver;
	btSoftRigidDynamicsWorld world;
	std::vector<Body> bodies;
	std::vector<SoftBody> softBodies;
	std::vector<std::unique_ptr<btTypedConstraint>> joints;

	World() : dispatcher(&configuration), world(&dispatcher, &broadphase, &solver, &configuration) {}

	~World()
	{
		for (auto &joint : joints)
			world.removeConstraint(joint.get());
		for (SoftBody &soft : softBodies)
			world.removeSoftBody(soft.mesh.body.get());
		for (Body &body : bodies)
			world.removeRigidBody(body.body.get());
		softBodies.clear();
	}
};

} // namespace

static World &get(uint64_t world) { return *(World *)(uintptr_t)world; }

uint64_t foxbt_createWorld() { return (uint64_t)(uintptr_t)new World(); }
void foxbt_destroyWorld(uint64_t world) { delete &get(world); }

static void setGravity(World &world, const btVector3 &gravity)
{
	if (world.world.getGravity() == gravity)
		return;
	world.world.setGravity(gravity);
	world.world.getWorldInfo().m_gravity = gravity;
}

void foxbt_step(uint64_t pointer, float time, int steps, float x, float y, float z)
{
	World &world = get(pointer);
	setGravity(world, btVector3(x, y, z) * unit);
	btScalar dt = time / steps;
	for (int i = 0; i < steps; ++i)
	{
		// A part of the way in each step
		btScalar amount = btScalar(1) / (steps - i);
		for (Body &body : world.bodies)
			if (body.body->isKinematicObject())
			{
				const btTransform &from = body.body->getWorldTransform();
				btTransform to(from.getRotation().slerp(body.target.getRotation(), amount), from.getOrigin().lerp(body.target.getOrigin(), amount));
				body.body->getMotionState()->setWorldTransform(to);
			}
		for (SoftBody &soft : world.softBodies)
			for (size_t v = 0; v < soft.mesh.nodes.size(); ++v)
				if (soft.pinned[v])
				{
					btSoftBody::Node &node = soft.mesh.body->m_nodes[soft.mesh.nodes[v]];
					node.m_v = (soft.targets[v] - node.m_x) * amount / dt;
				}
		world.world.stepSimulation(dt, 0);
	}
	world.world.getWorldInfo().m_sparsesdf.GarbageCollect();
}

void foxbt_addBody(uint64_t pointer, int type, int shape, const float *size, const float *pose, const float *values, int group, int mask)
{
	World &world = get(pointer);
	Body body;
	btVector3 half = toPosition(size);
	if (shape == 0)
		body.shape.reset(new btSphereShape(half.x()));
	else if (shape == 1)
		body.shape.reset(new btBoxShape(half));
	else
		body.shape.reset(new btCapsuleShape(half.x(), half.y()));

	btScalar mass = type == 0 ? 0 : std::max(values[0], 0.001f);
	btVector3 inertia(0, 0, 0);
	if (mass > 0)
		body.shape->calculateLocalInertia(mass, inertia);
	body.target = toTransform(pose);
	body.motion.reset(new btDefaultMotionState(body.target));
	btRigidBody::btRigidBodyConstructionInfo info(mass, body.motion.get(), body.shape.get(), inertia);
	info.m_linearDamping = values[1];
	info.m_angularDamping = values[2];
	info.m_restitution = values[3];
	info.m_friction = values[4];
	info.m_additionalDamping = true;
	body.body.reset(new btRigidBody(info));
	body.body->setActivationState(DISABLE_DEACTIVATION);
	body.body->setSleepingThresholds(0, 0);
	if (type == 0)
		body.body->setCollisionFlags(body.body->getCollisionFlags() | btCollisionObject::CF_KINEMATIC_OBJECT);
	world.world.addRigidBody(body.body.get(), group, mask);
	world.bodies.push_back(std::move(body));
}

void foxbt_addJoint(uint64_t pointer, int a, int b, const float *pose, const float *limits, const float *springs)
{
	World &world = get(pointer);
	btRigidBody &bodyA = *world.bodies[a].body, &bodyB = *world.bodies[b].body;
	btTransform joint = toTransform(pose);
	auto *constraint = new btGeneric6DofSpringConstraint(bodyA, bodyB, bodyA.getWorldTransform().inverse() * joint, bodyB.getWorldTransform().inverse() * joint, true);
	constraint->setLinearLowerLimit(toPosition(limits));
	constraint->setLinearUpperLimit(toPosition(limits + 3));
	constraint->setAngularLowerLimit(toVector(limits + 6));
	constraint->setAngularUpperLimit(toVector(limits + 9));
	for (int i = 0; i < 6; ++i)
	{
		if (springs[i] != 0)
		{
			constraint->enableSpring(i, true);
			constraint->setStiffness(i, springs[i]);
		}
		constraint->setParam(BT_CONSTRAINT_STOP_ERP, 0.475f, i); // The one of MikuMikuDance
	}
	world.world.addConstraint(constraint);
	world.joints.emplace_back(constraint);
}

void foxbt_push(uint64_t pointer, int index, const float *velocity, const float *torque, float amount)
{
	btRigidBody &body = *get(pointer).bodies[index].body;
	body.applyCentralImpulse(toPosition(velocity) * amount);
	body.applyTorqueImpulse(toVector(torque) * amount);
}

static void stop(btRigidBody &body)
{
	body.clearForces();
	body.setLinearVelocity(btVector3(0, 0, 0));
	body.setAngularVelocity(btVector3(0, 0, 0));
}

void foxbt_stop(uint64_t pointer, int index) { stop(*get(pointer).bodies[index].body); }

void foxbt_addSoftBody(uint64_t pointer, const float *positions, int numVertices, const int *indices, int numIndices, const float *settings, const int *options, int group, int mask)
{
	World &world = get(pointer);
	SoftBody soft;
	for (int i = 0; i < numVertices; ++i)
		soft.targets.push_back(toPosition(positions + i * 3));
	soft.pinned.assign(numVertices, false);
	soft.mesh.build(world.world.getWorldInfo(), soft.targets.data(), numVertices, indices, numIndices, options[0] != 0);
	btSoftBody *body = soft.mesh.body.get();

	const float *shape = settings + 2, *clusters = settings + 14, *material = settings + 20;
	btSoftBody::Config &config = body->m_cfg;
	static const btSoftBody::eAeroModel::_ models[] = {btSoftBody::eAeroModel::V_Point, btSoftBody::eAeroModel::V_TwoSided, btSoftBody::eAeroModel::V_OneSided, btSoftBody::eAeroModel::F_TwoSided, btSoftBody::eAeroModel::F_OneSided};
	config.aeromodel = models[std::min(std::max(options[4], 0), 4)];
	btScalar *values[] = {&config.kVCF, &config.kDP, &config.kDG, &config.kLF, &config.kPR, &config.kVC, &config.kDF, &config.kMT, &config.kCHR, &config.kKHR, &config.kSHR, &config.kAHR};
	for (int i = 0; i < 12; ++i)
		*values[i] = shape[i];
	btScalar *clusterValues[] = {&config.kSRHR_CL, &config.kSKHR_CL, &config.kSSHR_CL, &config.kSR_SPLT_CL, &config.kSK_SPLT_CL, &config.kSS_SPLT_CL};
	for (int i = 0; i < 6; ++i)
		*clusterValues[i] = clusters[i];
	config.viterations = std::max(options[5], 0);
	config.piterations = std::max(options[6], 1);
	config.diterations = std::max(options[7], 0);
	config.citerations = std::max(options[8], 0);
	btSoftBody::Material &stiffness = *body->m_materials[0];
	stiffness.m_kLST = std::min(std::max(material[0], 0.001f), 1.0f);
	stiffness.m_kAST = std::min(std::max(material[1], 0.001f), 1.0f);
	stiffness.m_kVST = std::min(std::max(material[2], 0.001f), 1.0f);

	body->getCollisionShape()->setMargin(std::max(settings[1], 0.01f));
	body->setTotalMass(std::max(settings[0], 0.001f));
	if (options[1] > 1)
		body->generateBendingConstraints(options[1], &stiffness);
	if (options[3])
		body->randomizeConstraints();
	if (options[2] > 0)
	{
		body->generateClusters(options[2]);
		config.collisions = btSoftBody::fCollision::CL_RS | btSoftBody::fCollision::CL_SS;
	}
	if (config.kVC > 0 || config.kMT > 0)
		body->setPose(config.kVC > 0, config.kMT > 0);
	body->setActivationState(DISABLE_DEACTIVATION);
	world.world.addSoftBody(body, group, mask);
	world.softBodies.push_back(std::move(soft));
}

void foxbt_attach(uint64_t pointer, int index, int vertex, int body)
{
	World &world = get(pointer);
	SoftBody &soft = world.softBodies[index];
	if (body >= 0)
	{
		btRigidBody *other = world.bodies[body].body.get();
		// Joining two things that nothing moves divides by 0
		if (soft.mesh.body->m_nodes[soft.mesh.nodes[vertex]].m_im > 0 || other->getInvMass() > 0)
			soft.mesh.body->appendAnchor(soft.mesh.nodes[vertex], other, true);
		return;
	}
	soft.pinned[vertex] = true;
	soft.mesh.body->setMass(soft.mesh.nodes[vertex], 0);
}

void foxbt_setSoftTarget(uint64_t pointer, int index, const float *positions)
{
	SoftBody &soft = get(pointer).softBodies[index];
	for (size_t i = 0; i < soft.targets.size(); ++i)
		soft.targets[i] = toPosition(positions + i * 3);
}

void foxbt_getSoftBody(uint64_t pointer, int index, const float *pose, float *positions, float *normals)
{
	btTransform inverse = toTransform(pose).inverse();
	FoxSoftMesh &mesh = get(pointer).softBodies[index].mesh;
	mesh.write([&](int node) { return inverse * mesh.body->m_nodes[node].m_x / unit; }, positions, normals);
}

void foxbt_setTargets(uint64_t pointer, const float *poses)
{
	for (Body &body : get(pointer).bodies)
	{
		body.target = toTransform(poses);
		poses += 7;
	}
}

void foxbt_getPoses(uint64_t pointer, float *poses)
{
	for (const Body &body : get(pointer).bodies)
	{
		const btTransform &transform = body.body->getWorldTransform();
		btQuaternion rotation = transform.getRotation();
		for (int k = 0; k < 3; ++k)
			poses[k] = transform.getOrigin()[k] / unit;
		for (int k = 0; k < 4; ++k)
			poses[3 + k] = rotation[k];
		poses += 7;
	}
}

void foxbt_reset(uint64_t pointer)
{
	World &world = get(pointer);
	for (Body &body : world.bodies)
	{
		body.body->getMotionState()->setWorldTransform(body.target);
		body.body->setWorldTransform(body.target);
		body.body->setInterpolationWorldTransform(body.target);
		body.body->setInterpolationLinearVelocity(btVector3(0, 0, 0));
		body.body->setInterpolationAngularVelocity(btVector3(0, 0, 0));
		stop(*body.body);
	}
	for (SoftBody &soft : world.softBodies)
	{
		for (size_t i = 0; i < soft.mesh.nodes.size(); ++i)
		{
			btSoftBody::Node &node = soft.mesh.body->m_nodes[soft.mesh.nodes[i]];
			node.m_x = node.m_q = soft.targets[i];
			node.m_v = node.m_f = btVector3(0, 0, 0);
		}
		soft.mesh.body->updateNormals();
		soft.mesh.body->updateBounds();
	}
	world.solver.reset();
}
