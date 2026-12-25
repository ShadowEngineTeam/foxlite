package foxlite.physics;

#if (cpp && !macro)
import cpp.Float32;
import cpp.Pointer;
import cpp.UInt64;
import foxlite.FoxModel;
import foxlite.FoxObject;
import foxlite.culling.BoundingBox;
import foxlite.material.FoxMaterial;
import foxlite.mesh.FoxMesh;
import foxlite.mesh.buffer.FoxVertexBufferType;
import foxlite.physics.FoxSoftBody;
import haxe.ds.IntMap;
import openfl.geom.Vector3D;

typedef FoxRaycastHit = {
	body:FoxPhysicsBody,
	point:Vector3D,
	normal:Vector3D,
	fraction:Float // How far it is, from 0 to 1
}

/**
	Physics with [Bullet](https://github.com/bulletphysics/bullet3), only for native targets.

	```haxe
	var world = new FoxPhysicsWorld();
	scene.physicsWorld = world;
	var body = world.add(model, FoxPhysicsBodyType.DYNAMIC);
	body.addBox(1, 1, 1);
	```

	It's made for things of 0.1 to 10 units, as if they were meters.
**/
class FoxPhysicsWorld extends FoxPhysicsWorldBase {

	/**
		Moves the objects between the physics steps, so they look smooth at any framerate
	**/
	public var interpolate:Bool = true;

	public var gravity(default, null):Vector3D;

	public var bodies:Map<Int, FoxPhysicsBody> = new IntMap();

	public var softBodies:Array<FoxSoftBody> = [];

	var __id:UInt64;
	var __nextBody:Int = 1;
	var moving:Array<FoxPhysicsBody> = [];

	// To get values from Bullet
	final ids:Array<Int> = [0, 0];
	final data:Array<Float32> = [for(_ in 0...7) 0];

	public function new(gravityX:Float=0, gravityY:Float=-9.81, gravityZ:Float=0) {
		super();
		name = "FoxPhysicsWorld";
		subSteps = 2;
		gravity = new Vector3D(gravityX, gravityY, gravityZ);
		__id = FoxPhysics.createWorld(gravityX, gravityY, gravityZ);
	}

	/**
		Makes a body that moves an object, it starts where the object is. It needs shapes to touch others
	**/
	public function add(object:FoxObject, type:FoxPhysicsBodyType=FoxPhysicsBodyType.DYNAMIC):FoxPhysicsBody {
		var body = new FoxPhysicsBody(this, object, type, __nextBody++);
		bodies.set(body.ID, body);
		return body;
	}

	/**
		Makes a mesh of a model bend, like cloth or something soft. It starts where the model is

		```haxe
		var flag = new FoxModel(0, 5, 0);
		flag.addMesh(new FoxQuadMesh(3, 2, material, FoxQuadFace.Z, null, 24, 16));
		scene.add(flag);
		world.addSoftBody(flag).attach(new Vector3D(-1.5, 6, 0)).attach(new Vector3D(-1.5, 4, 0));
		```

		@param meshIndex Which of its meshes
		@returns `null` if the mesh is empty
	**/
	public function addSoftBody(model:FoxModel, ?options:FoxSoftOptions, meshIndex:Int=0):FoxSoftBody {
		var mesh = model.meshes[meshIndex], buffer = mesh?.buffers[FoxVertexBufferType.VERTICES];
		var read = buffer?.getReader(false);
		if(read == null) return checkSoft(null, model);
		model.update(0);
		var points:Array<Float32> = [], point = new Vector3D();
		for(i in 0...buffer.count) {
			var v = i * buffer.components;
			point.setTo(read(v), read(v + 1), read(v + 2));
			var p = model.transform.transformVector(point);
			for(c in [p.x, p.y, p.z]) points.push(c);
		}
		var indices = FoxPhysicsBody.__getIndices(mesh, buffer.count), values = getSoftValues(options, 0.03);
		var id = FoxPhysics.createSoft(__id, Pointer.ofArray(points).constRaw, buffer.count, Pointer.ofArray(indices).constRaw, indices.length, Pointer.ofArray(values).constRaw, options?.category ?? 1, options?.mask ?? -1);
		return checkSoft(id == 0 ? null : new FoxSoftBody(this, id, model, meshIndex, buffer.count, 0), model);
	}

	/**
		Makes a rope between two points, add its `model` to the scene

		```haxe
		var rope = world.addRope(new Vector3D(0, 5, 0), new Vector3D(0, 2, 0), 0.05, material);
		rope.attach(new Vector3D(0, 5, 0)).attach(new Vector3D(0, 2, 0), body);
		scene.add(rope.model);
		```

		@param segments In how many places it can bend
	**/
	public function addRope(from:Vector3D, to:Vector3D, radius:Float=0.05, ?material:FoxMaterial, ?options:FoxSoftOptions, segments:Int=20):FoxSoftBody {
		var start:Array<Float32> = [from.x, from.y, from.z], end:Array<Float32> = [to.x, to.y, to.z], values = getSoftValues(options, radius);
		var model = new FoxModel();
		model.name = "FoxRope";
		segments = Std.int(Math.max(segments, 1));
		var id = FoxPhysics.createRope(__id, Pointer.ofArray(start).constRaw, Pointer.ofArray(end).constRaw, segments, Pointer.ofArray(values).constRaw, options?.category ?? 1, options?.mask ?? -1);
		if(id == 0) return checkSoft(null, model);

		// Its vertices are written in each frame
		var rings = segments + 3, sides = @:privateAccess FoxSoftBody.SIDES, length = Vector3D.distance(from, to) / (Math.PI * 2 * radius);
		var uvs:Array<Float> = [], indices:Array<Int> = [];
		for(ring in 0...rings) for(k in 0...sides + 1) {
			uvs.push(k / sides);
			uvs.push(Math.max(0, Math.min(ring - 1, segments)) / segments * length);
			if(ring == rings - 1 || k == sides) continue;
			var a = ring * (sides + 1) + k, b = a + sides + 1;
			for(i in [a, a + 1, b, a + 1, b + 1, b]) indices.push(i);
		}
		var mesh = new FoxMesh(), count = rings * (sides + 1);
		mesh.setArrays([for(_ in 0...count * 3) 0.], uvs, indices, material, null, null, null, null, count > 65535);
		mesh.bounds = new BoundingBox();
		model.addMesh(mesh);
		return checkSoft(new FoxSoftBody(this, id, model, 0, count, radius), model);
	}

