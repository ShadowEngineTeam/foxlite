package foxlite.loaders;

import StringTools;
import haxe.Json;
import haxe.io.Path;
import haxe.io.Bytes;
import haxe.ds.IntMap;
import haxe.ds.StringMap;
import haxe.crypto.Base64;
import foxlite.FoxShader;
import foxlite.animation.FoxAnimation;
import foxlite.animation.FoxTrackType;
import foxlite.animation.FoxAnimationTrack;
import foxlite.animation.FoxEaseType;
import foxlite.animation.FoxAnimationPlayer;
import foxlite.culling.BoundingBox;
import foxlite.group.FoxObjectGroup;
import foxlite.material.FoxMaterial;
import foxlite.material.FoxTriangleFace;
import foxlite.material.FoxBlendMode;
import foxlite.math.FoxMathUtil;
import foxlite.mesh.FoxMesh;
import foxlite.mesh.FoxShapeKey;
import foxlite.mesh.buffer.FoxVertexBufferType;
import foxlite.mesh.buffer.FoxVertexBuffer;
import foxlite.mesh.buffer.FoxIndexBuffer;
import foxlite.polyfill.VectorFactory;
import foxlite.renderer.FoxRenderer;
import foxlite.skin.FoxSkinData;
import foxlite.skin.FoxBone;
import foxlite.skin.FoxArmature;
import foxlite.lights.FoxSpotLight;
import foxlite.lights.FoxDirectionalLight;
import foxlite.lights.FoxPointLight;
import foxlite.lights.FoxBaseLight;
import foxlite.FoxObject;
import foxlite.texture.FoxMipFilter;
import foxlite.texture.FoxTextureFilter;
import foxlite.texture.FoxWrapMode;
import foxlite.texture.FoxTexture;

import lime.utils.Float32Array;
import lime.utils.UInt32Array;
import lime.utils.UInt16Array;
import lime.utils.Int16Array;
import lime.utils.Int8Array;
import lime.utils.UInt8ClampedArray;
import lime.utils.ArrayBufferView;
import lime.math.Vector2;
import lime.system.Endian;
import lime.utils.Assets;

import openfl.geom.Vector3D;
import openfl.geom.Matrix3D;
import openfl.utils.ByteArray;
import openfl.display.BitmapData;
import openfl.display3D.textures.Texture;

@dox(hide)
@:noCompletion abstract AccessorComponentType(Int) from Int to Int {
	public inline static final BYTE = 5120;
	public inline static final UNSIGNED_BYTE = 5121;
	public inline static final SHORT = 5122;
	public inline static final UNSIGNED_SHORT = 5123;
	public inline static final UNSIGNED_INT = 5125;
	public inline static final FLOAT = 5126;
}

@dox(hide)
@:noCompletion abstract BufferViewTarget(Int) from Int to Int {
	public inline static final ARRAY_BUFFER = 34962;
	public inline static final ELEMENT_ARRAY_BUFFER = 34963;
}

@dox(hide)
@:noCompletion abstract PrimitiveMode(Int) from Int to Int {
	public inline static final POINTS = 0;
	public inline static final LINES = 1;
	public inline static final LINE_LOOP = 2;
	public inline static final LINE_STRIP = 3;
	public inline static final TRIANGLES = 4;
	public inline static final TRIANGLE_STRIP = 5;
	public inline static final TRIANGLE_FAN = 6;
}

@dox(hide)
@:noCompletion abstract SamplerMagFilter(Int) from Int to Int {
	public inline static final NEAREST = 9728;
	public inline static final LINEAR = 9729;
}

@dox(hide)
@:noCompletion abstract SamplerMinFilter(Int) from Int to Int {
	public inline static final NEAREST = 9728;
	public inline static final LINEAR = 9729;
	public inline static final NEAREST_MIPMAP_NEAREST = 9984;
	public inline static final LINEAR_MIPMAP_NEAREST = 9985;
	public inline static final NEAREST_MIPMAP_LINEAR = 9986;
	public inline static final LINEAR_MIPMAP_LINEAR = 9987;
}

@dox(hide)
@:noCompletion abstract SamplerWrap(Int) from Int to Int {
	public inline static final CLAMP_TO_EDGE = 33071;
	public inline static final MIRRORED_REPEAT = 33648;
	public inline static final REPEAT = 10497;
}

typedef GLTFData = {
	meshes:Array<FoxMesh>, 
	?materials:Map<String, FoxMaterial>, 
	?animations:Map<String, FoxAnimation>, 
	?skins:Array<FoxSkinData>,
	gltf:Dynamic,
	scenes:Array<FoxObjectGroup>,
	?nodes:Map<Int, FoxObject> // The objects and bones of the nodes of the file
}

class FoxGLTFLoader {

	/**
		Loads models, animations and lights from a `.gltf` file, this also includes the `.bin` buffers and textures.

		GLTF models are scenes, this means they have an unique structure models should follow.

		You can use the meshes array, but all meshes will be positioned at the origin. Instead, use the `scenes` property.
		This contains parsed `FoxObjectGroup`s containing the respective objects with
		their respective parent, skin data, animations and so on

		__Note:__ Cache is applied only to foxlite resources such as textures, materials and so on. The gltf aswell as
		its binary buffers will be loaded every time you call this function to refresh the cache if something is missing.
	**/
	public static function load(name:String, ?extraShaderFlags:Array<String>, ?customShaderPath:String):GLTFData {
		var dir:String = Path.directory(name) + '/';

		var gltfJson:Dynamic = FoxLoaderUtil.loadJSON(name);
		if(gltfJson == null) {
			FoxLog.warning('FoxGLTFLoader', 'Could not load $name (Not found.)');
			return null;
		}
		if(gltfJson.asset.version == null || gltfJson.asset.version < "2.0") {
			FoxLog.warning('FoxGLTFLoader', 'GLTF version < 2.0 is not supported! ($name)');
			return null;
		}
		gltfJson.assetsKey = name;
		
		var buffers:Array<ByteArray> = [];
		if(gltfJson.buffers != null) for(i=>buf in (gltfJson.buffers:Array<Dynamic>)) {
			var isDataUrl = StringTools.startsWith(buf.uri, "data:");
			var bufPath = isDataUrl ? buf.uri : StringTools.urlDecode(FoxLoaderUtil.filePath(dir + buf.uri));

			var buffer:ByteArray = null;
			if(!isDataUrl) {
				if(!Assets.exists(bufPath)) {
					buffers.push(null);
					FoxLog.warning('FoxGLTFLoader', 'Buffer $i not found! (Loading: $bufPath)');
					continue;
				}
				buffer = Assets.getBytes(bufPath);
				if(buffer == null) {
					FoxLog.warning('FoxGLTFLoader', 'Could not load buffer $i! (Loading: $bufPath)');
					buffers.push(null);
					continue;
				}
			}
			else { // Load embedded
				var bytes:Bytes = Base64.decode(bufPath.split(',')[1]); 
				buffer = ByteArray.fromBytes(bytes);
			}
			buffers.push(buffer);
		}

		if(buffers.length != 0 && buffers.filter(f -> f == null).length == buffers.length) {
			FoxLog.warning('FoxGLTFLoader', 'Could not load "$name". (All buffers are missing)');
			return null;
		}

		var data = _processData(name, gltfJson, buffers, extraShaderFlags, customShaderPath);
		for(b in buffers) b.clear(); // Free memory
		return data;
	}

