package foxlite.renderer;

import EReg;
import StringTools;
import haxe.Int64;
import haxe.ds.List;
import haxe.ds.StringMap;
import foxlite.FoxCache;
import foxlite.FoxShader;
import foxlite.culling.BoundingBox;
import foxlite.instancing.FoxInstanceData;
import foxlite.lights.FoxLightData;
import foxlite.material.FoxBlendMode;
import foxlite.material.FoxMaterial;
import foxlite.material.FoxDepthCompareMode;
import foxlite.material.FoxTriangleFace;
import foxlite.math.FoxMathUtil;
import foxlite.mesh.FoxMesh;
import foxlite.mesh.buffer.FoxIndexBuffer;
import foxlite.mesh.buffer.FoxMeshBuffer;
import foxlite.mesh.buffer.FoxVertexBufferType;
import foxlite.mesh.buffer.FoxVertexBuffer;
import foxlite.mesh.buffer.FoxVertexMultiBuffer;
import foxlite.polyfill.VectorFactory;
import foxlite.renderer.FoxShaderTranslator;
import foxlite.flixel.FlxTypedSignalImpl;
import foxlite.texture.FoxCubemapSide;
import foxlite.texture.FoxFramebuffer;
import foxlite.texture.FoxTexture;
import foxlite.texture.FoxTextureFilter;
import foxlite.texture.FoxMipFilter;
import foxlite.texture.FoxWrapMode;
import foxlite.polyfill.TypedArray;
import foxlite.stencil.FoxStencilAction;
import foxlite.stencil.FoxStencilCompareMode;

import lime.graphics.bgfx.BGFXDynamicIndexBuffer;
import lime.graphics.bgfx.BGFXDynamicVertexBuffer;
import lime.graphics.bgfx.BGFXFrameBuffer;
import lime.graphics.bgfx.BGFXProgram;
import lime.graphics.bgfx.BGFXShader;
import lime.graphics.bgfx.BGFXShaderType;
import lime.graphics.bgfx.BGFXTexture;
import lime.graphics.bgfx.BGFXTextureFormat;
import lime.graphics.bgfx.BGFXUniform;
import lime.graphics.bgfx.BGFXUniformType;
import lime.graphics.bgfx.BGFXViewMode;
import lime.utils.Float32Array;
import lime.utils.UInt8Array;
import openfl.display3D.Context3D;
import openfl.display3D.Program3D.BGFXUniformCache;
import openfl.display3D._internal.ShaderCache;
import openfl.display3D.backends.bgfx.BGFXContext3D;
import openfl.display3D.textures.CubeTexture;
import openfl.display3D.textures.Texture;
import openfl.display3D.textures.TextureBase;
import openfl.geom.Rectangle;
import flixel.FlxG;

#if (target.threaded && sys)
import sys.thread.Mutex;
#end

/**
	A uniform on the GPU. bgfx shares them by name between all the shaders, `owner` is the last one that set it.
**/
typedef FoxUniformHandle = {handle:BGFXUniform, size:Int, owner:Dynamic, frame:Int}

// TODO: Make this a singleton so we don't use this many static vars
class FoxRenderer {

	public static final BUILD_NAME = "Beta";
	public static final VERSION = "0.3.0";

	public static var frameCount:Int = 0;
	public static var drawCalls:Int = 0;
	public static var verticesDrawn:Int = 0;
	public static var stateSwitches:Int = 0;
	public static var renderedInstances:Int = 0;
	public static var allocationsThisFrame:Int = 0;
	/**
		The name of the graphics API that bgfx is running on, for example: DIRECT3D 11, VULKAN, METAL or OPENGL
	**/
	public static var initialized:Bool = false;
	public static var renderContext:String = "";
	public static var glDeviceName:String = "";

	// Same values as OpenGL
	public static inline final STATIC_DRAW:Int = 0x88E4;
	public static inline final DYNAMIC_DRAW:Int = 0x88E8;
	public static inline final LINES:Int = 0x0001;
	public static inline final LINE_STRIP:Int = 0x0003;
	public static inline final TRIANGLES:Int = 0x0004;

	public static var renderMode:Int = TRIANGLES;

	// State of the next draws
	static var __state:Int64 = Int64.make(0, 0);
	static var __culling:FoxTriangleFace = FoxTriangleFace.NONE;
	static var __lineWidth:Float = 1;
	static var __lineData:Float32Array = new Float32Array(4);
	static var __stencilFront:Int = 0;
	static var __stencilBack:Int = 0;
	static var __scissor:Rectangle = null;

	static var __targetSide:FoxCubemapSide = 0;
	static var __viewport:Rectangle = new Rectangle();

	// The bgfx view that draws go to, -1 if it has to be made
	static var __view:Int = -1;
	static var __viewFrame:Int = -1;

	static final __uniforms:Map<String, FoxUniformHandle> = new StringMap();
	static var __emptyShadow:FoxTexture = null;
	static var __emptyCube:FoxTexture = null;
	static var __noInstance:FoxVertexMultiBuffer = null;

	/**
		If true, all scenes __must__ rebuild their draw groups.
		Draw groups are required for material and mesh drawing/sorting.

		This is set whenever:
		- A material changes render priority
		- A mesh assigned a new material
		- A model has been added/removed from a scene
		- A model has changed visibility
		- A model assigned/changed its meshes
		- Or an Instanced Model was set from/to 0 instances

		We can afford doing this per frame because the builder isn't that expensive, however
		it's better to keep it as static as possible in HScript for best performance.
	**/
	public static var mustRebuildDrawGroups:Bool = true;

