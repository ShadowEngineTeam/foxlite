package foxlite.physics;

#if (cpp && !macro)
import cpp.Float32;
import cpp.RawConstPointer;
import cpp.RawPointer;
import cpp.UInt64;

/**
	The functions of `project/include/FoxPhysics.h`, use `FoxPhysicsWorld` instead
**/
@:dox(hide)
@:buildXml('<include name="${haxelib:foxlite}/project/lib/bullet-files.xml" />')
@:include("FoxPhysics.h")
@:unreflective
extern class FoxPhysics {
	@:native("foxphysics_createWorld") static function createWorld(x:Float32, y:Float32, z:Float32):UInt64;
	@:native("foxphysics_destroyWorld") static function destroyWorld(world:UInt64):Void;
	@:native("foxphysics_setGravity") static function setGravity(world:UInt64, x:Float32, y:Float32, z:Float32):Void;
	@:native("foxphysics_step") static function step(world:UInt64, time:Float32, subSteps:Int):Void;
	@:native("foxphysics_countEvents") static function countEvents(world:UInt64, type:Int):Int;
	@:native("foxphysics_getEvent") static function getEvent(world:UInt64, type:Int, index:Int, ids:RawPointer<Int>, data:RawPointer<Float32>):Void;
	@:native("foxphysics_raycast") static function raycast(world:UInt64, from:RawConstPointer<Float32>, to:RawConstPointer<Float32>, mask:Int, result:RawPointer<Float32>):Int;

	@:native("foxphysics_createBody") static function createBody(world:UInt64, type:Int, pose:RawConstPointer<Float32>, userID:Int):UInt64;
	@:native("foxphysics_destroyBody") static function destroyBody(body:UInt64):Void;
	@:native("foxphysics_setType") static function setType(body:UInt64, type:Int):Void;
	@:native("foxphysics_setPose") static function setPose(body:UInt64, pose:RawConstPointer<Float32>):Void;
	@:native("foxphysics_moveTo") static function moveTo(body:UInt64, pose:RawConstPointer<Float32>, time:Float32):Void;
	@:native("foxphysics_setEnabled") static function setEnabled(body:UInt64, enabled:Bool):Void;
	@:native("foxphysics_setAwake") static function setAwake(body:UInt64, awake:Bool):Void;
	@:native("foxphysics_isAwake") static function isAwake(body:UInt64):Bool;
	@:native("foxphysics_setBullet") static function setBullet(body:UInt64, bullet:Bool):Void;
	@:native("foxphysics_setLocks") static function setLocks(body:UInt64, x:Bool, y:Bool, z:Bool, rotationX:Bool, rotationY:Bool, rotationZ:Bool):Void;
	@:native("foxphysics_setTuning") static function setTuning(body:UInt64, gravityScale:Float32, linearDamping:Float32, angularDamping:Float32):Void;
	@:native("foxphysics_getMass") static function getMass(body:UInt64):Float32;
	@:native("foxphysics_getVelocity") static function getVelocity(body:UInt64, angular:Bool, result:RawPointer<Float32>):Void;
	@:native("foxphysics_setVelocity") static function setVelocity(body:UInt64, angular:Bool, x:Float32, y:Float32, z:Float32):Void;
	@:native("foxphysics_applyForce") static function applyForce(body:UInt64, impulse:Bool, x:Float32, y:Float32, z:Float32):Void;
	@:native("foxphysics_applyForceAt") static function applyForceAt(body:UInt64, impulse:Bool, x:Float32, y:Float32, z:Float32, pointX:Float32, pointY:Float32, pointZ:Float32):Void;
	@:native("foxphysics_applyTorque") static function applyTorque(body:UInt64, impulse:Bool, x:Float32, y:Float32, z:Float32):Void;

	@:native("foxphysics_setShape") static function setShape(material:RawConstPointer<Float32>, sensor:Bool, category:Int, mask:Int):Void;
	@:native("foxphysics_addBox") static function addBox(body:UInt64, width:Float32, height:Float32, depth:Float32, offset:RawConstPointer<Float32>):Bool;
	@:native("foxphysics_addSphere") static function addSphere(body:UInt64, radius:Float32, offset:RawConstPointer<Float32>):Bool;
	@:native("foxphysics_addCapsule") static function addCapsule(body:UInt64, radius:Float32, height:Float32, offset:RawConstPointer<Float32>):Bool;
	@:native("foxphysics_addHull") static function addHull(body:UInt64, points:RawConstPointer<Float32>, count:Int, offset:RawConstPointer<Float32>):Bool;
	@:native("foxphysics_addMesh") static function addMesh(body:UInt64, points:RawConstPointer<Float32>, pointCount:Int, indices:RawConstPointer<Int>, indexCount:Int):Bool;

	@:native("foxphysics_createSoft") static function createSoft(world:UInt64, positions:RawConstPointer<Float32>, numVertices:Int, indices:RawConstPointer<Int>, numIndices:Int, values:RawConstPointer<Float32>, category:Int, mask:Int):UInt64;
	@:native("foxphysics_createRope") static function createRope(world:UInt64, from:RawConstPointer<Float32>, to:RawConstPointer<Float32>, segments:Int, values:RawConstPointer<Float32>, category:Int, mask:Int):UInt64;
	@:native("foxphysics_destroySoft") static function destroySoft(soft:UInt64):Void;
	@:native("foxphysics_attachSoft") static function attachSoft(soft:UInt64, x:Float32, y:Float32, z:Float32, radius:Float32, body:UInt64):Int;
	@:native("foxphysics_detachSoft") static function detachSoft(soft:UInt64):Void;
	@:native("foxphysics_pushSoft") static function pushSoft(soft:UInt64, x:Float32, y:Float32, z:Float32):Void;
	@:native("foxphysics_getSoft") static function getSoft(soft:UInt64, amount:Float32, matrix:RawConstPointer<Float32>, positions:RawPointer<Float32>, normals:RawPointer<Float32>):Void;
	@:native("foxphysics_getRope") static function getRope(soft:UInt64, amount:Float32, matrix:RawConstPointer<Float32>, radius:Float32, sides:Int, positions:RawPointer<Float32>, normals:RawPointer<Float32>):Void;
}
#end
