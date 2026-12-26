package foxlite.material;

import Reflect;
import haxe.ds.StringMap;
import foxlite.FoxShader;
import foxlite.environment.FoxEnvironment;
import foxlite.loaders.FoxMTLLoader;
import foxlite.material.FoxBlendMode;
import foxlite.material.FoxDepthCompareMode;
import foxlite.material.FoxTriangleFace;
import foxlite.lights.FoxBaseLight;
import foxlite.lights.FoxLightData;
import foxlite.loaders.FoxJSONLoader;
import foxlite.renderer.FoxRenderer;
import foxlite.stencil.FoxStencilAction;
import foxlite.texture.FoxTexture;
import flixel.util.FlxColor;
import lime.math.Vector2;
import lime.math.Vector4;
import openfl.geom.Matrix3D;
import openfl.geom.Vector3D;

class FoxMaterial {

	/**
		Global ID to keep track of FoxMaterials, increments when a new one is created
	**/
	public static var __GLOBAL_ID = 0x69;

	/**
		Uniforms that are applied to every `FoxMaterial`.
		Useful for iTime or something.
	**/
	public static var GLOBAL_PARAMS:Map<String, Dynamic> = new StringMap();

	/**
		Internal id for this material, do not change it
	**/
	var __id(default, set):Int = 0;

	/**
		A sortable identifier for the `BalancedTree` draw list.
		Cached for speed, do not modify.
	**/
	public var __tid:String = "";

	public var depthTest:Bool = true;
	public var depthFunc:FoxDepthCompareMode = FoxDepthCompareMode.LESS;
	public var depthWrite:Bool = true;
	public var colorWrite:Bool = true;
	public var culling:FoxTriangleFace = FoxTriangleFace.NONE;
	public var shadowCulling:FoxTriangleFace = FoxTriangleFace.BACK;
	public var blendMode:FoxBlendMode = FoxBlendMode.NONE;
	public var alphaScissor:Float = 0; // Pixels with alpha below this threshold will be discarded
	public var stencil:FoxStencilAction; // Assign a FoxStencilAction to enable stencil test
	public var textures:Map<String, FoxTexture> = new StringMap();
	public var params:Map<String, Dynamic> = new StringMap();
	public var name:String;
	public var shader:FoxShader = null;
	public var assetsKey:String;

	/**
		A custom environment only for this material
	**/
	public var environment:FoxEnvironment;

	/**
		A custom light data for this material

		This allows to use custom lights per-material!
	**/
	public var lightData:FoxLightData;

	/**
		If set, this material only gets these lights from the camera
	**/
	public var lights:Array<FoxBaseLight> = null;

	/**
		This controls the rendering order of materials.

		Lower priority means the model will be rendered before other models.
	**/
	public var renderPriority(default, set):Int = 0;

	/**
		The render mode of this material, switches between `FoxRenderer.TRIANGLES`, `LINES` and `LINE_STRIP`.

		To render models in wireframe mode, use the later.
	**/
	public var renderMode:Int = 0x0004; // Only for initialization, corresponds to FoxRenderer.TRIANGLES

	/**
		Used when `renderMode`  is `FoxRenderer.LINES`. In pixels.
	**/
	public var lineWidth:Float = 1;

	public function new(?shader_:FoxShader) {
		FoxRenderer.mutex.acquire();
		FoxMaterial.__GLOBAL_ID += 1;
		FoxRenderer.mutex.release();
		__id = __GLOBAL_ID;

		// Write default uniforms
		params.set("color", [1, 1, 1, 1]);
		params.set("uvOffset", [0, 0]);
		params.set("uvScale", [1, 1]);
		params.set("uvRotation", 0.0);
		params.set("uRoughness", 0.0);
		params.set("uMetallic", 0.0);
		shader = shader_;
	}

	// Basic functions
	// These cover color, lighting and reflection related params


	public static function setGlobalParam(pname:String, value:Dynamic):Void
		GLOBAL_PARAMS.set(pname, value);

	public static function getGlobalParam(pname:String):Dynamic
		return GLOBAL_PARAMS.get(pname);

	public static function removeGlobalParam(pname:String):Void
		GLOBAL_PARAMS.remove(pname);

