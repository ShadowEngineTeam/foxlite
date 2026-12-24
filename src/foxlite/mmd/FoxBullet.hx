package foxlite.mmd;

#if (cpp && !macro)
import cpp.Float32;
import cpp.RawConstPointer;
import cpp.RawPointer;
import cpp.UInt64;

/**
	The functions of `project/include/FoxBullet.h`, use `FoxMMD` instead
**/
@:dox(hide)
@:buildXml('<include name="${haxelib:foxlite}/project/lib/bullet-files.xml" />')
@:include("FoxBullet.h")
@:unreflective
extern class FoxBullet {
	@:native("foxbt_createWorld") static function createWorld():UInt64;
	@:native("foxbt_destroyWorld") static function destroyWorld(world:UInt64):Void;
	@:native("foxbt_step") static function step(world:UInt64, time:Float32, steps:Int, x:Float32, y:Float32, z:Float32):Void;

	@:native("foxbt_addBody") static function addBody(world:UInt64, type:Int, shape:Int, size:RawConstPointer<Float32>, pose:RawConstPointer<Float32>, values:RawConstPointer<Float32>, group:Int, mask:Int):Void;
	@:native("foxbt_addJoint") static function addJoint(world:UInt64, a:Int, b:Int, pose:RawConstPointer<Float32>, limits:RawConstPointer<Float32>, springs:RawConstPointer<Float32>):Void;
	@:native("foxbt_push") static function push(world:UInt64, body:Int, velocity:RawConstPointer<Float32>, torque:RawConstPointer<Float32>, amount:Float32):Void;
	@:native("foxbt_stop") static function stop(world:UInt64, body:Int):Void;

	@:native("foxbt_addSoftBody") static function addSoftBody(world:UInt64, positions:RawConstPointer<Float32>, numVertices:Int, indices:RawConstPointer<Int>, numIndices:Int, settings:RawConstPointer<Float32>, options:RawConstPointer<Int>, group:Int, mask:Int):Void;
	@:native("foxbt_attach") static function attach(world:UInt64, softBody:Int, vertex:Int, body:Int):Void;
	@:native("foxbt_setSoftTarget") static function setSoftTarget(world:UInt64, softBody:Int, positions:RawConstPointer<Float32>):Void;
	@:native("foxbt_getSoftBody") static function getSoftBody(world:UInt64, softBody:Int, pose:RawConstPointer<Float32>, positions:RawPointer<Float32>, normals:RawPointer<Float32>):Void;

	@:native("foxbt_setTargets") static function setTargets(world:UInt64, poses:RawConstPointer<Float32>):Void;
	@:native("foxbt_getPoses") static function getPoses(world:UInt64, poses:RawPointer<Float32>):Void;
	@:native("foxbt_reset") static function reset(world:UInt64):Void;
}
#end
