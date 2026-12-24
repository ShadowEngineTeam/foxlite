package foxlite.loaders;

import foxlite.loaders.FoxGLTFLoader.GLTFData;
import foxlite.mmd.FoxMMD;
import foxlite.mmd.FoxMMDData;
import haxe.ds.IntMap;
import haxe.io.Bytes;
import haxe.io.Path;
import lime.utils.Assets;

private typedef PMXMaterial = {
	name:String, english:String, values:Array<Float>, isDoubleSided:Bool, hasEdge:Bool, texture:String, count:Int
}

/**
	Loads the `.pmx` and `.pmd` models of MikuMikuDance: the model, bones, morphs, physics and toon materials, in meters and facing +Z.

	The `mmd` of what it returns has their motions, morphs and physics. Bones and morphs keep their original names, usually in Japanese.
	The names in English are in the `extras` of `data.gltf`.
**/
class FoxPMXLoader {

	static inline final SCALE = 0.08; // The meters of a unit

	final bytes:Bytes;
	var position = 0;
	var isUTF8 = false;

	// What both formats have
	var names:Array<String> = []; // Of the model and its comment, and the same in English
	final positions:Array<Float> = [];
	final normals:Array<Float> = [];
	final uvs:Array<Float> = [];
	final joints:Array<Int> = [];
	final weights:Array<Float> = [];
	final skinCenters:Array<Float> = []; // Its last value is how it works, check armature.glsl
	final skinOffsets:Array<Float> = [];
	var hasSpheres = false;
	var indices:Array<Int> = [];
	final materials:Array<PMXMaterial> = [];
	final offsets:Array<IntMap<Array<Float>>> = []; // How each morph moves the vertices, or their place in the texture
	final data:FoxMMDData = new FoxMMDData();

	function new(bytes:Bytes) {
		this.bytes = bytes;
	}

	public static function load(name:String, ?extraShaderFlags:Array<String>):{>GLTFData, mmd:FoxMMD} {
		var path = FoxLoaderUtil.filePath(name);
		var bytes:Bytes = Assets.exists(path) ? Assets.getBytes(path) : null;
		if(bytes == null || bytes.length < 9) {
			FoxLog.warning('FoxPMXLoader', 'Could not load "$name" (${bytes == null ? "Not found" : "Load error"}.)');
			return null;
		}
		var isPMX = bytes.getString(0, 4) == "PMX ";
		if(!isPMX && bytes.getString(0, 3) != "Pmd") {
			FoxLog.warning('FoxPMXLoader', '"$name" is not a PMX or PMD file');
			return null;
		}
		try {
			var loader = new FoxPMXLoader(bytes);
			if(isPMX) loader.readPMX();
			else loader.readPMD();
			return loader.build(name, extraShaderFlags);
		}
		catch(e) FoxLog.warning('FoxPMXLoader', 'Could not load "$name", it is broken or incomplete ($e)');
		return null;
	}

	inline function readByte():Int {
		return bytes.get(position++);
	}

	inline function readInt():Int {
		position += 4;
		return bytes.getInt32(position - 4);
	}

	inline function readFloat():Float {
		position += 4;
		return bytes.getFloat(position - 4);
	}

	function readFloats(count:Int):Array<Float> {
		return [for(_ in 0...count) readFloat()];
	}

	// They use the smallest type possible, -1 is none except in the ones of vertices
	function readIndex(size:Int, isVertex:Bool = false):Int {
		position += size;
		return switch(size) {
			case 1:
				var v = bytes.get(position - 1);
				isVertex || v < 0x80 ? v : v - 0x100;
			case 2:
				var v = bytes.getUInt16(position - 2);
				isVertex || v < 0x8000 ? v : v - 0x10000;
			default: bytes.getInt32(position - 4);
		}
	}

