package foxlite.physics;

#if (cpp && !macro)
import cpp.Float32;
import cpp.Pointer;
import cpp.UInt64;
import foxlite.FoxObject;
import foxlite.flixel.FlxTypedSignalImpl;
import foxlite.math.EulerOrder;
import foxlite.math.FoxMathUtil;
import foxlite.mesh.FoxMesh;
import foxlite.mesh.buffer.FoxVertexBufferType;
import foxlite.renderer.FoxRenderer;
import openfl.geom.Matrix3D;
import openfl.geom.Vector3D;

typedef FoxShapeOptions = {
	?density:Float, // 1 by default, the mass is this multiplied by the volume
	?friction:Float, // 0.6 by default
	?restitution:Float, // How much it bounces, 0 by default
	?rollingResistance:Float,
	?sensor:Bool, // It doesn't touch others, only tells when they are inside
	?category:Int, // The bits of what it is, 1 by default
	?mask:Int, // The bits of what it touches, everything by default
	?offset:Vector3D,
	?rotation:Vector3D // In radians, like the one of objects
}

/**
	Moves a `FoxObject` with physics, make it with `FoxPhysicsWorld.add()`.

	The object can be inside of others. Change where it is with `setPose()`, not in the object.
**/
class FoxPhysicsBody {
	public final ID:Int;
	public final world:FoxPhysicsWorld;
	public final object:FoxObject;

	public var type(default, set):FoxPhysicsBodyType;

	public var mass(get, never):Float;

	/**
		Bodies sleep when they stop moving, until something touches them
	**/
	public var awake(get, set):Bool;

	/**
		If it's disabled, it's as if it didn't exist
	**/
	public var enabled(default, set):Bool = true;

	/**
		Enable it for small things that are very fast, so they don't go through other moving bodies
	**/
	public var bullet(default, set):Bool = false;

	public var gravityScale(default, set):Float = 1;
	public var linearDamping(default, set):Float = 0;
	public var angularDamping(default, set):Float = 0;

	public final onContactBegin:FlxTypedSignalImpl<(other:FoxPhysicsBody)->Void> = new FlxTypedSignalImpl();
	public final onContactEnd:FlxTypedSignalImpl<(other:FoxPhysicsBody)->Void> = new FlxTypedSignalImpl();

	/**
		When something hits it at more than 1 unit per second
	**/
	public final onHit:FlxTypedSignalImpl<(other:FoxPhysicsBody, point:Vector3D, speed:Float)->Void> = new FlxTypedSignalImpl();

	/**
		For bodies with `sensor` shapes, static bodies are ignored
	**/
	public final onSensorEnter:FlxTypedSignalImpl<(other:FoxPhysicsBody)->Void> = new FlxTypedSignalImpl();
	public final onSensorExit:FlxTypedSignalImpl<(other:FoxPhysicsBody)->Void> = new FlxTypedSignalImpl();

	public var __destroyed:Bool = false;
	public var __isMoving:Bool = false;

	var __id:UInt64;
	var wasMoved:Bool = false;

	// Position and rotation of the last two steps
	var previous:Array<Float32>;
	var current:Array<Float32>;

	static final matrix:Matrix3D = new Matrix3D();
	static final parentMatrix:Matrix3D = new Matrix3D();
	static final vector:Vector3D = new Vector3D();
	static final values:Array<Float32> = [0, 0, 0];

	public function new(world:FoxPhysicsWorld, object:FoxObject, type:FoxPhysicsBodyType, ID:Int) {
		this.world = world;
		this.object = object;
		this.ID = ID;
		object.rotationOrder = EulerOrder.ZYX; // The one of quaternions

		object.update(0);
		var p = object.globalPosition;
		var q = FoxMathUtil.quaternionFromMatrix(object.transform);
		current = [p.x, p.y, p.z, q.x, q.y, q.z, q.w];
		previous = current.copy();
		@:privateAccess __id = FoxBox3D.createBody(world.__id, type, Pointer.ofArray(current).constRaw, ID);
		@:bypassAccessor this.type = type;
	}

	// ------------- Shapes -------------

	public function addBox(width:Float, height:Float, depth:Float, ?options:FoxShapeOptions):FoxPhysicsBody {
		var offset = setShape(options);
		return check(FoxBox3D.addBox(__id, width, height, depth, Pointer.ofArray(offset).constRaw));
	}

