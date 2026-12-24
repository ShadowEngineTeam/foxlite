package foxlite.loaders;

import foxlite.loaders.FoxGLTFLoader.GLTFData;
import haxe.ds.StringMap;
import haxe.io.Bytes;
import haxe.io.Path;
import lime.utils.Assets;

private typedef PLYElement = {name:String, count:Int, properties:Array<{name:String, type:String, countType:String}>};

/**
	Loads `.ply` files, text and binary: the model, with its colors, texture and normals.

	They need faces, files with only points aren't supported.
**/
class FoxPLYLoader {

	public static function load(name:String, ?extraShaderFlags:Array<String>, ?customShaderPath:String):GLTFData {
		function fail(reason:String):GLTFData {
			FoxLog.warning('FoxPLYLoader', 'Could not load "$name" ($reason.)');
			return null;
		}
		var path = FoxLoaderUtil.filePath(name);
		var bytes:Bytes = Assets.exists(path) ? Assets.getBytes(path) : null;
		if(bytes == null) return fail("Not found");

		// ------------- Header -------------
		var position = 0;
		function readLine():String {
			var start = position;
			while(position < bytes.length && bytes.get(position) != "\n".code) position++;
			position++;
			return StringTools.trim(bytes.getString(start, position - 1 - start));
		}
		if(readLine() != "ply") return fail("It is not a PLY file");
		var elements:Array<PLYElement> = [], format = "", texture:String = null;
		while(true) {
			if(position >= bytes.length) return fail("Its header is incomplete");
			var line = readLine(), words = new EReg("\\s+", "g").split(line);
			switch(words[0]) {
				case "format": format = words[1];
				case "comment": if(words[1] == "TextureFile") texture = line.substr(line.indexOf("TextureFile") + 12);
				case "element": elements.push({name: words[1], count: Std.parseInt(words[2]), properties: []});
				case "property": elements[elements.length - 1].properties.push(words[1] == "list" ? {name: words[4], type: words[3], countType: words[2]} : {name: words[2], type: words[1], countType: null});
				case "end_header": break;
			}
		}

		// ------------- Values -------------
		var isText = format == "ascii", isBig = format == "binary_big_endian";
		function readValue(type:String):Float {
			if(isText) {
				while(position < bytes.length && bytes.get(position) <= 32) position++;
				var start = position;
				while(position < bytes.length && bytes.get(position) > 32) position++;
				return Std.parseFloat(bytes.getString(start, position - start));
			}
			var size = switch(type) {
				case "char", "int8", "uchar", "uint8": 1;
				case "short", "int16", "ushort", "uint16": 2;
				case "double", "float64": 8;
				default: 4;
			}
			var low = 0, high = 0;
			for(i in 0...size) {
				var byte = bytes.get(position + (isBig ? size - 1 - i : i));
				if(i < 4) low |= byte << (i * 8);
				else high |= byte << ((i - 4) * 8);
			}
			position += size;
			return switch(type) {
				case "char", "int8": (low << 24) >> 24;
				case "short", "int16": (low << 16) >> 16;
				case "uint", "uint32": low < 0 ? low + 4294967296. : low;
				case "float", "float32": haxe.io.FPHelper.i32ToFloat(low);
				case "double", "float64": haxe.io.FPHelper.i64ToDouble(low, high);
				default: low;
			}
		}

		var columns:Map<String, Array<Float>> = new StringMap(), types:Map<String, String> = new StringMap(), vertexCount = 0;
		var faces:Array<Map<String, Array<Float>>> = [];
		for(element in elements) {
			if(element.name == "vertex") {
				vertexCount = element.count;
				for(p in element.properties) {
					columns.set(p.name, []);
					types.set(p.name, p.type);
				}
			}
			for(_ in 0...element.count) {
				if(position >= bytes.length) return fail("It is incomplete");
				var face:Map<String, Array<Float>> = element.name == "face" ? new StringMap() : null;
				for(p in element.properties) {
					var values = [for(_ in 0...(p.countType == null ? 1 : Std.int(readValue(p.countType)))) readValue(p.type)];
					if(face != null) {
						face.set(p.name, values);
						types.set('face ${p.name}', p.type);
					}
					else if(element.name == "vertex") columns.get(p.name).push(values[0]);
				}
				if(face != null) faces.push(face);
			}
		}
		if(vertexCount == 0 || faces.length == 0 || !columns.exists("x")) return fail("It has no faces");

		// ------------- Model -------------
		function find(options:Array<Array<String>>):Array<String> {
			return Lambda.find(options, names -> !Lambda.exists(names, n -> !columns.exists(n)));
		}
		inline function toColor(value:Float, type:String):Float {
			return type == "float" || type == "float32" || type == "double" ? value : value / (type == "ushort" || type == "uint16" ? 65535 : 255);
		}
		var normalNames = find([["nx", "ny", "nz"]]), uvNames = find([["s", "t"], ["u", "v"], ["texture_u", "texture_v"]]);
		var colorNames = find([["red", "green", "blue"], ["diffuse_red", "diffuse_green", "diffuse_blue"], ["r", "g", "b"]]);
		var alpha = columns.get("alpha");
		var isColored = faces[0].exists("red") && colorNames == null, isMapped = texture != null && faces[0].exists("texcoord");
		// Without them all the vertices can be shared
		var isSeparate = isColored || isMapped;

		var sources:Array<Int> = isSeparate ? [] : [for(i in 0...vertexCount) i];
		var indices:Array<Int> = [], uvs:Array<Float> = [], colors:Array<Float> = [];
		for(face in faces) {
			var corners = [for(v in face.get("vertex_indices") ?? face.get("vertex_index") ?? []) Std.int(v)];
			if(Lambda.exists(corners, v -> v < 0 || v >= vertexCount)) return fail("A face uses a vertex that does not exist");
			var triangles = FoxGLTFBuilder.triangulate([for(v in corners) for(n in ["x", "y", "z"]) columns.get(n)[v]]);
			if(!isSeparate) {
				for(t in triangles) indices.push(corners[t]);
				continue;
			}
			var uv = face.get("texcoord"), color = isColored ? [for(n in ["red", "green", "blue"]) toColor(face.get(n)[0], types.get('face $n'))] : null;
			for(t in triangles) {
				indices.push(sources.push(corners[t]) - 1);
				if(isMapped) {
					uvs.push(uv[t * 2] ?? 0);
					uvs.push(1 - (uv[t * 2 + 1] ?? 0));
				}
				if(isColored) for(c in color.concat([1.])) colors.push(c);
			}
		}
		if(uvNames != null && !isMapped) uvs = [for(v in sources) for(i => n in uvNames) i == 0 ? columns.get(n)[v] : 1 - columns.get(n)[v]];
		if(colorNames != null) for(v in sources) {
			for(n in colorNames) colors.push(toColor(columns.get(n)[v], types.get(n)));
			colors.push(alpha == null ? 1 : toColor(alpha[v], types.get("alpha")));
		}

		var builder = new FoxGLTFBuilder();
		var vertices = [for(n in 0...vertexCount) for(c in ["x", "y", "z"]) columns.get(c)[n]];
		var normals = normalNames != null ? [for(v in 0...vertexCount) for(n in normalNames) columns.get(n)[v]] :
			@:privateAccess FoxAWDLoader.computeNormals(vertices, [for(i in indices) sources[i]]);
		var attributes:Dynamic = {
			POSITION: builder.addFloats([for(v in sources) for(c in 0...3) vertices[v * 3 + c]], "VEC3"),
			NORMAL: builder.addFloats([for(v in sources) for(c in 0...3) normals[v * 3 + c]], "VEC3")
		};
		if(uvs.length > 0) attributes.TEXCOORD_0 = builder.addFloats(uvs, "VEC2");
		if(colors.length > 0) attributes.COLOR_0 = builder.addFloats(colors, "VEC4");
		builder.addMaterial("Material", [1, 1, 1, 1], texture == null || uvs.length == 0 ? null : builder.addTexture(texture));
		var file = Path.withoutDirectory(Path.withoutExtension(name));
		builder.addNode({name: file, mesh: builder.addMesh(file, [{attributes: attributes, indices: builder.addIndices(indices), material: 0}])});
		return builder.build(name, extraShaderFlags, customShaderPath);
	}
}
