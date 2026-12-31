
package foxlite;

import EReg;
import haxe.ds.StringMap;
import foxlite.FoxCache;
import foxlite.loaders.FoxLoaderUtil;
import foxlite.renderer.FoxRenderer;
import foxlite.renderer.FoxShaderJob;
import foxlite.renderer.FoxShaderTranslator;
import foxlite.texture.FoxTexture;

import openfl.display3D.Context3D;
import openfl.geom.Matrix3D;
import openfl.geom.Vector3D;

import lime.math.Vector2;
import lime.utils.Float32Array;
import lime.utils.Assets;
import lime.graphics.bgfx.BGFXProgram;
import lime.graphics.bgfx.BGFXUniformType;

using StringTools;

// Uniform constant types for switch statement
@:dox(hide) abstract UType(Int) from Int to Int {
	public inline static final FLOAT = 0x1406;
	public inline static final FLOAT_VEC2 = 0x8B50;
	public inline static final FLOAT_VEC3 = 0x8B51;
	public inline static final FLOAT_VEC4 = 0x8B52;
	public inline static final FLOAT_MAT2 = 0x8B5A;
	public inline static final FLOAT_MAT3 = 0x8B5B;
	public inline static final FLOAT_MAT4 = 0x8B5C;
	public inline static final INT = 0x1404;
	public inline static final INT_VEC2 = 0x8B53;
	public inline static final INT_VEC3 = 0x8B54;
	public inline static final INT_VEC4 = 0x8B55;
	public inline static final BOOL = 0x8B56;
	public inline static final BOOL_VEC2 = 0x8B57;
	public inline static final BOOL_VEC3 = 0x8B58;
	public inline static final BOOL_VEC4 = 0x8B59;
	public inline static final SAMPLER_2D = 0x8B5E;
}

typedef FoxShaderTextureInput = {value:FoxTexture};

/**
	The values of a bgfx uniform, which is a vec4 array
**/
typedef FoxUniformValues = {uniform:FoxUniformHandle, data:Float32Array, size:Int, dirty:Bool}

/**
	A GLSL uniform, `offset` is where it starts in `values`, which is `null` in samplers.
	Each of its elements has a vec4 per column, that only has as many values as `rows`.
**/
typedef FoxUniformCache = {type:Int, size:Int, values:FoxUniformValues, offset:Int, columns:Int, rows:Int};

typedef FoxShaderProgramData = {
	program:BGFXProgram,
	uniforms:Array<FoxShaderUniform>,
	samplers:Array<FoxShaderSampler>,
	attributes:Int, // A bit for each FoxVertexBufferType
	isInstanced:Bool,
	line:BGFXProgram, // For lines thicker than a pixel, it's compiled when needed
	lineFailed:Bool
}

class FoxShader {
	public inline static final BASIC:String = "foxlite/basic";
	public inline static final MINIMAL:String = "foxlite/minimal";
	public inline static final SKY:String = "foxlite/sky_panorama";

	public inline static final PRAGMA_FOXFLAGS = "#pragma foxflags";
	public inline static final PRAGMA_FOXCODE = "#pragma foxcode";
	public inline static final PRAGMA_SHADOW_PROGRAM = "#pragma shadow_program_check";
	public static var GLOBAL_FLAGS:Array<String> = [];

	var context:Context3D;

	/**
		Version of the shader for the shadow pass only
	**/
	public var shadow:FoxShader; 
 
	public var assetsKey:String;
	public var program:FoxShaderProgramData = null;
	public var textureInput:Map<String, FoxShaderTextureInput> = new StringMap();
	public var uniformCache:Map<String, FoxUniformCache> = new StringMap();
	var __values:Array<FoxUniformValues> = [];

	/**
		If the shader supports skinning
	**/
	public var __isSkinned:Bool = false;

	/**
		If the shader supports instancing
	**/
	public var __isInstanced:Bool = false;

	public var __hasLights:Bool = false;

	/**
		If its meshes always look at the camera
	**/
	public var __isBillboard:Bool = false;

	/**
		If the program is from another shader
	**/
	public var __isCombined:Bool = false; 

	/**
		When loading a shader, it won't be compiled right away, instead it will
		be compiled when needed for rendering. This should be set only once per shader.

		This is required for async/threaded resource loading, as the programs fail to link
		when in a separate thread (I believe there's a fix to it but I don't know).

		If any uniform is set while this flag is enabled, it will be saved uploaded
		to the GPU once the shader been compiled.
	**/
	public var __needsCompiling:Bool = false;
	var __job:FoxShaderJob = null;

