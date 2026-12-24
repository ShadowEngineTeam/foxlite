package foxlite.mmd;

import foxlite.FoxModel;
import foxlite.animation.FoxAnimation;
import foxlite.animation.FoxAnimationPlayer;
import foxlite.group.FoxObjectGroup;
import foxlite.loaders.FoxVMDLoader;
import foxlite.material.FoxMaterial;
import foxlite.math.FoxMathUtil;
import foxlite.mmd.FoxMMDData;
import foxlite.renderer.FoxRenderer;
import foxlite.skin.FoxSkinData;
import haxe.ds.StringMap;
import openfl.geom.Vector3D;

/**
	One of the morphs of a `FoxMMD`, for its face, bones or materials
**/
class FoxMMDMorph {
	public final data:FoxMMDMorphData;

	/**
		From 0 to 1
	**/
	public var weight:Float = 0;

	public function new(data:FoxMMDMorphData) {
		this.data = data;
	}
}

/**
	Moves some bones so that another one reaches its place, like the legs of a model with its feet
**/
class FoxMMDIK {
	public final data:FoxMMDIKData;
	public var enabled:Bool = true;

	// All the bones that move with it, after their parents
	@:allow(foxlite.mmd.FoxMMD) var affected:Array<Int> = [];

	// The bones from each link to the target
	@:allow(foxlite.mmd.FoxMMD) var chains:Array<Array<Int>> = [];

	public function new(data:FoxMMDIKData) {
		this.data = data;
	}
}

/**
	What makes the models of MikuMikuDance move: inverse kinematics, bones that follow others, morphs and physics.
	It's in the `mmd` of the models loaded with `FoxPMXLoader`.

	```haxe
	var miku = FoxPMXLoader.load("models/miku.pmx").mmd;
	scene.add(miku.scene);
	miku.addMotion("motions/dance.vmd");
	miku.scene.animation.play("dance");
	```
**/
class FoxMMD {
	public final scene:FoxObjectGroup;
	public final skin:FoxSkinData;
	public final model:FoxModel;

	public final morphs:Map<String, FoxMMDMorph> = new StringMap();
	public final iks:Map<String, FoxMMDIK> = new StringMap();

	/**
		If hair and clothes move, only for native targets
	**/
	public var physics:Bool = true;
	public var gravity:Vector3D = new Vector3D(0, -7.84, 0); // The same as in MikuMikuDance

	final data:FoxMMDData;
	final morphList:Array<FoxMMDMorph>;

	// The bones after the ones they depend on, before and after the physics
	final before:Array<Int> = [];
	final after:Array<Int> = [];
	final iksOf:Array<Array<FoxMMDIK>>;

	// In the space of the model, with 3 values for positions and 4 for rotations
	final positions:Array<Float>;
	final rotations:Array<Float>;

	// From their parents
	final moves:Array<Float>;
	final turns:Array<Float>;
	final morphMoves:Array<Float>;
	final morphTurns:Array<Float>;

	var weights:Array<Float>;
	final totals:Array<Float>;
	var movesBones:Bool = false;
	final materialMorphs:Array<Int>;

	#if (cpp && !macro)
	var world:FoxMMDPhysics = null;
	#end

	public function new(data:FoxMMDData, scene:FoxObjectGroup, model:FoxModel) {
		this.data = data;
		this.scene = scene;
		this.model = model;
		skin = model.skin;

		var count = data.bones.length;
		positions = [for(_ in 0...count * 3) 0.];
		moves = positions.copy();
		morphMoves = positions.copy();
		rotations = [for(i in 0...count * 4) i % 4 == 3 ? 1. : 0.];
		turns = rotations.copy();
		morphTurns = rotations.copy();

		morphList = [for(morph in data.morphs) new FoxMMDMorph(morph)];
		for(morph in morphList) if(!morphs.exists(morph.data.name)) morphs.set(morph.data.name, morph);
		weights = [for(_ in morphList) 0.];
		totals = weights.copy();
		materialMorphs = [for(i => morph in data.morphs) if(morph.type == MATERIAL) i];

		iksOf = [for(_ in 0...count) []];
		var ikList = [for(ik in data.iks) new FoxMMDIK(ik)];
		for(ik in ikList) {
			iksOf[ik.data.bone].push(ik);
			iks.set(data.bones[ik.data.bone].name, ik);
		}
		sortBones();
		for(ik in ikList) prepare(ik);
	}

	// ------------- Use -------------