	/**
		Loads models, animations and lights from a GLTF binary file `.glb`. This method is identical to `load()`

		__Note:__ Cache is applied only to foxlite resources such as textures, materials and so on. The gltf aswell as
		its binary buffers will be loaded every time you call this function to refresh the cache if something is missing.
	**/
	public static function loadBinary(name:String, ?extraShaderFlags:Array<String>, ?customShaderPath:String):GLTFData {
		var path = FoxLoaderUtil.filePath(name);
		if(!Assets.exists(path)) {
			FoxLog.warning('FoxGLTFLoader', 'Could not load "$name" (Not found.)');
			return null;
		}
		
		var file = readBinary(name, Assets.getBytes(path));
		if(file == null) return null;

		var data = _processData(name, file.json, file.buffers, extraShaderFlags, customShaderPath);
		for(b in file.buffers) b.clear(); // Free memory
		return data;
	}

	@:noCompletion public static function readBinary(name:String, glb:ByteArray):{json:Dynamic, buffers:Array<ByteArray>} {
		if(glb == null || glb.length < 20) {
			FoxLog.warning('FoxGLTFLoader', 'Could not load "$name" (Load error.)');
			return null;
		}
		glb.endian = Endian.LITTLE_ENDIAN;

		// GLB header checks
		if(glb.readUTFBytes(4) != "glTF") {
			FoxLog.warning('FoxGLTFLoader', 'GLB header error! ($name)');
			return null;
		}
		if(glb.readUnsignedInt() < 2) {
			FoxLog.warning('FoxGLTFLoader', 'GLTF version < 2.0 is not supported! ($name)');
			return null;
		}

		// JSON + Binary buffers
		var length:UInt = glb.readUnsignedInt();
		var jsonLength:UInt = glb.readUnsignedInt();
		glb.position += 4; // Skip JSON header

		if(glb.bytesAvailable < jsonLength) {
			FoxLog.warning('FoxGLTFLoader', 'Could not load "$name". Not enough bytes for json chunk. (${glb.bytesAvailable} < $jsonLength)');
			return null;
		}

		var gltfJson:Dynamic = Json.parse(glb.readUTFBytes(jsonLength));
		if(glb.bytesAvailable < 8) return {json: gltfJson, buffers: []};

		var binLength:UInt = glb.readUnsignedInt(); // embedded .bin size
		glb.position += 4; // Skip BIN header

		if(glb.bytesAvailable < binLength) {
			FoxLog.warning('FoxGLTFLoader', 'Could not load "$name". Not enough bytes for binary buffer. (${glb.bytesAvailable} < $binLength)');
			return null;
		}

		var dataArray = Bytes.alloc(binLength);
		glb.readBytes(dataArray, 0, binLength);

		return {json: gltfJson, buffers: [dataArray]};
	}

	static function getParents(gltfJson:Dynamic):Array<Null<Int>> {
		var nodes:Array<Dynamic> = gltfJson.nodes ?? [];
		var parents:Array<Null<Int>> = [for(_ in nodes) null];
		for(i => node in nodes) if(Std.isOfType(node.children, Array)) for(c in (node.children:Array<Int>)) {
			if(parents[c] != null) FoxLog.warning('FoxGLTFLoader', 'Node ${parents[c]} ($c) already has a parent!');
			parents[c] = i;
		}
		return parents;
	}

	/**
		Changes what is allowed in a glTF but isn't supported as it is: names that are missing or repeated,
		matrices instead of components and skins that don't have all the bones that move them
	**/
	static function prepare(gltfJson:Dynamic) {
		function name(items:Array<Dynamic>, prefix:String) {
			var used:StringMap<Bool> = new StringMap();
			if(items != null) for(i => item in items) {
				var name:String = Std.isOfType(item.name, String) ? item.name : '$prefix.${StringTools.lpad(Std.string(i), '0', 3)}';
				var unique = name, number = 1;
				while(used.exists(unique)) unique = '$name.${StringTools.lpad(Std.string(number++), '0', 3)}';
				used.set(unique, true);
				item.name = unique;
			}
		}
		// Without a material they're white
		var white = -1;
		if(gltfJson.meshes != null) for(mesh in (gltfJson.meshes:Array<Dynamic>)) for(prim in (mesh.primitives:Array<Dynamic>)) if(prim.material == null) {
			gltfJson.materials ??= ([]:Array<Dynamic>);
			if(white == -1) white = (gltfJson.materials:Array<Dynamic>).push({name: "Default", pbrMetallicRoughness: {metallicFactor: 0}}) - 1;
			prim.material = white;
		}
		gltfJson.nodes ??= ([]:Array<Dynamic>);
		name(gltfJson.nodes, "Node");
		name(gltfJson.materials, "Material");
		name(gltfJson.animations, "Animation");

		for(node in (gltfJson.nodes:Array<Dynamic>)) if(node.matrix != null) {
			var matrix = new Matrix3D();
			var a = matrix.rawData.__array;
			for(i in 0...16) a[i] = (node.matrix[i]:Float);
			var parts = matrix.decompose(cast 2), rotation = parts[1], scale = parts[2];
			node.translation = [a[12], a[13], a[14]];
			node.rotation = [rotation.x, rotation.y, rotation.z, rotation.w];
			node.scale = [scale.x, scale.y, scale.z];
		}

		var parents = getParents(gltfJson);
		if(gltfJson.skins != null) for(s => skin in (gltfJson.skins:Array<Dynamic>)) {
			var joints:Array<Int> = skin.joints;
			var tops = joints.filter(j -> parents[j] == null || !joints.contains(parents[j]));
			var models = [for(i => node in (gltfJson.nodes:Array<Dynamic>)) if(node.skin == s) i];
			// Usually the bones are next to their models
			if(tops.length == 1 && !Lambda.exists(models, m -> parents[m] != parents[tops[0]])) continue;

			// All that moves the bones becomes a bone, then the models don't need to be in any place
			skin.isGlobal = true;
			for(top in tops) {
				var node = parents[top];
				while(node != null && !joints.contains(node)) {
					joints.push(node);
					node = parents[node];
				}
			}
		}
	}