	function readText():String {
		var length = readInt(), end = position + length;
		var text:String;
		if(isUTF8) text = bytes.getString(position, length);
		else {
			var buffer = new StringBuf();
			while(position + 1 < end) {
				var char = bytes.getUInt16(position);
				position += 2;
				if(char >= 0xD800 && char < 0xDC00 && position + 1 < end) {
					char = ((char - 0xD800) << 10) + (bytes.getUInt16(position) - 0xDC00) + 0x10000;
					position += 2;
				}
				buffer.addChar(char);
			}
			text = buffer.toString();
		}
		position = end;
		return text;
	}

	inline function readShort():Int {
		position += 2;
		return bytes.getUInt16(position - 2);
	}

	// The names of PMD files
	function readName(length:Int):String {
		position += length;
		return FoxShiftJIS.read(bytes, position - length, length);
	}

	// ------------- Conversions -------------
	// Their Z goes to the other side

	function readPlace():Array<Float> {
		var v = readFloats(3);
		return [v[0] * SCALE, v[1] * SCALE, -v[2] * SCALE];
	}

	function readTurn():Array<Float> {
		var v = readFloats(3), x = -v[0] / 2, y = -v[1] / 2, z = v[2] / 2;
		var cx = Math.cos(x), sx = Math.sin(x), cy = Math.cos(y), sy = Math.sin(y), cz = Math.cos(z), sz = Math.sin(z);
		// Y * X * Z
		return [cy * sx * cz + sy * cx * sz, sy * cx * cz - cy * sx * sz, cy * cx * sz - sy * sx * cz, cy * cx * cz + sy * sx * sz];
	}

	static function flipLimits(low:Array<Float>, high:Array<Float>, axes:Array<Int>) {
		for(axis in axes) {
			var v = low[axis];
			low[axis] = -high[axis];
			high[axis] = -v;
		}
	}

	function addVertex(place:Array<Float>, normal:Array<Float>, uv:Array<Float>, bones:Array<Int>, amounts:Array<Float>, ?center:Array<Float>, ?offset:Array<Float>, mode:Int = 1) {
		if(mode != 1) hasSpheres = true;
		for(c in 0...3) {
			skinCenters.push(center == null ? 0 : center[c]);
			skinOffsets.push(offset == null ? 0 : offset[c]);
		}
		skinCenters.push(mode);
		for(v in place) positions.push(v);
		for(c in 0...3) normals.push(normal[c] * (c == 2 ? -1 : 1));
		for(v in uv) uvs.push(v);
		var total = 0.;
		for(i in 0...bones.length) if(bones[i] < 0) amounts[i] = 0;
		for(amount in amounts) total += amount;
		for(i in 0...4) {
			joints.push(i < bones.length && bones[i] > 0 ? bones[i] : 0);
			weights.push(i < bones.length && total > 0 ? amounts[i] / total : 0);
		}
	}

	// The end of both is the same
	function readBody(bone:Int):FoxMMDBodyData {
		var group = readByte(), mask = readShort(), shape = readByte(), size = [for(v in readFloats(3)) v * SCALE], place = readPlace(), rotation = readTurn(), values = readFloats(5);
		return {
			bone: bone, group: group, mask: mask, shape: shape, size: size, place: place, rotation: rotation,
			mass: values[0], linearDamping: values[1], angularDamping: values[2], restitution: values[3], friction: values[4], type: readByte()
		};
	}

