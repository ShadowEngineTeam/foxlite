package foxlite.loaders;

import StringTools;
import haxe.ds.IntMap;
import haxe.ds.ObjectMap;
import haxe.ds.StringMap;
import haxe.io.Bytes;
import haxe.io.Path;
import foxlite.FoxCache;
import foxlite.FoxCamera;
import foxlite.culling.BoundingBox;
import foxlite.FoxModel;
import foxlite.FoxObject;
import foxlite.FoxShader;
import foxlite.FoxTextureProjector;
import foxlite.animation.FoxAnimation;
import foxlite.animation.FoxAnimationPlayer;
import foxlite.animation.FoxAnimationTrack;
import foxlite.animation.FoxTrackType;
import foxlite.group.FoxObjectGroup;
import foxlite.lights.FoxBaseLight;
import foxlite.lights.FoxDirectionalLight;
import foxlite.lights.FoxPointLight;
import foxlite.loaders.FoxAWDMethods;
import foxlite.loaders.FoxAWDPrimitives;
import foxlite.material.FoxBlendMode;
import foxlite.material.FoxMaterial;
import foxlite.material.FoxTriangleFace;
import foxlite.math.FoxMathUtil;
import foxlite.mesh.FoxMesh;
import foxlite.mesh.FoxShapeKey;
import foxlite.mesh.buffer.FoxVertexBuffer;
import foxlite.mesh.buffer.FoxVertexBufferType;
import foxlite.renderer.FoxRenderer;
import foxlite.skin.FoxArmature;
import foxlite.skin.FoxBone;
import foxlite.skin.FoxSkinData;
import foxlite.sky.FoxCubemapSky;
import foxlite.texture.FoxMipFilter;
import foxlite.texture.FoxTexture;
import foxlite.texture.FoxTextureCubemap;
import foxlite.texture.FoxTextureFilter;
import foxlite.texture.FoxWrapMode;

import flixel.math.FlxMath;
import flixel.util.FlxColor;
import lime.math.Vector2;
import lime.utils.Assets;
import lime.utils.Float32Array;
import openfl.display.BitmapData;
import openfl.geom.Matrix3D;
import openfl.geom.Vector3D;
import openfl.utils.ByteArray;
import openfl.utils.CompressionAlgorithm;
import openfl.utils.Endian;

typedef AWDData = {
	meshes:Array<FoxMesh>,
	materials:Map<String, FoxMaterial>,
	animations:Map<String, FoxAnimation>,
	skins:Array<FoxSkinData>,
	scenes:Array<FoxObjectGroup>,
	cameras:Array<FoxCamera>, // They're in the scene too, the active one is the first
	projectors:Array<FoxTextureProjector>,
	ambientLight:FlxColor, // The sum of the ambient of its lights, for the environment
	attributes:Map<String, Map<String, Dynamic>>, // Custom ones, by the name of what has them
	metadata:Array<String> // The name and version of the encoder, and of the program that made it
}

@:dox(hide) typedef AWDImage = {path:String, bytes:Bytes}

@:dox(hide) typedef AWDGeometry = {
	name:String,
	meshes:Array<FoxMesh>,
	?vertices:Array<Array<Float>>, // Kept to make the shape keys of vertex animations
	?normals:Array<Array<Float>>,
	?indices:Array<Array<Int>>,
	models:Array<FoxModel>
}

@:dox(hide) typedef AWDClip = {
	name:String,
	loop:Bool,
	stitch:Bool,
	durations:Array<Int>,
	?poses:Array<Array<Matrix3D>>, // Skeleton, the bones of each frame
	?geometry:AWDGeometry, // Vertices
	?firstShape:Int,
	?uvs:Array<{offset:Vector2, scale:Vector2, rotation:Float}> // Textures
}

/**
	Loads Away3D's models: AWD2 (2.0 and 2.1, also compressed) and AWD1, which is made of text.

	Away3D is left-handed, so everything is mirrored in the Z axis to look the same here.

	Its material effects are only used with the basic shader.
**/
class FoxAWDLoader {

	// Types of the values in property lists
	static inline var BYTES:Int = 0;
	static inline var BOOL:Int = 1;
	static inline var SHORT:Int = 2;
	static inline var INT:Int = 3;
	static inline var NUMBER:Int = 4; // Its size depends on the file, some are lists
	static inline var TEXT:Int = 5;

	static final OBJECT_TYPES:Map<Int, Int> = [1 => NUMBER, 2 => NUMBER, 3 => NUMBER, 4 => BOOL, 5 => BOOL, 101 => NUMBER, 102 => NUMBER];
	static final METHOD_TYPES:Map<Int, Int> = [
		1 => INT, 2 => INT, 3 => INT, 101 => NUMBER, 102 => NUMBER, 103 => NUMBER, 104 => NUMBER, 105 => NUMBER, 201 => INT,
		401 => BOOL, 402 => BOOL, 601 => INT, 602 => INT, 701 => BOOL, 702 => BOOL
	];

	var name:String;
	var directory:String;
	var shaderFlags:Array<String>;
	var shaderPath:String;

	var bytes:ByteArray;
	var isVersion21:Bool = false;
	var doubleMatrices:Bool = false;
	var doubleGeometry:Bool = false;
	var doubleProperties:Bool = false;

	// If it was loaded before, it uses the same meshes, skins and animations
	var isCached:Bool;
	var meshes:Array<FoxMesh>;
	var materials:Map<String, FoxMaterial>;
	var animations:Map<String, FoxAnimation>;
	var skins:Array<FoxSkinData>;
	var meshCount:Int = 0;
	var skinCount:Int = 0;

	// By the ID of their block
	var geometries:IntMap<AWDGeometry> = new IntMap();
	var materialIDs:IntMap<FoxMaterial> = new IntMap();
	var textures:IntMap<AWDImage> = new IntMap();
	var cubemaps:IntMap<{sides:Array<AWDImage>, texture:FoxTextureCubemap}> = new IntMap();
	var lights:IntMap<FoxBaseLight> = new IntMap();
	var lightPickers:IntMap<Array<FoxBaseLight>> = new IntMap();
	var projectors:IntMap<FoxTextureProjector> = new IntMap();
	var methods:IntMap<AWDMethod> = new IntMap();
	var clipNames:IntMap<String> = new IntMap();
	var animationSets:IntMap<Array<Int>> = new IntMap();
	var objects:IntMap<FoxObjectGroup> = new IntMap();
	var skeletons:IntMap<FoxSkinData> = new IntMap();
	var poses:IntMap<Array<Matrix3D>> = new IntMap();

	var clips:Array<AWDClip> = [];
	var scene:FoxObjectGroup = new FoxObjectGroup();
	var cameras:Array<FoxCamera> = [];
	var ambientLight:Vector3D = new Vector3D();
	var attributes:Map<String, Map<String, Dynamic>> = new StringMap();
	var metadata:Array<String> = [];
	var pickedLights:Array<{material:FoxMaterial, lights:Array<FoxBaseLight>}> = [];
	var outlines:ObjectMap<FoxMaterial, {material:FoxMaterial, isJoined:Bool}> = new ObjectMap();
	var autoplay:String = null;