	public function addSphere(radius:Float, ?options:FoxShapeOptions):FoxPhysicsBody {
		var offset = setShape(options);
		return check(FoxBox3D.addSphere(__id, radius, Pointer.ofArray(offset).constRaw));
	}

	/**
		@param height All of it, with the round ends
	**/
	public function addCapsule(radius:Float, height:Float, ?options:FoxShapeOptions):FoxPhysicsBody {
		var offset = setShape(options);
		return check(FoxBox3D.addCapsule(__id, radius, height, Pointer.ofArray(offset).constRaw));
	}

	/**
		The shape of a mesh without its holes, with the scale of the object. It's simplified to 64 vertices
	**/
	public function addHull(mesh:FoxMesh, ?options:FoxShapeOptions):FoxPhysicsBody {
		var points = getPoints(mesh), offset = setShape(options);
		if(points.length < 12) return check(false);
		return check(FoxBox3D.addHull(__id, Pointer.ofArray(points).constRaw, Std.int(points.length / 3), Pointer.ofArray(offset).constRaw));
	}

	/**
		The exact shape of a mesh, only from its front, with the scale of the object. It's only for static bodies
	**/
	public function addMesh(mesh:FoxMesh, ?options:FoxShapeOptions):FoxPhysicsBody {
		if(type != FoxPhysicsBodyType.STATIC) {
			FoxLog.warning("FoxPhysicsBody", "Only static bodies can use addMesh(), use addHull() instead");
			return this;
		}
		var points = getPoints(mesh);
		var buffer = mesh.buffers[FoxVertexBufferType.INDICES];
		var read = buffer?.getReader(false);
		var indices = read != null ? [for(i in 0...buffer.count) Std.int(read(i))] : [for(i in 0...Std.int(points.length / 3)) i];
		if(indices.length < 3) return check(false);
		faceNormals(mesh, points, indices);

		setShape(options);
		return check(FoxBox3D.addMesh(__id, Pointer.ofArray(points).constRaw, Std.int(points.length / 3), Pointer.ofArray(indices).constRaw, indices.length));
	}

	function check(added:Bool):FoxPhysicsBody {
		if(!added) FoxLog.warning("FoxPhysicsBody", 'Could not add a shape to "${object.name}", it has no size');
		return this;
	}

	function getPoints(mesh:FoxMesh):Array<Float32> {
		var buffer = mesh.buffers[FoxVertexBufferType.VERTICES];
		var read = buffer?.getReader(false);
		if(read == null) return [];
		var scale = object.globalScale, points:Array<Float32> = [];
		for(i in 0...buffer.count) {
			var v = i * buffer.components;
			points.push(read(v) * scale.x);
			points.push(read(v + 1) * scale.y);
			points.push(read(v + 2) * scale.z);
		}
		return points;
	}

	// Makes all triangles counterclockwise from where their normals point, or from their current front if there are no normals
	function faceNormals(mesh:FoxMesh, points:Array<Float32>, indices:Array<Int>) {
		var buffer = mesh.buffers[FoxVertexBufferType.NORMALS];
		var read = buffer?.getReader(true);
		var scale = object.globalScale;
		var mirrored = scale.x * scale.y * scale.z < 0;
		for(t in 0...Std.int(indices.length / 3)) {
			var a = indices[t * 3], b = indices[t * 3 + 1], c = indices[t * 3 + 2];
			var flip = mirrored;
			if(read != null) {
				inline function edge(i:Int, axis:Int):Float return points[i * 3 + axis] - points[a * 3 + axis];
				inline function normal(axis:Int, scale:Float):Float return (read(a * buffer.components + axis) + read(b * buffer.components + axis) + read(c * buffer.components + axis)) / scale;
				flip = (edge(b, 1) * edge(c, 2) - edge(b, 2) * edge(c, 1)) * normal(0, scale.x)
					+ (edge(b, 2) * edge(c, 0) - edge(b, 0) * edge(c, 2)) * normal(1, scale.y)
					+ (edge(b, 0) * edge(c, 1) - edge(b, 1) * edge(c, 0)) * normal(2, scale.z) < 0;
			}
			if(!flip) continue;
			indices[t * 3 + 1] = c;
			indices[t * 3 + 2] = b;
		}
	}