	/**
		Reads the values of an accessor, with everything that they can have: gaps between them, integers and sparse ones
	**/
	static function readAccessor(gltfJson:Dynamic, buffers:Array<ByteArray>, accessor:Dynamic):Float32Array {
		var components = getComponents(accessor.type);
		var type:Int = accessor.componentType;

		#if !js
		// They use the memory of the file if they can, it's already kept for the vertex buffers
		var view:Dynamic = accessor.bufferView == null ? null : gltfJson.bufferViews[accessor.bufferView];
		if(type == AccessorComponentType.FLOAT && accessor.sparse == null && view != null && buffers[view.buffer] != null && (view.byteStride == null || view.byteStride == components * 4)) {
			var output:ArrayBufferView = new Float32Array(null, buffers[view.buffer]);
			output.length = (accessor.count:Int) * components;
			output.byteLength = output.length * 4;
			output.byteOffset = (view.byteOffset ?? 0) + (accessor.byteOffset ?? 0);
			return cast output;
		}
		#end

		var output = new Float32Array((accessor.count:Int) * components);

		function read(bufferView:Int, offset:Int, type:Int, components:Int, count:Int, write:(index:Int, component:Int, value:Float)->Void) {
			var view:Dynamic = gltfJson.bufferViews[bufferView];
			var bytes:Bytes = buffers[view.buffer];
			if(bytes == null) return;
			var size = getComponentSize(type);
			var stride:Int = view.byteStride ?? size * components;
			offset += view.byteOffset ?? 0;
			var normalized = accessor.normalized == true;
			for(i in 0...count) for(c in 0...components) {
				var position = offset + i * stride + c * size;
				var value:Float = switch(type) {
					case AccessorComponentType.BYTE: ((bytes.get(position) << 24) >> 24) / (normalized ? 127 : 1);
					case AccessorComponentType.UNSIGNED_BYTE: bytes.get(position) / (normalized ? 255 : 1);
					case AccessorComponentType.SHORT: ((bytes.getUInt16(position) << 16) >> 16) / (normalized ? 32767 : 1);
					case AccessorComponentType.UNSIGNED_SHORT: bytes.getUInt16(position) / (normalized ? 65535 : 1);
					case AccessorComponentType.UNSIGNED_INT: bytes.getInt32(position);
					default: bytes.getFloat(position);
				}
				write(i, c, normalized ? Math.max(value, -1) : value);
			}
		}

		if(accessor.bufferView != null) read(accessor.bufferView, accessor.byteOffset ?? 0, type, components, accessor.count, (i, c, value) -> output[i * components + c] = value);

		// Values that replace some of the others
		var sparse:Dynamic = accessor.sparse;
		if(sparse != null) {
			var indices:Array<Int> = [];
			var normalized = accessor.normalized;
			accessor.normalized = false;
			read(sparse.indices.bufferView, sparse.indices.byteOffset ?? 0, sparse.indices.componentType, 1, sparse.count, (i, _, value) -> indices[i] = Std.int(value));
			accessor.normalized = normalized;
			read(sparse.values.bufferView, sparse.values.byteOffset ?? 0, type, components, sparse.count, (i, c, value) -> output[indices[i] * components + c] = value);
		}
		return output;
	}

	static function getComponents(type:String):Int {
		return switch(type) {
			case "VEC2": 2;
			case "VEC3": 3;
			case "VEC4", "MAT2": 4;
			case "MAT3": 9;
			case "MAT4": 16;
			default: 1;
		}
	}

	static function getComponentSize(type:Int):Int {
		return switch(type) {
			case AccessorComponentType.SHORT, AccessorComponentType.UNSIGNED_SHORT: 2;
			case AccessorComponentType.UNSIGNED_INT, AccessorComponentType.FLOAT: 4;
			default: 1;
		}
	}

