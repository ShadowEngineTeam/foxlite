package foxlite.mmd;

#if (cpp && !macro)
import cpp.Float32;
import cpp.Pointer;
import cpp.RawPointer;
import cpp.UInt64;
import foxlite.math.FoxMathUtil;
import foxlite.mmd.FoxMMDData;
import foxlite.mesh.FoxMesh;
import foxlite.mesh.buffer.FoxVertexBuffer;
import foxlite.mesh.buffer.FoxVertexBufferType;
import haxe.io.Bytes;
import lime.utils.Float32Array;

/**
	The physics of a `FoxMMD`. Each model has its own world, so its size and place don't change how it moves
**/
@:access(foxlite.mmd.FoxMMD)
class FoxMMDPhysics {
	static inline final JUMP = 1.; // The meters that a body can move in a frame before starting again

	final mmd:FoxMMD;
	final data:FoxMMDData;
	final world:UInt64;
	final softBodies:Array<FoxMMDSoftBody> = [];

	// Where each body is from its bone
	final offsets:Array<Array<Float>> = [];

	// Of all the bodies, 7 values for each one
	final targets:Array<Float32> = [];
	final poses:Array<Float32>;

	// The body that moves each bone, and the bones that move because of them
	final bodyOf:Array<Int>;
	final moved:Array<Int> = [];

	// Where the model is, without its scale
	final rootPosition:Array<Float> = [0., 0., 0.];
	final rootRotation:Array<Float> = [0., 0., 0., 1.];
	final rootInverse:Array<Float> = [0., 0., 0., 1.];

	var mustReset:Bool = true;

	public function new(mmd:FoxMMD, data:FoxMMDData) {
		this.mmd = mmd;
		this.data = data;
		world = FoxBullet.createWorld();

		updateRoot();
		bodyOf = [for(_ in data.bones) -1];
		for(i => body in data.bodies) {
			var place = body.bone < 0 ? [0., 0., 0.] : data.bones[body.bone].place;
			offsets.push([for(c in 0...3) body.place[c] - place[c]].concat(body.rotation));
			if(body.type != 0 && body.bone >= 0) bodyOf[body.bone] = i;

			// Joints need them where they were in the file
			var pose:Array<Float32> = [for(v in body.place.concat(body.rotation)) v];
			for(v in pose) targets.push(v);
			var size:Array<Float32> = [for(v in body.size) Math.max(v, 0.001)];
			var values:Array<Float32> = [body.mass, body.linearDamping, body.angularDamping, body.restitution, body.friction];
			FoxBullet.addBody(world, body.type, body.shape, Pointer.ofArray(size).constRaw, Pointer.ofArray(pose).constRaw, Pointer.ofArray(values).constRaw, 1 << body.group, body.mask);
		}
		poses = targets.copy();
		for(joint in data.joints) {
			var a = data.bodies[joint.a], b = data.bodies[joint.b];
			if(a == null || b == null || a == b || (a.type == 0 && b.type == 0)) continue;
			var pose:Array<Float32> = [for(v in joint.place.concat(joint.rotation)) v];
			var limits:Array<Float32> = [for(v in joint.limits) v], springs:Array<Float32> = [for(v in joint.springs) v];
			FoxBullet.addJoint(world, joint.a, joint.b, Pointer.ofArray(pose).constRaw, Pointer.ofArray(limits).constRaw, Pointer.ofArray(springs).constRaw);
		}
		for(soft in data.softBodies) if(soft.mesh >= 0) softBodies.push(new FoxMMDSoftBody(this, softBodies.length, soft));

		var isMoved = [for(_ in data.bones) false];
		for(list in [mmd.before, mmd.after]) for(i in list) {
			var parent = data.bones[i].parent;
			isMoved[i] = bodyOf[i] >= 0 || (parent >= 0 && isMoved[parent]);
			if(isMoved[i]) moved.push(i);
		}
	}

