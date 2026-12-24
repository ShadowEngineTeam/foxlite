package foxlite.mmd;

import foxlite.material.FoxMaterial;

enum abstract FoxMMDMorphType(Int) from Int to Int {
	var GROUP = 0;
	var VERTEX = 1;
	var BONE = 2;
	var UV = 3;
	var MATERIAL = 8;
	var FLIP = 9;
	var IMPULSE = 10;
}

typedef FoxMMDBoneData = {
	name:String,
	english:String,
	place:Array<Float>, // In the model
	offset:Array<Float>, // From its parent
	parent:Int,
	level:Int, // The lower ones go first
	afterPhysics:Bool,
	grant:Int, // The bone that it follows, or -1
	grantRatio:Float,
	grantsRotation:Bool,
	grantsMove:Bool
}

typedef FoxMMDIKData = {
	bone:Int, // Where the target has to be
	target:Int,
	loops:Int,
	limit:Float, // The most that a bone turns in each loop
	links:Array<{bone:Int, min:Array<Float>, max:Array<Float>}> // From the closest one to the target. The limits are null if there aren't any
}

typedef FoxMMDMorphData = {
	name:String,
	english:String,
	type:FoxMMDMorphType,
	shape:Int, // The index of its shape key, or -1
	members:Array<{index:Int, values:Array<Float>, isAdded:Bool}>
}

typedef FoxMMDBodyData = {
	bone:Int,
	group:Int,
	mask:Int,
	shape:Int, // 0 is a sphere, 1 a box and 2 a capsule
	size:Array<Float>,
	place:Array<Float>, // In the model
	rotation:Array<Float>,
	mass:Float,
	linearDamping:Float,
	angularDamping:Float,
	restitution:Float,
	friction:Float,
	type:Int // 0 follows its bone, 1 moves it and 2 only rotates it
}

typedef FoxMMDJointData = {
	a:Int,
	b:Int,
	place:Array<Float>,
	rotation:Array<Float>,
	limits:Array<Float>, // The lowest and highest positions and angles, 3 for each one
	springs:Array<Float> // For the positions and the angles
}

typedef FoxMMDSoftBodyData = {
	material:Int,
	group:Int,
	mask:Int,
	settings:Array<Float>, // As FoxBullet.h needs them
	options:Array<Int>,
	anchors:Array<{vertex:Int, body:Int}>, // The body is -1 if the bones move it
	mesh:Int, // The index of its mesh, or -1. The vertices of the anchors are also of the mesh when it's set
	positions:Array<Float>,
	joints:Array<Int>,
	weights:Array<Float>,
	indices:Array<Int>
}

class FoxMMDMaterialData {
	public var values:Array<Float>; // Diffuse (4), specular (4), ambient (3), edge (4) and edge size
	public var mesh:Int = -1;
	public var outline:FoxMaterial = null;

	public function new(values:Array<Float>) {
		this.values = values;
	}

	public function color(v:Array<Float>):Array<Float> {
		return [for(c in 0...3) Math.min(v[c] * 0.6 + v[8 + c], 1)].concat([v[3]]);
	}
}

/**
	What a `FoxMMD` needs of its file, in meters and facing +Z
**/
class FoxMMDData {
	public static inline final EDGE = 0.0015; // The meters of an edge of size 1

	public var bones:Array<FoxMMDBoneData> = [];
	public var iks:Array<FoxMMDIKData> = [];
	public var morphs:Array<FoxMMDMorphData> = [];
	public var materials:Array<FoxMMDMaterialData> = [];
	public var bodies:Array<FoxMMDBodyData> = [];
	public var joints:Array<FoxMMDJointData> = [];
	public var softBodies:Array<FoxMMDSoftBodyData> = [];

	public function new() {}
}