	/**
		Loads the models, materials, lights and animations of an `.awd` file

		The meshes don't have a position, use the group in `scenes` instead.
		Its animations are in its `animation`, and their names are the ones in the file.

		@param name The path of the file, with its extension
		@param extraShaderFlags Flags for the shaders of all the materials
		@param customShaderPath The shader of the materials, the basic one by default
	**/
	public static function load(name:String, ?extraShaderFlags:Array<String>, ?customShaderPath:String):AWDData {
		var path = FoxLoaderUtil.filePath(name);
		var file:ByteArray = Assets.exists(path) ? Assets.getBytes(path) : null;
		if(file == null) {
			FoxLog.warning('FoxAWDLoader', 'Could not load "$name" (Not found.)');
			return null;
		}

		var loader = new FoxAWDLoader(name, extraShaderFlags ?? [], customShaderPath ?? FoxShader.BASIC);
		try {
			var header = file.length > 3 ? (file:Bytes).getString(0, 3) : "";
			if(header == "AWD") loader.parse(file);
			else if(StringTools.startsWith(header, "//")) loader.parseText((file:Bytes).toString());
			else {
				FoxLog.warning('FoxAWDLoader', 'Could not load "$name" (Not an AWD file.)');
				return null;
			}
		}
		catch(e:Dynamic) {
			FoxLog.warning('FoxAWDLoader', 'Could not load "$name" ($e)');
			return null;
		}
		return loader.finish();
	}

	function new(name:String, shaderFlags:Array<String>, shaderPath:String) {
		this.name = name;
		this.shaderFlags = shaderFlags;
		this.shaderPath = shaderPath;
		directory = Path.directory(name) + '/';
		isCached = FoxCache.meshes().exists(name);
		meshes = FoxCache.meshes().get(name) ?? [];
		materials = FoxCache.materialLibs().get(name) ?? (new StringMap():Map<String, FoxMaterial>);
		animations = FoxCache.animationLibs().get(name) ?? (new StringMap():Map<String, FoxAnimation>);
		skins = FoxCache.skins().get(name) ?? [];
		scene.name = Path.withoutDirectory(name);
	}

	//////////////////////////////// AWD2 ////////////////////////////////

	function parse(file:ByteArray) {
		file.endian = Endian.LITTLE_ENDIAN;
		file.position = 3;
		isVersion21 = file.readUnsignedByte() == 2 && file.readUnsignedByte() == 1;
		file.position = 5;
		var flags = file.readUnsignedShort();
		if(isVersion21) {
			doubleMatrices = flags & 2 != 0;
			doubleGeometry = flags & 4 != 0;
			doubleProperties = flags & 8 != 0;
		}
		var compression = file.readUnsignedByte();
		file.position += 4; // Length

		var body = file;
		if(compression != 0) {
			body = new ByteArray();
			file.readBytes(body, 0, file.length - file.position);
			decompress(body, compression == 2);
		}

		while(body.bytesAvailable >= 11) {
			var id = body.readInt();
			body.readUnsignedByte(); // Namespace
			var type = body.readUnsignedByte();
			var blockFlags = body.readUnsignedByte();
			var length = body.readInt();
			if(length < 0 || length > Std.int(body.bytesAvailable)) throw "A block is incomplete.";

			bytes = new ByteArray();
			if(length > 0) body.readBytes(bytes, 0, length); // 0 would read everything
			bytes.endian = Endian.LITTLE_ENDIAN;
			if(blockFlags & 8 != 0) decompress(bytes, blockFlags & 16 != 0);
			bytes.position = 0;

			switch(type) {
				case 1: readGeometry(id);
				case 11: if(isVersion21) readPrimitive(id);
				case 22: readContainer(id);
				case 23: readMesh(id);
				case 31: if(isVersion21) readSky();
				case 41: if(isVersion21) readLight(id);
				case 42: if(isVersion21) readCamera(id);
				case 43: if(isVersion21) readProjector(id);
				case 51: if(isVersion21) {
					readString();
					var list = [for(_ in 0...bytes.readUnsignedShort()) lights.get(bytes.readInt())];
					lightPickers.set(id, list.filter(light -> light != null));
				}
				case 81: readMaterial(id);
				case 82: readTexture(id);
				case 83: if(isVersion21) readCubemap(id);
				case 91: if(isVersion21) {
					readString();
					methods.set(id, readMethod());
				}
				case 92: if(isVersion21) readShadowMethod();
				case 101: readSkeleton(id);
				case 102: readPose(id);
				case 103: readSkeletonAnimation(id);
				case 111, 112: if(isVersion21) readVertexAnimation(id, type == 111);
				case 113: if(isVersion21) {
					readString();
					var count = bytes.readUnsignedShort();
					readProperties(null);
					animationSets.set(id, [for(_ in 0...count) bytes.readInt()]);
				}
				case 121: readUVAnimation(id);
				case 122: if(isVersion21) readAnimator(id);
				case 253: if(isVersion21) readCommand();
				case 255:
					var p = readProperties([2 => TEXT, 3 => TEXT, 4 => TEXT, 5 => TEXT]);
					metadata = [for(key in 2...6) p.get(key) ?? ""];
			}
		}
	}

	static function decompress(data:ByteArray, isLZMA:Bool) {
		data.uncompress(isLZMA ? CompressionAlgorithm.LZMA : CompressionAlgorithm.ZLIB);
		data.endian = Endian.LITTLE_ENDIAN;
		data.position = 0;
	}

	function readGeometry(id:Int) {
		var geometry:AWDGeometry = {name: readString(), meshes: [], vertices: [], normals: [], indices: [], models: []};
		var count = bytes.readUnsignedShort();
		var types = [1 => NUMBER, 2 => NUMBER];
		var scale = readProperties(types);
		var scaleU:Float = scale.get(1) ?? 1.0;
		var scaleV:Float = scale.get(2) ?? 1.0;

		for(_ in 0...count) {
			var length = bytes.readInt();
			readProperties(null);
			var end:Int = bytes.position + length;

			var vertices:Array<Float> = [];
			var indices:Array<Int> = [];
			var uvs:Array<Float> = [];
			var normals:Array<Float> = [];
			var joints:Array<Int> = [];
			var weights:Array<Float> = [];
			while(Std.int(bytes.position) < end) {
				var type = bytes.readUnsignedByte();
				bytes.readUnsignedByte(); // The type of the values, no exporter changes it
				var length = bytes.readInt();
				var next:Int = bytes.position + length;
				var numbers = Std.int(length / (doubleGeometry ? 8 : 4));
				switch(type) {
					case 1: vertices = readVectors(numbers);
					case 2: indices = [for(_ in 0...length >> 1) bytes.readUnsignedShort()];
					case 3: uvs = [for(i in 0...numbers) readNumber(doubleGeometry) * (i & 1 == 0 ? scaleU : scaleV)];
					case 4: normals = readVectors(numbers);
					case 6: joints = [for(_ in 0...length >> 1) bytes.readUnsignedShort()];
					case 7: weights = [for(_ in 0...numbers) readNumber(doubleGeometry)];
				}
				bytes.position = next;
			}
			readAttributes(geometry.name);
			addMesh(geometry, vertices, indices, uvs, normals, joints, weights);
		}
		readAttributes(geometry.name);
		geometries.set(id, geometry);
	}