	public var __fragSource:String;
	public var __vertSource:String;

	// Without the flags, for recompile()
	var __fragOriginal:String;
	var __vertOriginal:String;

	// Where it is in the cache
	var __cacheKey:String;

	/**
		The preprocessor flags for this shader.
	**/
	public var shaderDefines(default, never):Array<String> = [];

	public function new():Void {
		context = FoxRenderer.getContext();
	}

	public static function staticInit():Void {}

	public static function fromSources(vert:String, frag:String, ?flags:Array<String>, ?output:FoxShader):FoxShader {
		var shader = output ?? new FoxShader();
		shader.__fragOriginal = frag;
		shader.__vertOriginal = vert;
		shader.shaderDefines.resize(0);

		// #include preprocessor
		vert = FoxShader.processIncludes(vert);
		frag = FoxShader.processIncludes(frag);

		// The GLSL version is always the one of FoxShaderTranslator
		var versionPragma = new EReg("#pragma\\s+opengl\\d?", "g");
		vert = versionPragma.replace(vert, "");
		frag = versionPragma.replace(frag, "");

		// ---- Process foxlite flags ----

		var vertexID = '#define VERTEX\n';
		var fragmentID = '#define FRAGMENT\n';
	
		flags = flags == null ? [] : flags.copy();

		flags = FoxShader.sanitizeFlags(flags);

		var defs:String = "";
		for(def in flags) defs += '#define $def\n';
			
		vert = StringTools.replace(vert, PRAGMA_FOXFLAGS, vertexID + defs);
		frag = StringTools.replace(frag, PRAGMA_FOXFLAGS, fragmentID + defs);
			
		shader.shaderDefines.resize(0);
		for(flag in flags) shader.shaderDefines.push(flag);
		shader.__isBillboard = flags.contains("BILLBOARD") || flags.contains("BILLBOARD_Y");

		// Save sources
		shader.__fragSource = frag;
		shader.__vertSource = vert;
		shader.__needsCompiling = true;
		shader.__job?.cancel();
		shader.__job = null;
		if(FoxRenderer.getContext() != null) {
			shader.__job = new FoxShaderJob(vert, frag, shader.assetsKey);
			shader.__job.queue();
		}

		// Shadow shader
		var shadowShader = new FoxShader();
		var shadowCheck = FoxShader.PRAGMA_SHADOW_PROGRAM;
		shadowShader.__fragSource = frag.replace(shadowCheck, "#define SHADOW_PASS");
		shadowShader.__vertSource = vert.replace(shadowCheck, "#define SHADOW_PASS");
		shadowShader.__needsCompiling = true;
		shader.shadow = shadowShader;

		return shader;
	}

	/**
		Makes a shader from a single code that only has what's different from another one, everything else (lights, shadows,
		skinning, instancing...) keeps working. It can have any of these functions, and its own uniforms and varyings:

		```glsl
		uniform float time;

		void vertex(inout FoxVertex v) {
			v.position.y += sin(v.position.x + time); // Also `normal`, `uv` and `color`
		}

		void fragment(inout FoxSurface s) {
			s.color.rgb *= vec3(s.uv, 1.0); // Also `normal`, `roughness`, `metallic`, `specular`, `emission` and `ambient`
		}

		// For each light, for example to make cartoons
		void shade(inout FoxLight l) {
			l.diffuse = step(0.5, l.diffuse); // Also `specular` and `color`
		}

		// After the lights and the reflections, before the fog
		void finish(inout vec4 color, FoxSurface s) {
			color.rgb = 1.0 - color.rgb;
		}
		```

		Files can be used too: `fromAsset("wave")` loads `shaders/wave.glsl` if there's no `wave.vert` and `wave.frag`.

		@param base The shader to change, `BASIC` or `MINIMAL`. It can also be in the code: `#pragma base foxlite/minimal`.
		`MINIMAL` only uses the `color` and `emission` of a surface, and doesn't have `shade` and `finish`.
	**/
	public static function fromCode(code:String, ?flags:Array<String>, ?base:String, ?output:FoxShader):FoxShader {
		var comments = new EReg("/\\*[\\s\\S]*?\\*/|//[^\n]*", "g");
		code = comments.replace(code, "");

		var pragmaBase = new EReg("#pragma\\s+base\\s+(\\S+)", "");
		if(pragmaBase.match(code)) {
			base ??= pragmaBase.matched(1);
			code = pragmaBase.replace(code, "");
		}
		base ??= BASIC;

		var vert = FoxLoaderUtil.shaderVert(base), frag = FoxLoaderUtil.shaderFrag(base);
		if(!Assets.exists(vert) || !Assets.exists(frag)) {
			FoxLog.warning('FoxShader', 'Base shader not found: $base');
			return null;
		}
		return FoxShader.fromSources(
			addCode(Assets.getText(vert), code, true),
			addCode(Assets.getText(frag), code, false),
			flags, output);
	}

