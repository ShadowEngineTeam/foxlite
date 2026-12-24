package foxlite.loaders;

#if (cpp && !macro)
import cpp.Callable;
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

	Smooth meshes are subdivided like in the program that made them, NURBS surfaces become meshes, curves become lines,
	and geometry caches (`.mc`, `.mcx`, `.pc2`) are played with the animations.
	It can also load `.obj` files, with polygons that `FoxOBJLoader` can't.
**/
class FoxFBXLoader {

	static var __directory:String;
	static var __files:Map<String, Bytes> = [];

	// The paths can be from another computer, so it also looks next to the model
	static function openFile(path:ConstCharStar, file:RawPointer<cpp.Void>):Void {
		var name = Path.normalize(path.toString());
		if(!__files.exists(name)) {
			var parts = name.split("/");
			var bytes:Bytes = null;
			for(option in [name, '$__directory/${parts.slice(-2).join("/")}', '$__directory/${parts[parts.length - 1]}']) {
				var assetPath = FoxLoaderUtil.filePath(option);
				if(!Assets.exists(assetPath)) continue;
				bytes = Assets.getBytes(assetPath);
				break;
			}
			__files.set(name, bytes);
		}
		var bytes = __files.get(name);
		if(bytes != null) FoxFBX.setFile(file, cast Pointer.ofArray(bytes.getData()).constRaw, bytes.length);
	}

	public static function load(name:String, ?extraShaderFlags:Array<String>, ?customShaderPath:String):GLTFData {
		var path = FoxLoaderUtil.filePath(name);
		var bytes:Bytes = Assets.exists(path) ? Assets.getBytes(path) : null;
		if(bytes == null) {
			FoxLog.warning('FoxFBXLoader', 'Could not load "$name" (Not found.)');
			return null;
		}
		__directory = Path.directory(name);
		__files.set(Path.normalize(name), bytes); // openFile() can run the GC, this keeps them
		var size = FoxFBX.convert(cast Pointer.ofArray(bytes.getData()).constRaw, bytes.length, name, Callable.fromStaticFunction(openFile));
		__files.clear();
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
	@:native("foxfbx_convert") static function convert(data:RawConstPointer<UInt8>, size:Int, name:ConstCharStar, open:Callable<(path:ConstCharStar, file:RawPointer<cpp.Void>) -> Void>):Int;
	@:native("foxfbx_setFile") static function setFile(file:RawPointer<cpp.Void>, data:RawConstPointer<UInt8>, size:Int):Void;
	@:native("foxfbx_read") static function read(output:RawPointer<UInt8>):Void;
	@:native("foxfbx_getError") static function getError():ConstCharStar;
}
#end