	/**
		Changes the face or other parts of the model

		@returns `false` if it doesn't have that morph
	**/
	public function setMorph(name:String, weight:Float):Bool {
		var morph = morphs.get(name);
		if(morph == null) return false;
		morph.weight = weight;
		return true;
	}

	public function getMorph(name:String):Float {
		return morphs.get(name)?.weight ?? 0;
	}

	/**
		Loads a `.vmd` file, then play it with `scene.animation.play()`

		@param animation Its name for the player, the one of the file without its extension if it isn't set
		@returns `null` if it couldn't be loaded
	**/
	public function addMotion(name:String, ?animation:String):FoxAnimation {
		var motion = FoxVMDLoader.load(name, this, animation);
		if(motion == null) return null;
		if(scene.animation == null) scene.animation = new FoxAnimationPlayer();
		var player = scene.animation;
		player.addAnimation(motion);
		player.linkSkin(skin);
		for(morphName => morph in morphs) player.link('morph:$morphName', morph, "weight");
		for(ikName => ik in iks) player.link('ik:$ikName', ik, "enabled");
		return motion;
	}

	/**
		Puts hair and clothes in their pose without moving, use it after moving the model somewhere else at once
	**/
	public function resetPhysics() {
		#if (cpp && !macro)
		world?.reset();
		#end
	}

	/**
		Frees the physics, they're made again if the model is updated
	**/
	public function dispose() {
		#if (cpp && !macro)
		world?.destroy();
		world = null;
		#end
	}

	// ------------- Order -------------

	function sortBones() {
		var count = data.bones.length, order = [for(i in 0...count) i];
		var levels = [for(bone in data.bones) (bone.afterPhysics ? 0x10000 : 0) + bone.level];
		order.sort((a, b) -> levels[a] != levels[b] ? levels[a] - levels[b] : a - b);

		var added = [for(_ in 0...count) false], isAfter = [for(_ in 0...count) false];
		function add(i:Int) {
			if(i < 0 || added[i]) return;
			added[i] = true;
			var bone = data.bones[i];
			add(bone.parent);
			if(bone.grant >= 0 && levels[bone.grant] <= levels[i]) add(bone.grant);
			isAfter[i] = bone.afterPhysics || (bone.parent >= 0 && isAfter[bone.parent]);
			(isAfter[i] ? after : before).push(i);
		}
		for(i in order) add(i);
	}

	function prepare(ik:FoxMMDIK) {
		var links = ik.data.links;
		for(link in links) {
			var chain = [], bone = ik.data.target;
			while(bone >= 0 && bone != link.bone) {
				chain.unshift(bone);
				bone = data.bones[bone].parent;
			}
			chain.unshift(link.bone);
			ik.chains.push(bone < 0 ? null : chain); // It can't move the target
		}

		var isAffected = [for(_ in data.bones) false];
		for(link in links) isAffected[link.bone] = true;
		for(list in [before, after]) for(i in list) {
			var parent = data.bones[i].parent;
			if(parent >= 0 && isAffected[parent]) isAffected[i] = true;
			if(isAffected[i]) ik.affected.push(i);
			if(i == ik.data.bone) return; // The others are calculated later
		}
	}

	// ------------- Bones -------------

	@:allow(foxlite.skin.FoxSkinData)
	function update(dt:Float) {
		applyMorphs();
		for(i in before) {
			pose(i);
			for(ik in iksOf[i]) if(ik.enabled) solve(ik);
		}

		#if (cpp && !macro)
		if(physics && data.bodies.length + data.softBodies.length > 0) {
			world ??= new FoxMMDPhysics(this, data);
			world.update(dt);
		}
		else if(world != null) dispose();
		#end

		for(i in after) {
			#if (cpp && !macro)
			if(world?.isMoving(i) == true) continue;
			#end
			pose(i);
			for(ik in iksOf[i]) if(ik.enabled) solve(ik);
		}
		#if (cpp && !macro)
		world?.updateSoftBodies();
		#end

		for(i => bone in skin.bones) {
			var m = bone.transform.rawData, p = i * 3, r = i * 4;
			var x = rotations[r], y = rotations[r + 1], z = rotations[r + 2], w = rotations[r + 3];
			// shortcut: the scale of a bone doesn't change its children, multiply the matrices of the parents if a model needs it
			var sx = bone.scale.x, sy = bone.scale.y, sz = bone.scale.z;
			m[0] = (1 - 2 * (y * y + z * z)) * sx; m[1] = 2 * (x * y + w * z) * sx; m[2] = 2 * (x * z - w * y) * sx; m[3] = 0;
			m[4] = 2 * (x * y - w * z) * sy; m[5] = (1 - 2 * (x * x + z * z)) * sy; m[6] = 2 * (y * z + w * x) * sy; m[7] = 0;
			m[8] = 2 * (x * z + w * y) * sz; m[9] = 2 * (y * z - w * x) * sz; m[10] = (1 - 2 * (x * x + y * y)) * sz; m[11] = 0;
			m[12] = positions[p]; m[13] = positions[p + 1]; m[14] = positions[p + 2]; m[15] = 1;
			bone.transform.append(skin.root.transform);
		}
	}