	@:noCompletion public static function _processData(name:String, gltfJson:Dynamic, buffers:Array<ByteArray>, ?extraShaderFlags:Array<String>, ?customShaderPath:String):GLTFData {
		final cacheKey:String = name + '-' + customShaderPath + '-' + extraShaderFlags?.join(";");

		var directory = Path.directory(name) + '/';
		if(extraShaderFlags == null) extraShaderFlags = [];
		prepare(gltfJson);
		if(customShaderPath == null) customShaderPath = FoxShader.BASIC;

		var accessors:Array<Dynamic> = gltfJson.accessors;
		var bufferViews:Array<Dynamic> = gltfJson.bufferViews;

		var meshes:Array<FoxMesh> = FoxCache.meshes().get(cacheKey) ?? [];
		var materials:Map<String, FoxMaterial> = FoxCache.materialLibs().get(cacheKey);
		var textures:Array<FoxTexture> = [];
		var materialArray:Array<FoxMaterial> = [];

		var shaderFlags:Array<String> = [];
		function addFlag(f:String) {
			if(!shaderFlags.contains(f)) shaderFlags.push(f);
		}

		// Preload
		if(gltfJson.textures != null) for(tex in (gltfJson.textures:Array<Dynamic>)) {
			var image:Dynamic = gltfJson.images[tex.source];

			var isBuffer = Std.isOfType(image?.bufferView, Int);
			var isDataUrl = image?.uri != null && StringTools.startsWith(image.uri, "data:");
			
			if(image?.uri != null || isBuffer) {
				var sampler:Dynamic = tex.sampler == null ? {} : gltfJson.samplers[tex.sampler];
				
				var mipmaps:Bool = 
					!(sampler.minFilter == SamplerMinFilter.LINEAR || 
					sampler.minFilter == SamplerMinFilter.NEAREST);

				var params = {
					wrapMode: FoxWrapMode.REPEAT,
					filter: sampler.magFilter == SamplerMagFilter.NEAREST ? FoxTextureFilter.NEAREST : FoxTextureFilter.LINEAR,
					mipFilter: switch(sampler.minFilter:Int) {
						case SamplerMinFilter.LINEAR_MIPMAP_LINEAR,
							 SamplerMinFilter.LINEAR_MIPMAP_NEAREST:
							 	FoxMipFilter.MIPLINEAR;
						case SamplerMinFilter.NEAREST_MIPMAP_LINEAR,
							 SamplerMinFilter.NEAREST_MIPMAP_NEAREST:
							 	FoxMipFilter.MIPNEAREST;
						default: FoxMipFilter.MIPNONE;
					}
				};

				if(sampler.wrapS != null && sampler.wrapT != null) {
					var repeatU = sampler.wrapS != SamplerWrap.CLAMP_TO_EDGE;
					var repeatV = sampler.wrapT != SamplerWrap.CLAMP_TO_EDGE;
					
					if(repeatU && repeatV) params.wrapMode = FoxWrapMode.REPEAT;
					else if(repeatU) params.wrapMode = FoxWrapMode.REPEAT_U_CLAMP_V;
					else if(repeatV) params.wrapMode = FoxWrapMode.CLAMP_U_REPEAT_V;
					else params.wrapMode = FoxWrapMode.CLAMP;
				}

				image.name = name + ':' + (image.name ?? 'Image_${tex.source+1}');

				var texture:FoxTexture = null;
				if(!isBuffer) {
					var imagePath = isDataUrl ? image.uri : StringTools.urlDecode(FoxLoaderUtil.filePath(directory + Std.string(image.uri)));
					texture = FoxTexture.fromImageRaw(imagePath, mipmaps, cast 1, params) ?? FoxRenderer.MISSING_TEXTURE;
				}
				else {
					var view = bufferViews[image.bufferView];
					texture = FoxTexture.fromImageBytes(image.name, (buffers[view.buffer]:Bytes).sub(view.byteOffset ?? 0, view.byteLength), params);
				}
				textures.push(texture);
			}
			else textures.push(null);
		}

		if(gltfJson.materials != null && materials == null) {
			materials = new StringMap();
			// If only some of its models have colors, it can't use them
			var colored:IntMap<Bool> = new IntMap();
			if(gltfJson.meshes != null) for(mesh in (gltfJson.meshes:Array<Dynamic>)) for(prim in (mesh.primitives:Array<Dynamic>)) if(prim.material != null)
				colored.set(prim.material, prim.attributes.COLOR_0 != null && colored.get(prim.material) != false);
			for(m => mat in (gltfJson.materials:Array<Dynamic>)) {
				shaderFlags = extraShaderFlags.copy();
				if(colored.get(m) == true) addFlag("VERTEX_COLORS");
				var material = new FoxMaterial();
				material.assetsKey = mat.name;
				if(Std.isOfType(mat.doubleSided, Bool)) material.culling = mat.doubleSided ? FoxTriangleFace.NONE : FoxTriangleFace.BACK;
				
				if(Std.isOfType(mat.alphaMode, String)) switch(mat.alphaMode:String) {
					case "OPAQUE": addFlag("NO_ALPHA_SCISSOR");
					case "BLEND": material.blendMode = FoxBlendMode.MIX;
					case "MASK": material.alphaScissor = 0.5;
				}

				if(Std.isOfType(mat.alphaCutoff, Float) || Std.isOfType(mat.alphaCutoff, Int))
					material.alphaScissor = mat.alphaCutoff;

				if(mat.alphaMode == "BLEND" && material.alphaScissor <= 0)
					material.alphaScissor = 0.05;
				
				if(mat.emissiveTexture != null) {
					addFlag("EMISSIVE_MAP");
					var tex = textures[mat.emissiveTexture.index];
					if(tex != null) material.textures.set("emissiveMap", tex);
				}

				if(Std.isOfType(mat.emissiveFactor, Array)) {
					var f:Array<Float> = mat.emissiveFactor;
					material.params.set("uEmissive", f.copy());
				}
				else material.params.set("uEmissive", [0, 0, 0]);

				if(mat.normalTexture != null) {
					addFlag("NORMAL_MAP");
					if((mat.normalTexture.scale ?? 1.0) != 1) {
						addFlag("NORMAL_SCALE");
						material.params.set("normalScale", mat.normalTexture.scale);
					}
					var tex = textures[mat.normalTexture.index];
					if(tex != null) material.textures.set("normalMap", tex);
				}

				var pbr:Dynamic = mat.pbrMetallicRoughness;

				material.setMetallic(pbr?.metallicFactor ?? 1.0);
				material.setRoughness(pbr?.roughnessFactor ?? 1.0);

				if(pbr?.baseColorFactor != null) {
					var c = pbr?.baseColorFactor;
					material.params.set("color", c);
				}

				if(pbr?.metallicRoughnessTexture != null) {
					addFlag("ORM_MAP");
					var tex = textures[pbr.metallicRoughnessTexture.index];
					if(tex != null) material.textures.set("ormMap", tex);
				}

				if(pbr?.baseColorTexture != null) {
					var tex = textures[pbr.baseColorTexture.index];
					if(tex != null) material.textures.set("bitmap", tex);
					shaderFlags.remove("SOLID");
				}
				else addFlag("SOLID");

				// Extensions
				var KHR_materials_specular:Dynamic = mat.extensions?.KHR_materials_specular;
				var KHR_materials_emissive_strength:Dynamic = mat.extensions?.KHR_materials_emissive_strength;
				var KHR_materials_unlit:Dynamic = mat.extensions?.KHR_materials_unlit;

				if(KHR_materials_unlit != null) {
					addFlag("UNSHADED");
					material.setMetallic(0); // Metals are darkened even without lights
				}

				if(KHR_materials_specular?.specularColorFactor != null) {
					var spec = KHR_materials_specular.specularColorFactor;
					material.setSpecularLevels(spec[0], spec[1], spec[2]);
				}

				var hasEmissiveStrength = Std.isOfType(KHR_materials_emissive_strength?.emissiveStrength, Float) || Std.isOfType(KHR_materials_emissive_strength?.emissiveStrength, Int);
				var em = material.params.get("uEmissive");
				if(em != null) {
					if(hasEmissiveStrength) {
						var s:Float = KHR_materials_emissive_strength.emissiveStrength;
						em[0] *= s;
						em[1] *= s;
						em[2] *= s;
					}
				}

				// Compile shader
				material.shader = FoxShader.fromAsset(customShaderPath, shaderFlags);

				materials.set(mat.name, material);
				materialArray.push(material);
			}
			FoxCache.materialLibs().set(cacheKey, materials);
		}
		else if(materials != null) for(mat in (gltfJson.materials:Array<Dynamic>)) materialArray.push(materials.get(mat.name));

		if(meshes.length == 0 && gltfJson.meshes != null) {
			for(gltfMesh in (gltfJson.meshes:Array<Dynamic>)) {
				for(i=>prim in (gltfMesh.primitives:Array<Dynamic>)) {
					var mesh = new FoxMesh();
					var meshAttributes:IntMap<String> = new IntMap();
					var skip = false;

					for(attrib in Reflect.fields(prim.attributes)) meshAttributes.set(Reflect.field(prim.attributes, attrib), attrib.toUpperCase());
					if(prim.indices != null) meshAttributes.set(prim.indices, "INDICES");
					
					for(attribIndex=>attrib in meshAttributes) {
						var accessor:Dynamic = accessors[attribIndex];
						var view:Dynamic = accessor.bufferView == null ? null : bufferViews[accessor.bufferView];
						var buffer:ByteArray = view == null ? null : buffers[view.buffer];
						if(buffer == null && accessor.sparse == null) {
							FoxLog.warning('FoxGLTFLoader', 'Buffer ${view?.buffer} not found for mesh $i/$attrib, skipping!');
							skip = true;
							break;
						}

						var count:Int = accessor.count;
						var dataPerVertex:Int = getComponents(accessor.type);
						count *= dataPerVertex;

						var bufferType:Null<Int> = switch(attrib) {
							case "POSITION": FoxVertexBufferType.VERTICES;
							case "NORMAL": FoxVertexBufferType.NORMALS;
							case "TANGENT": FoxVertexBufferType.TANGENTS;
							case "TEXCOORD_0": FoxVertexBufferType.UVS;
							case "JOINTS_0": FoxVertexBufferType.BONE_INDICES;
							case "WEIGHTS_0": FoxVertexBufferType.WEIGHTS;
							case "COLOR_0": FoxVertexBufferType.COLORS;
							case "INDICES": FoxVertexBufferType.INDICES;
							case "_SKIN_CENTER": FoxVertexBufferType.SKIN_CENTERS;
							case "_SKIN_OFFSET": FoxVertexBufferType.SKIN_OFFSETS;
							default: continue;
						}

						var stride:Int = getComponentSize(accessor.componentType);

						// They're read one by one if they aren't together
						var isSeparate = accessor.sparse != null || (view.byteStride != null && view.byteStride != stride * dataPerVertex);
						var dataArray:ArrayBufferView = isSeparate && attrib != "INDICES" ? readAccessor(gltfJson, buffers, accessor) : switch(accessor.componentType:Int) {
							case AccessorComponentType.BYTE: new Int8Array(#if js count #else null, buffer #end);
							case AccessorComponentType.UNSIGNED_BYTE: new UInt8ClampedArray(#if js count #else null, buffer #end);
							case AccessorComponentType.SHORT: new Int16Array(#if js count #else null, buffer #end);
							case AccessorComponentType.UNSIGNED_SHORT: new UInt16Array(#if js count #else null, buffer #end);
							case AccessorComponentType.UNSIGNED_INT: new UInt32Array(#if js count #else null, buffer #end);
							case AccessorComponentType.FLOAT: new Float32Array(#if js count #else null, buffer #end);
							default: null;
						}

						// Write data
						if(!isSeparate || attrib == "INDICES") {
						#if js

						var blitBuffer:Bytes = Bytes.ofData(dataArray.buffer);
						if(buffer != null) blitBuffer.blit(0, buffer, (view.byteOffset ?? 0) + (accessor.byteOffset ?? 0), dataArray.byteLength);

						#else

						// Native doesn't need blitting, we can just use the buffer pointer
						dataArray.byteLength = count * stride;
						dataArray.length = count;
						dataArray.byteOffset = (view.byteOffset ?? 0) + (accessor.byteOffset ?? 0);
						
						#end
						}

						var gpuBuffer:FoxVertexBuffer = attrib == "INDICES" ? new FoxIndexBuffer(accessor.count, dataPerVertex) : new FoxVertexBuffer(accessor.count, dataPerVertex);
						gpuBuffer.uploadFromTypedArray(dataArray);
						if(accessor.normalized == true && (!isSeparate || attrib == "INDICES")) gpuBuffer.normalized = true;
						mesh.buffers[bufferType] = gpuBuffer;

						if(mesh.bounds == null && attrib == "POSITION") {
							// Add precalculated bounds aswell
							var min:Array<Float> = accessor.min;
							var max:Array<Float> = accessor.max;
							mesh.bounds = new BoundingBox();
							mesh.bounds.fromExtents(
								new Vector3D(min[0], min[1], min[2]),
								new Vector3D(max[0], max[1], max[2])
							);
						}
					}
					if(!skip && prim.indices == null) {
						var count = mesh.buffers[FoxVertexBufferType.VERTICES].count;
						mesh.buffers[FoxVertexBufferType.INDICES] = new FoxIndexBuffer(count, 1);
						mesh.setIndexBufferBig([for(i in 0...count) i]);
					}
					if(!skip && prim.material != null && gltfJson.materials[prim.material].normalTexture != null) addTangents(mesh);
					var shapeNames:Array<String> = cast gltfMesh.extras?.targetNames ?? ([]:Array<Dynamic>);
					if(prim.targets != null && !skip) for(t => target in (prim.targets:Array<Dynamic>)) {
						var offsets = (attrib:String) -> {
							var index:Null<Int> = Reflect.field(target, attrib);
							index == null ? null : readAccessor(gltfJson, buffers, accessors[index]);
						}
						mesh.shapeKeys.push(new FoxShapeKey(shapeNames[t] ?? 'Shape.$t', offsets("POSITION"), offsets("NORMAL"), offsets("TANGENT"), offsets("TEXCOORD_0")));
					}
					if(Std.isOfType(prim.material, Int)) mesh.material = materialArray[prim.material];
					var mode:Int = prim.mode ?? PrimitiveMode.TRIANGLES;
					if(!skip && mesh.material != null && mode >= PrimitiveMode.LINES && mode <= PrimitiveMode.LINE_STRIP) {
						// The render mode is in the material
						mesh.material = mesh.material.copy();
						mesh.material.renderMode = mode == PrimitiveMode.LINES ? FoxRenderer.LINES : FoxRenderer.LINE_STRIP;
						if(mode == PrimitiveMode.LINE_LOOP) {
							var source = mesh.buffers[FoxVertexBufferType.INDICES];
							var read = source.getReader(false);
							var indices = [for(i in 0...source.count) Std.int(read(i))];
							indices.push(indices[0]);
							mesh.buffers[FoxVertexBufferType.INDICES] = new FoxIndexBuffer(indices.length, 1);
							mesh.setIndexBufferBig(indices);
						}
					}
					meshes.push(mesh);
				}
			}
			FoxCache.meshes().set(cacheKey, meshes);
		}
		
		var nodes:Array<Dynamic> = gltfJson.nodes;
		var parent = getParents(gltfJson);

		var skins:Array<FoxSkinData> = FoxCache.skins().get(cacheKey) ?? [];
		// Skinning
		if(gltfJson.skins != null && skins.length == 0) {
			// Temporary vectors for Quaternion -> Euler conversion
			for(skin in (gltfJson.skins:Array<Dynamic>)) {
				var accessor:Dynamic = null;
				var view:Dynamic = null;
				var buffer:ByteArray = null;

				var inverseMat:Matrix3D = null;

				// inverseBindMatrices can be optional
				if(skin.inverseBindMatrices != null) {
					accessor = accessors[skin.inverseBindMatrices];
					view = bufferViews[accessor.bufferView];
					buffer = buffers[view.buffer];
				}

				var skinData = new FoxSkinData();

				var gltfJoints:Array<Int> = skin.joints;
				for(idx=>joint in gltfJoints) {
					inverseMat = new Matrix3D();
					if(accessor != null && idx < accessor.count) {
						var a = inverseMat.rawData.__array;
						for(i in 0...16) {
							buffer.position = (view.byteOffset ?? 0) + (accessor.byteOffset ?? 0) + (i+idx*16)*4;
							a[i] = buffer.readFloat();
						}
					}
					var bone = new FoxBone(inverseMat);
					var node:Dynamic = nodes[joint];
					bone.name = node.name;
					if(Std.isOfType(node.translation, Array)) bone.setPosition(node.translation[0], node.translation[1], node.translation[2]);
					if(Std.isOfType(node.scale, Array)) bone.setScale(node.scale[0], node.scale[1], node.scale[2]);
					if(Std.isOfType(node.rotation, Array)) {
						bone.rotation.setTo(node.rotation[0], node.rotation[1], node.rotation[2]);
						bone.rotation.w = node.rotation[3];
						FoxMathUtil.eulerFromQuaternion(bone.rotation, bone.rotation);
					}
					skinData.addBone(bone, -1);
				}
				for(idx => joint in gltfJoints) skinData.reparentBone(idx, parent[joint] == null ? -1 : gltfJoints.indexOf(parent[joint]));
				skins.push(skinData);
			}
			FoxCache.skins().set(cacheKey, skins);
		}

		var animations:StringMap<FoxAnimation> = FoxCache.animationLibs().get(cacheKey);

		if(gltfJson.animations != null && animations == null) {
			animations = new StringMap();
			for(anim in (gltfJson.animations:Array<Dynamic>)) {
				var animation = new FoxAnimation(anim.name);
				var trackType:FoxTrackType = -1;
				for(channel in (anim.channels:Array<Dynamic>)) {
					var sampler:Dynamic = anim.samplers[channel.sampler];
					var interpolation:FoxEaseType = sampler.interpolation == "STEP" ? FoxEaseType.ZERO : FoxEaseType.LINEAR;
					var node:Dynamic = nodes[channel.target.node];
					var path:String = channel.target.path;

					var accessorIn:Dynamic = accessors[sampler.input];	// Times
					var accessorOut:Dynamic = accessors[sampler.output]; // Values

					var viewIn:Dynamic = bufferViews[accessorIn.bufferView];
					var viewOut:Dynamic = bufferViews[accessorOut.bufferView];

					var bufferIn:ByteArray = buffers[viewIn.buffer];
					var bufferOut:ByteArray = buffers[viewOut.buffer];

					if(bufferIn == null || bufferOut == null) {
						FoxLog.warning('FoxGLTFLoader', 'Buffers ${viewIn.buffer} and/or ${viewOut.buffer} not found for animation track "${node.name}:$path", skipping!');
						if(viewIn.buffer == viewOut.buffer) break;
						else continue;
					}

					animation.duration = Math.max(animation.duration, accessorIn.max[0]);

					trackType = switch(accessorOut.type:String) {
						case "SCALAR": path == "weights" ? FoxTrackType.FLOAT_ARRAY : FoxTrackType.FLOAT;
						case "VEC2": FoxTrackType.VECTOR2;
						case "VEC3": FoxTrackType.VECTOR3D;
						case "VEC4": path == "rotation" ? FoxTrackType.QUATERNION : FoxTrackType.VECTOR4;
						//case "MAT2": FoxTrackType.MATRIX2;
						//case "MAT3": FoxTrackType.MATRIX3;
						case "MAT4": FoxTrackType.MATRIX4;
						default: continue;
					};

					var times = readAccessor(gltfJson, buffers, accessorIn);
					var values = readAccessor(gltfJson, buffers, accessorOut);
					inline function readValueNorm(pos:Int):Float return values[pos];

					// Each frame of a cubic spline has tangents before and after its value, which aren't used
					var isSpline = sampler.interpolation == "CUBICSPLINE";
					var valuesPerFrame = Std.int(values.length / accessorIn.count / (isSpline ? 3 : 1));

					path = StringTools.replace(path, "translation", "position");
					path = StringTools.replace(path, "rotation", "quaternion"); // We'll be using quat interpolation
					var track:FoxAnimationTrack<Any> = animation.addTrack('${node.name}:$path', trackType);
					var outPos:Int = 0;
					for(i in 0...accessorIn.count) {
						var time:Float = times[i];
						if(isSpline) outPos = (i * 3 + 1) * valuesPerFrame;
						switch(trackType) {
							case FoxTrackType.FLOAT_ARRAY: {
								track.addFrame(time, [for(_ in 0...valuesPerFrame) readValueNorm(outPos++)], interpolation);
							};
							case FoxTrackType.FLOAT: {
								track.addFrame(time, readValueNorm(outPos++), interpolation);
							};
							case FoxTrackType.VECTOR2: {
								var x = readValueNorm(outPos++);
								var y = readValueNorm(outPos++);
								track.addFrame(time, new Vector2(x, y), interpolation);
							};
							case FoxTrackType.VECTOR3D: {
								var x = readValueNorm(outPos++);
								var y = readValueNorm(outPos++);
								var z = readValueNorm(outPos++);
								track.addFrame(time, new Vector3D(x, y, z), interpolation);
							};
							case FoxTrackType.VECTOR4, FoxTrackType.QUATERNION: {
								var v = new Vector3D(
									readValueNorm(outPos++),
									readValueNorm(outPos++),
									readValueNorm(outPos++),
									readValueNorm(outPos++)
								);
								track.addFrame(time, v, interpolation);
							};
							case FoxTrackType.MATRIX4: {
								var matrix = new Matrix3D();
								var a = matrix.rawData.__array;
								for(i in 0...16) a[i] = readValueNorm(outPos++);
								track.addFrame(time, matrix, interpolation);
							};
						}
					}
				}

				animations.set(anim.name, animation);
			}
			FoxCache.animationLibs().set(cacheKey, animations);
		}

		var data:GLTFData = {
			meshes: meshes,
			materials: materials,
			skins: skins,
			animations: animations,
			gltf: gltfJson,
			scenes: null
		};
		data.scenes = buildScenes(data);

		return data;
	}

	// Normal maps need them, but files can leave them out
	static function addTangents(mesh:FoxMesh) {
		if(mesh.buffers[FoxVertexBufferType.TANGENTS] != null) return;
		function read(type:FoxVertexBufferType):Array<Float> {
			var buffer = mesh.buffers[type];
			if(buffer == null) return null;
			var reader = buffer.getReader(buffer.normalized);
			return [for(i in 0...buffer.count * buffer.components) reader(i)];
		}
		var vertices = read(FoxVertexBufferType.VERTICES), uvs = read(FoxVertexBufferType.UVS), normals = read(FoxVertexBufferType.NORMALS);
		if(vertices == null || uvs == null || normals == null) return;
		var indexBuffer = mesh.buffers[FoxVertexBufferType.INDICES], index = indexBuffer?.getReader(false);
		var indices = index == null ? [for(i in 0...Std.int(vertices.length / 3)) i] : [for(i in 0...indexBuffer.count) Std.int(index(i))];
		var tangents = FoxMesh.computeTangents(vertices, uvs, normals, indices);
		if(tangents == null) return;
		for(v in 0...Std.int(tangents.length / 4)) {
			var x = tangents[v * 4], y = tangents[v * 4 + 1], z = tangents[v * 4 + 2];
			if(x * x + y * y + z * z > 1e-12) continue;
			// Parts without a place in the texture, any direction works
			var isX = Math.abs(normals[v * 3]) < 0.9;
			tangents[v * 4] = isX ? 1 : 0;
			tangents[v * 4 + 1] = isX ? 0 : 1;
			tangents[v * 4 + 2] = 0;
			tangents[v * 4 + 3] = 1;
		}
		mesh.buffers[FoxVertexBufferType.TANGENTS] = new FoxVertexBuffer(Std.int(tangents.length / 4), 4);
		mesh.setBuffer(FoxVertexBufferType.TANGENTS, tangents);
	}

	/**
		Builds `FoxObjectGroup`s containing models, meshes and lights from GLTF data
	**/
	public static function buildScenes(gltf:GLTFData):Array<FoxObjectGroup> {
		var groups:Array<FoxObjectGroup> = [];
		if(gltf?.gltf == null) return groups;
		var nodes:Array<Dynamic> = gltf.gltf.nodes;
		var skins:Array<Dynamic> = gltf.gltf.skins ?? [];
		var scenes:Array<Dynamic> = gltf.gltf.scenes;
		// For lights
		var KHR_lights_punctual:Dynamic = gltf.gltf.extensions?.KHR_lights_punctual;

		// Skinned meshes, animations and objects
		var armatures:Array<FoxArmature> = skins.map(f -> new FoxArmature());
		var linkMapping:IntMap<FoxObject> = new IntMap();
		var bones:IntMap<FoxBone> = new IntMap();
		for(s => skin in skins) for(i => joint in (skin.joints:Array<Int>)) if(!bones.exists(joint)) bones.set(joint, gltf.skins[s].bones[i]);
		gltf.nodes = [for(i => bone in bones) i => (bone:FoxObject)];

		function hasModels(node:Dynamic):Bool {
			if(node.mesh != null || node.extensions?.KHR_lights_punctual != null) return true;
			return node.children != null && Lambda.exists((node.children:Array<Int>), c -> hasModels(nodes[c]));
		}

		// Each glTF mesh can have many of ours
		var meshStart:Array<Int> = [];
		var meshCount = 0;
		if(gltf.gltf.meshes != null) for(mesh in (gltf.gltf.meshes:Array<Dynamic>)) {
			meshStart.push(meshCount);
			meshCount += (mesh.primitives:Array<Dynamic>).length;
		}
		
		if(scenes != null) for(idx=>scene in scenes) {
			var group = new FoxObjectGroup();
			group.name = scene.name;

			// What is attached to the bones, they go last to use where the bones are in the current frame
			var attachments:Array<FoxObjectGroup> = [];

			function process(node:Dynamic, parent:FoxObjectGroup, nodeIndex:Int) {
				if(bones.exists(nodeIndex)) { // Already built
					if(node.children != null) for(c in (node.children:Array<Int>)) {
						if(bones.exists(c)) process(nodes[c], parent, c);
						else if(hasModels(nodes[c])) {
							var attachment = new FoxObjectGroup();
							attachment.name = node.name;
							attachment.parent = bones.get(nodeIndex);
							attachments.push(attachment);
							process(nodes[c], attachment, c);
						}
					}
					return;
				}

				var parentGroup:FoxObjectGroup = parent;
				if(node.mesh != null) {
					var model = new FoxModel();
					model.name = node.name;
					var gltfMesh:Dynamic = gltf.gltf.meshes[node.mesh];
					model.meshes = [for(i in 0...(gltfMesh.primitives:Array<Dynamic>).length) {
						var mesh = gltf.meshes[meshStart[node.mesh] + i];
						mesh.shapeKeys.length > 0 ? mesh.copy() : mesh; // Each model has its own shape
					}];
					var weights:Array<Float> = node.weights ?? gltfMesh.weights;
					if(weights != null) model.shapeWeights = weights.copy();
					if(node.skin == null) { // Only the bones move the others
						if(Std.isOfType(node.translation, Array)) model.setPosition(node.translation[0], node.translation[1], node.translation[2]);
						if(Std.isOfType(node.rotation, Array)) model.setRotationQuaternion(node.rotation[0], node.rotation[1], node.rotation[2], node.rotation[3]);
						if(Std.isOfType(node.scale, Array)) model.setScale(node.scale[0], node.scale[1], node.scale[2]);
					}
					if(node.skin != null) {
						// Add to the armature parent instead
						var armature = armatures[node.skin];
						armature.skin = gltf.skins[node.skin];
						armature.add(model);
						(skins[node.skin].isGlobal == true ? group : parent).add(armature); // Add to group once
					}
					else parent.add(model);
					linkMapping.set(nodeIndex, model);
				}
				else if(node.extensions?.KHR_lights_punctual != null) {
					var lightData = KHR_lights_punctual.lights[node.extensions?.KHR_lights_punctual.light];
					var light:FoxBaseLight = switch(lightData.type) {
						case "directional": new FoxDirectionalLight();
						case "point": new FoxPointLight();
						case "spot": new FoxSpotLight(0, 0, 0, 0xFFFFFFFF, 1, 5, 1, lightData.outerConeAngle * FoxMathUtil.radToDeg);
						default: null;
					}
					if(light != null) {
						if(Std.isOfType(lightData?.color, Array)) light.color.setTo(lightData.color[0], lightData.color[1], lightData.color[2]);
						if(Std.isOfType(node.translation, Array)) light.setPosition(node.translation[0], node.translation[1], node.translation[2]);
						if(Std.isOfType(node.rotation, Array)) light.setRotationQuaternion(node.rotation[0], node.rotation[1], node.rotation[2], node.rotation[3]);
						light.name = node.name;
						parent.add(light);
						linkMapping.set(nodeIndex, light);
					}
				}
				else {
					parentGroup = new FoxObjectGroup();
					parentGroup.name = node.name;
					if(Std.isOfType(node.translation, Array)) parentGroup.setPosition(node.translation[0], node.translation[1], node.translation[2]);
					if(Std.isOfType(node.rotation, Array)) parentGroup.setRotationQuaternion(node.rotation[0], node.rotation[1], node.rotation[2], node.rotation[3]);
					if(Std.isOfType(node.scale, Array)) parentGroup.setScale(node.scale[0], node.scale[1], node.scale[2]);
					parent.add(parentGroup);
					linkMapping.set(nodeIndex, parentGroup);
				}

				if(node.children != null) for(c in (node.children:Array<Dynamic>)) {
					var child:Dynamic = nodes[c];
					process(child, parentGroup, c);
				}
			}
			
			if(scene.nodes != null) for(sceneNode in (scene.nodes:Array<Dynamic>)) {
				process(nodes[sceneNode], group, sceneNode);
			}
			for(attachment in attachments) group.add(attachment);
			for(i => object in linkMapping) gltf.nodes.set(i, object);

			var animations:Array<Dynamic> = gltf.gltf.animations;

			if(animations != null) { // Map animations
				var player = new FoxAnimationPlayer(gltf.animations);
				group.animation = player;

				for(anim in animations) for(channel in (anim.channels:Array<Dynamic>)) {
					var object = linkMapping.get(channel.target.node);
					if(object == null) continue;
					var trackName = object.name;
					player.linkObject(trackName, object);
				}
				for(skin in gltf.skins) player.linkSkin(skin);
			}
			groups.push(group);
		}
		return groups;
	}
}