	function readJoint(a:Int, b:Int, type:Int = 0):FoxMMDJointData {
		var place = readPlace(), rotation = readTurn();
		var low = [for(v in readFloats(3)) v * SCALE], high = [for(v in readFloats(3)) v * SCALE], lowAngles = readFloats(3), highAngles = readFloats(3);
		flipLimits(low, high, [2]);
		flipLimits(lowAngles, highAngles, [0, 1]);
		var springs = readFloats(6);
		if(type != 0) springs = [for(_ in springs) 0.];
		// shortcut: the other types of the version 2.1 only have their limits, use the ones of Bullet if their softness matters
		switch(type) {
			case 2: // A point
				low = [0., 0., 0.];
				high = [0., 0., 0.];
				lowAngles = [1., 1., 1.]; // Free if they're over the highest
				highAngles = [-1., -1., -1.];
			case 3: // A cone
				var spans = [for(c in 0...3) Math.max(Math.abs(lowAngles[c]), Math.abs(highAngles[c]))];
				low = [0., 0., 0.];
				high = [0., 0., 0.];
				lowAngles = [for(v in spans) -v];
				highAngles = spans;
			case 4: // A slider
				for(list in [low, high, lowAngles, highAngles]) list[1] = list[2] = 0;
			case 5: // A hinge, around its Z
				low = [0., 0., 0.];
				high = [0., 0., 0.];
				lowAngles = [0., 0., -highAngles[0]];
				highAngles = [0., 0., -lowAngles[0]];
			default:
		}
		return {a: a, b: b, place: place, rotation: rotation, limits: low.concat(high).concat(lowAngles).concat(highAngles), springs: springs};
	}

	// ------------- PMX -------------

