package foxlite.loaders;

import foxlite.group.FoxObjectGroup;
import foxlite.loaders.FoxGLTFLoader.AccessorComponentType;
import foxlite.loaders.FoxGLTFLoader.GLTFData;
import foxlite.material.FoxMaterial;
import foxlite.material.FoxTriangleFace;
import foxlite.math.FoxMathUtil;
import foxlite.skin.FoxBone;
import foxlite.skin.FoxSpringBone;
import haxe.ds.IntMap;
import haxe.ds.StringMap;
import haxe.io.Bytes;
import lime.utils.Assets;
import openfl.geom.Matrix3D;
import openfl.geom.Vector3D;
import openfl.utils.ByteArray;

/**
	Loads `.vrm` avatars, of the versions 0 and 1. They're made of:

	- The model, in `data.vrm.scene`. It's in meters and faces +Z
	- `vrm.bones`, with the names that all the avatars have, like `head` or `leftUpperArm`
	- `vrm.setExpression("happy", 1)`, for the face
	- `vrm.lookAt`, for the eyes, like `vrm.lookAt = camera`
	- Hair and clothes that move, they're in the `spring` of the bones
	- Toon materials with outlines
**/
class FoxVRMLoader {

	static final EXPRESSIONS_0:Map<String, String> = [
		"joy" => "happy", "sorrow" => "sad", "fun" => "relaxed", "a" => "aa", "i" => "ih", "u" => "ou", "e" => "ee", "o" => "oh",
		"blink_l" => "blinkLeft", "blink_r" => "blinkRight", "lookup" => "lookUp", "lookdown" => "lookDown", "lookleft" => "lookLeft", "lookright" => "lookRight"
	];