	static final q:Array<Float> = [0., 0., 0., 1.];
	static final v:Array<Float> = [0., 0., 0.];
	static final euler:Vector3D = new Vector3D();

	// Calculates how a bone is from its parent, and where it is
	function pose(i:Int) {
		var bone = skin.bones[i], info = data.bones[i], p = i * 3, r = i * 4;
		FoxMathUtil.quaternionFromEuler(bone.rotation, euler);
		turns[r] = euler.x; turns[r + 1] = euler.y; turns[r + 2] = euler.z; turns[r + 3] = euler.w;
		moves[p] = bone.position.x - info.offset[0];
		moves[p + 1] = bone.position.y - info.offset[1];
		moves[p + 2] = bone.position.z - info.offset[2];
		if(movesBones) {
			multiply(turns, r, morphTurns, r, turns, r);
			for(c in 0...3) moves[p + c] += morphMoves[p + c];
		}
		if(info.grant >= 0) {
			if(info.grantsRotation) {
				scaleRotation(turns, info.grant * 4, info.grantRatio, q);
				multiply(turns, r, q, 0, turns, r);
			}
			if(info.grantsMove) for(c in 0...3) moves[p + c] += moves[info.grant * 3 + c] * info.grantRatio;
		}
		place(i);
	}

	@:allow(foxlite.mmd.FoxMMDPhysics)
	function place(i:Int) {
		var info = data.bones[i], parent = info.parent, p = i * 3, r = i * 4;
		for(c in 0...3) v[c] = moves[p + c] + info.offset[c];
		if(parent < 0) {
			for(c in 0...3) positions[p + c] = v[c];
			for(c in 0...4) rotations[r + c] = turns[r + c];
			return;
		}
		rotate(rotations, parent * 4, v);
		for(c in 0...3) positions[p + c] = positions[parent * 3 + c] + v[c];
		multiply(rotations, parent * 4, turns, r, rotations, r);
	}

	// ------------- Inverse kinematics -------------

	static final toTarget:Array<Float> = [0., 0., 0.];
	static final toGoal:Array<Float> = [0., 0., 0.];
	static final inverse:Array<Float> = [0., 0., 0., 1.];