	/**
		Sets the material tint color, acts like `colorMultipliers`

		@returns the current material, useful for chaining calls, if you're into that
	**/
	public function setColor(color:FlxColor):FoxMaterial {
		var c:Array<Float> = params.get("color");
		c[0] = color.redFloat;
		c[1] = color.greenFloat;
		c[2] = color.blueFloat;
		c[3] = color.alphaFloat;
		return this;
	}

	public function setColorFromVector(color:Vector3D):FoxMaterial {
		var c:Array<Float> = params.get("color");
		c[0] = color.x; c[1] = color.y; c[2] = color.z; c[3] = color.w;
		return this;
	}

	public function getColor():FlxColor {
		var c:Array<Float> = params.get("color");
		return FlxColor.fromRGBFloat(c[0], c[1], c[2], c[3]);
	}

	public function setAlpha(alpha:Float=1):FoxMaterial {
		params.get("color")[3] = alpha;
		return this;
	}

	/**
		Sets the material emissive color, this is the light emitted from the model, acts like `colorOffsets`

		@returns the current material, useful for chaining calls, if you're into that
	**/
	public function setEmissiveColor(emissive:FlxColor):FoxMaterial {
		var c:Array<Float> = params.get("uEmissive");
		if(c == null) {
			c = [emissive.redFloat, emissive.greenFloat, emissive.blueFloat];
			params.set("uEmissive", c);
		}
		else {
			c[0] = emissive.redFloat;
			c[1] = emissive.greenFloat;
			c[2] = emissive.blueFloat;
		}
		return this;
	}

	public function setEmissiveColorFromVector(emissive:Vector3D):FoxMaterial {
		var c:Array<Float> = params.get("uEmissive");
		if(c == null) {
			c = [emissive.x, emissive.y, emissive.z];
			params.set("uEmissive", c);
		}
		else {
			c[0] = emissive.x;
			c[1] = emissive.y;
			c[2] = emissive.z;
		}
		return this;
	}

	public function getEmissiveColor():FlxColor {
		var c:Array<Float> = params.get("uEmissive");
		if(c == null) return 0x0;
		return FlxColor.fromRGBFloat(c[0], c[1], c[2], c[3]);
	}

	/**
		Sets the material roughness factor, this controls how blurry the reflections are
	**/
	public function setRoughness(roughness:Float=0):FoxMaterial {
		params.set("uRoughness", roughness);
		return this;
	}

	/**
		Sets the material metallic factor, this controls how reflective it is
	**/
	public function setMetallic(metallic:Float=0):FoxMaterial {
		params.set("uMetallic", metallic);
		return this;
	}

	/**
		Sets the material subsurface-scattering factor, this controls how much light passes trough it
	**/
	public function setScattering(scattering:Float=0):FoxMaterial {
		params.set("uScattering", scattering);
		return this;
	}

	/**
		Sets the material specular levels, this controls how strongly light bounces off it. It can "reflect" a custom color
	**/
	public function setSpecularLevels(red:Float=0, green:Float=0, blue:Float=0):FoxMaterial {
		var s:Array<Float> = params.get("uSpecular");
		if(s == null) {
			s = [red, green, blue];
			params.set("uSpecular", s);
		}
		else {
			s[0] = red; s[1] = green; s[2] = blue;
		}
		return this;
	}

	/**
		Moves the textures
	**/
	public function setUVOffset(x:Float=0, y:Float=0):FoxMaterial {
		params.set("uvOffset", [x, y]);
		return this;
	}

	/**
		Sets how many times the textures are repeated
	**/
	public function setUVScale(x:Float=1, y:Float=1):FoxMaterial {
		params.set("uvScale", [x, y]);
		return this;
	}

	/**
		Rotates the textures around their center

		@param angle In radians
	**/
	public function setUVRotation(angle:Float=0):FoxMaterial {
		params.set("uvRotation", angle);
		return this;
	}

	/**
		Shortcut for `params.set`
	**/
	public inline function setParam(pname:String, value:Dynamic):FoxMaterial {
		params.set(pname, value);
		return this;
	}

	/**
		Shortcut for `params.get`
	**/
	public inline function getParam(pname:String):Dynamic {
		return params.get(pname);
	}