	static function addCode(source:String, code:String, isVertex:Bool):String {
		var defines = "";
		for(name in ["vertex", "fragment", "shade", "finish"]) {
			var start = findFunction(code, name);
			if(start == -1) continue;
			if((name == "vertex") == isVertex) {
				defines += "\n#define " + (name == "shade" ? "FOX_LIGHT" : 'FOX_${name.toUpperCase()}');
				continue;
			}
			// The functions of the other stage use things that this one doesn't have
			var end = code.indexOf("{", start), depth = 0;
			while(end != -1 && end < code.length) {
				var char = code.charAt(end++);
				if(char == "{") depth++;
				else if(char == "}" && --depth == 0) break;
			}
			if(end != -1) code = code.substr(0, start) + code.substr(end);
		}
		source = FoxShader.processIncludes(source);
		if(source.indexOf(PRAGMA_FOXCODE) == -1) FoxLog.warning('FoxShader', 'The base shader has no "$PRAGMA_FOXCODE"');
		var parts = source.split(PRAGMA_FOXCODE);
		// What it includes has to be after the flags too, but the define goes with them
		return StringTools.replace(parts.shift(), PRAGMA_FOXFLAGS, PRAGMA_FOXFLAGS + defines)
			+ (parts.length > 0 ? code + parts.join("") : "");
	}

	static function findFunction(code:String, name:String):Int {
		var declaration = new EReg('\\bvoid\\s+$name\\s*\\(', "");
		return declaration.match(code) ? declaration.matchedPos().pos : -1;
	}

	// TODO: Test further if this code doesn't give any errors/softlocks
	public static function processIncludes(source:String):String {
		var includes = new EReg('((\\/\\/|\\/\\*|\\*)\\s*)*#include\\s+["\'`](.+)["\'`]', "i"); 
		var pragmaOGLInc = new EReg('#pragma\\s+opengl\\d?', 'g');
		var list:Array<String> = []; // Keep track of what we've imported, also prevents recursive importing
		while(includes.match(source)) {
			var line = includes.matched(0);
			var file = includes.matched(3);

			// Skip if we already included it
			if(list.contains(file) || source.indexOf('#pragma include(${includeName(file)})') != -1) {
				source = includes.replace(source, "");
				continue;
			}

			// Skip if it's inside a comment
			if(line.startsWith("//") || line.startsWith("/*") || line.startsWith("*")) {
				source = includes.replace(source, "// Skipped: " + file);
				continue;
			}
			#if foxlite_verbose
			FoxLog.log("FoxShader", "Including shader source: " + file);
			#end

			list.push(file);
			var incPath = FoxLoaderUtil.shaderIncludeRoot(file);
			var cache = FoxCache.shaderIncludes().get(incPath);
			if(cache == null) { // Doesn't exist in cache, try load and add
				cache = FoxLoaderUtil.loadText(incPath);
				// Silly but okay
				if(cache == null) {
					FoxLog.warning('FoxShader', 'FILE NOT FOUND: $incPath');
					cache = '// MISSING SOURCE: "$file" ($incPath)';
				} else { 
					// If using main sources as include, remove version pragmas
					cache = pragmaOGLInc.replace(cache, "");
					cache = '#pragma include(${includeName(file)})\n$cache\n#pragma endinclude()';
					FoxCache.shaderIncludes().set(incPath, cache);
				}
			}
			source = includes.replace(source, cache);
		}
		return source;
	}

	// replace this with smth better eventually
	static function includeName(file:String):String {
		return StringTools.replace(StringTools.replace(file, ".", "__"), "/", "#");
	}

