package foxlite.physics;

#if (cpp && !macro)
import cpp.Float32;
import cpp.RawConstPointer;
import cpp.RawPointer;
import cpp.UInt32;
import cpp.UInt64;

/**
	The functions of `project/include/FoxBox3D.h`, use `FoxPhysicsWorld` instead
**/
@:dox(hide)
@:buildXml('<include name="${haxelib:foxlite}/project/lib/box3d-files.xml" />')
@:include("FoxBox3D.h")
@:unreflective
extern class FoxBox3D {
	@:native("foxb3_createWorld") static function createWorld(x:Float32, y:Float32, z:Float32):UInt32;
	@:native("foxb3_destroyWorld") static function destroyWorld(world:UInt32):Void;
	@:native("foxb3_setGravity") static function setGravity(world:UInt32, x:Float32, y:Float32, z:Float32):Void;
	@:native("foxb3_step") static function step(world:UInt32, time:Float32, subSteps:Int):Void;
	@:native("foxb3_countEvents") static function countEvents(world:UInt32, type:Int):Int;
	@:native("foxb3_getEvent") static function getEvent(world:UInt32, type:Int, index:Int, ids:RawPointer<Int>, data:RawPointer<Float32>):Bool;
	@:native("foxb3_raycast") static function raycast(world:UInt32, from:RawConstPointer<Float32>, to:RawConstPointer<Float32>, mask:Int, result:RawPointer<Float32>):Int;

	@:native("foxb3_createBody") static function createBody(world:UInt32, type:Int, pose:RawConstPointer<Float32>, userID:Int):UInt64;
	@:native("foxb3_destroyBody") static function destroyBody(body:UInt64):Void;
	@:native("foxb3_setType") static function setType(body:UInt64, type:Int):Void;
	@:native("foxb3_setPose") static function setPose(body:UInt64, pose:RawConstPointer<Float32>):Void;
	@:native("foxb3_moveTo") static function moveTo(body:UInt64, pose:RawConstPointer<Float32>, time:Float32):Void;
	@:native("foxb3_setEnabled") static function setEnabled(body:UInt64, enabled:Bool):Void;
	@:native("foxb3_setAwake") static function setAwake(body:UInt64, awake:Bool):Void;
	@:native("foxb3_isAwake") static function isAwake(body:UInt64):Bool;
	@:native("foxb3_setBullet") static function setBullet(body:UInt64, bullet:Bool):Void;
	@:native("foxb3_setLocks") static function setLocks(body:UInt64, x:Bool, y:Bool, z:Bool, rotationX:Bool, rotationY:Bool, rotationZ:Bool):Void;
	@:native("foxb3_setTuning") static function setTuning(body:UInt64, gravityScale:Float32, linearDamping:Float32, angularDamping:Float32):Void;
	@:native("foxb3_getMass") static function getMass(body:UInt64):Float32;
	@:native("foxb3_getVelocity") static function getVelocity(body:UInt64, angular:Bool, result:RawPointer<Float32>):Void;
	@:native("foxb3_setVelocity") static function setVelocity(body:UInt64, angular:Bool, x:Float32, y:Float32, z:Float32):Void;
	@:native("foxb3_applyForce") static function applyForce(body:UInt64, impulse:Bool, x:Float32, y:Float32, z:Float32):Void;
	@:native("foxb3_applyForceAt") static function applyForceAt(body:UInt64, impulse:Bool, x:Float32, y:Float32, z:Float32, pointX:Float32, pointY:Float32, pointZ:Float32):Void;
	@:native("foxb3_applyTorque") static function applyTorque(body:UInt64, impulse:Bool, x:Float32, y:Float32, z:Float32):Void;

	@:native("foxb3_setShape") static function setShape(material:RawConstPointer<Float32>, sensor:Bool, category:Int, mask:Int):Void;
	@:native("foxb3_addBox") static function addBox(body:UInt64, width:Float32, height:Float32, depth:Float32, offset:RawConstPointer<Float32>):Bool;
	@:native("foxb3_addSphere") static function addSphere(body:UInt64, radius:Float32, offset:RawConstPointer<Float32>):Bool;
	@:native("foxb3_addCapsule") static function addCapsule(body:UInt64, radius:Float32, height:Float32, offset:RawConstPointer<Float32>):Bool;
	@:native("foxb3_addHull") static function addHull(body:UInt64, points:RawConstPointer<Float32>, count:Int, offset:RawConstPointer<Float32>):Bool;
	@:native("foxb3_addMesh") static function addMesh(body:UInt64, points:RawConstPointer<Float32>, pointCount:Int, indices:RawConstPointer<Int>, indexCount:Int):Bool;
}
#end
