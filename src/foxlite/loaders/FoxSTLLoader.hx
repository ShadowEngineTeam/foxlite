package foxlite.loaders;

import foxlite.loaders.FoxGLTFLoader.GLTFData;
import haxe.io.Bytes;
import haxe.io.Path;
import lime.utils.Assets;

/**
	Loads `.stl` files, with the colors that some programs add to the binary ones.

	They don't say what their units are, or where up is (usually millimeters and +Z). Move `data.scenes[0]` if it needs to be different.
**/
class FoxSTLLoader {

	public static function load(name:String, ?extraShaderFlags:Array<String>, ?customShaderPath:String):GLTFData {
		var path = FoxLoaderUtil.filePath(name);
		var bytes:Bytes = Assets.exists(path) ? Assets.getBytes(path) : null;
		if(bytes == null) {
			FoxLog.warning('FoxSTLLoader', 'Could not load "$name" (Not found.)');
			return null;
		}
		var vertices:Array<Float> = [], colors:Array<Float> = [];
		// Binary ones can start with "solid" too
		if(bytes.length >= 84 && bytes.length >= 84 + bytes.getInt32(80) * 50 && bytes.getInt32(80) >= 0 && !isText(bytes)) readBinary(bytes, vertices, colors);
		else {
			var number = new EReg("vertex\\s+(\\S+)\\s+(\\S+)\\s+(\\S+)", "i"), text = bytes.toString(), position = 0;
			while(number.matchSub(text, position)) {
				for(i in 1...4) vertices.push(Std.parseFloat(number.matched(i)));
				var place = number.matchedPos();
				position = place.pos + place.len;
			}
		}
		if(vertices.length == 0 || vertices.length % 9 != 0) {
			FoxLog.warning('FoxSTLLoader', 'Could not load "$name" (It has no triangles or they are incomplete.)');
			return null;
		}

		var builder = new FoxGLTFBuilder(), count = Std.int(vertices.length / 3);
		var normals = @:privateAccess FoxAWDLoader.computeNormals(vertices, [for(i in 0...count) i]);
		var attributes:Dynamic = {POSITION: builder.addFloats(vertices, "VEC3"), NORMAL: builder.addFloats(normals, "VEC3")};
		if(colors.length > 0) attributes.COLOR_0 = builder.addFloats(colors, "VEC4");
		builder.addMaterial("Material", [1, 1, 1, 1]);
		var file = Path.withoutDirectory(Path.withoutExtension(name));
		builder.addNode({name: file, mesh: builder.addMesh(file, [{attributes: attributes, material: 0}])});
		return builder.build(name, extraShaderFlags, customShaderPath);
	}

	static function isText(bytes:Bytes):Bool {
		if(bytes.getString(0, 5).toLowerCase() != "solid") return false;
		for(i in 0...Std.int(Math.min(bytes.length, 500))) if(bytes.get(i) == 0 || bytes.get(i) > 0x7F) return false;
		return true;
	}

	static function readBinary(bytes:Bytes, vertices:Array<Float>, colors:Array<Float>) {
		// Materialise Magics has a color for all, and in each triangle a bit that says if it uses it
		var base:Array<Float> = null;
		for(i in 0...70) if(bytes.get(i) == "C".code && bytes.getString(i, 6) == "COLOR=") base = [for(c in 0...4) bytes.get(i + 6 + c) / 255];
		var isColored = base != null, count = bytes.getInt32(80);
		for(t in 0...count) if(bytes.getUInt16(84 + t * 50 + 48) & 0x8000 != 0) isColored = true;
		for(t in 0...count) {
			var place = 84 + t * 50;
			for(i in 0...9) vertices.push(bytes.getFloat(place + 12 + i * 4));
			if(!isColored) continue;
			var value = bytes.getUInt16(place + 48);
			var hasColor = (value & 0x8000 != 0) != (base != null);
			var color = [for(c in 0...3) ((value >> (c * 5)) & 31) / 31];
			if(base == null) color.reverse(); // Other programs have blue first
			color = hasColor ? color.concat([1.]) : base ?? [1., 1., 1., 1.];
			for(_ in 0...3) for(c in color) colors.push(c);
		}
	}
}