	function solve(ik:FoxMMDIK) {
		var info = ik.data, goal = info.bone * 3, target = info.target * 3;
		// The only axis of the ones that work like a knee
		var axes = [for(link in info.links) link.min == null ? -1 : getOnlyAxis(link.min, link.max)], angles = [for(_ in info.links) 0.];
		for(l => link in info.links) if(axes[l] >= 0 && ik.chains[l] != null) {
			angles[l] = FoxMathUtil.glslClamp(0, link.min[axes[l]], link.max[axes[l]]);
			setAxisTurn(link.bone, axes[l], angles[l]);
		}
		if(info.links.length > 0) for(i in ik.affected) place(i);

		var best = Math.POSITIVE_INFINITY, saved:Array<Float> = [];
		for(step in 0...info.loops) {
			for(l => link in info.links) {
				var chain = ik.chains[l];
				if(chain == null) continue;
				var b = link.bone, r = b * 4;
				for(c in 0...3) {
					inverse[c] = -rotations[r + c];
					toTarget[c] = positions[target + c] - positions[b * 3 + c];
					toGoal[c] = positions[goal + c] - positions[b * 3 + c];
				}
				inverse[3] = rotations[r + 3];
				rotate(inverse, 0, toTarget);
				rotate(inverse, 0, toGoal);

				if(axes[l] >= 0) {
					var axis = axes[l], i = (axis + 1) % 3, j = (axis + 2) % 3, min = link.min[axis], max = link.max[axis];
					var turn = Math.atan2(toTarget[i] * toGoal[j] - toTarget[j] * toGoal[i], toTarget[i] * toGoal[i] + toTarget[j] * toGoal[j]);
					var angle = angles[l] + FoxMathUtil.glslClamp(turn, -info.limit, info.limit);
					// It can only bend to one side, even if the other is closer
					if(step == 0 && (angle < min || angle > max) && -angle > min && -angle < max) angle = -angle;
					angles[l] = FoxMathUtil.glslClamp(angle, min, max);
					setAxisTurn(b, axis, angles[l]);
				}
				else {
					var x = toTarget[1] * toGoal[2] - toTarget[2] * toGoal[1], y = toTarget[2] * toGoal[0] - toTarget[0] * toGoal[2], z = toTarget[0] * toGoal[1] - toTarget[1] * toGoal[0];
					var size = Math.sqrt(x * x + y * y + z * z);
					var angle = Math.atan2(size, toTarget[0] * toGoal[0] + toTarget[1] * toGoal[1] + toTarget[2] * toGoal[2]);
					if(size < 1e-12 || angle < 1e-5) continue;
					if(angle > info.limit) angle = info.limit;
					var s = Math.sin(angle / 2) / size;
					q[0] = x * s; q[1] = y * s; q[2] = z * s; q[3] = Math.cos(angle / 2);
					multiply(turns, r, q, 0, turns, r);
					if(link.min != null) limit(r, link.min, link.max);
				}
				for(i in chain) place(i);
			}

			var distance = 0.;
			for(c in 0...3) distance += (positions[target + c] - positions[goal + c]) * (positions[target + c] - positions[goal + c]);
			if(distance >= best) {
				// It was better before
				for(l => link in info.links) for(c in 0...4) turns[link.bone * 4 + c] = saved[l * 4 + c];
				break;
			}
			best = distance;
			if(distance < 1e-10) break;
			for(l => link in info.links) for(c in 0...4) saved[l * 4 + c] = turns[link.bone * 4 + c];
		}
		for(i in ik.affected) place(i);
	}

	static function getOnlyAxis(min:Array<Float>, max:Array<Float>):Int {
		var axis = -1;
		for(c in 0...3) if(min[c] != 0 || max[c] != 0) {
			if(axis >= 0) return -1;
			axis = c;
		}
		return axis;
	}

	function setAxisTurn(bone:Int, axis:Int, angle:Float) {
		for(c in 0...3) turns[bone * 4 + c] = c == axis ? Math.sin(angle / 2) : 0;
		turns[bone * 4 + 3] = Math.cos(angle / 2);
	}

	function limit(r:Int, min:Array<Float>, max:Array<Float>) {
		FoxMathUtil.eulerFromQuaternionComponent(turns[r], turns[r + 1], turns[r + 2], turns[r + 3], euler);
		FoxMathUtil.quaternionFromEulerComponent(
			FoxMathUtil.glslClamp(euler.x, min[0], max[0]), FoxMathUtil.glslClamp(euler.y, min[1], max[1]), FoxMathUtil.glslClamp(euler.z, min[2], max[2]), euler
		);
		turns[r] = euler.x; turns[r + 1] = euler.y; turns[r + 2] = euler.z; turns[r + 3] = euler.w;
	}

	// ------------- Morphs -------------

	function applyMorphs() {
		var changed = false;
		for(i => morph in morphList) if(morph.weight != weights[i]) {
			weights[i] = morph.weight;
			changed = true;
		}
		if(!changed) return;

		for(i in 0...totals.length) totals[i] = 0;
		for(i => weight in weights) if(weight != 0) addMorph(i, weight, 0);

		movesBones = false;
		for(i in 0...morphMoves.length) morphMoves[i] = 0;
		for(i in 0...morphTurns.length) morphTurns[i] = i % 4 == 3 ? 1 : 0;
		for(i => morph in data.morphs) {
			if(morph.shape >= 0) {
				model.shapeWeights ??= [];
				while(model.shapeWeights.length <= morph.shape) model.shapeWeights.push(0);
				model.shapeWeights[morph.shape] = totals[i];
			}
			if(morph.type == BONE && totals[i] != 0) for(member in morph.members) {
				movesBones = true;
				for(c in 0...3) morphMoves[member.index * 3 + c] += member.values[c] * totals[i];
				scaleRotation(member.values, 3, totals[i], q);
				multiply(morphTurns, member.index * 4, q, 0, morphTurns, member.index * 4);
			}
		}
		if(materialMorphs.length > 0) applyMaterials();
	}