	public static function fromAsset(name:String, ?flagsDefs:Array<String>):FoxShader {
		var flags:Array<String> = flagsDefs == null ? [] : flagsDefs.copy();

		// Javascript removes [ ] when converting an array to string so we add them back
		// We don't use the #if js preprocessor because Polymod has a parsing bug.
		var defHash:String = flags.toString();
		if(!defHash.startsWith('[')) defHash = '[$defHash]';
		if(FoxCache.shaders().exists(name + defHash)) return FoxCache.shaders().get(name + defHash);

		var vert:String = FoxLoaderUtil.shaderVert(name);
		var frag:String = FoxLoaderUtil.shaderFrag(name);

		var code:String = FoxLoaderUtil.shaderCode(name);
		if(!Assets.exists(vert) && !Assets.exists(frag) && Assets.exists(code)) {
			var shader = new FoxShader();
			shader.assetsKey = name;
			if(FoxShader.fromCode(Assets.getText(code), flags, null, shader) == null) return null;
			shader.__cacheKey = name + defHash;
			FoxCache.shaders().set(name + defHash, shader);
			return shader;
		}

		if(Assets.exists(vert)) vert = Assets.getText(vert);
		else {
			FoxLog.warning('FoxShader', 'Vertex source not found for $vert');
			vert = "";
		}

		if(Assets.exists(frag)) frag = Assets.getText(frag);
		else {
			FoxLog.warning('FoxShader', 'Fragment source not found for $frag');
			frag = "";
		}

		if(vert == "" && frag == "") return null;

		var shader = new FoxShader();
		shader.assetsKey = name;
		FoxShader.fromSources(vert, frag, flags, shader);
		shader.__cacheKey = name + defHash;
		#if foxlite_verbose
		FoxLog.log("FoxShader", "Add shader to cache: " + name + defHash);
		#end
		FoxCache.shaders().set(name + defHash, shader);
		return shader;
	}

	public static function defineName(name:String):String {
		var rx = new EReg("[^\\w]+|[\\d]+", 'g');
		return rx.replace(name, '_').toUpperCase();
	}

	/**
		Compiles the shader. Used internally. Another thread starts it when the shader is made, so this only waits for what's left.

		While the shader isn't compiled, no uniform should be set, else they will be lost.
	**/
	public function compile() {
		if(program != null) return;
		program = FoxRenderer.finishProgram(__job ?? new FoxShaderJob(__vertSource, __fragSource, assetsKey));
		__job = null;
		initCache();
		__needsCompiling = false;
	}

	public function initCache() {
		if(program == null) return;
		uniformCache.clear();
		__values.resize(0);

		for(u in program.uniforms) {
			var size = u.size * u.registers;
			var values:FoxUniformValues = {
				uniform: FoxRenderer.getUniform(u.register, BGFXUniformType.VEC4, size),
				data: new Float32Array(size * 4),
				size: size,
				dirty: true
			};
			__values.push(values);

			inline function add(name:String, size:Int, offset:Int) uniformCache.set(name, {
				type: getType(u.type),
				size: size,
				values: values,
				offset: offset,
				columns: u.registers,
				rows: getRows(u.type)
			});
			// Same names as OpenGL
			if(u.field == null) add(u.name, u.size, 0);
			else if(!u.isArray) add('${u.name}.${u.field}', 1, 0);
			else for(i in 0...u.size) add('${u.name}[$i].${u.field}', 1, i * u.registers * 4);
		}
		for(s in program.samplers)
			uniformCache.set(s.name, {type: UType.SAMPLER_2D, size: 1, values: null, offset: 0, columns: 0, rows: 0});

		__isSkinned = uniformCache.exists("uSkinned");
		__isInstanced = uniformCache.exists("uInstanced");

		__hasLights = uniformCache.exists("lightCount") && (
				      uniformCache.exists("directionalLights[0].color")
				   || uniformCache.exists("pointLights[0].color")
				   || uniformCache.exists("spotLights[0].color")
				   || uniformCache.exists("areaLights[0].color"));
	}