	public static function load(name:String, ?extraShaderFlags:Array<String>):{>GLTFData, vrm:FoxVRM} {
		var path = FoxLoaderUtil.filePath(name);
		if(!Assets.exists(path)) {
			FoxLog.warning('FoxVRMLoader', 'Could not load "$name" (Not found.)');
			return null;
		}
		var file = FoxGLTFLoader.readBinary(name, Assets.getBytes(path));
		if(file == null) return null;
		var json = file.json, buffers = file.buffers;

		var vrm1:Dynamic = json.extensions?.VRMC_vrm, vrm0:Dynamic = json.extensions?.VRM;
		if(vrm1 == null && vrm0 == null) {
			FoxLog.warning('FoxVRMLoader', '"$name" is not a VRM file');
			return null;
		}

		// Toon materials
		var toons:Array<Dynamic> = [], properties:Array<Dynamic> = vrm0?.materialProperties ?? [];
		if(json.materials != null) for(i => material in (json.materials:Array<Dynamic>)) {
			var toon = vrm1 != null ? material.extensions?.VRMC_materials_mtoon : convertToon(properties[i]);
			// They're in linear space, unlike what we draw
			if(material.pbrMetallicRoughness != null) toGamma(material.pbrMetallicRoughness, "baseColorFactor");
			if(vrm1 != null && toon != null) for(color in ["shadeColorFactor", "parametricRimColorFactor", "outlineColorFactor"]) toGamma(toon, color);
			toons.push(toon);
			// It's for programs without toon materials
			if(toon != null) Reflect.deleteField(material.extensions ?? {}, "KHR_materials_unlit");
		}
		// They don't use vertex colors
		if(json.meshes != null) for(mesh in (json.meshes:Array<Dynamic>)) for(primitive in (mesh.primitives:Array<Dynamic>)) {
			Reflect.deleteField(primitive.attributes, "COLOR_0");
			// Older files have the names of the shapes here
			if(mesh.extras?.targetNames == null && primitive.extras?.targetNames != null) mesh.extras = primitive.extras;
		}
		joinSkins(json, buffers);

		var data:{>GLTFData, vrm:FoxVRM} = cast FoxGLTFLoader._processData(name, json, buffers, extraShaderFlags, "foxlite/mtoon");
		var vrm = new FoxVRM(data.scenes[json.scene ?? 0]);
		data.vrm = vrm;

		addToons(data, toons);

		function getBone(node:Dynamic):FoxBone {
			var object = node == null ? null : data.nodes.get(node);
			return Std.isOfType(object, FoxBone) ? cast object : null;
		}

		if(vrm1 != null) {
			vrm.meta = vrm1.meta;
			for(bone in Reflect.fields(vrm1.humanoid.humanBones)) setBone(vrm, bone, getBone(Reflect.field(vrm1.humanoid.humanBones, bone)?.node));
			for(group in [vrm1.expressions?.preset, vrm1.expressions?.custom]) if(group != null) for(expression in Reflect.fields(group)) {
				var binds:Array<Dynamic> = Reflect.field(group, expression).morphTargetBinds ?? [];
				vrm.expressions.set(expression, [for(bind in binds) if(Std.isOfType(data.nodes.get(bind.node), FoxModel)) {model: cast data.nodes.get(bind.node), shape: bind.index, weight: bind.weight}]);
			}
			var look:Dynamic = vrm1.lookAt ?? {}, isBone = look.type != "expression";
			@:privateAccess vrm.setLook(isBone, 1, toVector(look.offsetFromHeadBone), [for(map in [look.rangeMapHorizontalInner, look.rangeMapHorizontalOuter, look.rangeMapVerticalDown, look.rangeMapVerticalUp]) for(v in [map?.inputMaxValue ?? 90.0, map?.outputScale ?? (isBone ? 10.0 : 1.0)]) v]);
			addSprings(json.extensions.VRMC_springBone, getBone, data);
		}
		else {
			vrm.meta = vrm0.meta;
			vrm.scene.setAngle(0, 180, 0); // They face the other way
			for(bone in (vrm0.humanoid.humanBones:Array<Dynamic>)) {
				var boneName:String = bone.bone;
				boneName = StringTools.replace(StringTools.replace(boneName, "ThumbProximal", "ThumbMetacarpal"), "ThumbIntermediate", "ThumbProximal");
				setBone(vrm, boneName, getBone(bone.node));
			}
			if(vrm0.blendShapeMaster?.blendShapeGroups != null) for(group in (vrm0.blendShapeMaster.blendShapeGroups:Array<Dynamic>)) {
				var preset:String = (group.presetName ?? "unknown").toLowerCase();
				var expression = preset == "unknown" || preset == "" ? group.name : EXPRESSIONS_0.get(preset) ?? preset;
				var shapes = [];
				if(group.binds != null) for(bind in (group.binds:Array<Dynamic>)) for(n => node in (json.nodes:Array<Dynamic>)) if(node.mesh == bind.mesh && Std.isOfType(data.nodes.get(n), FoxModel))
					shapes.push({model: (cast data.nodes.get(n):FoxModel), shape: (bind.index:Int), weight: (bind.weight:Float) / 100});
				vrm.expressions.set(expression, shapes);
			}
			var look:Dynamic = vrm0.firstPerson ?? {}, isBone = look.lookAtTypeName != "BlendShape", offset = toVector(look.firstPersonBoneOffset);
			offset.z = -offset.z;
			@:privateAccess vrm.setLook(isBone, -1, offset, [for(map in [look.lookAtHorizontalInner, look.lookAtHorizontalOuter, look.lookAtVerticalDown, look.lookAtVerticalUp]) for(v in [map?.xRange ?? 90.0, map?.yRange ?? (isBone ? 10.0 : 1.0)]) v]);
			addSprings0(vrm0.secondaryAnimation, getBone, json);
		}
		return data;
	}

	static function setBone(vrm:FoxVRM, name:String, bone:FoxBone) {
		if(bone != null) vrm.bones.set(name, bone);
	}

	// ------------- Skins -------------