	function addMorph(index:Int, weight:Float, depth:Int) {
		var morph = data.morphs[index];
		if(morph == null || depth > 8) return;
		switch(morph.type) {
			case GROUP: for(member in morph.members) addMorph(member.index, weight * member.values[0], depth + 1);
			case FLIP: // Only one of them at a time
				var member = morph.members[Std.int(Math.min((morph.members.length + 1) * weight, morph.members.length)) - 1];
				if(member != null) addMorph(member.index, member.values[0], depth + 1);
			default: totals[index] += weight;
		}
	}

	// Their values are: diffuse (4), specular (4), ambient (3), edge (4), edge size and texture (4)
	function applyMaterials() {
		for(m => material in data.materials) {
			var values = material.values.concat([1., 1., 1., 1.]), isUsed = false;
			for(i in materialMorphs) for(member in data.morphs[i].members) if(member.index == m || member.index < 0) {
				isUsed = true;
				for(c in 0...20) if(member.isAdded) values[c] += member.values[c] * totals[i];
				else values[c] *= 1 + (member.values[c] - 1) * totals[i];
			}
			var mesh = material.mesh;
			if(!isUsed || mesh < 0) continue;

			// The others are used by all the copies of the model
			if(model.perMeshMaterialOverride[mesh] == null) {
				model.perMeshMaterialOverride[mesh] = model.meshes[mesh].material.copy();
				if(model.perMeshMaterialOverlay[mesh] != null) model.perMeshMaterialOverlay[mesh] = model.perMeshMaterialOverlay[mesh].copy();
				material.outline = model.perMeshMaterialOverlay[mesh];
				FoxRenderer.mustRebuildDrawGroups = true;
			}
			var color = material.color(values);
			for(c in 0...4) color[c] = Math.max(color[c] * values[16 + c], 0);
			model.perMeshMaterialOverride[mesh].params.set("color", color);

			var outline = material.outline;
			if(outline == null) continue;
			outline.params.set("color", [values[11], values[12], values[13], 1]);
			outline.params.set("outlineSize", values[15] * FoxMMDData.EDGE);
			var shown = color[3] > 0.01 && values[14] > 0.01 && values[15] > 0 ? outline : null;
			if(model.perMeshMaterialOverlay[mesh] != shown) FoxRenderer.mustRebuildDrawGroups = true;
			model.perMeshMaterialOverlay[mesh] = shown;
		}
	}

	// ------------- Math -------------

	@:allow(foxlite.mmd.FoxMMDPhysics)
	static function multiply(a:Array<Float>, i:Int, b:Array<Float>, j:Int, output:Array<Float>, o:Int) {
		var ax = a[i], ay = a[i + 1], az = a[i + 2], aw = a[i + 3], bx = b[j], by = b[j + 1], bz = b[j + 2], bw = b[j + 3];
		output[o] = aw * bx + ax * bw + ay * bz - az * by;
		output[o + 1] = aw * by - ax * bz + ay * bw + az * bx;
		output[o + 2] = aw * bz + ax * by - ay * bx + az * bw;
		output[o + 3] = aw * bw - ax * bx - ay * by - az * bz;
	}

	@:allow(foxlite.mmd.FoxMMDPhysics)
	static function rotate(a:Array<Float>, i:Int, v:Array<Float>) {
		var x = a[i], y = a[i + 1], z = a[i + 2], w = a[i + 3];
		var tx = 2 * (y * v[2] - z * v[1]), ty = 2 * (z * v[0] - x * v[2]), tz = 2 * (x * v[1] - y * v[0]);
		var vx = v[0], vy = v[1], vz = v[2];
		v[0] = vx + w * tx + y * tz - z * ty;
		v[1] = vy + w * ty + z * tx - x * tz;
		v[2] = vz + w * tz + x * ty - y * tx;
	}

	// The same axis with another angle
	static function scaleRotation(a:Array<Float>, i:Int, amount:Float, output:Array<Float>) {
		var sign = a[i + 3] < 0 ? -1 : 1, x = a[i] * sign, y = a[i + 1] * sign, z = a[i + 2] * sign;
		var size = Math.sqrt(x * x + y * y + z * z);
		var half = Math.atan2(size, a[i + 3] * sign) * amount, s = size < 1e-12 ? 0 : Math.sin(half) / size;
		output[0] = x * s;
		output[1] = y * s;
		output[2] = z * s;
		output[3] = Math.cos(half);
	}
}