	/**
		If enabled, motion vectors will be calculated for 3D objects.

		Motion vectors are used for all sort of neat effects such as Motion Blur and Temporal Reprojection,
		plus some additional advanced rendering

		Note that to output motion vector data you'll need a compatible shader with the respective flags enabled

		This technique might require a bit more memory since previous transfomation matrices are stored in memory for each object.
	**/
	public static var calculateMotionVectors:Bool = false;

	/**
		If enabled, textures will be loaded synchronously

		This might have issues in HTML5 as lime only supports async loading
	**/
	public static var forceSyncLoading:Bool = false;

	/**
		If greater than 0, forces the renderer to render lines of this width
	**/
	public static var debugWireframe:Float = 0.0;
	public static var __shader:FoxShader = null;
	public static var __target:FoxFramebuffer = null;

	public static var context:Context3D = null;

	public static final onPreDraw:FlxTypedSignalImpl<()->Void> = new FlxTypedSignalImpl();
	public static final onPostDraw:FlxTypedSignalImpl<()->Void> = new FlxTypedSignalImpl();

	/**
		Called when `initLibs()` is called
	**/
	public static final onInit:FlxTypedSignalImpl<()->Void> = new FlxTypedSignalImpl();

	public static final nextDrawTasks:List<()->Void> = new List();

	#if (target.threaded && sys)
	public static final mutex:Mutex = new Mutex();
	#else
	public static final mutex = {acquire: () -> {}, tryAcquire:()->{return true;}, release: () -> {}}; // dummy
	#end

	/**
		Missing texture placeholder.
	**/
	public static var MISSING_TEXTURE:FoxTexture = null;

	/**
		Single red pixel to use in empty samplers (somehow runs better)
	**/
	public static var BLACK_PIXEL:FoxTexture = null;

	/**
		Missing material placeholder.
	**/
	public static var MISSING_MATERIAL:FoxMaterial = new FoxMaterial();

	/**
		Missing shader placeholder.
	**/
	public static var MISSING_SHADER:FoxShader = null;

