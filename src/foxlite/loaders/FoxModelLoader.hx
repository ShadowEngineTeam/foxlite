package foxlite.loaders;

import foxlite.group.FoxObjectGroup;
import foxlite.material.FoxMaterial;
import foxlite.mesh.FoxMesh;
import haxe.io.Path;

typedef FoxModelData = {
	scenes:Array<FoxObjectGroup>,
	meshes:Array<FoxMesh>,
	materials:Map<String, FoxMaterial>
}

/**
	Loads a model of any supported format: `scene.add(FoxModelLoader.load("models/fox.glb").scenes[0])`
**/
class FoxModelLoader {

	public static final EXTENSIONS:Array<String> = ["gltf", "glb", "vrm", #if cpp "fbx", #end "pmx", "pmd", "dae", "obj", "stl", "ply", "awd"];

	/**
		It only has what all the formats have, use the loader of a format for its animations, skeletons and others
	**/
	public static function load(name:String, ?extraShaderFlags:Array<String>):FoxModelData {
		return switch(Path.extension(name).toLowerCase()) {
			case "gltf": cast FoxGLTFLoader.load(name, extraShaderFlags);
			case "glb": cast FoxGLTFLoader.loadBinary(name, extraShaderFlags);
			case "vrm": cast FoxVRMLoader.load(name, extraShaderFlags);
			#if cpp
			case "fbx": cast FoxFBXLoader.load(name, extraShaderFlags);
			#end
			case "pmx", "pmd": cast FoxPMXLoader.load(name, extraShaderFlags);
			case "dae": cast FoxDAELoader.load(name, extraShaderFlags);
			case "stl": cast FoxSTLLoader.load(name, extraShaderFlags);
			case "ply": cast FoxPLYLoader.load(name, extraShaderFlags);
			case "awd": cast FoxAWDLoader.load(name, extraShaderFlags);
			case "obj":
				var data:Dynamic = FoxOBJLoader.load(name, extraShaderFlags);
				if(data != null) {
					var scene = new FoxObjectGroup(), model = new FoxModel();
					model.name = scene.name = Path.withoutDirectory(Path.withoutExtension(name));
					model.meshes = data.meshes;
					scene.add(model);
					data.scenes = [scene];
				}
				data;
			case extension:
				FoxLog.warning('FoxModelLoader', 'Could not load "$name" (The format "$extension" is not supported.)');
				null;
		}
	}
}