	function addMesh(geometry:AWDGeometry, vertices:Array<Float>, indices:Array<Int>, uvs:Array<Float>, normals:Array<Float>, ?joints:Array<Int>, ?weights:Array<Float>) {
		// The mirror changes their side
		var i = 0;
		while(i + 2 < indices.length) {
			var index = indices[i + 1];
			indices[i + 1] = indices[i + 2];
			indices[i + 2] = index;
			i += 3;
		}
		addMirroredMesh(geometry, vertices, indices, uvs, normals, joints, weights);
	}

	function addMirroredMesh(geometry:AWDGeometry, vertices:Array<Float>, indices:Array<Int>, uvs:Array<Float>, normals:Array<Float>, ?joints:Array<Int>, ?weights:Array<Float>) {
		var count = Std.int(vertices.length / 3);
		if(normals.length != vertices.length) normals = computeNormals(vertices, indices);
		geometry.vertices.push(vertices);
		geometry.normals.push(normals);
		geometry.indices.push(indices);

		if(isCached) {
			geometry.meshes.push(meshes[meshCount++]);
			return;
		}
		if(uvs.length != count * 2) uvs = [for(_ in 0...count * 2) 0];

		// Ours always have 4 bones for each vertex, only the ones that move it the most are used if it has more
		var fourJoints:Array<Int> = null;
		var fourWeights:Array<Float> = null;
		var perVertex = count == 0 || weights == null ? 0 : Std.int(weights.length / count);
		if(perVertex > 0 && joints.length == weights.length) {
			fourJoints = [];
			fourWeights = [];
			for(v in 0...count) {
				var used = [for(j in v * perVertex...(v + 1) * perVertex) j];
				var scale = 1.0;
				if(perVertex > 4) {
					var total = 0.0, kept = 0.0;
					used.sort((a, b) -> weights[a] == weights[b] ? a - b : weights[a] < weights[b] ? 1 : -1);
					for(i => j in used) {
						total += weights[j];
						if(i < 4) kept += weights[j];
					}
					if(kept > 0) scale = total / kept;
				}
				for(i in 0...4) {
					fourJoints.push(i < perVertex ? joints[used[i]] : 0);
					fourWeights.push(i < perVertex ? weights[used[i]] * scale : 0);
				}
			}
		}

		var mesh = new FoxMesh();
		mesh.setArrays(vertices, uvs, indices, null, normals, null, fourWeights, fourJoints, count > 65535, true);
		mesh.calculateBounds(vertices);
		meshes.push(mesh);
		meshCount++;
		geometry.meshes.push(mesh);
	}

	// Smooth normals, bigger triangles count more
	static function computeNormals(vertices:Array<Float>, indices:Array<Int>):Array<Float> {
		var normals:Array<Float> = [for(_ in 0...vertices.length) 0];
		for(t in 0...Std.int(indices.length / 3)) {
			var a = indices[t * 3] * 3, b = indices[t * 3 + 1] * 3, c = indices[t * 3 + 2] * 3;
			var ux = vertices[b] - vertices[a], uy = vertices[b + 1] - vertices[a + 1], uz = vertices[b + 2] - vertices[a + 2];
			var vx = vertices[c] - vertices[a], vy = vertices[c + 1] - vertices[a + 1], vz = vertices[c + 2] - vertices[a + 2];
			var x = uy * vz - uz * vy, y = uz * vx - ux * vz, z = ux * vy - uy * vx;
			for(v in [a, b, c]) {
				normals[v] += x;
				normals[v + 1] += y;
				normals[v + 2] += z;
			}
		}
		for(v in 0...Std.int(vertices.length / 3)) {
			var x = normals[v * 3], y = normals[v * 3 + 1], z = normals[v * 3 + 2];
			var length = Math.sqrt(x * x + y * y + z * z);
			if(length == 0) normals[v * 3 + 1] = 1;
			else for(c in 0...3) normals[v * 3 + c] /= length;
		}
		return normals;
	}

	function readPrimitive(id:Int) {
		var geometry:AWDGeometry = {name: readString(), meshes: [], vertices: [], normals: [], indices: [], models: []};
		var type = bytes.readUnsignedByte();
		var p = readProperties([101 => NUMBER, 102 => NUMBER, 103 => NUMBER, 110 => NUMBER, 111 => NUMBER, 301 => SHORT, 302 => SHORT, 303 => SHORT, 701 => BOOL, 702 => BOOL, 703 => BOOL]);
		var shape = FoxAWDPrimitives.build(type, p);
		if(shape == null) FoxLog.warning('FoxAWDLoader', 'Unknown primitive $type in "$name"');
		else {
			var scaleU:Float = p.get(110) ?? 1.0;
			var scaleV:Float = p.get(111) ?? 1.0;
			addMirroredMesh(geometry, shape.vertices, shape.indices, [for(i => uv in shape.uvs) uv * (i & 1 == 0 ? scaleU : scaleV)], shape.normals);
		}
		geometries.set(id, geometry);
	}

	function readContainer(id:Int) {
		var parent = objects.get(bytes.readInt()) ?? scene;
		var group = new FoxObjectGroup();
		setTransform(group, readMatrix());
		group.name = readString();
		readObject(group);
		parent.add(group);
		objects.set(id, group);
	}

	// What all the objects have at the end
	function readObject(group:FoxObjectGroup):Map<Int, Dynamic> {
		var p = readProperties(isVersion21 ? OBJECT_TYPES : null);
		var x:Float = p.get(1) ?? 0.0, y:Float = p.get(2) ?? 0.0, z:Float = p.get(3) ?? 0.0;
		if(x != 0 || y != 0 || z != 0) group.pivot = new Vector3D(x, y, -z);
		if((p.get(4) ?? 1) == 0) group.visible = false;
		readAttributes(group.name);
		return p;
	}

	function readMesh(id:Int) {
		var parent = objects.get(bytes.readInt()) ?? scene;
		var matrix = readMatrix();
		var meshName = readString();
		var geometry = geometries.get(bytes.readInt());
		var list = [for(_ in 0...bytes.readUnsignedShort()) materialIDs.get(bytes.readInt())];
		var group = addModel(id, parent, meshName, matrix, geometry, list);
		if((readObject(group).get(5) ?? 1) == 0) for(member in group.members) if(Std.isOfType(member, FoxModel)) (cast member:FoxModel).castShadows = false;
	}

