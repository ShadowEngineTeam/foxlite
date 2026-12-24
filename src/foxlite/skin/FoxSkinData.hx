package foxlite.skin;

import haxe.Json;
import haxe.ds.ObjectMap;
import haxe.io.Bytes;
import foxlite.animation.FoxAnimationTrack;
import foxlite.animation.FoxTrackType;
import foxlite.renderer.FoxRenderer;
import foxlite.loaders.FoxJSONLoader;
import foxlite.texture.FoxTextureBuffer;
import foxlite.FoxObject;
import foxlite.math.FoxMathUtil;
import foxlite.mmd.FoxMMD;
import foxlite.polyfill.TypedArray;
import foxlite.polyfill.VectorFactory;
import foxlite.skin.FoxBone;
import lime.utils.Float32Array;
import lime.utils.Assets;
import openfl.geom.Matrix3D;
import openfl.geom.Vector3D;
import foxlite.animation.FoxAnimation;

class FoxSkinData {

	public final root:FoxObject = new FoxObject(); // Holder transform
	public var bones:Array<FoxBone> = [];

	/**
		A texture buffer that stores bone transformations
	**/
	public var boneData:FoxTextureBuffer = new FoxTextureBuffer(1, 4);

	/**
		The previous bone transformations texture buffer
	**/
	public var __prevBoneData:FoxTextureBuffer = new FoxTextureBuffer(1, 4);
	public var assetsKey:String;

	// The bones after their parents, null if they have changed
	var __order:Array<FoxBone> = null;

	var __rootInverse:Matrix3D = new Matrix3D();

	public var needsUpdate:Bool = true;

	/**
		If set, it moves the bones instead, for the models of MikuMikuDance. `copy()` doesn't include it
	**/
	public var mmd:FoxMMD = null;

	public function new() {}

	public function addBone(bone:FoxBone, parentIndex:Int=-1) {
		bone.parent = bones[parentIndex] ?? root;
		bone.parentIndex = parentIndex;
		bones.push(bone);
		__order = null;
	}

	public function removeBone(bone:FoxBone) {
		if(bones.length > 0 && bone != null) bones.remove(bone);
		__order = null;
	}

	public function removeBoneByIndex(index:Int) {
		removeBone(bones[index]);
	}

	public function getBoneByName(name:String):FoxBone {
		for(b in bones) if(b.name == name) return b; 
		return null;
	}

	public function reparentBone(boneIndex:Int, parentIndex:Int=-1) {
		var bone:FoxBone = bones[boneIndex];
		bone.parent = bones[parentIndex] ?? root;
		bone.parentIndex = parentIndex;
		__order = null;
	}

	public function reparentBoneByName(boneIndex:Int, parentName:String) {
		var bone:FoxBone = bones[boneIndex];
		var parent:FoxBone = getBoneByName(parentName);
		bone.parent = parent ?? root;
		bone.parentIndex = bones.indexOf(parent);
		__order = null;
	}

	/**
		Calculates where all the bones are
	**/
	public function updateBones(dt:Float) {
		if(mmd != null) {
			mmd.update(dt);
			return;
		}
		if(__order == null || __order.length != bones.length) {
			var added:ObjectMap<FoxObject, Bool> = new ObjectMap();
			__order = [];
			function add(bone:FoxBone) {
				if(added.exists(bone)) return;
				added.set(bone, true);
				if(bone.parent != root && bone.parent != null && bones.contains(cast bone.parent)) add(cast bone.parent);
				__order.push(bone);
			}
			for(bone in bones) add(bone);
		}
		for(bone in __order) {
			bone.update(dt);
			if(bone.spring != null) bone.spring.update(bone, dt);
			if(bone.onUpdate != null) bone.onUpdate();
		}
	}

	public function update(dt:Float) {
		// Update allocation
		var w = bones.length*4;
		if(w == 0) return;
		if(boneData.getLength() != w) {
			boneData.create(w, 4); // reallocate
			if(FoxRenderer.calculateMotionVectors) __prevBoneData.create(w, 4);
		}

		// Save previous bone data
		if(FoxRenderer.calculateMotionVectors) {
			@:privateAccess __prevBoneData.bytes.blit(0, boneData.bytes, 0, boneData.bytes.length);
			__prevBoneData.updateGPU();
		}
		// The model's transform already includes the root's, so it's taken out of the bones
		__rootInverse.copyFrom(root.transform);
		__rootInverse.invert();
		updateBones(dt);
		for(i => bone in bones.keyValueIterator()) {
			// Joint to Rest
			var matrix = bone.skinTransform;
			matrix.copyRawDataFrom(bone.transform.rawData);
			matrix.prepend(bone.rest); // joint * restInverse
			matrix.append(__rootInverse);
			boneData.setMatrix4(i*16, matrix); // Write transform
		}
		boneData.updateGPU();
	}

	/**
		Copies this skin data (bones and transforms) to a new instance

		Note that `bonesData` (the texture buffer) will be allocated on its own based on
		the current bones array in the next frame.
		If you need to, you can allocate it right away by calling `update(0)`
	**/
	public function copy():FoxSkinData {
		var data = new FoxSkinData();
		data.root.copyComponentsFrom(root);
		for(bone in bones) {
			var newBone = new FoxBone(bone.rest.clone());
			newBone.copyComponentsFrom(bone);
			newBone.name = bone.name;
			data.addBone(newBone);
		}
		for(i => bone in bones) data.reparentBone(i, bone.parentIndex);
		return data;
	}

	/**
		Creates tracks for each bone using their **current transform** and returns a `FoxAnimation`,
		this is the base pose for the whole armature.

		This is needed for additive animation layering if the model hasn't been exported with one.
	**/
	public function createRestAnimation():FoxAnimation {
		var anim = new FoxAnimation("REST", 0.001);
		for(bone in bones) {
			var pos:FoxAnimationTrack<Vector3D> = anim.addTrack('${bone.name}:position', FoxTrackType.VECTOR3D);
			var rot:FoxAnimationTrack<Vector3D> = anim.addTrack('${bone.name}:quaternion', FoxTrackType.QUATERNION);
			var sca:FoxAnimationTrack<Vector3D> = anim.addTrack('${bone.name}:scale', FoxTrackType.VECTOR3D);

			var quaternion = FoxMathUtil.quaternionFromEuler(bone.rotation);

			pos.addFrame(0, bone.position);
			rot.addFrame(0, quaternion);
			sca.addFrame(0, bone.scale);
		}
		return anim;
	}

	public inline static function fromJSON(name:String):FoxSkinData {
		return FoxJSONLoader.loadSkinData(name);
	}

	public function destroy() {
		mmd?.dispose();
		for(b in bones) b.destroy();
		bones = null;
		boneData.destroy();
		__prevBoneData.destroy();
		FoxCache.skins().remove(assetsKey);
	}
}
