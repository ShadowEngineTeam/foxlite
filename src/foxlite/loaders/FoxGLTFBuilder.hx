package foxlite.loaders;

import foxlite.loaders.FoxGLTFLoader.AccessorComponentType;
import foxlite.loaders.FoxGLTFLoader.GLTFData;
import haxe.ds.StringMap;
import haxe.io.Bytes;
import haxe.io.Path;
import openfl.geom.Matrix3D;
import openfl.utils.ByteArray;

/**
	Makes a glTF in memory, so the loaders of other formats only have to read their files
**/
class FoxGLTFBuilder {

	public final json:Dynamic = {
		asset: {version: "2.0"}, scene: 0, scenes: ([{nodes: []}]:Array<Dynamic>), nodes: ([]:Array<Dynamic>), meshes: ([]:Array<Dynamic>), materials: ([]:Array<Dynamic>),
		accessors: ([]:Array<Dynamic>), bufferViews: ([]:Array<Dynamic>), images: ([]:Array<Dynamic>), textures: ([]:Array<Dynamic>)
	};

	final buffers:Array<ByteArray> = [];
	final textures:Map<String, Int> = new StringMap();

	public function new() {}

	static function push(array:Array<Dynamic>, value:Dynamic):Int {
		return array.push(value) - 1;
	}

	function addAccessor(bytes:Bytes, componentType:Int, count:Int, type:String):Dynamic {
		buffers.push(ByteArray.fromBytes(bytes));
		var accessor = {bufferView: push(json.bufferViews, {buffer: buffers.length - 1, byteOffset: 0, byteLength: bytes.length}), componentType: componentType, count: count, type: type};
		push(json.accessors, accessor);
		return accessor;
	}

	/**
		@param type `SCALAR`, `VEC2`, `VEC3`, `VEC4` or `MAT4`
		@returns The index of the accessor
	**/
	public function addFloats(values:Array<Float>, type:String):Int {
		var components = @:privateAccess FoxGLTFLoader.getComponents(type);
		var bytes = Bytes.alloc(values.length * 4);
		for(i => v in values) bytes.setFloat(i * 4, v);
		var accessor = addAccessor(bytes, AccessorComponentType.FLOAT, Std.int(values.length / components), type);
		if(components <= 3 && values.length > 0) {
			var min = values.slice(0, components), max = min.copy();
			for(i => v in values) {
				var c = i % components;
				if(v < min[c]) min[c] = v;
				if(v > max[c]) max[c] = v;
			}
			accessor.min = min;
			accessor.max = max;
		}
		return (json.accessors:Array<Dynamic>).length - 1;
	}

	public function addIndices(values:Array<Int>):Int {
		var bytes = Bytes.alloc(values.length * 4);
		for(i => v in values) bytes.setInt32(i * 4, v);
		addAccessor(bytes, AccessorComponentType.UNSIGNED_INT, values.length, "SCALAR");
		return (json.accessors:Array<Dynamic>).length - 1;
	}

	/**
		@param values 4 bones for each vertex
	**/
	public function addJoints(values:Array<Int>):Int {
		var bytes = Bytes.alloc(values.length * 2);
		for(i => v in values) bytes.setUInt16(i * 2, v);
		addAccessor(bytes, AccessorComponentType.UNSIGNED_SHORT, Std.int(values.length / 4), "VEC4");
		return (json.accessors:Array<Dynamic>).length - 1;
	}

	/**
		@param parent The index of another node, or -1
	**/
	public function addNode(node:Dynamic, parent:Int = -1):Int {
		var index = push(json.nodes, node);
		if(parent == -1) push(json.scenes[0].nodes, index);
		else {
			json.nodes[parent].children ??= ([]:Array<Dynamic>);
			push(json.nodes[parent].children, index);
		}
		return index;
	}

	public function addMesh(name:String, primitives:Array<Dynamic>, ?shapes:Array<String>):Int {
		return push(json.meshes, {name: name, primitives: primitives, extras: shapes == null ? null : {targetNames: shapes}});
	}