	function readPMX() {
		position = 4;
		var version = readFloat();
		var settings = position + 1;
		position = settings + bytes.get(position);
		isUTF8 = bytes.get(settings) == 1;
		var extraUVs = bytes.get(settings + 1), vertexSize = bytes.get(settings + 2), textureSize = bytes.get(settings + 3);
		var materialSize = bytes.get(settings + 4), boneSize = bytes.get(settings + 5), morphSize = bytes.get(settings + 6), bodySize = bytes.get(settings + 7);
		var modelName = readText(), englishName = readText();
		var comment = readText(), englishComment = readText();
		names = [modelName, comment, englishName, englishComment];

		for(_ in 0...readInt()) {
			var place = readPlace(), normal = readFloats(3), uv = readFloats(2);
			position += extraUVs * 16;
			var type = readByte();
			var count = switch(type) {
				case 0: 1;
				case 1, 3: 2;
				default: 4;
			}
			var bones = [for(_ in 0...count) readIndex(boneSize)];
			var amounts = switch(count) {
				case 1: [1.];
				case 2:
					var weight = readFloat();
					[weight, 1 - weight];
				default: readFloats(4);
			}
			var center = type == 3 ? readPlace() : null, first = type == 3 ? readPlace() : null, second = type == 3 ? readPlace() : null;
			position += 4; // The size of its outline
			// Without two bones it works as always
			var isSphere = type == 3 && bones[0] >= 0 && bones[1] >= 0 && amounts[0] > 0 && amounts[1] > 0;
			addVertex(place, normal, uv, bones, amounts, center, isSphere ? [for(c in 0...3) first[c] - second[c]] : null, isSphere ? 0 : type == 4 ? 2 : 1);
		}
		indices = [for(_ in 0...readInt()) readIndex(vertexSize, true)];
		var textures = [for(_ in 0...readInt()) readText()];

		for(_ in 0...readInt()) {
			var name = readText(), english = readText(), values = readFloats(11), flags = readByte();
			values = values.concat(readFloats(5));
			var texture = readIndex(textureSize);
			position += textureSize + 1; // Its reflection
			if(readByte() == 0) position += textureSize; // The colors of its shadow
			else position++;
			readText();
			materials.push({name: name, english: english, values: values, isDoubleSided: flags & 1 != 0, hasEdge: flags & 16 != 0, texture: textures[texture], count: readInt()});
		}

		for(i in 0...readInt()) {
			var name = readText(), english = readText(), place = readPlace(), parent = readIndex(boneSize), level = readInt(), flags = readShort();
			position += flags & 1 != 0 ? boneSize : 12;
			var isGranted = flags & 0x300 != 0, grant = isGranted ? readIndex(boneSize) : -1, ratio = isGranted ? readFloat() : 0;
			if(flags & 0x400 != 0) position += 12;
			if(flags & 0x800 != 0) position += 24;
			if(flags & 0x2000 != 0) position += 4;
			if(flags & 0x20 != 0) {
				var target = readIndex(boneSize), loops = readInt(), limit = readFloat();
				data.iks.push({bone: i, target: target, loops: loops, limit: limit, links: [for(_ in 0...readInt()) {
					var bone = readIndex(boneSize), hasLimits = readByte() != 0, low = hasLimits ? readFloats(3) : null, high = hasLimits ? readFloats(3) : null;
					if(hasLimits) flipLimits(low, high, [0, 1]);
					{bone: bone, min: low, max: high};
				}]});
			}
			data.bones.push({
				name: name, english: english, place: place, offset: null, parent: parent, level: level, afterPhysics: flags & 0x1000 != 0,
				grant: grant, grantRatio: ratio, grantsRotation: flags & 0x100 != 0, grantsMove: flags & 0x200 != 0
			});
		}

		for(_ in 0...readInt()) {
			var name = readText(), english = readText();
			position++;
			var type = readByte(), vertices:IntMap<Array<Float>> = new IntMap();
			var morph:FoxMMDMorphData = {name: name, english: english, type: type, shape: -1, members: []};
			for(_ in 0...readInt()) switch(type) {
				case FoxMMDMorphType.GROUP, FoxMMDMorphType.FLIP:
					var index = readIndex(morphSize);
					morph.members.push({index: index, values: [readFloat()], isAdded: false});
				case FoxMMDMorphType.VERTEX:
					var index = readIndex(vertexSize, true);
					vertices.set(index, readPlace());
				case FoxMMDMorphType.BONE:
					var index = readIndex(boneSize), place = readPlace(), q = readFloats(4);
					morph.members.push({index: index, values: place.concat([-q[0], -q[1], q[2], q[3]]), isAdded: false});
				case FoxMMDMorphType.UV:
					var index = readIndex(vertexSize, true);
					vertices.set(index, readFloats(4).slice(0, 2));
				case FoxMMDMorphType.MATERIAL:
					var index = readIndex(materialSize), isAdded = readByte() == 1;
					morph.members.push({index: index, values: readFloats(20), isAdded: isAdded});
					position += 32; // The reflection and the shadow
				case FoxMMDMorphType.IMPULSE:
					var index = readIndex(bodySize), isLocal = readByte() == 1, move = readPlace(), turn = readFloats(3);
					morph.members.push({index: index, values: move.concat([-turn[0], -turn[1], turn[2]]), isAdded: isLocal});
				default: position += vertexSize + 16;
			}
			data.morphs.push(morph);
			offsets.push(vertices);
		}

		// What the editor shows
		for(_ in 0...readInt()) {
			readText();
			readText();
			position++;
			for(_ in 0...readInt()) {
				var size = readByte() == 0 ? boneSize : morphSize;
				position += size;
			}
		}

		for(_ in 0...readInt()) {
			readText();
			readText();
			var bone = readIndex(boneSize);
			data.bodies.push(readBody(bone));
		}
		for(_ in 0...readInt()) {
			readText();
			readText();
			var type = readByte(), a = readIndex(bodySize), b = readIndex(bodySize);
			data.joints.push(readJoint(a, b, type));
		}
		if(version < 2.05 || position >= bytes.length) return;
		for(_ in 0...readInt()) {
			readText();
			readText();
			var isRope = readByte(), material = readIndex(materialSize), group = readByte(), mask = readShort(), flags = readByte();
			var bending = readInt(), clusters = readInt(), settings = readFloats(2), aerodynamics = readInt();
			settings = settings.concat(readFloats(18));
			var iterations = [for(_ in 0...4) readInt()];
			settings = settings.concat(readFloats(3));
			var anchors = [for(_ in 0...readInt()) {
				var body = readIndex(bodySize), vertex = readIndex(vertexSize, true);
				position++; // If it's near
				{vertex: vertex, body: body};
			}];
			for(_ in 0...readInt()) anchors.unshift({vertex: readIndex(vertexSize, true), body: -1});
			data.softBodies.push({
				material: material, group: group, mask: mask, settings: settings,
				options: [isRope, flags & 1 != 0 ? bending : 0, flags & 2 != 0 ? clusters : 0, flags & 4, aerodynamics].concat(iterations), anchors: anchors,
				mesh: -1, positions: null, joints: null, weights: null, indices: null
			});
		}
	}