	function addModel(id:Int, parent:FoxObjectGroup, modelName:String, matrix:Matrix3D, geometry:AWDGeometry, list:Array<FoxMaterial>):FoxObjectGroup {
		// It can have children, and maybe a skeleton later
		var group = new FoxArmature();
		group.name = modelName;
		setTransform(group, matrix);
		parent.add(group);
		objects.set(id, group);
		if(geometry == null || geometry.meshes.length == 0) return group;

		var model = new FoxModel();
		model.name = modelName;
		// The same geometry can have other materials or shapes in other models
		model.meshes = [for(i => mesh in geometry.meshes) {
			var copy = mesh.copy();
			copy.material = list[FlxMath.minInt(i, list.length - 1)] ?? getMaterial("Default", () -> createMaterial(new IntMap(), null));
			copy;
		}];
		for(i in 0...geometry.meshes.length) {
			var outline = outlines.get(model.meshes[i].material);
			if(outline == null) continue;
			if(!outline.isJoined) model.perMeshMaterialOverlay[i] = outline.material;
			else {
				// Without gaps between the faces, shortcut: destroying the model doesn't free this buffer, keep it with the meshes if there are many
				var copy = geometry.meshes[i].copy();
				var normals = joinNormals(geometry.vertices[i], geometry.indices[i]);
				copy.buffers[FoxVertexBufferType.NORMALS] = new FoxVertexBuffer(Std.int(normals.length / 3), 3);
				copy.setBuffer(FoxVertexBufferType.NORMALS, normals);
				copy.material = outline.material;
				model.meshes.push(copy);
			}
		}
		geometry.models.push(model);
		group.add(model);
		return group;
	}

	// Vertices in the same place get the same normal
	static function joinNormals(vertices:Array<Float>, indices:Array<Int>):Array<Float> {
		var places:Map<String, Int> = new StringMap();
		var first = [for(v in 0...Std.int(vertices.length / 3)) {
			var place = '${vertices[v * 3]},${vertices[v * 3 + 1]},${vertices[v * 3 + 2]}';
			if(!places.exists(place)) places.set(place, v);
			places.get(place);
		}];
		var normals = computeNormals(vertices, [for(v in indices) first[v]]);
		return [for(v in first) for(c in 0...3) normals[v * 3 + c]];
	}

	function readCamera(id:Int) {
		var parent = objects.get(bytes.readInt()) ?? scene;
		var group = new FoxObjectGroup();
		setTransform(group, readMatrix());
		group.name = readString();
		var isActive = bytes.readUnsignedByte() != 0;
		bytes.readShort(); // Always one lens
		var lens = bytes.readShort();
		var p = readProperties([101 => NUMBER, 102 => NUMBER, 103 => NUMBER, 104 => NUMBER]);

		var camera = new FoxCamera();
		camera.name = group.name;
		camera.orthogonal = lens != 5001;
		camera.orthogonalHeight = true;
		camera.fov = p.get(101) ?? (lens == 5001 ? 60.0 : 500.0);
		if(lens == 5003) {
			var left:Float = p.get(101) ?? -400.0, right:Float = p.get(102) ?? 400.0;
			var bottom:Float = p.get(103) ?? -300.0, top:Float = p.get(104) ?? 300.0;
			camera.fov = top - bottom;
			camera.setPosition((left + right) / 2, (top + bottom) / 2, 0);
		}

		p = readObject(group);
		camera.near = p.get(101) ?? 20.0;
		camera.far = p.get(102) ?? 3000.0;
		group.add(camera);
		parent.add(group);
		objects.set(id, group);
		if(isActive) cameras.unshift(camera);
		else cameras.push(camera);
	}

	function readProjector(id:Int) {
		var parent = objects.get(bytes.readInt()) ?? scene;
		var group = new FoxObjectGroup();
		setTransform(group, readMatrix());
		group.name = readString();
		var image = textures.get(bytes.readInt());
		var aspect = bytes.readFloat();
		var projector = new FoxTextureProjector(image == null ? FoxRenderer.MISSING_TEXTURE : getTexture(image), bytes.readFloat(), aspect);
		projector.name = group.name;
		readObject(group);
		group.add(projector);
		parent.add(group);
		objects.set(id, group);
		projectors.set(id, projector);
	}

	function readSky() {
		var skyName = readString();
		var id = bytes.readInt();
		readProperties(null);
		readAttributes(skyName);
		if(!cubemaps.exists(id)) return;
		var sky = new FoxCubemapSky(null);
		sky.name = skyName;
		sky.material = getMaterial('Sky.$skyName', () -> FoxMaterial.createSkyCubemap(getCubemap(id)));
		scene.add(sky);
	}

	// Moves a light or a projector to another object
	function readCommand() {
		bytes.readUnsignedByte();
		var parent = objects.get(bytes.readInt());
		var matrix = readMatrix();
		readString();
		bytes.readShort();
		if(bytes.readShort() != 1) return;
		var id:Int = readProperties([1 => INT]).get(1) ?? 0;
		var target = objects.get(id);
		if(target == null || !lights.exists(id) && !projectors.exists(id)) return;
		if(parent != null && parent != target) {
			(cast target.parent:FoxObjectGroup).remove(target);
			target.parent = null;
			parent.add(target);
		}
		setTransform(target, matrix);
		if(Std.isOfType(lights.get(id), FoxDirectionalLight)) lights.get(id).setRotation(); // It was from its direction
		readObject(target);
	}

	function readLight(id:Int) {
		var parent = objects.get(bytes.readInt()) ?? scene;
		var matrix = readMatrix();
		var lightName = readString();
		var type = bytes.readUnsignedByte();
		var p = readProperties([1 => NUMBER, 2 => NUMBER, 3 => INT, 5 => NUMBER, 9 => BOOL, 7 => INT, 8 => NUMBER, 21 => NUMBER, 22 => NUMBER, 23 => NUMBER]);
		readAttributes(lightName);

		var color:Int = 0xFF000000 | ((p.get(3) ?? 0xFFFFFF) & 0xFFFFFF);
		var energy:Float = p.get(5) ?? 1.0;
		var shadow = (p.get(9) ?? 0) != 0;
		var light:FoxBaseLight = null;
		if(type == 1) light = new FoxPointLight(0, 0, 0, color, energy, p.get(2) ?? 100000.0, 1, shadow);
		else if(type == 2) {
			light = new FoxDirectionalLight(0, 0, 0, color, energy, shadow);
			// Ours look at the opposite side of where the light goes to
			var direction = new Vector3D(-(p.get(21) ?? 0.0), -(p.get(22) ?? -1.0), p.get(23) ?? 1.0);
			direction.normalize();
			light.setRotation(-Math.asin(direction.y), Math.atan2(direction.x, direction.z), 0);
		}

		var group = new FoxObjectGroup();
		group.name = lightName;
		if(type == 1) setTransform(group, matrix);
		if(light != null) {
			light.name = lightName;
			group.add(light);
			lights.set(id, light);
			var ambient:Float = p.get(8) ?? 0.0, ambientColor:FlxColor = p.get(7) ?? 0xFFFFFF;
			ambientLight.x += ambientColor.redFloat * ambient;
			ambientLight.y += ambientColor.greenFloat * ambient;
			ambientLight.z += ambientColor.blueFloat * ambient;
		}
		parent.add(group);
		objects.set(id, group);
	}

	function readTexture(id:Int) {
		var textureName = readString();
		var isEmbedded = bytes.readUnsignedByte() != 0;
		textures.set(id, readImage(isEmbedded, '$name:$id:$textureName'));
	}

	function readImage(isEmbedded:Bool, imageName:String):AWDImage {
		var length = bytes.readInt();
		if(!isEmbedded) return {path: StringTools.replace(bytes.readUTFBytes(length), "\\", "/"), bytes: null};
		if(length < 0 || length > Std.int(bytes.bytesAvailable)) throw "An image is incomplete.";
		var image = Bytes.alloc(length);
		image.blit(0, bytes, bytes.position, length);
		bytes.position += length;
		return {path: imageName, bytes: image};
	}