	public function reset() {
		mustReset = true;
	}

	public function isMoving(bone:Int):Bool {
		return bodyOf[bone] >= 0;
	}

	function updateRoot() {
		var root = mmd.skin.root.transform, scale = FoxMathUtil.scaleFromMatrix(root).x, m = root.rawData;
		var rotation = FoxMathUtil.quaternionFromMatrix(root);
		rootRotation[0] = rotation.x; rootRotation[1] = rotation.y; rootRotation[2] = rotation.z; rootRotation[3] = rotation.w;
		for(c in 0...3) {
			rootPosition[c] = scale == 0 ? 0 : m[12 + c] / scale;
			rootInverse[c] = -rootRotation[c];
		}
		rootInverse[3] = rootRotation[3];
	}

	final v:Array<Float> = [0., 0., 0.];
	final q:Array<Float> = [0., 0., 0., 1.];

	// Where a body is if it follows its bone
	function getPose(i:Int, output:Array<Float32>, at:Int) {
		var bone = data.bodies[i].bone, offset = offsets[i];
		for(c in 0...3) v[c] = offset[c];
		for(c in 0...4) q[c] = offset[3 + c];
		if(bone >= 0) {
			FoxMMD.rotate(mmd.rotations, bone * 4, v);
			for(c in 0...3) v[c] += mmd.positions[bone * 3 + c];
			FoxMMD.multiply(mmd.rotations, bone * 4, q, 0, q, 0);
		}
		FoxMMD.rotate(rootRotation, 0, v);
		FoxMMD.multiply(rootRotation, 0, q, 0, q, 0);
		for(c in 0...3) output[at + c] = v[c] + rootPosition[c];
		for(c in 0...4) output[at + 3 + c] = q[c];
	}

	final result:Array<Float32> = [for(_ in 0...7) 0];

	public function update(dt:Float) {
		updateRoot();
		for(i => body in data.bodies) if(body.type == 0) {
			getPose(i, result, 0);
			var distance = 0.;
			for(c in 0...3) distance += (result[c] - targets[i * 7 + c]) * (result[c] - targets[i * 7 + c]);
			if(!(distance < JUMP * JUMP)) mustReset = true;
			for(c in 0...7) targets[i * 7 + c] = result[c];
		}

		var isReset = mustReset;
		if(isReset) {
			mustReset = false;
			for(i in 0...data.bodies.length) getPose(i, targets, i * 7);
		}
		if(targets.length > 0) FoxBullet.setTargets(world, Pointer.ofArray(targets).constRaw);
		for(soft in softBodies) soft.follow(isReset);

		if(isReset) FoxBullet.reset(world);
		else if(dt > 0) {
			var time = Math.min(dt, 1 / 15);
			applyImpulses(time);
			FoxBullet.step(world, time, Math.ceil(time * 60 - 0.1), mmd.gravity.x, mmd.gravity.y, mmd.gravity.z);
		}
		if(poses.length > 0) FoxBullet.getPoses(world, Pointer.ofArray(poses).raw);

		for(i in moved) {
			var body = bodyOf[i];
			if(body < 0) {
				mmd.place(i);
				continue;
			}
			for(c in 0...3) v[c] = poses[body * 7 + c] - rootPosition[c];
			for(c in 0...4) q[c] = poses[body * 7 + 3 + c];
			FoxMMD.rotate(rootInverse, 0, v);
			FoxMMD.multiply(rootInverse, 0, q, 0, q, 0);

			// Takes out where the body is from the bone
			var offset = offsets[body], p = i * 3, r = i * 4, parent = data.bones[i].parent;
			for(c in 0...3) conjugate[c] = -offset[3 + c];
			conjugate[3] = offset[6];
			FoxMMD.multiply(q, 0, conjugate, 0, q, 0);
			if(data.bodies[body].type == 2) mmd.place(i);
			else {
				for(c in 0...3) mmd.positions[p + c] = v[c];
				for(c in 0...3) v[c] = offset[c];
				FoxMMD.rotate(q, 0, v);
				for(c in 0...3) mmd.positions[p + c] -= v[c];
			}
			for(c in 0...4) mmd.rotations[r + c] = q[c];
			if(!(Math.abs(mmd.positions[p]) < 1e4)) mustReset = true;

			// For the ones that follow it
			if(parent < 0) for(c in 0...4) mmd.turns[r + c] = q[c];
			else {
				for(c in 0...3) conjugate[c] = -mmd.rotations[parent * 4 + c];
				conjugate[3] = mmd.rotations[parent * 4 + 3];
				FoxMMD.multiply(conjugate, 0, q, 0, mmd.turns, r);
			}
		}
	}