	// ------------- PMD -------------

	function readPMD() {
		position = 7;
		var modelName = readName(20);
		names = [modelName, readName(256), "", ""];

		for(_ in 0...readInt()) {
			var place = readPlace(), normal = readFloats(3), uv = readFloats(2), first = readShort(), second = readShort(), weight = readByte() / 100;
			position++; // If it has an outline
			addVertex(place, normal, uv, [first, second], [weight, 1 - weight]);
		}
		indices = [for(_ in 0...readInt()) readShort()];

		for(m in 0...readInt()) {
			var diffuse = readFloats(4), power = readFloat(), specular = readFloats(3), ambient = readFloats(3);
			position++; // The colors of its shadow
			var hasEdge = readByte() != 0, count = readInt();
			// It can have its reflection too
			var textures = readName(20).split("*").filter(t -> t != "" && !~/\.sp[ha]$/i.match(t));
			materials.push({
				name: 'Material $m', english: "", values: diffuse.concat(specular).concat([power]).concat(ambient).concat([0, 0, 0, 1, 1]),
				isDoubleSided: diffuse[3] < 1, hasEdge: hasEdge, texture: textures[0], count: count
			});
		}

		for(_ in 0...readShort()) {
			var name = readName(20), parent = readShort(), child = readShort(), type = readByte(), other = readShort(), place = readPlace();
			// The ones that follow others go after everything else
			var follows = type == 5 || (type == 9 && other != 0);
			data.bones.push({
				name: name, english: "", place: place, offset: null, parent: parent == 0xFFFF ? -1 : parent, level: follows ? 2 : 0, afterPhysics: false,
				grant: type == 5 ? other : follows ? child : -1, grantRatio: type == 9 ? other / 100 : 1, grantsRotation: follows, grantsMove: false
			});
		}
		for(_ in 0...readShort()) {
			var bone = readShort(), target = readShort(), count = readByte(), loops = readShort(), limit = readFloat() * 4;
			data.bones[bone].level = 1;
			data.iks.push({bone: bone, target: target, loops: loops, limit: limit, links: [for(_ in 0...count) {
				var link = readShort(), isKnee = data.bones[link].name.indexOf("ひざ") >= 0;
				{bone: link, min: isKnee ? [0.0087, 0, 0] : null, max: isKnee ? [Math.PI, 0, 0] : null};
			}]});
		}

		// The first one has the vertices that the others use
		var base:Array<Int> = [];
		for(_ in 0...readShort()) {
			var name = readName(20), count = readInt(), isBase = readByte() == 0, vertices:IntMap<Array<Float>> = new IntMap();
			for(_ in 0...count) {
				var index = readInt(), place = readPlace();
				if(isBase) base.push(index);
				else vertices.set(base[index], place);
			}
			if(isBase) continue;
			data.morphs.push({name: name, english: "", type: FoxMMDMorphType.VERTEX, shape: -1, members: []});
			offsets.push(vertices);
		}

		// What the editor shows
		var count = readByte();
		position += count * 2;
		var groups = readByte();
		position += groups * 50;
		count = readInt();
		position += count * 3;

		if(position >= bytes.length) return; // Older files end here
		if(readByte() == 1) {
			names[2] = readName(20);
			names[3] = readName(256);
			for(bone in data.bones) bone.english = readName(20);
			for(morph in data.morphs) morph.english = readName(20);
			position += groups * 50;
		}
		position += 1000; // The images of the shadows
		if(position >= bytes.length) return;

		for(_ in 0...readInt()) {
			position += 20;
			var bone = readShort(), body = readBody(bone == 0xFFFF ? -1 : bone);
			// They're from their bones
			var place = data.bones[body.bone == -1 ? 0 : body.bone].place;
			for(c in 0...3) body.place[c] += place[c];
			data.bodies.push(body);
		}
		for(_ in 0...readInt()) {
			position += 20;
			var a = readInt(), b = readInt();
			data.joints.push(readJoint(a, b));
		}
	}