	static function getType(type:String):Int {
		return switch(type) {
			case "vec2": UType.FLOAT_VEC2;
			case "vec3": UType.FLOAT_VEC3;
			case "vec4": UType.FLOAT_VEC4;
			case "mat2": UType.FLOAT_MAT2;
			case "mat3": UType.FLOAT_MAT3;
			case "mat4": UType.FLOAT_MAT4;
			case "int", "uint": UType.INT;
			case "ivec2", "uvec2": UType.INT_VEC2;
			case "ivec3", "uvec3": UType.INT_VEC3;
			case "ivec4", "uvec4": UType.INT_VEC4;
			case "bool": UType.BOOL;
			case "bvec2": UType.BOOL_VEC2;
			case "bvec3": UType.BOOL_VEC3;
			case "bvec4": UType.BOOL_VEC4;
			default: UType.FLOAT;
		}
	}

	static function getRows(type:String):Int {
		return switch(type.charAt(type.length - 1)) {
			case "2": 2;
			case "3": 3;
			case "4": 4;
			default: 1;
		}
	}

	/**
		Gives the values of this shader to bgfx for the next draw
	**/
	public function __submitUniforms() {
		var bgfx = context.bgfx;
		var frame = context.__frameId;
		for(values in __values) {
			var uniform = values.uniform;
			if(!values.dirty && uniform.owner == values && uniform.frame == frame) continue;
			bgfx.setUniform(uniform.handle, values.data, values.size);
			uniform.owner = values;
			uniform.frame = frame;
			values.dirty = false;
		}
	}

	/**
	* Handy little function to combine the fragment and vertex sources from two different shaders into one.
	*
	* The result object contains the __frag__ from `shaderA` and the __vert__ from `shaderB`.
	*/
	public static function combine(shaderA:FoxShader, shaderB:FoxShader):FoxShader {
		var shader = new FoxShader();
		shader.__fragSource = shaderA.__fragSource;
		shader.__vertSource = shaderB.__vertSource;
		shader.__fragOriginal = shaderA.__fragOriginal;
		shader.__vertOriginal = shaderB.__vertOriginal;
		shader.__needsCompiling = true;
		shader.shadow = shaderB.shadow; // Use vertex shadow program
		return shader;
	}

	public static function sanitizeFlags(flags:Array<String>):Array<String> {
		// use maps for O(n) -> O(1)?
		final addedFlags:Map<String, Bool> = [];
		final excludedFlags:Map<String, Bool> = [];

		var sanitizedFlags:Array<String> = [];

		function checkAndAdd(f:Any):Void { // Who tf puts a function inside a function??
			if(f == null || !Std.isOfType(f, String)) return;

			final flagString:String = cast(f, String).trim().toUpperCase();
			if (flagString.length == 0) return;

			// Check flags that have values on them
			final equals:Int = flagString.indexOf("=");
			final flag:String = equals >= 0 ? flagString.substr(0, equals).trim() : flagString;
			final flagValue:String = equals >= 0 ? flagString.substr(equals + 1).trim() : "";

			if (flag.length == 0) return;

			if (flag.startsWith("!")) {
				final excludes:String = flag.substr(1);
				if (excludes.length > 0) 
					excludedFlags.set(excludes, true);
				return;
			}

			if (addedFlags.exists(flag)) return;

			// Add if doesn't exist
			addedFlags.set(flag, true);
			sanitizedFlags.push(flagValue.length > 0 ? '$flag $flagValue' : flag);
		}

		for(f in flags) checkAndAdd(f);
		for(f in FoxShader.GLOBAL_FLAGS) checkAndAdd(f);

		/**
		 * This is something I wanted for PSX hi
		 * I wanted flags like `DITHER` and `PSX_AFFINE_MAPPING` to apply to every material automatically except a few
		 * So I made it so I can define the "except a few" with `!DITHER` or `!PSX_AFFINE_MAPPING` and it compiled it without those flags
		 * Also fixed other weird things like `HI` matching `HIGH` for example I think (?)
		 * Another fix I made is  it would sanitize flags twice; once in fromSources and another in fromAsset so
		*/
		if (excludedFlags.keys().hasNext())
			sanitizedFlags = sanitizedFlags.filter(ff -> {
				final flag:String = ff.split(" ")[0];
				return !excludedFlags.exists(flag);
			});

		sanitizedFlags.sort((a:String, b:String) -> a < b ? -1 : 1);
		return sanitizedFlags;
	}