	// Each model has its own copy of the skeleton, this makes all of them use the same one
	static function joinSkins(json:Dynamic, buffers:Array<ByteArray>) {
		var skins:Array<Dynamic> = json.skins;
		if(skins == null || skins.length < 2) return;
		var joints:Array<Int> = [], binds:Array<Float> = [], maps:Array<Array<Int>> = [], copies:IntMap<Array<Int>> = new IntMap();
		function addFollower(joint:Int):Int {
			var node = json.nodes[joint], index = (json.nodes:Array<Dynamic>).push({name: node.name}) - 1;
			node.children = ((node.children ?? []:Array<Int>)).concat([index]);
			return index;
		}
		for(skin in skins) {
			if(skin.inverseBindMatrices == null) return;
			var values = @:privateAccess FoxGLTFLoader.readAccessor(json, buffers, json.accessors[skin.inverseBindMatrices]);
			var map:Array<Int> = [];
			for(i => joint in (skin.joints:Array<Int>)) {
				var options = copies.get(joint) ?? [];
				var index = Lambda.find(options, o -> !Lambda.exists([for(k in 0...16) k], k -> Math.abs(binds[o * 16 + k] - values[i * 16 + k]) > 0.0001));
				if(index == null) {
					// If it was in another place for this model, it uses a new bone that follows the other
					index = joints.push(options.length == 0 ? joint : addFollower(joint)) - 1;
					copies.set(joint, options.concat([index]));
					for(k in 0...16) binds.push(values[i * 16 + k]);
				}
				map.push(index);
			}
			maps.push(map);
		}

		function addAccessor(bytes:Bytes, count:Int, componentType:Int, type:String):Int {
			(json.bufferViews:Array<Dynamic>).push({buffer: buffers.push(ByteArray.fromBytes(bytes)) - 1, byteOffset: 0, byteLength: bytes.length});
			return (json.accessors:Array<Dynamic>).push({bufferView: json.bufferViews.length - 1, componentType: componentType, count: count, type: type}) - 1;
		}
		var done:StringMap<Int> = new StringMap();
		for(node in (json.nodes:Array<Dynamic>)) if(node.skin != null && node.mesh != null) {
			var skin:Int = node.skin;
			node.skin = 0;
			for(primitive in (json.meshes[node.mesh].primitives:Array<Dynamic>)) {
				var index:Null<Int> = primitive.attributes.JOINTS_0;
				if(index == null || primitive.isJoined) continue;
				primitive.isJoined = true;
				var key = '$skin:$index';
				if(!done.exists(key)) {
					var accessor = json.accessors[index];
					var values = @:privateAccess FoxGLTFLoader.readAccessor(json, buffers, accessor);
					var bytes = Bytes.alloc(values.length * 2);
					for(i in 0...values.length) bytes.setUInt16(i * 2, maps[skin][Std.int(values[i])] ?? 0);
					done.set(key, addAccessor(bytes, accessor.count, AccessorComponentType.UNSIGNED_SHORT, "VEC4"));
				}
				primitive.attributes.JOINTS_0 = done.get(key);
			}
		}
		var bytes = Bytes.alloc(binds.length * 4);
		for(i => v in binds) bytes.setFloat(i * 4, v);
		json.skins = [{joints: joints, inverseBindMatrices: addAccessor(bytes, joints.length, AccessorComponentType.FLOAT, "MAT4")}];
	}

	// ------------- Materials -------------

	static function toGamma(object:Dynamic, field:String) {
		var color:Array<Float> = Reflect.field(object, field);
		if(color != null) Reflect.setField(object, field, [for(c => v in color) c < 3 ? Math.pow(v, 1 / 2.2) : v]);
	}

	// The properties of the version 0, as the ones of the version 1
	static function convertToon(properties:Dynamic):Dynamic {
		if(properties == null || properties.shader != "VRM/MToon") return null;
		var f:Dynamic = properties.floatProperties ?? {}, v:Dynamic = properties.vectorProperties ?? {};
		var toony:Float = f._ShadeToony ?? 0.9, shift:Float = f._ShadeShift ?? 0.0;
		var end = 1 + toony * (shift - 1); // The shadow goes from the shift to here
		var mode:Int = Std.int(f._OutlineWidthMode ?? 0);
		return {
			shadeColorFactor: v._ShadeColor ?? [0.97, 0.81, 0.86],
			shadingShiftFactor: -(shift + end) * 0.5,
			shadingToonyFactor: 1 - (end - shift) * 0.5,
			parametricRimColorFactor: v._RimColor ?? [0, 0, 0],
			parametricRimFresnelPowerFactor: f._RimFresnelPower ?? 1.0,
			parametricRimLiftFactor: f._RimLift ?? 0.0,
			outlineWidthMode: mode == 0 ? "none" : "worldCoordinates",
			outlineWidthFactor: (f._OutlineWidth ?? 0.0) * 0.01, // They're in centimeters
			outlineColorFactor: v._OutlineColor ?? [0, 0, 0]
		};
	}