	/**
		@param path From the folder of the model
	**/
	public function addTexture(path:String):Dynamic {
		path = StringTools.replace(StringTools.trim(path), "\\", "/");
		if(!textures.exists(path)) {
			var parts = path.split("/").map(p -> StringTools.urlEncode(p));
			textures.set(path, push(json.textures, {source: push(json.images, {name: path, uri: parts.join("/")})}));
		}
		return {index: textures.get(path)};
	}

	public function addMaterial(name:String, color:Array<Float>, ?texture:Dynamic):Dynamic {
		var material:Dynamic = {name: name, pbrMetallicRoughness: {baseColorFactor: color, baseColorTexture: texture, metallicFactor: 0, roughnessFactor: 1}};
		if(color[3] < 1) material.alphaMode = "BLEND";
		push(json.materials, material);
		return material;
	}

	public function addSkin(joints:Array<Int>, inverseBinds:Array<Float>):Int {
		json.skins ??= ([]:Array<Dynamic>);
		return push(json.skins, {joints: joints, inverseBindMatrices: addFloats(inverseBinds, "MAT4")});
	}

	/**
		@param path `translation`, `rotation`, `scale` or `weights`
	**/
	public function addTrack(animation:String, node:Int, path:String, times:Array<Float>, values:Array<Float>) {
		json.animations ??= ([]:Array<Dynamic>);
		var item:Dynamic = Lambda.find((json.animations:Array<Dynamic>), a -> a.name == animation);
		if(item == null) push(json.animations, item = {name: animation, channels: ([]:Array<Dynamic>), samplers: ([]:Array<Dynamic>)});
		var type = path == "weights" ? "SCALAR" : path == "rotation" ? "VEC4" : "VEC3";
		push(item.channels, {sampler: push(item.samplers, {input: addFloats(times, "SCALAR"), output: addFloats(values, type)}), target: {node: node, path: path}});
	}

	public function build(name:String, ?extraShaderFlags:Array<String>, ?customShaderPath:String):GLTFData {
		FoxLoaderUtil.findImages(json, Path.directory(name));
		var data = FoxGLTFLoader._processData(name, json, buffers, extraShaderFlags, customShaderPath);
		for(buffer in buffers) buffer.clear();
		return data;
	}

	/**
		Splits a polygon of any shape in triangles

		@param points 3 values for each one
		@returns The index of the 3 points of each triangle
	**/
	public static function triangulate(points:Array<Float>):Array<Int> {
		var count = Std.int(points.length / 3);
		if(count < 3) return [];
		if(count == 3) return [0, 1, 2];

		// Looks at it from the front
		var normal = [0., 0., 0.];
		for(i in 0...count) {
			var j = (i + 1) % count;
			for(c in 0...3) {
				var u = (c + 1) % 3, v = (c + 2) % 3;
				normal[c] += (points[i * 3 + u] - points[j * 3 + u]) * (points[i * 3 + v] + points[j * 3 + v]);
			}
		}
		var axis = 0;
		for(c in 1...3) if(Math.abs(normal[c]) > Math.abs(normal[axis])) axis = c;
		var u = (axis + 1) % 3, v = (axis + 2) % 3, side = normal[axis] < 0 ? -1 : 1;
		inline function area(a:Int, b:Int, c:Int):Float {
			return side * ((points[b * 3 + u] - points[a * 3 + u]) * (points[c * 3 + v] - points[a * 3 + v]) - (points[b * 3 + v] - points[a * 3 + v]) * (points[c * 3 + u] - points[a * 3 + u]));
		}

		var left = [for(i in 0...count) i], output:Array<Int> = [];
		while(left.length > 3) {
			var ear = 0;
			for(i in 0...left.length) {
				var a = left[(i + left.length - 1) % left.length], b = left[i], c = left[(i + 1) % left.length];
				if(area(a, b, c) <= 0) continue;
				if(Lambda.exists(left, p -> p != a && p != b && p != c && area(a, b, p) >= 0 && area(b, c, p) >= 0 && area(c, a, p) >= 0)) continue;
				ear = i;
				break;
			}
			for(i in [left.length - 1, 0, 1]) output.push(left[(ear + i) % left.length]);
			left.splice(ear, 1);
		}
		return output.concat(left);
	}
}