	function readCubemap(id:Int) {
		var isEmbedded = bytes.readUnsignedByte() != 0;
		readString();
		cubemaps.set(id, {sides: [for(side in 0...6) readImage(isEmbedded, "")], texture: null});
	}

	function getCubemap(id:Int):FoxTextureCubemap {
		var cubemap = cubemaps.get(id);
		if(cubemap.texture != null) return cubemap.texture;
		cubemap.texture = new FoxTextureCubemap();
		for(i => side in cubemap.sides) {
			var path = FoxLoaderUtil.filePath(directory + side.path);
			var data = side.bytes != null ? BitmapData.fromBytes(side.bytes) : Assets.exists(path) ? BitmapData.fromImage(Assets.getImage(path)) : null;
			if(data == null) {
				FoxLog.warning('FoxAWDLoader', 'Could not load the side $i of a cubemap in "$name"');
				continue;
			}
			// The mirror also changes the front for the back
			cubemap.texture.setSideFromBitmapData(flip(data, i == 2 || i == 3), i < 4 ? i : 9 - i);
		}
		return cubemap.texture;
	}

	static function flip(data:BitmapData, isVertical:Bool):BitmapData {
		var width = data.width, height = data.height;
		var pixels = data.getVector(data.rect);
		var output = new BitmapData(width, height, true, 0);
		output.setVector(data.rect, new openfl.Vector(pixels.length, true, [
			for(y in 0...height) for(x in 0...width) pixels[isVertical ? (height - 1 - y) * width + x : y * width + width - 1 - x]
		]));
		return output;
	}

	function readMethod():AWDMethod {
		var type = bytes.readUnsignedShort();
		var p = readProperties(METHOD_TYPES);
		readAttributes("");
		return {type: type, p: p};
	}

	function readShadowMethod() {
		readString();
		var light = lights.get(bytes.readInt());
		var method = readMethod();
		if(light == null) return;
		light.shadow = true;
		light.shadowOpacity = method.p.get(101) ?? 1.0;
		light.shadowBlur = switch(method.type) {
			case 1102, 1103: 2.5 * ((method.p.get(103) ?? 1.0):Float);
			case 1104: 0;
			default: light.shadowBlur;
		}
	}

	function readMaterial(id:Int) {
		var materialName = readString();
		var type = bytes.readUnsignedByte();
		var count = bytes.readUnsignedByte();
		var types = [1 => INT, 2 => INT, 10 => NUMBER, 11 => BOOL, 12 => NUMBER, 13 => BOOL];
		if(isVersion21) for(key => value in [3 => INT, 5 => BOOL, 6 => BOOL, 7 => BOOL, 9 => BOOL, 15 => NUMBER, 16 => INT, 17 => INT, 18 => NUMBER, 19 => NUMBER, 20 => INT, 21 => INT, 22 => INT]) types.set(key, value);
		var p = readProperties(types);
		if(materialName == "") materialName = 'Material.$id';

		var effects = new FoxAWDMethods(textures.exists, cubemaps.exists, projectors.exists);
		if(isVersion21) {
			effects.addProperties(p);
			for(_ in 0...count) {
				var method = readMethod();
				if(method.type == 998) continue; // Shadows are in the lights
				if(method.type == 999) method = methods.get(method.p.get(1) ?? 0);
				if(method?.type == 152 && !textures.exists(p.get(3) ?? 0)) p.set(3, method.p.get(1)); // It needs one
				if(method == null || !effects.add(method)) FoxLog.warning('FoxAWDLoader', 'Could not use the method ${method?.type} of the material "$materialName" in "$name"');
			}
		}
		readAttributes(materialName);

		var material = getMaterial(materialName, () -> createMaterial(p, type == 2 ? textures.get(p.get(2) ?? 0) : null, effects));
		var picked = lightPickers.get(p.get(22) ?? 0);
		if(isCached && (picked != null || effects.projectors.keys().hasNext())) material = material.copy(); // These are different each time
		if(picked != null) pickedLights.push({material: material, lights: picked});
		for(uniform => id in effects.projectors) {
			var projector = projectors.get(id);
			material.params.set('${uniform}_matrix', projector.matrix);
			material.textures.set('${uniform}_map', projector.texture);
		}
		materialIDs.set(id, material);

		if(effects.outline != null) {
			var outline = effects.outline;
			outlines.set(material, {
				isJoined: (outline.get(702) ?? 0) != 0,
				material: getMaterial('$materialName.outline', () -> createOutline(material, outline))
			});
		}
	}