	static function addToons(data:GLTFData, toons:Array<Dynamic>, ?extraShaderFlags:Array<String>) {
		var outlines:Map<FoxMaterial, FoxMaterial> = [];
		for(i => toon in toons) {
			var material = data.materials.get(data.gltf.materials[i].name);
			setToon(material, toon);
			var size:Float = toon?.outlineWidthFactor ?? 0.0;
			if(size > 0 && (toon.outlineWidthMode ?? "none") != "none") outlines.set(material, createOutline(material, size, cast toon.outlineColorFactor, extraShaderFlags));
		}
		for(object in data.nodes) if(Std.isOfType(object, FoxModel)) {
			var model:FoxModel = cast object;
			for(m => mesh in model.meshes) if(mesh.material != null && outlines.exists(mesh.material)) model.perMeshMaterialOverlay[m] = outlines.get(mesh.material);
		}
	}

	static function setToon(material:FoxMaterial, toon:Dynamic) {
		var base:Array<Float> = cast material.params.get("color") ?? [1., 1., 1., 1.];
		var shade:Array<Float> = cast toon?.shadeColorFactor ?? [1., 1., 1.];
		// shortcut: the texture of the shadow is the one of the color, add another if a model has it different
		material.params.set("shadeColor", [for(i in 0...3) base[i] > 0 ? Math.min(shade[i] / base[i], 1) : 0]);
		material.params.set("shadeShift", toon?.shadingShiftFactor ?? 0.0);
		material.params.set("shadeToony", toon?.shadingToonyFactor ?? 0.9);
		var rim:Array<Float> = cast toon?.parametricRimColorFactor ?? [0., 0., 0.];
		material.params.set("rimColor", [rim[0], rim[1], rim[2]]);
		material.params.set("rimPower", toon?.parametricRimFresnelPowerFactor ?? 1.0);
		material.params.set("rimLift", toon?.parametricRimLiftFactor ?? 0.0);
		material.setMetallic(0);
	}

	// shortcut: it has the same width everywhere and is measured in the world, use outlineWidthMultiplyTexture if faces look bad
	static function createOutline(material:FoxMaterial, size:Float, color:Array<Float>, ?extraShaderFlags:Array<String>):FoxMaterial {
		var outline = FoxMaterial.createCustom("foxlite/outline", ["SOLID", "UNSHADED", "NO_ALPHA_SCISSOR"].concat(extraShaderFlags ?? []));
		color ??= [0, 0, 0];
		outline.params.set("color", [color[0], color[1], color[2], 1]);
		outline.params.set("outlineSize", size);
		outline.culling = FoxTriangleFace.FRONT;
		outline.renderPriority = material.renderPriority - 1;
		return outline;
	}

	// ------------- Springs -------------

	static function toVector(v:Dynamic, scale:Float=1):Vector3D {
		if(v == null) return new Vector3D();
		if(Std.isOfType(v, Array)) return new Vector3D(v[0] * scale, v[1] * scale, v[2] * scale);
		return new Vector3D((v.x ?? 0.0) * scale, (v.y ?? 0.0) * scale, (v.z ?? 0.0) * scale);
	}

	static function addSprings(springs:Dynamic, getBone:Dynamic->FoxBone, data:GLTFData) {
		if(springs?.springs == null) return;
		for(skin in data.skins) skin.updateBones(0);

		var colliders:Array<FoxSpringCollider> = [];
		if(springs.colliders != null) for(collider in (springs.colliders:Array<Dynamic>)) {
			var shape = collider.shape?.sphere ?? collider.shape?.capsule, object = data.nodes.get(collider.node);
			colliders.push(shape == null || object == null ? null : {
				object: object, offset: toVector(shape.offset), radius: shape.radius ?? 0.0, tail: collider.shape.capsule == null ? null : toVector(shape.tail)
			});
		}
		for(spring in (springs.springs:Array<Dynamic>)) {
			var touched:Array<FoxSpringCollider> = [];
			if(spring.colliderGroups != null) for(group in (spring.colliderGroups:Array<Int>)) for(c in (springs.colliderGroups[group].colliders:Array<Int>))
				if(colliders[c] != null && !touched.contains(colliders[c])) touched.push(colliders[c]);
			var joints:Array<Dynamic> = spring.joints;
			for(i in 0...joints.length - 1) {
				var joint = joints[i], bone = getBone(joint.node), next = getBone(joints[i + 1].node);
				if(bone == null || next == null) continue;
				var inverse = bone.transform.clone();
				inverse.invert();
				bone.spring = createSpring(inverse.transformVector(next.globalPosition), joint.stiffness ?? 1.0, joint.dragForce ?? 0.5, joint.gravityPower ?? 0.0, joint.gravityDir ?? [0, -1, 0], joint.hitRadius ?? 0.0, touched);
			}
		}
	}