	/**
		Recompiles this shader using the cached `vert` and `frag` sources.

		Optionally you can provide a new shader flags array, that replaces the ones it had.
	**/
	public function recompile(?flags:Array<String>) {
		// Unsanitized: fromSources() still needs the "!FLAG" exclusions
		flags = (flags ?? shaderDefines).copy();
		disposeProgram();
		uniformCache.clear();
		FoxShader.fromSources(__vertOriginal, __fragOriginal, flags, this);
		__isCombined = false;

		if(__cacheKey == null) return;
		var cache = FoxCache.shaders();
		if(cache.get(__cacheKey) == this) cache.remove(__cacheKey);
		var defHash = FoxShader.sanitizeFlags(flags).toString();
		if(!StringTools.startsWith(defHash, '[')) defHash = '[$defHash]';
		__cacheKey = assetsKey + defHash;
		if(!cache.exists(__cacheKey)) cache.set(__cacheKey, this);
	}

	/*
	* Setting values:
	* They are kept in the shader until something is drawn with it
	* These functions are intended to be used outside any drawing pipeline
	*/

	inline function setValue(u:FoxUniformCache, index:Int, value:Float) {
		var values = u.values;
		if(values.data[u.offset + index] != value) {
			values.data[u.offset + index] = value;
			values.dirty = true;
		}
	}

	inline function getUniform(name:String):FoxUniformCache {
		var u = uniformCache.get(name);
		return u?.values == null ? null : u;
	}

	inline function setValues(name:String, length:Int, get:Int->Float) {
		var u = getUniform(name);
		if(u != null) {
			var i = 0;
			for(column in 0...u.size * u.columns) for(row in 0...u.rows) {
				if(i < length) setValue(u, column * 4 + row, get(i));
				i++;
			}
		}
	}

	public function setFloat(name:String, value:Float):Void {
		var u = getUniform(name);
		if(u != null) setValue(u, 0, value);
	}

	public function setInt(name:String, value:Int):Void {
		setFloat(name, value);
	}

	public inline function setBool(name:String, value:Bool):Void {
		setInt(name, value ? 1 : 0);
	}

	public function setSampler2D(name:String, value:FoxTexture):Void {
		if(value == null) textureInput.remove(name);
		// There's no direct input to the shader, so this will be read when rendering
		if(!uniformCache.exists(name)) return;
		if(textureInput.exists(name)) textureInput.get(name).value = value;
		else textureInput.set(name, {value: value});
	}

	// Inputs: float, vec2, vec3, vec4, mat2, mat3, mat4 and uniform arrays
	public function setFloatArray(name:String, values:Array<Float>):Void {
		setValues(name, values.length, i -> values[i]);
	}

	// Inputs: int, ivec2, ivec3, ivec4, and bvec variations too, including uniform arrays
	public function setIntArray(name:String, values:Array<Int>):Void {
		setValues(name, values.length, i -> values[i]);
	}

	// For: bool, bvec2, bvec3, bvec4
	public function setBoolArray(name:String, values:Array<Bool>):Void {
		setValues(name, values.length, i -> values[i] ? 1 : 0);
	}

	// Vector and Matrix variations

	public function setVector2(name:String, v:Vector2):Void {
		var u = getUniform(name);
		if(u == null) return;
		setValue(u, 0, v.x);
		setValue(u, 1, v.y);
	}

	public function setVector3(name:String, v:Vector3D):Void {
		var u = getUniform(name);
		if(u == null) return;
		setValue(u, 0, v.x);
		setValue(u, 1, v.y);
		setValue(u, 2, v.z);
	}

	public function setVector4(name:String, v:Dynamic):Void {
		var u = getUniform(name);
		if(u == null) return;
		setValue(u, 0, v.x);
		setValue(u, 1, v.y);
		setValue(u, 2, v.z);
		setValue(u, 3, v.w);
	}

	public function setMatrix4(name:String, value:Matrix3D):Void {
		setValues(name, 16, i -> value.rawData.__array[i]);
	}

	public function setMatrix4Array_Raw(name:String, value:Float32Array) {
		setValues(name, value.length, i -> value[i]);
	}

	public function disposeProgram() {
		__job?.cancel();
		__job = null;
		if(program != null && !__isCombined) {
			context.bgfx.destroyProgram(program.program);
			if(program.line != null) context.bgfx.destroyProgram(program.line);
		}
		program = null;
		shadow?.disposeProgram();
	}

	public function destroy() {
		disposeProgram();
		textureInput.clear();
		uniformCache.clear();
		if(__cacheKey != null && FoxCache.shaders().get(__cacheKey) == this) FoxCache.shaders().remove(__cacheKey);
		shadow?.destroy();
	}
}