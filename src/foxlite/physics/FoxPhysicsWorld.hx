package foxlite.physics;

#if (cpp && !macro)
import cpp.Float32;
import cpp.Pointer;
import cpp.UInt32;
import foxlite.FoxObject;
import haxe.ds.IntMap;
import openfl.geom.Vector3D;

typedef FoxRaycastHit = {
	body:FoxPhysicsBody,
	point:Vector3D,
	normal:Vector3D,
	fraction:Float // How far it is, from 0 to 1
}

/**
	Physics with [box3d](https://github.com/erincatto/box3d), only for native targets.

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

	var __id:UInt32;
	var __nextBody:Int = 1;
	var moving:Array<FoxPhysicsBody> = [];

	// To get values from box3d
	final ids:Array<Int> = [0, 0];
	final data:Array<Float32> = [for(_ in 0...7) 0];

	public function new(gravityX:Float=0, gravityY:Float=-9.81, gravityZ:Float=0) {
		super();
		name = "FoxPhysicsWorld";
		gravity = new Vector3D(gravityX, gravityY, gravityZ);
		__id = FoxBox3D.createWorld(gravityX, gravityY, gravityZ);
	}

	/**
		Makes a body that moves an object, it starts where the object is. It needs shapes to touch others
	**/
	public function add(object:FoxObject, type:FoxPhysicsBodyType=FoxPhysicsBodyType.DYNAMIC):FoxPhysicsBody {
		var body = new FoxPhysicsBody(this, object, type, __nextBody++);
		bodies.set(body.ID, body);
		return body;
	}

	public function setGravity(x:Float=0, y:Float=-9.81, z:Float=0) {
		gravity.setTo(x, y, z);
		FoxBox3D.setGravity(__id, x, y, z);
		for(body in bodies) if(body.type == FoxPhysicsBodyType.DYNAMIC) body.awake = true;
	}

	/**
		Finds the first body between two points

		@param mask Only shapes with one of these categories
		@returns `null` if there isn't any
	**/
	public function raycast(from:Vector3D, to:Vector3D, mask:Int=-1):FoxRaycastHit {
		var start:Array<Float32> = [from.x, from.y, from.z], end:Array<Float32> = [to.x, to.y, to.z];
		var body = bodies.get(FoxBox3D.raycast(__id, Pointer.ofArray(start).constRaw, Pointer.ofArray(end).constRaw, mask, Pointer.ofArray(data).raw));
		if(body == null) return null;
		return {body: body, point: new Vector3D(data[0], data[1], data[2]), normal: new Vector3D(data[3], data[4], data[5]), fraction: data[6]};
	}

	public override function physicsStep(dt:Float) {
		if(__destroyed) return;
		for(body in moving) body.__settle();
		FoxBox3D.step(__id, dt, subSteps);

		for(i in 0...FoxBox3D.countEvents(__id, MOVE)) {
			FoxBox3D.getEvent(__id, MOVE, i, Pointer.ofArray(ids).raw, Pointer.ofArray(data).raw);
			var body = bodies.get(ids[0]);
			if(body == null) continue;
			if(!body.__isMoving) moving.push(body);
			body.__move(data);
		}

		// All of them are read first, as the callbacks can destroy the bodies
		var events:Array<{type:Int, a:Int, b:Int, data:Array<Float32>}> = [];
		for(type in CONTACT_BEGIN...MOVE) for(i in 0...FoxBox3D.countEvents(__id, type)) {
			if(FoxBox3D.getEvent(__id, type, i, Pointer.ofArray(ids).raw, Pointer.ofArray(data).raw))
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
					a.onHit.dispatch(b, new Vector3D(d[0], d[1], d[2]), d[6]);
					b.onHit.dispatch(a, new Vector3D(d[0], d[1], d[2]), d[6]);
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
	}

	public override function destroy() {
		if(__destroyed) return;
		for(body in [for(body in bodies) body]) body.destroy();
		FoxBox3D.destroyWorld(__id);
		moving = [];
		super.destroy();
	}
}
#end