	function setShape(options:FoxShapeOptions):Array<Float32> {
		var material:Array<Float32> = [options?.density ?? 1.0, options?.friction ?? 0.6, options?.restitution ?? 0.0, options?.rollingResistance ?? 0.0];
		FoxBox3D.setShape(Pointer.ofArray(material).constRaw, options?.sensor ?? false, options?.category ?? 1, options?.mask ?? -1);

		var offset:Array<Float32> = [options?.offset?.x ?? 0.0, options?.offset?.y ?? 0.0, options?.offset?.z ?? 0.0, 0, 0, 0, 1];
		if(options?.rotation != null) {
			FoxMathUtil.basisMatrix(matrix, options.rotation, EulerOrder.ZYX);
			var q = FoxMathUtil.quaternionFromMatrix(matrix);
			for(i => v in [q.x, q.y, q.z, q.w]) offset[3 + i] = v;
		}
		return offset;
	}

	// ------------- Movement -------------

	/**
		Puts it somewhere else at once, it keeps its velocity

		@param rotation In radians, like the one of objects. The current one if it isn't set
	**/
	public function setPose(position:Vector3D, ?rotation:Vector3D) {
		if(__destroyed) return;
		current = toPose(position, rotation);
		previous = current.copy();
		FoxBox3D.setPose(__id, Pointer.ofArray(current).constRaw);
		__apply(1);
	}

	/**
		Gives it the velocity to be there after the next step, for kinematic bodies like platforms. Call it in every `physicsUpdate()`
	**/
	public function moveTo(position:Vector3D, ?rotation:Vector3D) {
		if(!__destroyed) FoxBox3D.moveTo(__id, Pointer.ofArray(toPose(position, rotation)).constRaw, world.timeStep);
	}

	function toPose(position:Vector3D, rotation:Vector3D):Array<Float32> {
		var pose:Array<Float32> = [position.x, position.y, position.z, current[3], current[4], current[5], current[6]];
		if(rotation != null) {
			FoxMathUtil.basisMatrix(matrix, rotation, EulerOrder.ZYX);
			var q = FoxMathUtil.quaternionFromMatrix(matrix);
			for(i => v in [q.x, q.y, q.z, q.w]) pose[3 + i] = v;
		}
		return pose;
	}

	public function getVelocity(?output:Vector3D):Vector3D {
		return readVelocity(false, output);
	}

	public function setVelocity(x:Float=0, y:Float=0, z:Float=0) {
		if(!__destroyed) FoxBox3D.setVelocity(__id, false, x, y, z);
	}

	/**
		In radians per second around each axis of the world
	**/
	public function getAngularVelocity(?output:Vector3D):Vector3D {
		return readVelocity(true, output);
	}

	public function setAngularVelocity(x:Float=0, y:Float=0, z:Float=0) {
		if(!__destroyed) FoxBox3D.setVelocity(__id, true, x, y, z);
	}

	function readVelocity(angular:Bool, output:Vector3D):Vector3D {
		output ??= new Vector3D();
		if(__destroyed) return output;
		FoxBox3D.getVelocity(__id, angular, Pointer.ofArray(values).raw);
		output.setTo(values[0], values[1], values[2]);
		return output;
	}

	/**
		Pushes it during the next step, call it in every `physicsUpdate()`

		@param point Where in the world, its center of mass if it isn't set
	**/
	public function applyForce(x:Float, y:Float, z:Float, ?point:Vector3D) {
		push(false, x, y, z, point);
	}

	/**
		Pushes it once
	**/
	public function applyImpulse(x:Float, y:Float, z:Float, ?point:Vector3D) {
		push(true, x, y, z, point);
	}

	function push(impulse:Bool, x:Float, y:Float, z:Float, point:Vector3D) {
		if(__destroyed) return;
		if(point == null) FoxBox3D.applyForce(__id, impulse, x, y, z);
		else FoxBox3D.applyForceAt(__id, impulse, x, y, z, point.x, point.y, point.z);
	}

	public function applyTorque(x:Float, y:Float, z:Float) {
		if(!__destroyed) FoxBox3D.applyTorque(__id, false, x, y, z);
	}

