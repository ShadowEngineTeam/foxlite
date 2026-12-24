package foxlite.loaders;

import foxlite.loaders.FoxGLTFLoader.GLTFData;
import haxe.ds.IntMap;
import haxe.io.Bytes;
import haxe.io.Path;
import lime.utils.Assets;

/**
	Loads `.pmx` models of MikuMikuDance: the model, bones, shape keys and toon materials, in meters and facing +Z.

	Bones and shapes keep their original names, usually in Japanese. The names in English are in the `extras` of `data.gltf`.
**/
class FoxPMXLoader {

	static inline final SCALE = 0.08; // The meters of a unit

	final bytes:Bytes;
	var position = 0;
	var isUTF8 = false;

	function new(bytes:Bytes) {
		this.bytes = bytes;
	}

	public static function load(name:String, ?extraShaderFlags:Array<String>):GLTFData {
		var path = FoxLoaderUtil.filePath(name);
		var bytes:Bytes = Assets.exists(path) ? Assets.getBytes(path) : null;
		if(bytes == null || bytes.length < 9) {
			FoxLog.warning('FoxPMXLoader', 'Could not load "$name" (${bytes == null ? "Not found" : "Load error"}.)');
			return null;
		}
		if(bytes.getString(0, 4) != "PMX ") {
			FoxLog.warning('FoxPMXLoader', '"$name" is not a PMX file. Older PMD files can be saved as PMX with PMXEditor');
			return null;
		}
		try return new FoxPMXLoader(bytes).read(name, extraShaderFlags) catch(e) FoxLog.warning('FoxPMXLoader', 'Could not load "$name", it is broken or incomplete ($e)');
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

	function read(name:String, extraShaderFlags:Array<String>):GLTFData {
		position = 8; // The version doesn't change what we read
		var settings = position + 1;
		position = settings + bytes.get(position);
		isUTF8 = bytes.get(settings) == 1;
		var extraUVs = bytes.get(settings + 1), vertexSize = bytes.get(settings + 2), textureSize = bytes.get(settings + 3);
		var materialSize = bytes.get(settings + 4), boneSize = bytes.get(settings + 5), morphSize = bytes.get(settings + 6), bodySize = bytes.get(settings + 7);

		var builder = new FoxGLTFBuilder(), json = builder.json;
		var modelName = readText(), englishName = readText(), comment = readText(), englishComment = readText();
		json.extras = {name: modelName, englishName: englishName, comment: comment, englishComment: englishComment};

		// ------------- Vertices -------------
		var vertexCount = readInt();
		var positions:Array<Float> = [], normals:Array<Float> = [], uvs:Array<Float> = [], joints:Array<Int> = [], weights:Array<Float> = [];
		for(_ in 0...vertexCount) {
			for(c in 0...3) positions.push(readFloat() * (c == 2 ? -SCALE : SCALE));
			for(c in 0...3) normals.push(readFloat() * (c == 2 ? -1 : 1));
			uvs.push(readFloat());
			uvs.push(readFloat());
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
			if(type == 3) position += 36; // shortcut: spherical deformation works like the normal one, joints lose some volume
			var total = 0.;
			for(i in 0...count) if(bones[i] < 0) amounts[i] = 0;
			for(amount in amounts) total += amount;
			for(i in 0...4) {
				joints.push(i < count && bones[i] > 0 ? bones[i] : 0);
				weights.push(i < count && total > 0 ? amounts[i] / total : 0);
			}
			position += 4; // The size of its outline
		}

		var indices = [for(_ in 0...readInt()) readIndex(vertexSize, true)];
		var textures = [for(_ in 0...readInt()) readText()];

		// ------------- Materials -------------
		// Each one has its own vertices
		var toons:Array<Dynamic> = [], parts:Array<{places:IntMap<Int>, primitive:Dynamic}> = [], start = 0;
		var order = [];
		for(m in 0...readInt()) {
			var materialName = readText(), english = readText();
			var diffuse = readFloats(4), specular = readFloats(4), ambient = readFloats(3), flags = readByte();
			var edgeColor = readFloats(4), edgeSize = readFloat();
			var texture = readIndex(textureSize);
			position += textureSize + 1; // Its reflection
			if(readByte() == 0) position += textureSize; // The colors of its shadow
			else position++;
			readText();
			var count = readInt();

			var color = [for(c in 0...3) Math.min(diffuse[c] * 0.6 + ambient[c], 1)];
			var material = builder.addMaterial(materialName, color.concat([diffuse[3]]), texture < 0 || texture >= textures.length ? null : builder.addTexture(textures[texture]));
			material.extras = {englishName: english};
			material.doubleSided = flags & 1 != 0;
			// They're drawn in the order of the file, any can have transparent parts
			material.alphaMode = "BLEND";
			material.alphaCutoff = 0.01;
			toons.push({
				shadeColorFactor: [for(c in 0...3) color[c] * 0.75], shadingToonyFactor: 0.9, shadingShiftFactor: 0,
				outlineWidthMode: flags & 16 != 0 && edgeColor[3] > 0 ? "worldCoordinates" : "none", outlineWidthFactor: edgeSize * 0.0015, outlineColorFactor: edgeColor.slice(0, 3)
			});

			var places:IntMap<Int> = new IntMap();
			order = [];
			var output = [];
			for(i in 0...count) {
				var t = i % 3; // The fronts are the other way
				var index = indices[start + i - t + [0, 2, 1][t]];
				if(!places.exists(index)) places.set(index, order.push(index) - 1);
				output.push(places.get(index));
			}
			start += count;
			if(count == 0) continue;
			parts.push({places: places, primitive: {
				material: m, indices: builder.addIndices(output),
				attributes: {
					POSITION: builder.addFloats([for(v in order) for(c in 0...3) positions[v * 3 + c]], "VEC3"), NORMAL: builder.addFloats([for(v in order) for(c in 0...3) normals[v * 3 + c]], "VEC3"),
					TEXCOORD_0: builder.addFloats([for(v in order) for(c in 0...2) uvs[v * 2 + c]], "VEC2"),
					JOINTS_0: builder.addJoints([for(v in order) for(c in 0...4) joints[v * 4 + c]]), WEIGHTS_0: builder.addFloats([for(v in order) for(c in 0...4) weights[v * 4 + c]], "VEC4")
				},
				targets: ([]:Array<Dynamic>), count: order.length
			}});
		}

		// ------------- Bones -------------
		var bones = [for(_ in 0...readInt()) {
			var boneName = readText(), english = readText();
			var place = readFloats(3), parent = readIndex(boneSize);
			position += 4;
			position += 2;
			var flags = bytes.getUInt16(position - 2);
			position += flags & 1 != 0 ? boneSize : 12;
			if(flags & 0x300 != 0) position += boneSize + 4;
			if(flags & 0x400 != 0) position += 12;
			if(flags & 0x800 != 0) position += 24;
			if(flags & 0x2000 != 0) position += 4;
			if(flags & 0x20 != 0) {
				position += boneSize + 8;
				for(_ in 0...readInt()) {
					position += boneSize;
					if(readByte() != 0) position += 24;
				}
			}
			{name: boneName, english: english, place: [place[0] * SCALE, place[1] * SCALE, -place[2] * SCALE], parent: parent};
		}];
		// A parent can be after its children, so they're joined at the end
		for(bone in bones) {
			var parent = bones[bone.parent]?.place ?? [0., 0., 0.];
			(json.nodes:Array<Dynamic>).push({name: bone.name, extras: {englishName: bone.english}, translation: [for(c in 0...3) bone.place[c] - parent[c]]});
		}
		for(i => bone in bones) {
			var parent:Dynamic = bone.parent < 0 ? json.scenes[0].nodes : (json.nodes[bone.parent].children ??= ([]:Array<Dynamic>));
			(parent:Array<Dynamic>).push(i);
		}

		// ------------- Shapes -------------
		var morphs = [for(_ in 0...readInt()) {
			var morphName = readText(), english = readText();
			position++;
			var type = readByte(), vertices:IntMap<Array<Float>> = new IntMap(), members = [];
			for(_ in 0...readInt()) switch(type) {
				case 0: members.push({index: readIndex(morphSize), weight: readFloat()});
				case 1:
					var index = readIndex(vertexSize, true), offset = readFloats(3);
					vertices.set(index, [offset[0] * SCALE, offset[1] * SCALE, -offset[2] * SCALE]);
				case 2: position += boneSize + 28;
				case 8: position += materialSize + 113;
				case 9: position += morphSize + 4;
				case 10: position += bodySize + 25;
				default: position += vertexSize + 16;
			}
			{name: morphName, english: english, vertices: vertices, members: members};
		}];
		// shortcut: only the ones that move vertices or join others that do, the ones of bones, materials and textures are ignored
		var shapes = [];
		for(morph in morphs) {
			for(member in morph.members) if(morphs[member.index] != null) for(vertex => offset in morphs[member.index].vertices) {
				var total = morph.vertices.get(vertex) ?? [0., 0., 0.];
				morph.vertices.set(vertex, [for(c in 0...3) total[c] + offset[c] * member.weight]);
			}
			if(morph.vertices.iterator().hasNext()) shapes.push(morph);
		}
		for(part in parts) for(shape in shapes) {
			var offsets:Array<Float> = null;
			for(vertex => offset in shape.vertices) {
				var place = part.places.get(vertex);
				if(place == null) continue;
				offsets ??= [for(_ in 0...(part.primitive.count:Int) * 3) 0.];
				for(c in 0...3) offsets[place * 3 + c] = offset[c];
			}
			(part.primitive.targets:Array<Dynamic>).push(offsets == null ? {} : {POSITION: builder.addFloats(offsets, "VEC3")});
		}

		var mesh = builder.addMesh(modelName, [for(part in parts) part.primitive], [for(shape in shapes) shape.name]);
		json.meshes[mesh].extras.englishNames = [for(shape in shapes) shape.english];
		var node:Dynamic = {name: modelName == "" ? "Model" : modelName, mesh: mesh};
		if(bones.length > 0) node.skin = builder.addSkin([for(i in 0...bones.length) i], [for(bone in bones) for(v in [1., 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, -bone.place[0], -bone.place[1], -bone.place[2], 1]) v]);
		builder.addNode(node);

		var data = builder.build(name, extraShaderFlags, "foxlite/mtoon");
		for(i => material in (json.materials:Array<Dynamic>)) data.materials.get(material.name).renderPriority = i * 2;
		@:privateAccess FoxVRMLoader.addToons(data, toons);
		return data;
	}
}