	function getSoftValues(options:FoxSoftOptions, thickness:Float):Array<Float32> {
		return [
			options?.mass ?? 1.0, options?.thickness ?? thickness, options?.stiffness ?? 1.0, options?.bending ?? 0.0,
			options?.friction ?? 0.5, options?.damping ?? 0.5, options?.keepShape ?? 0.0
		];
	}

	function checkSoft(soft:FoxSoftBody, model:FoxModel):FoxSoftBody {
		if(soft == null) FoxLog.warning("FoxPhysicsWorld", 'Could not make a soft body of "${model.name}", it has no size');
		else {
			softBodies.push(soft);
			soft.__apply(1);
		}
		return soft;
	}

	public function setGravity(x:Float=0, y:Float=-9.81, z:Float=0) {
		gravity.setTo(x, y, z);
		FoxPhysics.setGravity(__id, x, y, z);
		for(body in bodies) if(body.type == FoxPhysicsBodyType.DYNAMIC) body.awake = true;
	}

	/**
		Finds the first body between two points

		@param mask Only shapes with one of these categories
		@returns `null` if there isn't any
	**/
	public function raycast(from:Vector3D, to:Vector3D, mask:Int=-1):FoxRaycastHit {
		var start:Array<Float32> = [from.x, from.y, from.z], end:Array<Float32> = [to.x, to.y, to.z];
		var body = bodies.get(FoxPhysics.raycast(__id, Pointer.ofArray(start).constRaw, Pointer.ofArray(end).constRaw, mask, Pointer.ofArray(data).raw));
		if(body == null) return null;
		return {body: body, point: new Vector3D(data[0], data[1], data[2]), normal: new Vector3D(data[3], data[4], data[5]), fraction: data[6]};
	}

	public override function physicsStep(dt:Float) {
		if(__destroyed) return;
		for(body in moving) body.__settle();
		FoxPhysics.step(__id, dt, subSteps);

		for(i in 0...FoxPhysics.countEvents(__id, MOVE)) {
			FoxPhysics.getEvent(__id, MOVE, i, Pointer.ofArray(ids).raw, Pointer.ofArray(data).raw);
			var body = bodies.get(ids[0]);
			if(body == null) continue;
			if(!body.__isMoving) moving.push(body);
			body.__move(data);
		}

		// All of them are read first, as the callbacks can destroy the bodies
		var events:Array<{type:Int, a:Int, b:Int, data:Array<Float32>}> = [];
		for(type in CONTACT_BEGIN...MOVE) for(i in 0...FoxPhysics.countEvents(__id, type)) {
			FoxPhysics.getEvent(__id, type, i, Pointer.ofArray(ids).raw, Pointer.ofArray(data).raw);
			events.push({type: type, a: ids[0], b: ids[1], data: type == HIT ? data.copy() : null});
		}
		for(event in events) {
			var a = bodies.get(event.a), b = bodies.get(event.b);
			if(a == null || b == null) continue;
			switch(event.type) {
				case CONTACT_BEGIN:
					a.onContactBegin.dispatch(b);
					b.onContactBegin.dispatch(a);
				case CONTACT_END:
					a.onContactEnd.dispatch(b);
					b.onContactEnd.dispatch(a);
				case SENSOR_BEGIN: a.onSensorEnter.dispatch(b);
				case SENSOR_END: a.onSensorExit.dispatch(b);
				default:
					var d = event.data;
					a.onHit.dispatch(b, new Vector3D(d[0], d[1], d[2]), d[3]);
					b.onHit.dispatch(a, new Vector3D(d[0], d[1], d[2]), d[3]);
			}
		}
	}

	static inline var CONTACT_BEGIN = 0;
	static inline var CONTACT_END = 1;
	static inline var SENSOR_BEGIN = 2;
	static inline var SENSOR_END = 3;
	static inline var HIT = 4;
	static inline var MOVE = 5;

	public override function update(dt:Float) {
		super.update(dt);
		var amount = interpolate ? Math.min(elapsedTime * updateRate, 1) : 1;
		var i = moving.length;
		while(i-- > 0) if(!moving[i].__apply(amount)) moving.splice(i, 1);
		for(soft in softBodies.copy()) soft.__apply(amount);
	}

	public override function destroy() {
		if(__destroyed) return;
		for(body in [for(body in bodies) body]) body.destroy();
		for(soft in softBodies.copy()) soft.destroy();
		FoxPhysics.destroyWorld(__id);
		moving = [];
		super.destroy();
	}
}
#end
