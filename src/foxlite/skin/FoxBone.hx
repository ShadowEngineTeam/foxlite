package foxlite.skin;

import foxlite.math.FoxMathUtil;
import openfl.geom.Matrix3D;

class FoxBone extends FoxObject {

	/**
		If disabled, this bone won't calculate its position/rotation/scale
	**/
	public var poseEnabled:Bool = true;
	
	/**
		The rest transform of this bone.

		This is used as offset (pivot) for bone transform.

		__Note:__ This matrix should be inverted and in global-space
	**/
	public var rest:Matrix3D;

	/**
		The index of the parent of this bone.
		
		Currently, this is purely informational.
	**/
	public var parentIndex:Int = -1;

	/**
		From the rest pose to the current one, what the vertices of this bone are moved by.
	**/
	public var skinTransform:Matrix3D = new Matrix3D();
	
	/**
		If set, it moves with physics like hair or clothes. It's added to the current pose, so animations still work
	**/
	public var spring:FoxSpringBone = null;

	/**
		Called when it has been calculated, before the bones attached to it
	**/
	public var onUpdate:Void->Void = null;

	/**
		Creates a new bone for an armature.

		@param rest The rest pose transform for this bone
	**/
	public function new(_rest:Matrix3D) {
		super();
		rest = _rest;
		name = "FoxBone";
	}

	public override function update(dt:Float) {
		if(poseEnabled) FoxMathUtil.transformMatrix(transform, position, rotation, scale);
		else FoxMathUtil.fastIdentity(transform);
		if(parent != null) transform.append(parent.transform);
	}
}