	function createOutline(material:FoxMaterial, p:Map<Int, Dynamic>):FoxMaterial {
		var outline = new FoxMaterial(getShader("uniform float outlineSize;
void vertex(inout FoxVertex v) {
#ifndef SHADOW_PASS
v.position += v.normal * outlineSize;
#endif
}", ["SOLID", "UNSHADED", "NO_ALPHA_SCISSOR"]));
		outline.setColor(0xFF000000 | ((p.get(601) ?? 0) & 0xFFFFFF));
		outline.params.set("outlineSize", p.get(101) ?? 1.0);
		outline.culling = FoxTriangleFace.FRONT;
		outline.renderPriority = material.renderPriority - 1;
		if((p.get(701) ?? 1) == 0) outline.depthWrite = false; // So the model hides the lines inside it
		return outline;
	}

	static function getShader(code:String, flags:Array<String>):FoxShader {
		var key = 'awd:$code$flags';
		var shader = FoxCache.shaders().get(key);
		if(shader == null) FoxCache.shaders().set(key, shader = FoxShader.fromCode(code, flags));
		return shader;
	}

	function getMaterial(materialName:String, create:Void->FoxMaterial):FoxMaterial {
		var material = materials.get(materialName);
		if(material == null) {
			material = create();
			material.name = materialName;
			material.assetsKey = name;
			materials.set(materialName, material);
		}
		return material;
	}

	function createMaterial(p:Map<Int, Dynamic>, texture:AWDImage, ?effects:FoxAWDMethods):FoxMaterial {
		var isSmooth = (p.get(5) ?? 1) != 0;
		var params = {
			wrapMode: (p.get(13) ?? 0) != 0 ? FoxWrapMode.REPEAT : FoxWrapMode.CLAMP,
			filter: isSmooth ? FoxTextureFilter.LINEAR : FoxTextureFilter.NEAREST,
			mipFilter: (p.get(6) ?? 1) == 0 ? FoxMipFilter.MIPNONE : isSmooth ? FoxMipFilter.MIPLINEAR : FoxMipFilter.MIPNEAREST
		};
		var material = new FoxMaterial();
		var flags = shaderFlags.copy();
		var alpha:Float = p.get(10) ?? 1.0;
		if(texture != null) material.textures.set("bitmap", getTexture(texture, params));
		else {
			flags.push("SOLID");
			material.setColor(0xFF000000 | ((p.get(1) ?? 0xCCCCCC) & 0xFFFFFF));
		}
		material.setAlpha(alpha);

		var normalMap = textures.get(p.get(3) ?? 0);
		if(normalMap != null) {
			flags.push("NORMAL_MAP");
			material.textures.set("normalMap", getTexture(normalMap, params));
		}

		material.culling = (p.get(7) ?? 0) != 0 ? FoxTriangleFace.NONE : FoxTriangleFace.BACK;
		material.blendMode = switch(p.get(9) ?? 0) {
			case 1: FoxBlendMode.ADD;
			case 3: FoxBlendMode.DARKEN;
			case 5: FoxBlendMode.ERASE;
			case 9: FoxBlendMode.LIGHTEN;
			case 10: FoxBlendMode.MULTIPLY;
			case 12: FoxBlendMode.SCREEN;
			default: (p.get(11) ?? 0) != 0 || alpha < 1 ? FoxBlendMode.MIX : FoxBlendMode.NONE;
		}
		material.alphaScissor = p.get(12) ?? 0.0;
		if(material.blendMode == FoxBlendMode.MIX && material.alphaScissor <= 0) material.alphaScissor = Math.min(0.05, alpha * 0.5);
		if(material.alphaScissor <= 0) flags.push("NO_ALPHA_SCISSOR");

		// The shininess of our lights is (1 - roughness)^2 * 256
		material.setRoughness(1 - Math.sqrt(Math.min(p.get(19) ?? 50.0, 256) / 256));
		var specular:Int = p.get(20) ?? 0xFFFFFF;
		var level:Float = (p.get(18) ?? 1.0) / 255;
		if(isVersion21) material.setSpecularLevels(((specular >> 16) & 0xFF) * level, ((specular >> 8) & 0xFF) * level, (specular & 0xFF) * level);

		var code = shaderPath == FoxShader.BASIC ? effects?.getCode() : null;
		if(code == null) {
			material.shader = FoxShader.fromAsset(shaderPath, flags);
			return material;
		}
		for(flag in effects.flags) if(!flags.contains(flag)) flags.push(flag);
		if(flags.contains("NORMAL_MAP") && normalMap == null) material.textures.set("normalMap", FoxTexture.fromBitmapData(new BitmapData(1, 1, false, 0x8080FF)));
		for(uniform => value in effects.params) material.params.set(uniform, value);
		for(uniform => id in effects.textures) material.textures.set(uniform, getTexture(textures.get(id), params));
		for(uniform => id in effects.cubemaps) material.textures.set(uniform, getCubemap(id));
		material.shader = getShader(code, flags);
		return material;
	}

	function getTexture(image:AWDImage, ?params:FoxTextureParams):FoxTexture {
		var result = image.bytes != null
			? FoxTexture.fromImageBytes(image.path, image.bytes, params)
			: FoxTexture.fromImageRaw(FoxLoaderUtil.filePath(directory + image.path), false, cast 1, params);
		return result ?? FoxRenderer.MISSING_TEXTURE;
	}

	function readSkeleton(id:Int) {
		readString();
		var count = bytes.readUnsignedShort();
		readProperties(null);
		var skin = new FoxSkinData();
		var names:Map<String, Bool> = new StringMap();
		for(i in 0...count) {
			bytes.readUnsignedShort();
			var parent = bytes.readUnsignedShort() - 1;
			var boneName = readString();
			if(boneName == "" || names.exists(boneName)) boneName += '#$i'; // Animations find them by name
			names.set(boneName, true);
			var bone = new FoxBone(readMatrix());
			bone.name = boneName;
			readProperties(null);
			skipAttributes();

			// It has where the bones are when nothing is moved, but ours are relative to their parent
			var matrix = bone.rest.clone();
			matrix.invert();
			if(skin.bones[parent] != null) matrix.append(skin.bones[parent].rest);
			setTransform(bone, matrix);
			skin.addBone(bone, parent);
		}
		if(skins[skinCount] != null) skin = skins[skinCount];
		else {
			skin.assetsKey = name;
			skins.push(skin);
		}
		skinCount++;
		skeletons.set(id, skin);
	}

	function readPose(id:Int) {
		readString();
		var count = bytes.readUnsignedShort();
		readProperties(null);
		poses.set(id, [for(_ in 0...count) bytes.readUnsignedByte() == 1 ? readMatrix() : null]);
	}

	function readSkeletonAnimation(id:Int) {
		var clip:AWDClip = {name: readString(), loop: true, stitch: false, durations: [], poses: []};
		var count = bytes.readUnsignedShort();
		readProperties(null);
		for(_ in 0...count) {
			var pose = poses.get(bytes.readInt());
			var duration = bytes.readUnsignedShort();
			if(pose == null) continue;
			clip.poses.push(pose);
			clip.durations.push(duration);
		}
		clips.push(clip);
		clipNames.set(id, clip.name);
	}

	/**
		It doesn't say which materials have it: link its tracks to `setUVOffset`, `setUVScale` and `setUVRotation` of them
	**/
	function readUVAnimation(id:Int) {
		var clip:AWDClip = {name: readString(), loop: true, stitch: false, durations: [], uvs: []};
		var count = bytes.readUnsignedShort();
		readProperties(null);
		for(_ in 0...count) {
			var m = [for(_ in 0...6) readNumber(false)];
			clip.durations.push(bytes.readUnsignedShort());
			var scaleX = Math.sqrt(m[0] * m[0] + m[1] * m[1]), scaleY = Math.sqrt(m[2] * m[2] + m[3] * m[3]);
			if(m[0] * m[3] < m[1] * m[2]) scaleY = -scaleY;
			clip.uvs.push({
				// Theirs is scaled from the center of the texture
				offset: new Vector2(m[4] + 0.5 - 0.5 * scaleX, m[5] + 0.5 - 0.5 * scaleY),
				scale: new Vector2(scaleX, scaleY),
				rotation: Math.atan2(m[1], m[0])
			});
		}
		clips.push(clip);
		clipNames.set(id, clip.name);
	}

	function readVertexAnimation(id:Int, isPose:Bool) {
		var clipName = readString();
		var geometry = geometries.get(bytes.readInt());
		if(geometry == null || geometry.meshes.length == 0) return;
		var frames = isPose ? 1 : bytes.readUnsignedShort();
		var count = bytes.readUnsignedShort();
		var streams = [for(_ in 0...bytes.readUnsignedShort()) bytes.readUnsignedShort()];
		var p = readProperties([1 => BOOL, 2 => BOOL]);
		var clip:AWDClip = {name: clipName, loop: (p.get(1) ?? 1) != 0, stitch: (p.get(2) ?? 0) != 0, durations: [], geometry: geometry};

		// Each frame is a shape
		var keys = geometry.meshes[0].shapeKeys;
		clip.firstShape = keys.length;
		if(isCached) for(i => key in keys) if(key.name == '$clipName.0') clip.firstShape = i;
		for(f in 0...frames) {
			clip.durations.push(bytes.readUnsignedShort());
			for(m in 0...count) {
				var length = bytes.readInt();
				var next:Int = bytes.position + length;
				if(streams[0] == 1 && !isCached && m < geometry.meshes.length) {
					var original = geometry.vertices[m];
					var vertices = readVectors(FlxMath.minInt(Std.int(length / (doubleGeometry ? 8 : 4)), original.length));
					while(vertices.length < original.length) vertices.push(original[vertices.length]);
					var normals = computeNormals(vertices, geometry.indices[m]);
					geometry.meshes[m].shapeKeys.push(new FoxShapeKey('$clipName.$f', difference(vertices, original), difference(normals, geometry.normals[m])));
				}
				bytes.position = next;
			}
		}
		clips.push(clip);
		clipNames.set(id, clipName);
	}

	static function difference(a:Array<Float>, b:Array<Float>):Float32Array {
		var output = new Float32Array(a.length);
		for(i in 0...a.length) output[i] = a[i] - b[i];
		return output;
	}

	function readAnimator(id:Int) {
		readString();
		var type = bytes.readUnsignedShort();
		var p = readProperties([1 => INT]);
		var set = animationSets.get(bytes.readInt());
		var targets = [for(_ in 0...bytes.readUnsignedShort()) bytes.readInt()];
		var active = bytes.readUnsignedShort();
		if(bytes.readUnsignedByte() != 0 && set != null) autoplay ??= clipNames.get(set[active] ?? 0);
		var skin = skeletons.get(p.get(1) ?? 0);
		if(type == 1 && skin != null) for(target in targets) {
			var group = objects.get(target);
			if(Std.isOfType(group, FoxArmature)) (cast group:FoxArmature).skin = skin;
		}
	}

	//////////////////////////////// AWD1 ////////////////////////////////

	function parseText(text:String) {
		if(text.indexOf("#t:bsp") != -1) throw "BSP trees aren't supported, Away3D can't load them either.";

		var state = "";
		var hasMaterials = false;
		var isMesh = false;
		var matrix:Matrix3D = null;
		var list:Array<{name:String, matrix:Matrix3D, container:Int, bothSides:Bool, texture:String}> = [];
		var data:Array<String> = [];
		var containers:Array<FoxObjectGroup> = [];

		for(line in ~/\r\n|\r|\n/g.split(text)) {
			if(StringTools.startsWith(line, "#")) {
				if(state == line.substr(0, 2)) continue;
				state = line.substr(0, 2);
				if(state == "#f") hasMaterials = line.charAt(3) == "2";
				if(state == "#t") isMesh = line.substr(3, 4) == "mesh";
				continue;
			}
			var values = line.split(",");
			switch(state) {
				case "#o": if(values.length > 1) {
					if(matrix == null) matrix = textMatrix(values);
					else {
						list.push({
							name: values[0],
							matrix: matrix,
							container: Std.parseInt(values[4]) ?? -1,
							bothSides: values[5] == "true",
							texture: hasMaterials && values[12] != "" ? values[12] : null
						});
						matrix = null;
					}
				}
				case "#d": if(line.charAt(1) == ":") data.push(line.substr(2)); // Vertices, UVs and faces
				case "#c": if(values.length > 1 && !isMesh) {
					var group = new FoxObjectGroup();
					group.name = values[13];
					setTransform(group, textMatrix(values));
					(containers[0] ?? scene).add(group);
					containers.push(group);
				}
			}
		}

		for(i => object in list) {
			if(data[i * 3 + 2] == null) break;
			var points = [for(point in data[i * 3].split(",")) point.split("/").map(textNumber)];
			var coords = [for(coord in data[i * 3 + 1].split(",")) coord.split("/").map(textNumber)];
			var faces = data[i * 3 + 2].split(",").map(index -> Std.parseInt('0x$index') ?? 0);

			var vertices:Array<Float> = [];
			var uvs:Array<Float> = [];
			for(f in 0...Std.int(faces.length / 6)) for(corner in 0...3) {
				var point = points[faces[f * 6 + corner]] ?? [0, 0, 0];
				var coord = coords[faces[f * 6 + 3 + corner]] ?? [0, 0];
				vertices.push(point[0]);
				vertices.push(point[1]);
				vertices.push(-point[2]);
				uvs.push(coord[0]);
				uvs.push(1 - coord[1]);
			}
			var geometry:AWDGeometry = {name: object.name, meshes: [], vertices: [], normals: [], indices: [], models: []};
			// Its faces are already on the other side
			addMirroredMesh(geometry, vertices, [for(v in 0...Std.int(vertices.length / 3)) v], uvs, []);

			var texture = object.texture == null ? null : {path: object.texture, bytes: null};
			var material = getMaterial('${object.name}.$i', () -> createMaterial([7 => object.bothSides ? 1 : 0, 13 => 1], texture));
			addModel(i, containers[object.container] ?? scene, object.name, object.matrix, geometry, [material]);
		}
	}

	// Its integer and decimal parts are hexadecimal, but the zeros at the start are apart: -1a.00ff is -26.00255
	static function textNumber(text:String):Float {
		var digits = ~/[1-9a-fA-F][0-9a-fA-F]*/g.map(text, r -> Std.string(Std.parseInt('0x${r.matched(0)}')));
		var number = Std.parseFloat(digits);
		return Math.isNaN(number) ? 0 : number;
	}

	static function textMatrix(values:Array<String>):Matrix3D {
		var v = [for(value in values) Std.parseFloat(value)];
		return mirrorMatrix([v[1], v[5], v[9], v[2], v[6], v[10], v[3], v[7], v[11], v[4], v[8], v[12]]);
	}

	//////////////////////////////// Result ////////////////////////////////

	function finish():AWDData {
		// AWD 2.0 doesn't say which skeleton the models have
		function setSkins(group:FoxObjectGroup) {
			for(object in group.members) {
				if(Std.isOfType(object, FoxArmature)) {
					var armature:FoxArmature = cast object;
					for(member in armature.members) if(Std.isOfType(member, FoxModel)) {
						var hasWeights = (cast member:FoxModel).meshes[0].buffers[FoxVertexBufferType.WEIGHTS]?.loaded == true;
						if(hasWeights && armature.skin == null) armature.skin = skins[0];
					}
				}
				if(Std.isOfType(object, FoxObjectGroup)) setSkins(cast object);
			}
		}
		if(skins.length > 0) setSkins(scene);

		// Away3D's shadows are around what the camera sees, so ours have all of the scene
		var shadowed = [for(light in lights) if(light.shadow && Std.isOfType(light, FoxDirectionalLight)) (cast light:FoxDirectionalLight)];
		if(shadowed.length > 0) {
			var bounds = new BoundingBox();
			scene.update(0);
			scene.computeBounds(bounds);
			for(light in shadowed) {
				light.shadowDistance = Math.max(bounds.extents.length * 2, 1);
				light.shadowNormalBias = light.shadowDistance / 512; // Two pixels of it
			}
		}

		var player:FoxAnimationPlayer = null;
		if(clips.length > 0) {
			for(clip in clips) if(!animations.exists(clip.name)) animations.set(clip.name, createAnimation(clip));
			player = new FoxAnimationPlayer(animations);
			for(skin in skins) player.linkSkin(skin);
			for(clip in clips) if(clip.geometry != null) for(model in clip.geometry.models) {
				if(player.findLink('${clip.geometry.name}:weights', model, "shapeWeights") == -1) player.link('${clip.geometry.name}:weights', model, "shapeWeights");
			}
			scene.animation = player;
			if(autoplay != null) player.play(autoplay);
		}

		// All of them is the same as not choosing them, but then it can get the lights of the scene too
		var count = Lambda.count(lights);
		for(picked in pickedLights) if(picked.lights.length < count) picked.material.lights = picked.lights;

		FoxCache.meshes().set(name, meshes);
		FoxCache.materialLibs().set(name, materials);
		FoxCache.animationLibs().set(name, animations);
		FoxCache.skins().set(name, skins);
		return {meshes: meshes, materials: materials, animations: animations, skins: skins, scenes: [scene], cameras: cameras,
			projectors: [for(projector in projectors) projector], attributes: attributes, metadata: metadata,
			ambientLight: FlxColor.fromRGBFloat(ambientLight.x, ambientLight.y, ambientLight.z)};
	}

	function createAnimation(clip:AWDClip):FoxAnimation {
		var animation = new FoxAnimation(clip.name, 0, clip.loop);
		animation.assetsKey = name;
		var count = clip.durations.length;
		var times:Array<Float> = [0];
		for(duration in clip.durations) times.push(times[times.length - 1] + duration / 1000);
		// The last frame only has a duration when it goes back to the first one
		var last = clip.stitch ? count : count - 1;
		animation.duration = times[last < 0 ? 0 : last];

		if(clip.geometry != null) {
			var weights:FoxAnimationTrack<Array<Float>> = animation.addTrack('${clip.geometry.name}:weights', FoxTrackType.FLOAT_ARRAY);
			var shapes = clip.geometry.meshes[0].shapeKeys.length;
			for(f in 0...last + 1) weights.addFrame(times[f], [for(s in 0...shapes) s == clip.firstShape + f % count ? 1.0 : 0.0]);
			return animation;
		}

		if(clip.uvs != null) {
			var offsets:FoxAnimationTrack<Vector2> = animation.addTrack('${clip.name}:uvOffset', FoxTrackType.VECTOR2);
			var scales:FoxAnimationTrack<Vector2> = animation.addTrack('${clip.name}:uvScale', FoxTrackType.VECTOR2);
			var rotations:FoxAnimationTrack<Float> = animation.addTrack('${clip.name}:uvRotation', FoxTrackType.FLOAT);
			for(f in 0...last + 1) {
				var frame = clip.uvs[f % count];
				offsets.addFrame(times[f], frame.offset);
				scales.addFrame(times[f], frame.scale);
				rotations.addFrame(times[f], frame.rotation);
			}
			return animation;
		}

		var bones = 0;
		for(pose in clip.poses) bones = FlxMath.maxInt(bones, pose.length);
		var skin = skins[0];
		for(other in skins) if(other.bones.length == bones) {
			skin = other;
			break;
		}
		if(skin != null) for(b => bone in skin.bones) {
			var positions:FoxAnimationTrack<Vector3D> = null;
			var rotations:FoxAnimationTrack<Vector3D> = null;
			for(f in 0...last + 1) {
				var pose = clip.poses[f % count];
				var matrix = pose[b];
				if(matrix == null) continue;
				if(positions == null) {
					positions = animation.addTrack('${bone.name}:position', FoxTrackType.VECTOR3D);
					rotations = animation.addTrack('${bone.name}:quaternion', FoxTrackType.QUATERNION);
				}
				positions.addFrame(times[f], matrix.position);
				rotations.addFrame(times[f], FoxMathUtil.quaternionFromMatrix(matrix));
			}
		}
		return animation;
	}

	//////////////////////////////// Values ////////////////////////////////

	static function setTransform(object:FoxObject, matrix:Matrix3D) {
		var position = matrix.position;
		object.setPosition(position.x, position.y, position.z);
		var scale = FoxMathUtil.scaleFromMatrix(matrix);
		if(scale.x == 0 || scale.y == 0 || scale.z == 0) object.setScale(scale.x, scale.y, scale.z);
		else {
			FoxMathUtil.eulerFromMatrix(matrix, object.rotation, scale);
			object.setScale(scale.x, scale.y, scale.z);
		}
	}

	inline function readNumber(isDouble:Bool):Float {
		return isDouble ? bytes.readDouble() : bytes.readFloat();
	}

	function readVectors(count:Int):Array<Float> {
		return [for(i in 0...count) i % 3 == 2 ? -readNumber(doubleGeometry) : readNumber(doubleGeometry)];
	}

	function readMatrix():Matrix3D {
		var values = [for(_ in 0...12) readNumber(doubleMatrices)];
		if(Math.isNaN(values[0])) values = [1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0]; // 3ds Max's exporter does it
		return mirrorMatrix(values);
	}

	// From 3 axes and a position
	static function mirrorMatrix(v:Array<Float>):Matrix3D {
		var matrix = new Matrix3D();
		var raw = matrix.rawData;
		for(axis in 0...4) for(c in 0...3) raw[axis * 4 + c] = v[axis * 3 + c] * ((axis == 2) != (c == 2) ? -1 : 1);
		matrix.rawData = raw;
		return matrix;
	}

	function readString():String {
		return bytes.readUTFBytes(bytes.readUnsignedShort());
	}

	// Only the ones with a type are read
	function readProperties(types:Map<Int, Int>):Map<Int, Dynamic> {
		var length = bytes.readInt();
		var end:Int = bytes.position + length;
		var properties:Map<Int, Dynamic> = new IntMap();
		if(types != null) while(Std.int(bytes.position) < end) {
			var key = bytes.readUnsignedShort();
			var size = bytes.readInt();
			var next:Int = bytes.position + size;
			switch(types.get(key) ?? BYTES) {
				case BOOL: properties.set(key, bytes.readUnsignedByte());
				case SHORT: properties.set(key, bytes.readUnsignedShort());
				case INT: properties.set(key, bytes.readInt());
				case NUMBER:
					if(size <= 8) properties.set(key, readNumber(doubleProperties || size == 8));
					else properties.set(key, [for(_ in 0...Std.int(size / (doubleProperties ? 8 : 4))) readNumber(doubleProperties)]);
				case TEXT: properties.set(key, bytes.readUTFBytes(size));
			}
			bytes.position = next;
		}
		bytes.position = end;
		return properties;
	}

	function skipAttributes() {
		readAttributes("");
	}

	function readAttributes(owner:String) {
		if(Std.int(bytes.bytesAvailable) < 4) return;
		var length = bytes.readInt();
		var end:Int = bytes.position + length;
		if(length <= 0 || length > Std.int(bytes.bytesAvailable)) return;
		while(Std.int(bytes.position) + 8 <= end) {
			bytes.readUnsignedByte(); // Namespace
			var key = readString();
			var type = bytes.readUnsignedByte();
			var size = bytes.readInt();
			var next:Int = bytes.position + size;
			if(size < 0 || next > end) break;
			var value:Dynamic = switch(type) {
				case 1: bytes.readByte();
				case 2: bytes.readShort();
				case 3, 6, 23: bytes.readInt();
				case 4, 21: bytes.readUnsignedByte();
				case 5: bytes.readUnsignedShort();
				case 7: bytes.readFloat();
				case 8: bytes.readDouble();
				case 31: bytes.readUTFBytes(size);
				default: null;
			}
			if(owner != "" && value != null) {
				if(!attributes.exists(owner)) attributes.set(owner, new StringMap());
				attributes.get(owner).set(key, value);
			}
			bytes.position = next;
		}
		bytes.position = end;
	}
}