	static function addSprings0(springs:Dynamic, getBone:Dynamic->FoxBone, json:Dynamic) {
		if(springs?.boneGroups == null) return;
		var groups:Array<Array<FoxSpringCollider>> = [];
		if(springs.colliderGroups != null) for(group in (springs.colliderGroups:Array<Dynamic>)) {
			var object = getBone(group.node);
			groups.push(object == null ? [] : [for(collider in (group.colliders:Array<Dynamic>)) {
				var offset = toVector(collider.offset);
				offset.z = -offset.z; // It's the only thing with another direction
				{object: object, offset: offset, radius: collider.radius};
			}]);
		}
		for(group in (springs.boneGroups:Array<Dynamic>)) {
			var touched:Array<FoxSpringCollider> = [];
			if(group.colliderGroups != null) for(g in (group.colliderGroups:Array<Int>)) touched = touched.concat(groups[g] ?? []);
			function add(index:Int) {
				var node:Dynamic = json.nodes[index], bone = getBone(index);
				var child:Dynamic = node.children == null ? null : json.nodes[node.children[0]];
				var tail = toVector(child?.translation ?? node.translation);
				if(child == null) { // The last ones have an end of 7 centimeters
					tail.normalize();
					tail.scaleBy(0.07);
				}
				if(bone != null) bone.spring = createSpring(tail, group.stiffiness ?? 1.0, group.dragForce ?? 0.4, group.gravityPower ?? 0.0, group.gravityDir ?? [0, -1, 0], group.hitRadius ?? 0.0, touched);
				if(node.children != null) for(c in (node.children:Array<Int>)) add(c);
			}
			for(root in (group.bones:Array<Int>)) add(root);
		}
	}

	static function createSpring(tail:Vector3D, stiffness:Float, drag:Float, gravity:Float, direction:Dynamic, radius:Float, colliders:Array<FoxSpringCollider>):FoxSpringBone {
		var spring = new FoxSpringBone(tail);
		spring.stiffness = stiffness;
		spring.drag = drag;
		spring.gravity = toVector(direction, gravity);
		spring.radius = radius;
		spring.colliders = colliders;
		return spring;
	}
}

/**
	An avatar loaded with `FoxVRMLoader`
**/
class FoxVRM {
	public final scene:FoxObjectGroup;

	/**
		Who made it and what is allowed to do with it, show it to your users if they bring their own models
	**/
	public var meta:Dynamic = null;
	public final bones:Map<String, FoxBone> = new StringMap();
	public final expressions:Map<String, Array<{model:FoxModel, shape:Int, weight:Float}>> = new StringMap();

	/**
		What the eyes look at, like the camera, or `null` to move them with animations
	**/
	public var lookAt(default, set):FoxObject = null;

	final weights:Map<String, Float> = new StringMap();

	// How far each eye goes: the most it's measured and how much it moves, to the inside, outside, down and up
	var lookRanges:Array<Float>;
	var looksWithBones:Bool;
	var front:Int; // Where they face in Z
	var headRest:Matrix3D;
	var eyePlace:Vector3D;
	final eyes:Array<{bone:FoxBone, rest:Matrix3D, parent:Matrix3D, side:Int}> = [];

	public function new(scene:FoxObjectGroup) {
		this.scene = scene;
	}