	public function applyAngularImpulse(x:Float, y:Float, z:Float) {
		if(!__destroyed) FoxBox3D.applyTorque(__id, true, x, y, z);
	}

	/**
		Stops it from moving or rotating in some axes, for example `lock(false, false, false, true, true, true)` for a character that must not fall
	**/
	public function lock(x:Bool=false, y:Bool=false, z:Bool=false, rotationX:Bool=false, rotationY:Bool=false, rotationZ:Bool=false) {
		if(!__destroyed) FoxBox3D.setLocks(__id, x, y, z, rotationX, rotationY, rotationZ);
	}

	// ------------- Used by the world -------------

	public function __settle() {
		for(i in 0...7) previous[i] = current[i];
		wasMoved = false;
	}

	public function __move(pose:Array<Float32>) {
		for(i in 0...7) current[i] = pose[i];
		__isMoving = wasMoved = true;
	}

	/**
		@returns If it can still move
	**/
	public function __apply(amount:Float):Bool {
		if(__destroyed) return false;
		if(@:privateAccess object.__destroyed) {
			destroy();
			return false;
		}
		inline function mix(i:Int, sign:Float):Float return previous[i] * sign * (1 - amount) + current[i] * amount;
		// The shortest way to rotate
		var sign = previous[3] * current[3] + previous[4] * current[4] + previous[5] * current[5] + previous[6] * current[6] < 0 ? -1 : 1;
		var x = mix(3, sign), y = mix(4, sign), z = mix(5, sign), w = mix(6, sign);
		var length = Math.sqrt(x * x + y * y + z * z + w * w);
		object.setRotationQuaternion(x / length, y / length, z / length, w / length);
		object.position.setTo(mix(0, 1), mix(1, 1), mix(2, 1));

		if(object.parent != null) {
			FoxMathUtil.transformMatrix(matrix, object.position, object.rotation, FoxMathUtil.ONE, EulerOrder.ZYX);
			parentMatrix.copyRawDataFrom(object.parent.transform.rawData);
			FoxMathUtil.glslInverseMat4(parentMatrix);
			matrix.append(parentMatrix);
			object.position.copyFrom(matrix.position);
			FoxMathUtil.eulerFromMatrix(matrix, object.rotation, FoxMathUtil.scaleFromMatrix(matrix, vector));
		}
		if(!wasMoved) __isMoving = false;
		return __isMoving;
	}

	// ------------- Properties -------------

	function set_type(v:FoxPhysicsBodyType):FoxPhysicsBodyType {
		if(!__destroyed && v != this.type) FoxBox3D.setType(__id, v);
		return this.type = v;
	}

	function get_mass():Float {
		return __destroyed ? 0 : FoxBox3D.getMass(__id);
	}

	function get_awake():Bool {
		return !__destroyed && FoxBox3D.isAwake(__id);
	}

	function set_awake(v:Bool):Bool {
		if(!__destroyed) FoxBox3D.setAwake(__id, v);
		return v;
	}

	function set_enabled(v:Bool):Bool {
		if(!__destroyed && v != this.enabled) FoxBox3D.setEnabled(__id, v);
		return this.enabled = v;
	}

	function set_bullet(v:Bool):Bool {
		if(!__destroyed) FoxBox3D.setBullet(__id, v);
		return this.bullet = v;
	}

	function set_gravityScale(v:Float):Float {
		this.gravityScale = v;
		tune();
		return v;
	}

	function set_linearDamping(v:Float):Float {
		this.linearDamping = v;
		tune();
		return v;
	}

	function set_angularDamping(v:Float):Float {
		this.angularDamping = v;
		tune();
		return v;
	}

	function tune() {
		if(!__destroyed) FoxBox3D.setTuning(__id, gravityScale, linearDamping, angularDamping);
	}

	/**
		Removes it from the world, the object stays where it is
	**/
	public function destroy() {
		if(__destroyed) return;
		__destroyed = true;
		world.bodies.remove(ID);
		FoxBox3D.destroyBody(__id);
		for(signal in [onContactBegin, onContactEnd, onSensorEnter, onSensorExit]) signal.removeAll();
		onHit.removeAll();
	}
}
#end