	final conjugate:Array<Float> = [0., 0., 0., 1.];

	// Each frame of MikuMikuDance adds one
	function applyImpulses(time:Float) {
		for(i => morph in data.morphs) if(morph.type == IMPULSE && mmd.totals[i] != 0) for(member in morph.members) {
			var body = member.index;
			if(data.bodies[body] == null || data.bodies[body].type == 0) continue;
			if(!Lambda.exists(member.values, v -> v != 0)) {
				FoxBullet.stop(world, body);
				continue;
			}
			for(c in 0...4) q[c] = member.isAdded ? poses[body * 7 + 3 + c] : rootRotation[c];
			for(part in 0...2) {
				for(c in 0...3) v[c] = member.values[part * 3 + c];
				FoxMMD.rotate(q, 0, v);
				for(c in 0...3) result[part * 3 + c] = v[c];
			}
			var pointer = Pointer.ofArray(result);
			FoxBullet.push(world, body, pointer.constRaw, pointer.add(3).constRaw, mmd.totals[i] * time * 30);
		}
	}

	public function updateSoftBodies() {
		for(soft in softBodies) soft.update();
	}

	public function destroy() {
		for(soft in softBodies) soft.destroy();
		FoxBullet.destroyWorld(world);
	}
}

/**
	A mesh of a `FoxMMD` that bends, like clothes or a rope
**/
@:access(foxlite.mmd)
@:access(foxlite.mesh.FoxMesh)
private class FoxMMDSoftBody {
	final physics:FoxMMDPhysics;
	final index:Int;
	final data:FoxMMDSoftBodyData;

	// shortcut: the shape keys of its mesh don't work while it moves, blend them in the targets if a model needs it
	final original:FoxMesh;
	final mesh:FoxMesh;
	final replaced:Array<FoxVertexBuffer> = [];
	final positions:Float32Array;
	final normals:Float32Array;

	final targets:Array<Float32>;
	final pins:Array<Int> = [];

	public function new(physics:FoxMMDPhysics, index:Int, data:FoxMMDSoftBodyData) {
		this.physics = physics;
		this.index = index;
		this.data = data;
		targets = [for(v in data.positions) v];
		var count = Std.int(targets.length / 3), settings:Array<Float32> = [for(v in data.settings) v];
		var indices:Array<Int> = data.indices, options:Array<Int> = data.options; // Pointers need their type
		FoxBullet.addSoftBody(
			physics.world, Pointer.ofArray(targets).constRaw, count, Pointer.ofArray(indices).constRaw, indices.length,
			Pointer.ofArray(settings).constRaw, Pointer.ofArray(options).constRaw, 1 << data.group, data.mask
		);
		for(anchor in data.anchors) {
			if(anchor.body >= physics.data.bodies.length) continue;
			if(anchor.body < 0) pins.push(anchor.vertex);
			FoxBullet.attach(physics.world, index, anchor.vertex, anchor.body);
		}

		// Its vertices only follow the first bone, so they can be anywhere
		var model = physics.mmd.model;
		original = model.meshes[data.mesh];
		mesh = original.copy();
		mesh.shapeKeys = [];
		mesh.bounds = null;
		positions = add(FoxVertexBufferType.VERTICES, 3, count);
		normals = add(FoxVertexBufferType.NORMALS, 3, count);
		add(FoxVertexBufferType.BONE_INDICES, 4, count);
		var weights = add(FoxVertexBufferType.WEIGHTS, 4, count);
		for(i in 0...count) weights[i * 4] = 1;
		for(type in [FoxVertexBufferType.SKIN_CENTERS, FoxVertexBufferType.SKIN_OFFSETS]) mesh.__replaceBuffer(type, null);
		model.setMeshAt(data.mesh, mesh);
	}