	public static function staticInit() {
		if(FoxRenderer.initialized) return;
		var bgfx = getContext().bgfx;

		FoxRenderer.renderContext = bgfx.getRendererName(bgfx.getRendererType()).toUpperCase();
		FoxLog.log('FoxRenderer', 'Running on $renderContext');

		// Initialize missing texture
		MISSING_TEXTURE = FoxTexture.wrapGL(createTextureStorage(2, 2));
		MISSING_TEXTURE.assetsKey = "Missing texture";
		MISSING_TEXTURE.filter = FoxTextureFilter.NEAREST;
		MISSING_TEXTURE.wrapMode = FoxWrapMode.REPEAT;
		bgfx.updateTexture2D(MISSING_TEXTURE.glTexture.__textureID, 0, 0, 0, 0, 2, 2, bgfx.copy(TypedArray.UInt8Array([
			0xFF, 0, 0xFF, 0xFF,   0, 0, 0, 0xFF,
			0, 0, 0, 0xFF,   0xFF, 0, 0xFF, 0xFF
		])));

		BLACK_PIXEL = FoxTexture.wrapGL(FoxRenderer.createTextureStorage(1, 1));
		BLACK_PIXEL.filter = FoxTextureFilter.NEAREST;
		bgfx.updateTexture2D(BLACK_PIXEL.glTexture.__textureID, 0, 0, 0, 0, 1, 1, bgfx.copy(TypedArray.UInt8Array([0, 0, 0, 0xFF])));

		// Samplers of other types can't take the ones above
		__emptyShadow = FoxTexture.wrapGL(createTextureStorage(1, 1, "DEPTH_COMPONENT16"));
		__emptyShadow.compareMode = FoxDepthCompareMode.LESS_EQUAL;
		__emptyCube = FoxTexture.wrapGL(createTextureCubemapStorage(1));

		// For shaders that support instancing when they draw a single model
		__noInstance = new FoxVertexMultiBuffer(1, 16);
		for(i in 0...4) __noInstance.addRegion(4, 64, i * 16);
		__noInstance.uploadFromTypedArray(TypedArray.Float32Array([1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 1, 1, 1, 1]));

		MISSING_MATERIAL.name = "Missing material";
		MISSING_MATERIAL.textures.set("bitmap", MISSING_TEXTURE);
		
		// Super bare minimum shader
		MISSING_SHADER = FoxShader.fromSources('
		attribute vec4 foxlite_Position;
		attribute vec2 foxlite_TexCoord;

		uniform mat4 model;
		uniform mat4 view;
		uniform mat4 projection;

		varying vec2 foxlite_TexCoordv;

		void main(void) {
			foxlite_TexCoordv = foxlite_TexCoord*10.;
			gl_Position = projection * view * model * vec4(foxlite_Position.xyz, 1.0);
		}', '
		uniform sampler2D bitmap;

		varying vec2 foxlite_TexCoordv;

		void main(void) {
			gl_FragColor = texture2D(bitmap, foxlite_TexCoordv);
		}');
		MISSING_MATERIAL.shader = MISSING_SHADER;
		FoxRenderer.initialized = true;
		
		if(!FlxG.signals.preStateSwitch.has(FoxCache.cleanup)) 
			FlxG.signals.preStateSwitch.add(FoxCache.cleanup);
	}

	/**
		Gets and updates the `Context3D` that can be used to do most graphics operations, its `bgfx` field has the bgfx API.
	**/
	public inline static function getContext() {
		context = openfl.Lib.current.stage.context3D;
		return context; 
	}

	/**
		Gets the current lime window the game is running on.
	**/
	public inline static function getWindow() {
		return lime.app.Application.current.window;
	}

	static inline function getBackend():BGFXContext3D {
		return cast context.__backend;
	}

	/**
		Initializes static classes
	**/
	public static function initLibs() {
		if(FoxRenderer.initialized) return;
		trace('---------------     Initializing Libs     ---------------');
		FoxMathUtil.staticInit();
		FoxCache.staticInit();
		FoxRenderer.staticInit();
		VectorFactory.staticInit();
		FoxLightData.staticInit();
		FoxShader.staticInit();
		onInit.dispatch();
		trace('--------------- Finished Initializing Libs ---------------');
	}

	/*
	* Render funcs
	*/

	public static function begin() {
		onPreDraw.dispatch();
		if(nextDrawTasks.length > 0) {
			mutex.acquire();
			for(task in nextDrawTasks) task();
			nextDrawTasks.clear();
			mutex.release();
		}
		// Static contexts are still weird in HScript (VS 0.8.4), so we still need to use the containing class.
		FoxRenderer.drawCalls = 0;
		FoxRenderer.verticesDrawn = 0;
		FoxRenderer.stateSwitches = 0;
		FoxRenderer.frameCount += 1;
		FoxRenderer.allocationsThisFrame = 0;
		FoxRenderer.renderedInstances = 0;
		FoxRenderer.__shader = null;
		FoxRenderer.__target = null;
		FoxRenderer.__view = -1;
		FoxRenderer.__scissor = null;
		context.bgfx.discard();
	}

	// Restore render pipeline state
	public static function backToFlixel() {
		onPostDraw.dispatch();

		// OpenFL keeps its own state, it only has to know that its view, textures and uniforms aren't the last ones anymore
		context.setRenderToBackBuffer();
		resetOpenFL();
		FoxRenderer.__view = -1;

		FoxRenderer.mustRebuildDrawGroups = false;
	}

	static function resetOpenFL() {
		var backend = getBackend();
		BGFXUniformCache.reset();
		backend.setTextures.resize(0);
		backend.__submitProgramUniforms();
	}

	/**
		Schedules a task to be performed when `onPreDraw` is dispatched, the
		task is removed once it finished executing.

		This can be called from threads to sync graphics stuff
	**/
	public inline static function runTaskAtNextDraw(task:()->Void) {
		mutex.acquire();
		nextDrawTasks.add(task);
		mutex.release();
	}

	static function getDepthTestState(compareMode:FoxDepthCompareMode):Int64 {
		var bgfx = context.bgfx;
		return switch(compareMode) {
			case FoxDepthCompareMode.NEVER: bgfx.STATE_DEPTH_TEST_NEVER;
			case FoxDepthCompareMode.LESS: bgfx.STATE_DEPTH_TEST_LESS;
			case FoxDepthCompareMode.EQUAL: bgfx.STATE_DEPTH_TEST_EQUAL;
			case FoxDepthCompareMode.LESS_EQUAL: bgfx.STATE_DEPTH_TEST_LEQUAL;
			case FoxDepthCompareMode.GREATER: bgfx.STATE_DEPTH_TEST_GREATER;
			case FoxDepthCompareMode.NOT_EQUAL: bgfx.STATE_DEPTH_TEST_NOTEQUAL;
			case FoxDepthCompareMode.GREATER_EQUAL: bgfx.STATE_DEPTH_TEST_GEQUAL;
			default: bgfx.STATE_DEPTH_TEST_ALWAYS;
		}
	}

	static function newView(framebuffer:BGFXFrameBuffer, x:Int, y:Int, width:Int, height:Int):Int {
		var bgfx = context.bgfx;
		var id = getBackend().__getFreeViewID();
		bgfx.setViewMode(id, BGFXViewMode.SEQUENTIAL);
		bgfx.setViewFrameBuffer(id, framebuffer);
		bgfx.setViewRect(id, x, y, width, height);
		bgfx.setViewScissor(id, 0, 0, 0, 0);
		bgfx.setViewClear(id, 0, 0, 1, 0);
		return id;
	}

	public static function __readTexture(texture:TextureBase, x:Int, y:Int, width:Int, height:Int, output:UInt8Array) {
		var bgfx = context.bgfx;
		var copy = bgfx.createTexture2D(width, height, false, 1, texture.__format, bgfx.TEXTURE_BLIT_DST | bgfx.TEXTURE_READ_BACK);
		bgfx.blit(newView(null, 0, 0, width, height), {handle: copy}, {handle: texture.__textureID, x: x, y: y, width: width, height: height});
		bgfx.readTexture({handle: copy}, output);
		for(i in 0...3) getBackend().__flushFrame(); // It's ready two frames later
		bgfx.destroyTexture(copy);
		FoxRenderer.__view = -1;
	}

	/**
		Generates the mipmaps of a texture from its first level.

		Textures made with `FoxTexture.create()` don't need it, as they do it on their own after something is rendered to them.
	**/
	public static function generateMipmap(context:Context3D, texture:FoxTexture) {
		var glTex = texture.glTexture;
		if(glTex?.__textureID == null || texture.__mipsOf == glTex.__textureID) return;

		var bgfx = context.bgfx;
		var format:Int = glTex.__format;
		texture.__mipsOf = glTex.__textureID;
		if(Std.isOfType(glTex, CubeTexture) || !hasFormat(format, bgfx.CAPS_FORMAT_TEXTURE_MIP_AUTOGEN | bgfx.CAPS_FORMAT_TEXTURE_FRAMEBUFFER)) {
			FoxLog.warning('FoxRenderer', 'Mipmaps can\'t be generated for ${texture.assetsKey ?? "this texture"}, its format or type doesn\'t support it.');
			return;
		}

		// bgfx makes the mipmaps of a render target once a view is done with it
		var width = glTex.__width, height = glTex.__height;
		var mipped = bgfx.createTexture2D(width, height, true, 1, format, bgfx.TEXTURE_RT | bgfx.TEXTURE_BLIT_DST);
		var framebuffer = bgfx.createFrameBufferFromTextures([mipped], false);
		bgfx.blit(newView(null, 0, 0, width, height), {handle: mipped}, {handle: glTex.__textureID});
		bgfx.touch(newView(framebuffer, 0, 0, width, height));
		bgfx.destroyFrameBuffer(framebuffer);
		bgfx.destroyTexture(glTex.__textureID);

		glTex.__textureID = mipped;
		texture.__mipsOf = mipped;
		FoxRenderer.__view = -1;
	}

	/**
		Sets the target framebuffer where to render stuff to. Setting it to null unbinds the target.

		@param side If the target is a `FoxFramebufferCubemap`, you can specify which side of the cube to use
	**/
	public static function setTarget(?target:FoxFramebuffer, side:FoxCubemapSide=5) {
		FoxRenderer.__target = target;
		FoxRenderer.__targetSide = target != null && target.isCubemap() ? side : 0;
		FoxRenderer.__view = -1;
		setViewport(0, 0);
		FoxRenderer.stateSwitches += 1;
	}

	static function getTargetFramebuffer():BGFXFrameBuffer {
		if(__target != null) return __target.__getHandle(__targetSide);
		return context.__state.__primaryBGFXFramebuffer; // Back buffer
	}

	static inline function getTargetWidth():Int {
		return __target != null ? __target.width : getBackend().__scaledBackBufferWidth;
	}

	static inline function getTargetHeight():Int {
		return __target != null ? __target.height : getBackend().__scaledBackBufferHeight;
	}

	/**
		Sets the region of the target to draw in, starting from its bottom left. If there's no size, it uses all of the target
	**/
	public static function setViewport(x:Int, y:Int, width:Int=0, height:Int=0) {
		if(width <= 0) width = getTargetWidth();
		if(height <= 0) height = getTargetHeight();
		if(__view != -1 && __viewport.x == x && __viewport.y == y && __viewport.width == width && __viewport.height == height) return;
		__viewport.setTo(x, y, width, height);
		__view = -1;
	}

	/**
		Clears the target, `mask` has a bit for color (1), depth (2) and stencil (4)
	**/
	public static function clear(red:Float=0, green:Float=0, blue:Float=0, alpha:Float=1, depth:Float=1, stencil:Int=0, mask:Int=7) {
		var framebuffer = getTargetFramebuffer();
		if(framebuffer == null) return;
		if(__target != null && __target.isOpaque()) alpha = 1;
		inline function byte(v:Float):Int return Std.int(Math.max(0, Math.min(1, v)) * 255 + 0.5);

		var bgfx = context.bgfx;
		var flags = 0;
		if(mask & 1 != 0) flags |= bgfx.CLEAR_COLOR;
		if(mask & 2 != 0) flags |= bgfx.CLEAR_DEPTH;
		if(mask & 4 != 0) flags |= bgfx.CLEAR_STENCIL;

		// Clears happen before the draws of a view
		setViewport(0, 0);
		__view = newView(framebuffer, 0, 0, getTargetWidth(), getTargetHeight());
		__viewFrame = context.__frameId;
		bgfx.setViewClear(__view, flags, (byte(red) << 24) | (byte(green) << 16) | (byte(blue) << 8) | byte(alpha), depth, stencil);
		bgfx.touch(__view);
	}

	public static function clearDepthStencil() {
		clear(0, 0, 0, 0, 1, 0, 6);
	}

	public inline static function useShader(shader:FoxShader) {
		if(FoxRenderer.__shader != shader) {
			if(shader.__needsCompiling) shader.compile();
			FoxRenderer.__shader = shader;
		}
	}

	/**
		Binds the textures of a shader for the next draw
	**/
	static function bindTextures(shader:FoxShader) {
		var bgfx = context.bgfx;
		for(sampler in shader.program.samplers) {
			var input = shader.textureInput.get(sampler.name);
			var tex = input?.value;
			
			// Missing texture check
			if(tex?.glTexture?.__textureID == null) tex = switch(sampler.type) {
				case "sampler2DShadow": __emptyShadow;
				case "samplerCube": __emptyCube;
				default: input == null ? BLACK_PIXEL : MISSING_TEXTURE;
			}

			if(tex.mipFilter != FoxMipFilter.MIPNONE) generateMipmap(context, tex);
			if(tex.__paramsNeedUpdate) FoxRenderer.setTextureParameters(tex);
			bgfx.setTexture(sampler.slot, getUniform(sampler.register, BGFXUniformType.SAMPLER).handle, tex.glTexture.__textureID, tex.__samplerFlags);
			FoxRenderer.stateSwitches += 1;
		}
	}

	/**
		Gets a bgfx uniform by its name in the shader
	**/
	public static function getUniform(name:String, type:BGFXUniformType, size:Int=1):FoxUniformHandle {
		var uniform = __uniforms.get(name);
		if(uniform == null) {
			uniform = {handle: context.bgfx.createUniform(name, type, size), size: size, owner: null, frame: -1};
			__uniforms.set(name, uniform);
		}
		else if(size > uniform.size) {
			// It's the same handle, but now it has more space
			uniform.handle = context.bgfx.createUniform(name, type, size);
			uniform.size = size;
			uniform.owner = null;
		}
		return uniform;
	}

	/**
		Updates the sampler flags of a texture from its parameters
	**/
	public static function setTextureParameters(texture:FoxTexture) {
		var bgfx = context.bgfx;
		var flags = switch(texture.wrapMode) {
			case FoxWrapMode.CLAMP: bgfx.SAMPLER_U_CLAMP | bgfx.SAMPLER_V_CLAMP;
			case FoxWrapMode.CLAMP_U_REPEAT_V: bgfx.SAMPLER_U_CLAMP;
			case FoxWrapMode.REPEAT: 0;
			case FoxWrapMode.REPEAT_U_CLAMP_V: bgfx.SAMPLER_V_CLAMP;
			case FoxWrapMode.MIRROR: bgfx.SAMPLER_U_MIRROR | bgfx.SAMPLER_V_MIRROR;
			case FoxWrapMode.MIRROR_U_CLAMP_V: bgfx.SAMPLER_U_MIRROR | bgfx.SAMPLER_V_CLAMP;
			case FoxWrapMode.CLAMP_U_MIRROR_V: bgfx.SAMPLER_U_CLAMP | bgfx.SAMPLER_V_MIRROR;
			case FoxWrapMode.MIRROR_U_REPEAT_V: bgfx.SAMPLER_U_MIRROR;
			case FoxWrapMode.REPEAT_U_MIRROR_V: bgfx.SAMPLER_V_MIRROR;
			default: throw "wrap bad enum";
		}

		// The anisotropy level is global in bgfx
		flags |= switch(texture.filter) {
			case FoxTextureFilter.NEAREST: bgfx.SAMPLER_MIN_POINT | bgfx.SAMPLER_MAG_POINT;
			case FoxTextureFilter.LINEAR: 0;
			default: bgfx.SAMPLER_MIN_ANISOTROPIC | bgfx.SAMPLER_MAG_ANISOTROPIC;
		}
		if(texture.mipFilter != FoxMipFilter.MIPLINEAR) flags |= bgfx.SAMPLER_MIP_POINT;

		if(texture.compareMode != null) flags |= switch(texture.compareMode) { // Hardware comparison params
			case FoxDepthCompareMode.NEVER: bgfx.SAMPLER_COMPARE_NEVER;
			case FoxDepthCompareMode.LESS: bgfx.SAMPLER_COMPARE_LESS;
			case FoxDepthCompareMode.EQUAL: bgfx.SAMPLER_COMPARE_EQUAL;
			case FoxDepthCompareMode.LESS_EQUAL: bgfx.SAMPLER_COMPARE_LEQUAL;
			case FoxDepthCompareMode.GREATER: bgfx.SAMPLER_COMPARE_GREATER;
			case FoxDepthCompareMode.NOT_EQUAL: bgfx.SAMPLER_COMPARE_NOTEQUAL;
			case FoxDepthCompareMode.GREATER_EQUAL: bgfx.SAMPLER_COMPARE_GEQUAL;
			default: bgfx.SAMPLER_COMPARE_ALWAYS;
		}

		texture.__samplerFlags = flags;
		texture.__paramsNeedUpdate = false;
	}

	/**
		Prepares a material for the next draws.
	**/
	public static function useMaterial(context:Context3D, material:FoxMaterial, ?shader:FoxShader) {
		shader ??= material.shader ?? FoxRenderer.MISSING_SHADER;
		var bgfx = context.bgfx;
		
		FoxRenderer.useShader(shader);

		__state = getBlendState(material.blendMode);
		if(material.colorWrite) {
			__state |= bgfx.STATE_WRITE_RGB;
			if(__target == null || !__target.isOpaque()) __state |= bgfx.STATE_WRITE_A;
		}
		if(material.depthTest) {
			__state |= getDepthTestState(material.depthFunc);
			if(material.depthWrite) __state |= bgfx.STATE_WRITE_Z;
		}
		__culling = material.culling;
		useMaterialState(material, shader);
	}

	public static function useMaterialForShadow(context:Context3D, material:FoxMaterial, ?shader:FoxShader) {
		shader ??= material.shader?.shadow ?? FoxRenderer.MISSING_SHADER.shadow;
		var bgfx = context.bgfx;
		
		FoxRenderer.useShader(shader);

		// TODO: Enable color for colored shadows
		__state = bgfx.STATE_WRITE_Z | bgfx.STATE_DEPTH_TEST_LESS;
		__culling = material.shadowCulling; // Preferrably FRONT
		useMaterialState(material, shader);
	}

	static function useMaterialState(material:FoxMaterial, shader:FoxShader) {
		var bgfx = context.bgfx;

		// The front is counterclockwise like in OpenGL. Triangles are upside down in the APIs where
		// the first row of a framebuffer is the top one, check FoxShaderTranslator
		if(bgfx.getCaps().originBottomLeft) __state |= bgfx.STATE_FRONT_CCW;
		renderMode = debugWireframe > 0.0 ? LINES : material.renderMode;
		var isLine = renderMode == LINES || renderMode == LINE_STRIP;
		if(!isLine) __state |= switch(__culling) {
			case FoxTriangleFace.BACK: bgfx.STATE_CULL_CCW; // bgfx culls the back with it, whatever the front is
			case FoxTriangleFace.FRONT: bgfx.STATE_CULL_CW;
			default: Int64.make(0, 0);
		}

		__lineWidth = !isLine ? 1 : (debugWireframe > 0.0 ? debugWireframe : material.lineWidth);
		if(isLine && __lineWidth <= 1) __state |= renderMode == LINES ? bgfx.STATE_PT_LINES : bgfx.STATE_PT_LINESTRIP;

		setStencil(material.stencil, isLine);

		// Uniforms
		material.pushShaderUniforms(shader);
		FoxRenderer.stateSwitches += 1;
	}

	static function setStencil(stencil:FoxStencilAction, isLine:Bool) {
		var bgfx = context.bgfx;
		__stencilFront = __stencilBack = bgfx.STENCIL_NONE;
		if(stencil == null) return;

		var backend = getBackend();
		var face = stencil.triangleFace;
		var isSingle = face == FoxTriangleFace.FRONT || face == FoxTriangleFace.BACK;
		var isAlways = stencil.compareMode == FoxStencilCompareMode.ALWAYS;

		// Both faces are compared, only the actions are for a single one
		var compare = backend.__getStencilCompareMode(cast stencil.compareMode);
		var common = bgfx.stencilFuncRef(stencil.value) | bgfx.stencilFuncRmask(isSingle && isAlways ? 0 : stencil.readMask);
		var value = common | compare
			| backend.__getBGFXStencilOpFailS(cast stencil.actionOnFail)
			| backend.__getBGFXStencilOpFailZ(cast stencil.actionOnDepthFail)
			| backend.__getBGFXStencilOpPassZ(cast stencil.actionOnBothPass);
		// The Direct3D 11 driver of Intel uses the front for both faces if the back is ALWAYS and KEEP, EQUAL with an empty mask is the same
		var ignored = common | (isAlways ? bgfx.STENCIL_TEST_EQUAL : compare)
			| bgfx.STENCIL_OP_FAIL_S_KEEP | bgfx.STENCIL_OP_FAIL_Z_KEEP | bgfx.STENCIL_OP_PASS_Z_KEEP;

		__stencilFront = face == FoxTriangleFace.BACK ? ignored : value;
		if(isSingle && !isLine) __stencilBack = face == FoxTriangleFace.BACK ? value : ignored; // Lines only have a front
		// Both faces share the read mask of the front one, bgfx takes the write mask from the other
		__stencilBack = (__stencilBack & ~bgfx.stencilFuncRmask(0xFF)) | bgfx.stencilFuncRmask(stencil.writeMask);
	}

	/**
		Renders a mesh, simple as that! Render pipeline must be set up for this.
	**/
	public static function drawMesh(context:Context3D, mesh:FoxMesh, shader:FoxShader, lod:Int=0) {
		draw(mesh.getLod(lod), shader, 1, __noInstance.getHandle());
	}

	/**
		Draws a mesh multiple times via instancing, useful for particles.

		__Note:__ For this, you need to supply extra data for each individual transform,
		aswell as using an instancing-compatible shader.
	**/
	public static function drawMeshInstanced(context:Context3D, mesh:FoxMesh, shader:FoxShader, count:Int, instanceData:FoxInstanceData, lod:Int=0) {
		if(count <= 0 || !draw(mesh.getLod(lod), shader, count, instanceData.data.getHandle())) return;
		FoxRenderer.renderedInstances += count;
	}

	static function draw(buffers:Array<FoxVertexBuffer>, shader:FoxShader, count:Int, instances:BGFXDynamicVertexBuffer):Bool {
		if(buffers == null || __culling == FoxTriangleFace.FRONT_AND_BACK) return false;
		FoxRenderer.useShader(shader);
		var program = shader.program;
		if(program == null) return false; // It has errors

		var indexBuffer:FoxIndexBuffer = cast buffers[FoxVertexBufferType.INDICES];
		var elements = indexBuffer?.count ?? 0;
		if(elements == 0) return false;
		var handle = program.program;
		var indices:BGFXDynamicIndexBuffer = null, vertices:BGFXDynamicVertexBuffer = null;
		var isThickLine = __lineWidth > 1;
		if(isThickLine) {
			var lines = FoxMeshBuffer.getLines(buffers, program.attributes, renderMode == LINE_STRIP);
			handle = getLineProgram(shader);
			if(handle == null || lines == null) return false;
			indices = lines.indices;
			vertices = lines.vertices;
			elements = lines.count;
		}
		else {
			indices = indexBuffer.getHandle();
			vertices = FoxMeshBuffer.get(buffers, program.attributes);
		}
		if(indices == null || vertices == null) return false;

		var bgfx = context.bgfx;
		bindTextures(shader); // Can make views

		var bottomLeft = bgfx.getCaps().originBottomLeft;
		if(__view == -1 || __viewFrame != context.__frameId) {
			var framebuffer = getTargetFramebuffer();
			if(framebuffer == null) {
				bgfx.discard();
				return false;
			}
			var y = bottomLeft ? getTargetHeight() - __viewport.y - __viewport.height : __viewport.y;
			__view = newView(framebuffer, Std.int(__viewport.x), Std.int(y), Std.int(__viewport.width), Std.int(__viewport.height));
			// Making it can end the frame, and textures with it
			if(__viewFrame != context.__frameId) bindTextures(shader);
			__viewFrame = context.__frameId;
		}
		shader.__submitUniforms();
		if(isThickLine) {
			__lineData[0] = __lineWidth / __viewport.width;
			__lineData[1] = __lineWidth / __viewport.height;
			__lineData[2] = __viewport.width;
			__lineData[3] = __viewport.height;
			bgfx.setUniform(getUniform("u_foxLine", BGFXUniformType.VEC4).handle, __lineData, 1);
		}

		bgfx.setDynamicVertexBuffer(0, vertices);
		bgfx.setDynamicIndexBufferIndices(indices, 0, elements);
		if(program.isInstanced) bgfx.setInstanceDataFromDynamicVertexBuffer(instances, 0, count);
		else if(count > 1) bgfx.setInstanceCount(count);
		bgfx.setState(__state, 0);
		bgfx.setStencil(__stencilFront, __stencilBack);
		if(__scissor != null) {
			var y = bottomLeft ? getTargetHeight() - __scissor.y - __scissor.height : __scissor.y;
			bgfx.setScissor(Std.int(__scissor.x), Std.int(y), Std.int(__scissor.width), Std.int(__scissor.height));
		}
		bgfx.submit(__view, handle, 0, bgfx.DISCARD_ALL);

		FoxRenderer.drawCalls += 1;
		FoxRenderer.verticesDrawn += elements * count;
		return true;
	}

	// For both the color and the alpha
	static inline function blendEquation(equation:Int64):Int64 {
		return equation | (equation << 3);
	}

	static function getBlendState(blendMode:FoxBlendMode):Int64 {
		var bgfx = context.bgfx;
		return switch(blendMode) {
			case FoxBlendMode.MIX: 
				bgfx.blendFunc(bgfx.STATE_BLEND_SRC_ALPHA, bgfx.STATE_BLEND_INV_SRC_ALPHA);
			case FoxBlendMode.ADD: 
				bgfx.blendFunc(bgfx.STATE_BLEND_ONE, bgfx.STATE_BLEND_ONE);
			case FoxBlendMode.SUBTRACT: 
				bgfx.blendFunc(bgfx.STATE_BLEND_SRC_ALPHA, bgfx.STATE_BLEND_ONE) | blendEquation(bgfx.STATE_BLEND_EQUATION_REVSUB);
			case FoxBlendMode.MULTIPLY: 
				bgfx.blendFunc(bgfx.STATE_BLEND_DST_COLOR, bgfx.STATE_BLEND_ZERO);
			case FoxBlendMode.PREMULTIPLIED_ALPHA: 
				bgfx.blendFunc(bgfx.STATE_BLEND_ONE, bgfx.STATE_BLEND_INV_SRC_ALPHA);
			case FoxBlendMode.SCREEN: 
				bgfx.blendFunc(bgfx.STATE_BLEND_ONE, bgfx.STATE_BLEND_INV_SRC_COLOR);
			case FoxBlendMode.ERASE: 
				bgfx.blendFunc(bgfx.STATE_BLEND_ZERO, bgfx.STATE_BLEND_INV_SRC_ALPHA);
			case FoxBlendMode.EXCLUSION: 
				bgfx.blendFunc(bgfx.STATE_BLEND_INV_DST_COLOR, bgfx.STATE_BLEND_INV_SRC_COLOR);
			case FoxBlendMode.XOR:
				bgfx.blendFunc(bgfx.STATE_BLEND_INV_DST_ALPHA, bgfx.STATE_BLEND_INV_SRC_ALPHA);
			case FoxBlendMode.MASK:
				bgfx.blendFunc(bgfx.STATE_BLEND_ZERO, bgfx.STATE_BLEND_SRC_ALPHA);
			case FoxBlendMode.LIGHTEN: 
				bgfx.blendFunc(bgfx.STATE_BLEND_ONE, bgfx.STATE_BLEND_ONE) | blendEquation(bgfx.STATE_BLEND_EQUATION_MAX);
			case FoxBlendMode.DARKEN:
				bgfx.blendFunc(bgfx.STATE_BLEND_ONE, bgfx.STATE_BLEND_ONE) | blendEquation(bgfx.STATE_BLEND_EQUATION_MIN);
			default: Int64.make(0, 0);
		}
	}

	/**
		Sets the region where pixels can be drawn, starting from the bottom left of the target. `null` or an empty one disables it
	**/
	public static function setScissorRect(rect:Rectangle) {
		__scissor = rect == null || rect.isEmpty() ? null : rect;
	}
	
	/** 
		A GPU texture that can be of any available format
		It can hold any sort of values, for deferred renderers and storage.
	
		For a friendly list of available formats, check MDN's [texImage2D() types](https://developer.mozilla.org/en-US/docs/Web/API/WebGLRenderingContext/texImage2D#type). 
		If the device doesn't support one, the closest that it does is used.

		@param mipmaps Whether to have space for mipmaps
		@param isTarget Whether it can be rendered to
	**/
	public static function createTextureStorage(width:Int, height:Int, format:String="rgba", type:String="unsigned_byte", mipmaps:Bool=false, isTarget:Bool=true):Texture {
		var bgfx = context.bgfx;
		var bgfxFormat = getTextureFormat(format, type, isTarget);
		var flags = isTarget ? bgfx.TEXTURE_RT : Int64.make(0, 0);

		// It doesn't make a texture on the GPU until something is uploaded
		FoxRenderer.allocationsThisFrame += 2;
		@:privateAccess var tex = new Texture(context, width, height, cast 1, false, 0);
		tex.__textureID = bgfx.createTexture2D(width, height, mipmaps, 1, bgfxFormat, flags);
		tex.__format = tex.__internalFormat = bgfxFormat;
		tex.__textureFlags = flags;
		return tex;
	}

	public static function createTextureCubemapStorage(size:Int, format:String="rgba", type:String="unsigned_byte", mipmaps:Bool=false):CubeTexture {
		var bgfx = context.bgfx;
		var bgfxFormat = getTextureFormat(format, type);

		FoxRenderer.allocationsThisFrame += 2;
		@:privateAccess var tex = new CubeTexture(context, size, cast 1, false, 0);
		tex.__textureID = bgfx.createTextureCube(size, mipmaps, 1, bgfxFormat, bgfx.TEXTURE_RT);
		tex.__format = tex.__internalFormat = bgfxFormat;
		tex.__textureFlags = bgfx.TEXTURE_RT;
		return tex;
	}

	static function hasFormat(format:Int, caps:Int):Bool {
		return (cast context.bgfx.getCaps().formats[format]:Int) & caps == caps;
	}

	/**
		Gets the bgfx format for the name of an OpenGL format and type
	**/
	public static function getTextureFormat(fmt:String, type:String="unsigned_byte", isTarget:Bool=true):BGFXTextureFormat {
		fmt = fmt.toUpperCase();
		type = type.toUpperCase();

		var candidates:Array<BGFXTextureFormat>;
		if(StringTools.endsWith(fmt, "STENCIL8"))
			candidates = [BGFXTextureFormat.D24S8, BGFXTextureFormat.D32FS8];
		else if(StringTools.startsWith(fmt, "DEPTH_COMPONENT")) candidates = switch(fmt.substr(15)) {
			case "16": [BGFXTextureFormat.D16, BGFXTextureFormat.D24];
			case "32", "32F": [BGFXTextureFormat.D32F, BGFXTextureFormat.D24, BGFXTextureFormat.D16];
			default: [BGFXTextureFormat.D24, BGFXTextureFormat.D32F, BGFXTextureFormat.D24S8, BGFXTextureFormat.D16];
		}
		else {
			var size = new EReg("(8|16|32)F?$", "");
			var bits = size.match(fmt) ? size.matched(1) : switch(type) {
				case "FLOAT": "32";
				case "HALF_FLOAT", "HALF_FLOAT_OES": "16";
				default: "8";
			}
			// Formats of 3 channels are rarely supported
			var channels = StringTools.contains(fmt, "B") ? 4 : (StringTools.contains(fmt, "G") ? 2 : 1);
			var half = [BGFXTextureFormat.R16F, BGFXTextureFormat.RG16F, null, BGFXTextureFormat.RGBA16F][channels - 1];
			candidates = switch(bits) {
				case "32": [[BGFXTextureFormat.R32F, BGFXTextureFormat.RG32F, null, BGFXTextureFormat.RGBA32F][channels - 1], half];
				case "16": [half];
				default: [[BGFXTextureFormat.R8, BGFXTextureFormat.RG8, null, BGFXTextureFormat.RGBA8][channels - 1]];
			}
			candidates.push(BGFXTextureFormat.RGBA8);
		}

		var bgfx = context.bgfx;
		var needed = isTarget ? bgfx.CAPS_FORMAT_TEXTURE_FRAMEBUFFER : bgfx.CAPS_FORMAT_TEXTURE_2D;
		for(format in candidates) if(hasFormat(format, needed)) return format;
		return candidates[candidates.length - 1];
	}

	/**
		Translates and compiles a shader. Returns `null` if it fails, with the errors in the log.
	**/
	public static function createProgramFromSources(vertexSource:String, fragmentSource:String, ?shaderAssetsKey:String):FoxShaderProgramData {
		var translated = translateShader(vertexSource, fragmentSource, shaderAssetsKey, false);
		var program = createProgram(translated, shaderAssetsKey);
		if(program == null) return null;

		var attributes = 0;
		for(i => name in ["Position", "TexCoord", "Normal", "Tangent", "Color", "BoneWeight", "BoneIndex", null, "SkinCenter", "SkinOffset"])
			if(translated.attributes.contains('foxlite_$name')) attributes |= 1 << i; // Same order as FoxVertexBufferType

		return {
			program: program,
			uniforms: translated.uniforms,
			samplers: translated.samplers,
			attributes: attributes | 1,
			isInstanced: translated.attributes.contains("foxlite_InstanceData"),
			line: null,
			lineFailed: false
		};
	}

	/**
		Gets the version of a compiled shader for lines thicker than a pixel, its uniforms are the same
	**/
	static function getLineProgram(shader:FoxShader):BGFXProgram {
		var program = shader.program;
		if(program.line == null && !program.lineFailed) {
			program.line = createProgram(translateShader(shader.__vertSource, shader.__fragSource, shader.assetsKey, true), shader.assetsKey);
			program.lineFailed = program.line == null;
		}
		return program.line;
	}

	static function translateShader(vertexSource:String, fragmentSource:String, shaderAssetsKey:String, isLine:Bool):FoxTranslatedShader {
		var caps = context.bgfx.getCaps();
		try {
			return FoxShaderTranslator.translate(vertexSource, fragmentSource, caps.homogeneousDepth, caps.originBottomLeft, isLine);
		} catch(e:haxe.Exception) {
			FoxLog.warning("FoxRenderer", 'Error translating the shader ${shaderAssetsKey ?? "<anonymous>"}: ${e.message}');
			return null;
		}
	}

	static function createProgram(translated:FoxTranslatedShader, shaderAssetsKey:String):BGFXProgram {
		if(translated == null) return null;
		shaderAssetsKey ??= "<anonymous>";
		var vertex = compileShader(translated.vertex, translated.varyingDef, true, shaderAssetsKey);
		var fragment = vertex == null ? null : compileShader(translated.fragment, translated.varyingDef, false, shaderAssetsKey);
		if(fragment == null) {
			if(vertex != null) context.bgfx.destroyShader(vertex);
			return null;
		}
		return context.bgfx.createProgram(vertex, fragment, true);
	}

	static function compileShader(source:String, varyingDef:String, isVertex:Bool, shaderAssetsKey:String):BGFXShader {
		var bgfx = context.bgfx;
		var key = ShaderCache.getKey(bgfx, source, varyingDef, isVertex);
		var bytes = ShaderCache.load(key);
		if(bytes == null) {
			bytes = bgfx.compileShaderString(isVertex ? BGFXShaderType.VERTEX : BGFXShaderType.FRAGMENT, source, varyingDef);
			if(bytes == null) {
				FoxLog.warning("FoxRenderer", 'Error compiling the ${isVertex ? "vertex" : "fragment"} shader of $shaderAssetsKey:\n${bgfx.getLastShaderMessage()}');
				return null;
			}
			ShaderCache.save(key, bytes, new StringMap());
		}
		return bgfx.createShader(bgfx.copy(UInt8Array.fromBytes(bytes), bytes.length));
	}
}