	/**
		Uploads uniform data to the shader when this material is active.
	**/
	public function pushShaderUniforms(passShader:FoxShader) {
		for (key => value in GLOBAL_PARAMS) {
			if (params.exists(key)) continue;

			uploadUniform(passShader, key, value);
		}

		for (key => value in params)
			uploadUniform(passShader, key, value);

		for(key => tex in textures)
			passShader.setSampler2D(key, tex);
		passShader.setFloat("alphaScissor", alphaScissor);
	}

	public static function uploadUniform(passShader:FoxShader, key:String, value:Dynamic) {
		switch Type.typeof(value) {
			case TBool:
				passShader.setBool(key, value);
			case TInt, TFloat:
				if(passShader.uniformCache.get(key)?.type == UType.INT) passShader.setInt(key, value);
				else passShader.setFloat(key, value);
			case TClass(Array):
				passShader.setFloatArray(key, value);
			case TClass(Matrix3D):
				passShader.setMatrix4(key, value);
			case TClass(Vector2):
				passShader.setVector2(key, value);
			case TClass(Vector3D), TClass(Vector4):
				if(passShader.uniformCache.get(key)?.type == UType.FLOAT_VEC3) passShader.setVector3(key, value);
				else passShader.setVector4(key, value);
			default:
				// nothing
		}
	}

	/**
		Copies this material object, does not create new data on GPU
	**/
	public function copy():FoxMaterial {
		var mat = new FoxMaterial();
		mat.depthTest = depthTest;
		mat.depthFunc = depthFunc;
		mat.depthWrite = depthWrite;
		mat.colorWrite = colorWrite;
		mat.culling = culling;
		mat.shadowCulling = shadowCulling;
		mat.blendMode = blendMode;
		mat.alphaScissor = alphaScissor;
		for(k=>v in textures) mat.textures.set(k,v);
		for(k=>v in params) mat.params.set(k,v);
		mat.name = name;
		mat.shader = shader;
		mat.renderPriority = renderPriority;
		mat.renderMode = renderMode;
		mat.lineWidth = lineWidth;
		mat.stencil = stencil;
		mat.environment = environment;
		mat.lightData = lightData;
		mat.lights = lights;
		return mat;
	}

	public function destroy() {
		params.clear();
		textures.clear();
		shader = null;

		if(assetsKey == null) return;
		var cache = FoxCache.materialLibs().get(assetsKey);
		if(cache != null) {
			cache.remove(this.name);
			if(!cache.keys().hasNext()) FoxCache.materialLibs().remove(assetsKey);
		}
	}

	public static function create(shader:FoxShader, ?textures:Map<String, FoxTexture>, ?params:Map<String, Dynamic>):FoxMaterial {
		var material = new FoxMaterial();
		material.shader = shader ?? FoxShader.fromAsset(FoxShader.BASIC);
		if(textures != null) for(k=>v in textures) material.textures.set(k,v);
		if(params != null) for(k=>v in params) material.params.set(k,v);
		return material;
	}

	/**
		Short and more straightforward version of `create()`
	**/
	public inline static function createCustom(shaderPath:String, ?shaderFlags:Array<String>, ?textures:Map<String, FoxTexture>, ?params:Map<String, Dynamic>):FoxMaterial {
		return FoxMaterial.create(FoxShader.fromAsset(shaderPath, shaderFlags), textures, params);
	}

	/**
		Creates a material with foxlite's basic ubershader by default
	**/
	public inline static function createBasic(?shaderFlags:Array<String>, ?textures:Map<String, FoxTexture>, ?params:Map<String, Dynamic>):FoxMaterial {
		return FoxMaterial.create(FoxShader.fromAsset(FoxShader.BASIC, shaderFlags), textures, params);
	}

	/**
		Creates a material with foxlite's minimal shader by default

		The minimal shader handles very basic 3D rendering, and does not have any lights
	**/
	public inline static function createMinimal(?shaderFlags:Array<String>, ?textures:Map<String, FoxTexture>, ?params:Map<String, Dynamic>):FoxMaterial {
		return FoxMaterial.create(FoxShader.fromAsset(FoxShader.MINIMAL, shaderFlags), textures, params);
	}