	function add(type:Int, components:Int, count:Int):Float32Array {
		var buffer = new FoxVertexBuffer(count, components, true), values = new Float32Array(count * components);
		buffer.uploadFromTypedArray(values);
		mesh.__replaceBuffer(type, buffer);
		replaced.push(buffer);
		return values;
	}

	/**
		Calculates where the bones move its vertices

		@param all If it isn't only for the ones that always follow them
	**/
	public function follow(all:Bool) {
		if(all) for(i in 0...Std.int(targets.length / 3)) setTarget(i);
		else for(i in pins) setTarget(i);
		FoxBullet.setSoftTarget(physics.world, index, Pointer.ofArray(targets).constRaw);
	}

	function setTarget(i:Int) {
		var mmd = physics.mmd, v = physics.v, x = 0., y = 0., z = 0.;
		for(k in 0...4) {
			var weight = data.weights[i * 4 + k], bone = data.joints[i * 4 + k];
			if(weight == 0) continue;
			var place = physics.data.bones[bone].place;
			for(c in 0...3) v[c] = data.positions[i * 3 + c] - place[c];
			FoxMMD.rotate(mmd.rotations, bone * 4, v);
			x += (v[0] + mmd.positions[bone * 3]) * weight;
			y += (v[1] + mmd.positions[bone * 3 + 1]) * weight;
			z += (v[2] + mmd.positions[bone * 3 + 2]) * weight;
		}
		v[0] = x; v[1] = y; v[2] = z;
		FoxMMD.rotate(physics.rootRotation, 0, v);
		for(c in 0...3) targets[i * 3 + c] = v[c] + physics.rootPosition[c];
	}

	/**
		Takes the shape that it has now, after moving the bones
	**/
	public function update() {
		var mmd = physics.mmd, v = physics.v, q = physics.q, pose = physics.result, place = physics.data.bones[0].place;
		for(c in 0...3) v[c] = -place[c];
		FoxMMD.rotate(mmd.rotations, 0, v);
		for(c in 0...3) v[c] += mmd.positions[c];
		FoxMMD.rotate(physics.rootRotation, 0, v);
		FoxMMD.multiply(physics.rootRotation, 0, mmd.rotations, 0, q, 0);
		for(c in 0...3) pose[c] = v[c] + physics.rootPosition[c];
		for(c in 0...4) pose[3 + c] = q[c];
		FoxBullet.getSoftBody(physics.world, index, Pointer.ofArray(pose).constRaw, pointer(positions), pointer(normals));
		if(!(Math.abs(positions[0]) < 1e4)) physics.mustReset = true;

		mesh.buffers[FoxVertexBufferType.VERTICES].updateFromTypedArray(positions);
		mesh.buffers[FoxVertexBufferType.NORMALS].updateFromTypedArray(normals);
		mesh.calculateBounds(positions);
		mmd.model.buildMeshBoundsCache();
	}

	static function pointer(values:Float32Array):RawPointer<Float32> {
		return cast Pointer.ofArray((values.buffer:Bytes).getData()).raw;
	}

	public function destroy() {
		var model = physics.mmd.model;
		if(model.meshes != null && model.meshes[data.mesh] == mesh) model.setMeshAt(data.mesh, original);
		for(buffer in replaced) buffer.dispose();
	}
}
#end
