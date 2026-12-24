package foxlite.loaders;

#if (cpp && !macro)
import cpp.ConstCharStar;
import cpp.Pointer;
import cpp.RawConstPointer;
import cpp.RawPointer;
import cpp.UInt8;
import foxlite.loaders.FoxGLTFLoader.GLTFData;
import haxe.io.Bytes;
import haxe.io.Path;
import lime.utils.Assets;

/**
	Loads `.fbx` files with [ufbx](https://github.com/ufbx/ufbx), only for native targets.

	They have the same data as glTF ones: models, skeletons, shape keys, animations and lights, in meters.
**/
class FoxFBXLoader {

	public static function load(name:String, ?extraShaderFlags:Array<String>, ?customShaderPath:String):GLTFData {
		var path = FoxLoaderUtil.filePath(name);
		var bytes:Bytes = Assets.exists(path) ? Assets.getBytes(path) : null;
		if(bytes == null) {
			FoxLog.warning('FoxFBXLoader', 'Could not load "$name" (Not found.)');
			return null;
		}
		var size = FoxFBX.convert(cast Pointer.ofArray(bytes.getData()).constRaw, bytes.length);
		if(size == 0) {
			FoxLog.warning('FoxFBXLoader', 'Could not load "$name" (${FoxFBX.getError().toString()})');
			return null;
		}
		var glb = Bytes.alloc(size);
		FoxFBX.read(cast Pointer.ofArray(glb.getData()).raw);

		var file = FoxGLTFLoader.readBinary(name, glb);
		if(file == null) return null;
		FoxLoaderUtil.findImages(file.json, Path.directory(name));
		return FoxGLTFLoader._processData(name, file.json, file.buffers, extraShaderFlags, customShaderPath);
	}
}

@:buildXml('<include name="${haxelib:foxlite}/project/lib/ufbx-files.xml" />')
@:include("FoxFBX.h")
@:unreflective
private extern class FoxFBX {
	@:native("foxfbx_convert") static function convert(data:RawConstPointer<UInt8>, size:Int):Int;
	@:native("foxfbx_read") static function read(output:RawPointer<UInt8>):Void;
	@:native("foxfbx_getError") static function getError():ConstCharStar;
}
#end