	/**
		Creates a material with foxlite's sky shader by default
	**/
	public inline static function createSky(texture:FoxTexture):FoxMaterial {
		return FoxMaterial.createSkyCustom(FoxShader.SKY, texture);
	}

	/**
		Creates a sky material from a cubemap, check `FoxCubemapSky`
	**/
	public static function createSkyCubemap(texture:FoxTexture):FoxMaterial {
		var mat = FoxMaterial.createSkyCustom(FoxShader.SKY, null);
		mat.shader = FoxShader.fromAsset(FoxShader.SKY, ["SKY_CUBEMAP"]);
		if(texture != null) mat.textures.set("skyCubemap", texture);
		return mat;
	}

	/**
		Creates a material with a custom sky shader, this also accepts custom shader parameters
	**/
	public static function createSkyCustom(shaderPath:String, texture:FoxTexture, ?params:Map<String, Dynamic>):FoxMaterial {
		var mat = FoxMaterial.create(FoxShader.fromAsset(shaderPath), texture != null ? ["skyTexture" => texture] : null, params);
		mat.depthTest = false; 
		mat.blendMode = FoxBlendMode.NONE;
		mat.depthWrite = false;
		mat.renderPriority = -1000; // Render before anything
		return mat;
	}

	/**
		Creates a line material using foxlite's minimal shader
	**/
	public static function createLine(?shaderFlags:Array<String>, thickness:Float=1):FoxMaterial {
		shaderFlags ??= ["SOLID", "VERTEX_COLORS"];
		var mat = FoxMaterial.createMinimal(shaderFlags);
		mat.renderMode = 1; // FoxRenderer.LINES
		mat.lineWidth = thickness;
		return mat;
	}

	/**
		Creates a line material using foxlite's basic shader.
		This material can recieve lights and shadows, aswell as having reflections and custom vertex transforms
	**/
	public static function createLineShaded(?shaderFlags:Array<String>, thickness:Float=1):FoxMaterial {
		shaderFlags ??= ["SOLID", "VERTEX_COLORS"];
		var mat = FoxMaterial.createBasic(shaderFlags);
		mat.renderMode = 1; // FoxRenderer.LINES
		mat.lineWidth = thickness;
		return mat;
	}

	/**
		Creates a line material using a custom shader
	**/
	public static function createLineCustom(shaderPath:String, ?shaderFlags:Array<String>, thickness:Float=1):FoxMaterial {
		shaderFlags ??= ["SOLID", "VERTEX_COLORS"];
		var mat = FoxMaterial.createCustom(shaderPath, shaderFlags);
		mat.renderMode = 1; // FoxRenderer.LINES
		mat.lineWidth = thickness;
		return mat;
	}
	
	/**
		Loads a material from a Foxlite's custom JSON format

		@returns A Map containing material entries from the JSON, or a single FoxMaterial if specified with `"path/to/mat:<material name>"`
	**/
	public static function fromJSON(name:String):Any {
		var extra = name.split(":"); // You can do materials/matfile:MyMaterial to pick a specific one from the library
		var matNameFile = extra[1];
		name = extra[0];

		var materials = FoxJSONLoader.loadMaterialLibrary(name);

		return matNameFile == null ? materials : materials.get(matNameFile);
	}

	/**
		Loads a material from a MTL file

		@returns A Map containing material entries from the MTL, or a single FoxMaterial if specified with `"path/to/mat:<material name>"`
	**/
	public static function fromMTL(name:String):Any {
		var extra = name.split(":"); // You can do materials/matfile:MyMaterial to pick a specific one from the library
		var matNameFile = extra[1];
		name = extra[0] + '.mtl';

		var materials = FoxMTLLoader.load(name);

		return matNameFile == null ? materials : materials.get(matNameFile);
	}

	private function set___id(v:Int):Int {
		this.__id = v;
		this.__tid = '${this.renderPriority}@${v}';
		return v;
	}

	private function set_renderPriority(v:Int):Int {
		if(v == this.renderPriority) return v;
		this.renderPriority = v;
		this.__tid = '${v}@${this.__id}';
		FoxRenderer.mustRebuildDrawGroups = true;
		return v;
	}
}