	// ------------- Model -------------

	function build(name:String, extraShaderFlags:Array<String>):{>GLTFData, mmd:FoxMMD} {
		var builder = new FoxGLTFBuilder(), json = builder.json;
		json.extras = {name: names[0], englishName: names[2], comment: names[1], englishComment: names[3]};

		// Each material has its own vertices
		var toons:Array<Dynamic> = [], parts:Array<{places:IntMap<Int>, primitive:Dynamic}> = [], start = 0;
		var order = [];
		for(m => source in materials) {
			var values = new FoxMMDMaterialData(source.values), color = values.color(source.values);
			data.materials.push(values);
			var material = builder.addMaterial(source.name, color, source.texture == null ? null : builder.addTexture(source.texture));
			material.extras = {englishName: source.english};
			material.doubleSided = source.isDoubleSided;
			// They're drawn in the order of the file, any can have transparent parts
			material.alphaMode = "BLEND";
			material.alphaCutoff = 0.01;
			toons.push({
				shadeColorFactor: [for(c in 0...3) color[c] * 0.75], shadingToonyFactor: 0.9, shadingShiftFactor: 0,
				outlineWidthMode: source.hasEdge && source.values[14] > 0 && color[3] > 0.01 ? "worldCoordinates" : "none", outlineWidthFactor: source.values[15] * FoxMMDData.EDGE, outlineColorFactor: source.values.slice(11, 14)
			});

			var places:IntMap<Int> = new IntMap(), count = source.count;
			order = [];
			var output:Array<Int> = [];
			for(i in 0...count) {
				var t = i % 3; // The fronts are the other way
				var index = indices[start + i - t + [0, 2, 1][t]];
				if(!places.exists(index)) places.set(index, order.push(index) - 1);
				output.push(places.get(index));
			}
			start += count;
			if(count == 0) continue;
			values.mesh = parts.length;
			for(soft in data.softBodies) if(soft.material == m) {
				soft.mesh = parts.length;
				soft.positions = [for(v in order) for(c in 0...3) positions[v * 3 + c]];
				soft.joints = [for(v in order) for(c in 0...4) joints[v * 4 + c]];
				soft.weights = [for(v in order) for(c in 0...4) weights[v * 4 + c]];
				soft.indices = output;
				soft.anchors = [for(anchor in soft.anchors) if(places.exists(anchor.vertex)) {vertex: places.get(anchor.vertex), body: anchor.body}];
			}
			var primitive:Dynamic = {
				material: m, indices: builder.addIndices(output),
				attributes: {
					POSITION: builder.addFloats([for(v in order) for(c in 0...3) positions[v * 3 + c]], "VEC3"), NORMAL: builder.addFloats([for(v in order) for(c in 0...3) normals[v * 3 + c]], "VEC3"),
					TEXCOORD_0: builder.addFloats([for(v in order) for(c in 0...2) uvs[v * 2 + c]], "VEC2"),
					JOINTS_0: builder.addJoints([for(v in order) for(c in 0...4) joints[v * 4 + c]]), WEIGHTS_0: builder.addFloats([for(v in order) for(c in 0...4) weights[v * 4 + c]], "VEC4")
				},
				targets: ([]:Array<Dynamic>), count: order.length
			};
			if(hasSpheres) {
				primitive.attributes._SKIN_CENTER = builder.addFloats([for(v in order) for(c in 0...4) skinCenters[v * 4 + c]], "VEC4");
				primitive.attributes._SKIN_OFFSET = builder.addFloats([for(v in order) for(c in 0...3) skinOffsets[v * 3 + c]], "VEC3");
			}
			parts.push({places: places, primitive: primitive});
		}

		// ------------- Bones -------------
		// A parent can be after its children, so they're joined at the end
		var bones = data.bones;
		for(bone in bones) {
			if(bones[bone.parent] == null) bone.parent = -1;
			var parent = bones[bone.parent]?.place ?? [0., 0., 0.];
			bone.offset = [for(c in 0...3) bone.place[c] - parent[c]];
			(json.nodes:Array<Dynamic>).push({name: bone.name, extras: {englishName: bone.english}, translation: bone.offset});
		}
		for(i => bone in bones) {
			var parent:Dynamic = bone.parent < 0 ? json.scenes[0].nodes : (json.nodes[bone.parent].children ??= ([]:Array<Dynamic>));
			(parent:Array<Dynamic>).push(i);
		}

		// ------------- Shapes -------------
		var shapes:Array<{name:String, english:String, vertices:IntMap<Array<Float>>, uvs:IntMap<Array<Float>>}> = [];
		for(m => morph in data.morphs) {
			var vertices:IntMap<Array<Float>> = new IntMap(), textures:IntMap<Array<Float>> = new IntMap(), isUsed = false;
			function add(index:Int, weight:Float) {
				var type = data.morphs[index]?.type;
				if(type != FoxMMDMorphType.VERTEX && type != FoxMMDMorphType.UV) return;
				var output = type == FoxMMDMorphType.UV ? textures : vertices;
				for(vertex => offset in offsets[index]) {
					var total = output.get(vertex);
					output.set(vertex, [for(c in 0...offset.length) (total == null ? 0 : total[c]) + offset[c] * weight]);
					isUsed = true;
				}
			}
			add(m, 1);
			// Groups are here too so they can be used without a FoxMMD
			if(morph.type == FoxMMDMorphType.GROUP) for(member in morph.members) add(member.index, member.values[0]);
			if(!isUsed) continue;
			var shape = shapes.push({name: morph.name, english: morph.english, vertices: vertices, uvs: textures}) - 1;
			if(morph.type != FoxMMDMorphType.GROUP) morph.shape = shape;
		}
		for(part in parts) for(shape in shapes) {
			var target:Dynamic = {};
			function add(attribute:String, offsets:IntMap<Array<Float>>, size:Int) {
				var values:Array<Float> = null;
				for(vertex => offset in offsets) {
					var place = part.places.get(vertex);
					if(place == null) continue;
					values ??= [for(_ in 0...(part.primitive.count:Int) * size) 0.];
					for(c in 0...size) values[place * size + c] = offset[c];
				}
				if(values != null) Reflect.setField(target, attribute, builder.addFloats(values, 'VEC$size'));
			}
			add("POSITION", shape.vertices, 3);
			add("TEXCOORD_0", shape.uvs, 2);
			(part.primitive.targets:Array<Dynamic>).push(target);
		}

		var modelName = names[0];
		var mesh = builder.addMesh(modelName, [for(part in parts) part.primitive], [for(shape in shapes) shape.name]);
		json.meshes[mesh].extras.englishNames = [for(shape in shapes) shape.english];
		var node:Dynamic = {name: modelName == "" ? "Model" : modelName, mesh: mesh};
		if(bones.length > 0) node.skin = builder.addSkin([for(i in 0...bones.length) i], [for(bone in bones) for(v in [1., 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -bone.place[0], -bone.place[1], -bone.place[2], 1]) v]);
		var nodeIndex = builder.addNode(node);

		var skinFlags = hasSpheres ? ["SPHERICAL_SKINNING"] : [];
		var output:{>GLTFData, mmd:FoxMMD} = cast builder.build(name, skinFlags.concat(extraShaderFlags ?? []), "foxlite/mtoon");
		for(i => material in (json.materials:Array<Dynamic>)) output.materials.get(material.name).renderPriority = i * 2;
		@:privateAccess FoxVRMLoader.addToons(output, toons, skinFlags);

		var model:FoxModel = cast output.nodes.get(nodeIndex);
		FoxCache.skins().remove(name); // Each one moves by itself
		if(bones.length > 0) output.mmd = model.skin.mmd = new FoxMMD(data, output.scenes[0], model);
		return output;
	}
}