	/**
		Changes the face, many can be used at once: `happy`, `angry`, `sad`, `relaxed`, `surprised`, `aa`, `ih`, `ou`, `ee`, `oh`, `blink`, `blinkLeft`, `blinkRight`, and others of each model

		@returns `false` if the avatar doesn't have it
	**/
	public function setExpression(name:String, weight:Float):Bool {
		var binds = expressions.get(name);
		if(binds == null) return false;
		weights.set(name, weight);
		for(bind in binds) {
			var total:Float = 0;
			for(other => amount in weights) for(b in expressions.get(other)) if(b.model == bind.model && b.shape == bind.shape) total += b.weight * amount;
			bind.model.shapeWeights ??= [];
			while(bind.model.shapeWeights.length <= bind.shape) bind.model.shapeWeights.push(0);
			bind.model.shapeWeights[bind.shape] = Math.min(total, 1);
		}
		return true;
	}

	// ------------- Eyes -------------

	function setLook(withBones:Bool, front:Int, offset:Vector3D, ranges:Array<Float>) {
		var head = bones.get("head");
		if(head == null) return;
		looksWithBones = withBones;
		this.front = front;
		lookRanges = ranges;

		headRest = new Matrix3D();
		var object:FoxObject = head;
		while(Std.isOfType(object, FoxBone)) {
			headRest.append(FoxMathUtil.createTransform(object.position, object.rotation, object.scale));
			object = object.parent;
		}
		eyePlace = headRest.transformVector(offset);
		headRest.invert();
		for(side => name in ["leftEye", "rightEye"]) {
			var bone = bones.get(name);
			if(bone == null) continue;
			var parent = getRotation(cast bone.parent);
			parent.invert();
			eyes.push({bone: bone, rest: getRotation(bone), parent: parent, side: side == 0 ? 1 : -1});
		}
		head.onUpdate = () -> if(lookAt != null) updateEyes();
	}

	// From the model
	static function getRotation(object:FoxObject):Matrix3D {
		var output = new Matrix3D();
		while(Std.isOfType(object, FoxBone)) {
			output.append(FoxMathUtil.createBasisMatrix(object.rotation));
			object = object.parent;
		}
		return output;
	}

	function set_lookAt(value:FoxObject):FoxObject {
		if(value == null && lookAt != null) turnEyes(0, 0);
		return lookAt = value;
	}

	function updateEyes() {
		// The target, as if the head was in its first pose
		var matrix = headRest.clone();
		matrix.append(bones.get("head").transform);
		if(!matrix.invert()) return;
		var target = matrix.transformVector(lookAt.globalPosition).subtract(eyePlace);
		var x = target.x * front, z = target.z * front;
		turnEyes(Math.atan2(x, z) * FoxMathUtil.radToDeg, Math.atan2(-target.y, Math.sqrt(x * x + z * z)) * FoxMathUtil.radToDeg);
	}

	// In degrees, to its left and down
	function turnEyes(yaw:Float, pitch:Float) {
		if(lookRanges == null) return;
		inline function map(angle:Float, range:Int):Float {
			var most = lookRanges[range * 2];
			return most > 0 ? Math.min(Math.abs(angle) / most, 1) * lookRanges[range * 2 + 1] : 0;
		}
		var vertical = map(pitch, pitch > 0 ? 2 : 3);
		if(!looksWithBones) {
			var horizontal = map(yaw, 1);
			setExpression("lookLeft", yaw > 0 ? horizontal : 0);
			setExpression("lookRight", yaw < 0 ? horizontal : 0);
			setExpression("lookDown", pitch > 0 ? vertical : 0);
			setExpression("lookUp", pitch < 0 ? vertical : 0);
			return;
		}
		for(eye in eyes) {
			var matrix = eye.rest.clone();
			matrix.appendRotation((pitch > 0 ? vertical : -vertical) * front, Vector3D.X_AXIS);
			matrix.appendRotation(map(yaw, yaw * eye.side > 0 ? 1 : 0) * (yaw > 0 ? 1 : -1), Vector3D.Y_AXIS);
			matrix.append(eye.parent);
			FoxMathUtil.eulerFromMatrix(matrix, eye.bone.rotation);
		}
	}

	public function getExpression(name:String):Float {
		return weights.get(name) ?? 0;
	}
}
