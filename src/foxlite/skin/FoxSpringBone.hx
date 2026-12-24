package foxlite.skin;

import foxlite.FoxObject;
import openfl.geom.Matrix3D;
import openfl.geom.Vector3D;

/**
	A sphere that spring bones can't go through, or a capsule if it has a `tail`
**/
typedef FoxSpringCollider = {
	object:FoxObject,
	offset:Vector3D, // In the space of the object
	radius:Float,
	?tail:Vector3D
}

/**
	Makes a bone swing when its parents move, for hair, clothes and tails: `bone.spring = new FoxSpringBone(new Vector3D(0, -0.1, 0))`

	It works like the ones of [VRM](https://github.com/vrm-c/vrm-specification/blob/master/specification/VRMC_springBone-1.0/README.md).
**/
class FoxSpringBone {

	/**
		Where the bone ends in its own space, usually the position of the next one
	**/
	public var tail:Vector3D;

	/**
		How fast it goes back to its pose
	**/
	public var stiffness:Float = 1;

	/**
		How much of its speed it loses, from 0 to 1
	**/
	public var drag:Float = 0.4;

	public var gravity:Vector3D = new Vector3D();

	/**
		The size of its end for the colliders
	**/
	public var radius:Float = 0;
	public var colliders:Array<FoxSpringCollider> = [];

	// The end in the world, in the current and previous frame
	var current:Vector3D = null;
	var previous:Vector3D = new Vector3D();

	static final from:Vector3D = new Vector3D();
	static final next:Vector3D = new Vector3D();
	static final a:Vector3D = new Vector3D();
	static final b:Vector3D = new Vector3D();

	public function new(tail:Vector3D) {
		this.tail = tail;
	}

	/**
		Puts it in its pose without moving, use it after moving the model somewhere else at once
	**/
	public function reset() {
		current = null;
	}

	static function transform(matrix:Matrix3D, v:Vector3D, output:Vector3D) {
		var m = matrix.rawData.__array;
		output.setTo(v.x * m[0] + v.y * m[4] + v.z * m[8] + m[12], v.x * m[1] + v.y * m[5] + v.z * m[9] + m[13], v.x * m[2] + v.y * m[6] + v.z * m[10] + m[14]);
	}

	/**
		Rotates the transform of the bone, called after it's calculated
	**/
	public function update(bone:FoxBone, dt:Float) {
		var m = bone.transform.rawData.__array;
		var x = m[12], y = m[13], z = m[14];
		transform(bone.transform, tail, from);
		if(current == null) {
			current = from.clone();
			previous.copyFrom(from);
		}
		from.setTo(from.x - x, from.y - y, from.z - z);
		var length = from.length;
		if(length < 0.00001) return;
		from.scaleBy(1 / length);

		if(dt > 0) {
			if(dt > 0.05) dt = 0.05;
			var scale = Math.sqrt(m[0] * m[0] + m[1] * m[1] + m[2] * m[2]);
			var inertia = 1 - drag, pull = stiffness * dt * scale, fall = dt * scale;
			next.setTo(
				current.x + (current.x - previous.x) * inertia + from.x * pull + gravity.x * fall,
				current.y + (current.y - previous.y) * inertia + from.y * pull + gravity.y * fall,
				current.z + (current.z - previous.z) * inertia + from.z * pull + gravity.z * fall
			);
			keepLength(x, y, z, length);
			for(collider in colliders) if(collide(collider, scale)) keepLength(x, y, z, length);
			previous.copyFrom(current);
			current.copyFrom(next);
		}

		// Rotates from its pose to where it is
		a.setTo(current.x - x, current.y - y, current.z - z);
		if(a.normalize() < 0.00001) return;
		var qx = from.y * a.z - from.z * a.y, qy = from.z * a.x - from.x * a.z, qz = from.x * a.y - from.y * a.x;
		var qw = 1 + from.x * a.x + from.y * a.y + from.z * a.z;
		var size = Math.sqrt(qx * qx + qy * qy + qz * qz + qw * qw);
		if(size < 0.001) return; // The opposite direction
		qx /= size; qy /= size; qz /= size; qw /= size;
		for(axis in 0...3) {
			var i = axis * 4, vx = m[i], vy = m[i + 1], vz = m[i + 2];
			var tx = 2 * (qy * vz - qz * vy), ty = 2 * (qz * vx - qx * vz), tz = 2 * (qx * vy - qy * vx);
			m[i] = vx + qw * tx + qy * tz - qz * ty;
			m[i + 1] = vy + qw * ty + qz * tx - qx * tz;
			m[i + 2] = vz + qw * tz + qx * ty - qy * tx;
		}
	}

	static function keepLength(x:Float, y:Float, z:Float, length:Float) {
		next.setTo(next.x - x, next.y - y, next.z - z);
		next.normalize();
		next.setTo(x + next.x * length, y + next.y * length, z + next.z * length);
	}

	function collide(collider:FoxSpringCollider, scale:Float):Bool {
		transform(collider.object.transform, collider.offset, a);
		if(collider.tail != null) {
			// The closest point of the capsule
			transform(collider.object.transform, collider.tail, b);
			b.decrementBy(a);
			var size = b.lengthSquared;
			var t = size == 0 ? 0 : ((next.x - a.x) * b.x + (next.y - a.y) * b.y + (next.z - a.z) * b.z) / size;
			if(t > 1) t = 1;
			if(t > 0) a.setTo(a.x + b.x * t, a.y + b.y * t, a.z + b.z * t);
		}
		b.setTo(next.x - a.x, next.y - a.y, next.z - a.z);
		var distance = b.length, limit = (collider.radius + radius) * scale;
		if(distance >= limit || distance == 0) return false;
		var push = limit / distance;
		next.setTo(a.x + b.x * push, a.y + b.y * push, a.z + b.z * push);
		return true;
	}
}
