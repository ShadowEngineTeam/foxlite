package foxlite.texture;

import foxlite.material.FoxDepthCompareMode;
import foxlite.FoxLog;
import StringTools;
import haxe.crypto.Base64;
import haxe.io.Path;

import lime.utils.Assets;
import lime.graphics.Image;
import lime.system.ThreadPool;
import lime.utils.Bytes;
import lime.utils.UInt8Array;

import foxlite.FoxCache;
import foxlite.loaders.FoxLoaderUtil;
import foxlite.renderer.FoxRenderer;
import foxlite.texture.FoxMipFilter;
import foxlite.texture.FoxTextureFilter;
import foxlite.texture.FoxWrapMode;
import openfl.display.BitmapData;
import openfl.display3D.Context3D;
import openfl.display3D.Context3DTextureFormat;
import openfl.display3D.textures.TextureBase;
import openfl.display3D.textures.RectangleTexture;
import openfl.display3D.textures.Texture;


typedef FoxTextureParams = {
	?wrapMode:FoxWrapMode, 
	?filter:FoxTextureFilter, 
	?mipFilter:FoxMipFilter
}

class FoxTexture {
	public var context:Context3D = null;

	public var wrapMode(default, set):FoxWrapMode;
	public var filter(default, set):FoxTextureFilter;
	public var mipFilter(default, set):FoxMipFilter;
	
	/**
		If set, depth comparison parameters will be set for this texture,
		used in hardware shadows filtering
	**/
	public var compareMode(default, set):Null<FoxDepthCompareMode>;

	public var glTexture:TextureBase; // Fix C++ black textures via downcast
	public var assetsKey:String;

	/**
		Wheter or not this texture is loaded

		This property also indicates wheter this texture has a valid `glTexture`,
		usually assigned when images load
	**/
	public var loaded(get, never):Bool;

	function get_loaded():Bool {
		return glTexture != null;
	}

	public var width(get, default):Int;
	public var height(get, default):Int;

	public var __paramsNeedUpdate:Bool = true;

	/**
		The bgfx sampler flags made from the parameters
	**/
	public var __samplerFlags:Int = 0;

	/**
		The bgfx texture that already has mipmaps, or that can't have them
	**/
	public var __mipsOf:Dynamic = null;

	private function set_wrapMode(v:FoxWrapMode):FoxWrapMode {
		if(this.wrapMode == v) return v;
		__paramsNeedUpdate = true;
		return this.wrapMode = v;
	}

	private function set_filter(v:FoxTextureFilter):FoxTextureFilter {
		if(this.filter == v) return v;
		__paramsNeedUpdate = true;
		return this.filter = v;
	}

	private function set_mipFilter(v:FoxMipFilter):FoxMipFilter {
		if(this.mipFilter == v) return v;
		__paramsNeedUpdate = true;
		return this.mipFilter = v;
	}

	private function set_compareMode(v:Null<FoxDepthCompareMode>):Null<FoxDepthCompareMode> {
		if(this.compareMode == v) return v;
		__paramsNeedUpdate = true;
		return this.compareMode = v;
	}

	private function get_width():Int {
		return glTexture?.__width ?? 0;
	}

	private function get_height():Int {
		return glTexture?.__height ?? 0;
	}

	// Used to store information when resizing
	// If the texture was loaded from a file, it cannot be resized
	private var __format:String = null;
	private var __type:String = null;

	public function new(wrapMode:FoxWrapMode=FoxWrapMode.CLAMP, filter:FoxTextureFilter=FoxTextureFilter.LINEAR, mipFilter:FoxMipFilter=FoxMipFilter.MIPNONE) {
		FoxRenderer.allocationsThisFrame += 1;
		context = FoxRenderer.getContext();
		this.wrapMode = wrapMode;
		this.filter = filter;
		this.mipFilter = mipFilter;
	}

	public function asBitmapData():BitmapData {
		return BitmapData.fromTexture(glTexture);
	}

	// Copies this texture object, does not create new data on GPU
	public function copy():FoxTexture {
		var tex = new FoxTexture();
		tex.wrapMode = wrapMode;
		tex.filter = filter;
		tex.mipFilter = mipFilter;
		tex.glTexture = tex.glTexture;
		return tex;
	}

	public function generateMipmaps() {
		FoxRenderer.generateMipmap(context, this);
	}

	/**
		Resizes this texture. Intended for framebuffer textures,

		__Note:__ This will not work with textures that have been wrapped/loaded from a file.
	**/
	public function resize(width:Int, height:Int):FoxTexture {
		if(__format == null || __type == null) {
			FoxLog.warning("FoxTexture", "Wrapped/Loaded textures cannot be resized!!!");
			return this;
		}
		glTexture?.dispose();
		glTexture = FoxRenderer.createTextureStorage(width, height, __format, __type);
		return this;
	}

	/**
		Instance version of `FoxTexture.wrap()`

		Takes a `BitmapData` and sets it as the GPU texture

		__Note:__ This will not update any extra information of this texture, such as format or type.
	**/
	public function take(bitmap:BitmapData) {
		if(bitmap.__texture == null) bitmap.getTexture(context);
		glTexture = bitmap.__texture;
	}

	/**
		Instance version of `FoxTexture.wrapGL()`

		Takes a `Texture` and sets it as the GPU texture

		__Note:__ This will not update any extra information of this texture, such as format or type.
	**/
	public function takeGL(texture:TextureBase) {
		glTexture = texture;
	}

	public function destroy() {
		glTexture?.dispose();
		if(assetsKey != null) FoxCache.textures().remove(assetsKey);
		glTexture = null;
	}

	public static function fromBitmapData(data:BitmapData, format:Context3DTextureFormat=Context3DTextureFormat.BGRA, mipmaps:Bool=false, ?params:FoxTextureParams):FoxTexture {
		if(data == null) return null;
		// TODO: Add compressed textures
		var tex = FoxRenderer.getContext().createTexture(data.width, data.height, format, false);
		tex.uploadFromBitmapData(data, 0, mipmaps);

		var foxTex = FoxTexture.wrapGL(tex);
		if(params != null) {
			foxTex.wrapMode = params.wrapMode ?? FoxWrapMode.CLAMP;
			foxTex.filter = params.filter ?? FoxTextureFilter.LINEAR;
			foxTex.mipFilter = params.mipFilter ?? FoxMipFilter.MIPNONE;
		}
		return foxTex;
	}

	/**
		Loads a `FoxTexture` from an image located in `images/` (with .png extension)
	**/
	public static function fromImage(name:String, mipmaps:Bool=false, format:Context3DTextureFormat=Context3DTextureFormat.BGRA, ?params:FoxTextureParams):FoxTexture {
		return fromImageRaw(FoxLoaderUtil.imagePath(name), mipmaps, format, params);
	}
	
	/**
		Loads a `FoxTexture` using a full raw asset path (including extension)

		This may also include compressed textures with the .dds and .astc extension
	**/
	public static function fromImageRaw(name:String, mipmaps:Bool=false, format:Context3DTextureFormat=Context3DTextureFormat.BGRA, ?params:FoxTextureParams):FoxTexture {
		return load(name, null, format, params);
	}

	/**
		Loads a `FoxTexture` from the bytes of an image, like the ones inside of model files

		@param name The name that it will have in the cache
	**/
	public static function fromImageBytes(name:String, bytes:haxe.io.Bytes, ?params:FoxTextureParams):FoxTexture {
		return load(name, bytes, Context3DTextureFormat.BGRA, params);
	}

	static function load(name:String, bytes:haxe.io.Bytes, format:Context3DTextureFormat, params:FoxTextureParams):FoxTexture {
		if(FoxCache.textures().exists(name)) return FoxCache.textures().get(name);
		
		var isDataUrl = StringTools.startsWith(name, "data:");
		if(bytes == null && !Assets.exists(name) && !isDataUrl) {
			FoxLog.warning('FoxTexture', 'Could not load image: ${name} (Not found.)');
			return null;
		}

		var foxTex = new FoxTexture();

		if(params != null) {
			foxTex.wrapMode = params.wrapMode ?? FoxWrapMode.CLAMP;
			foxTex.filter = params.filter ?? FoxTextureFilter.LINEAR;
			foxTex.mipFilter = params.mipFilter ?? FoxMipFilter.MIPNONE;
		}
		
		foxTex.assetsKey = name;
		FoxCache.textures().set(name, foxTex);

		function onImageLoaded(image:Image) {
			if(image == null) {
				FoxLog.warning('FoxTexture', 'Could not create image: ${name} (Image error.)');
				FoxCache.textures().remove(name);
				return;
			}
			else if(image?.buffer == null) {
				FoxLog.warning('FoxTexture', 'Could not create texture: ${name} (Asset was found, but Buffer is non-existant.)');
				FoxCache.textures().remove(name);
				return;
			}
			#if foxlite_verbose
			// We added it earlier but let the user know that it did load correctly
			FoxLog.log("FoxTexture", "Add texture to cache: " + (StringTools.startsWith(name, "data:") ? "<Base64URL_String>" : name));
			#end
			
			// Make it compatible with openfl...
			#if sys
			image.format = cast 2; // BGRA32
			image.premultiplied = true;
			#end

			function task() {
				var tex = FoxRenderer.getContext().createTexture(image.width, image.height, format, false);
				tex.__uploadFromImage(image);
				image = null;
				foxTex.takeGL(tex);
			}

			if(FoxRenderer.forceSyncLoading)
				task();
			else
				FoxRenderer.runTaskAtNextDraw(task);
		}

		function onImageError(e:Dynamic) {
			FoxLog.warning('FoxTexture', 'Could not create image: ${name} ($e)');
			FoxCache.textures().remove(name);
		}

		if(Path.extension(name).toLowerCase() == "tga") onImageLoaded(FoxTGA.decode(bytes ?? Assets.getBytes(name)));
		else if(bytes != null) {
			if(ThreadPool.isMainThread() && !FoxRenderer.forceSyncLoading) {
				var future = Image.loadFromBytes(bytes);
				future.onComplete(onImageLoaded);
				future.onError(onImageError);
			}
			else
				onImageLoaded(Image.fromBytes(bytes));
		}
		else if(isDataUrl) {
			// We can load it right away
			var components = name.split(',');
			var image = Image.fromBase64(components[1], components[0].substr(5, components[0].indexOf(';base64')-5));
			onImageLoaded(image); 
		} 
		else if(["dds", "astc"].contains(Path.extension(name).toLowerCase())) {
			// Loading a compressed texture?
			foxTex = FoxTexture.fromImageCompressed(name, params);	
		}
		else {
			// If we're on the main thread, load it async, else lime's own thread pool system clashes with itself (bruh)
			if(ThreadPool.isMainThread() && !FoxRenderer.forceSyncLoading) {
				var future = Assets.loadImage(name, false);
				future.onComplete(onImageLoaded);
				future.onError(onImageError);
			}
			else
				onImageLoaded(Assets.getImage(name));
		}

		return foxTex;
	}

	/**
		Loads a compressed texture.

		__Note:__ This behaves exactly like `fromImageRaw`, meaning the path is relative and must include file extension

		Formats that the device doesn't support are decompressed when they're uploaded, so they take more memory.

		This expects a texture in the [DDS format](https://en.wikipedia.org/wiki/DirectDraw_Surface) or [ASTC format](https://en.wikipedia.org/wiki/Adaptive_scalable_texture_compression).
		A binary file containing a header, width, height, pixel format and data.
		This may also contain mipmaps. 3D Textures and texture arrays are not supported.

		You can use [AMD's Compressonator](https://gpuopen.com/compressonator/) to compress them in S3TC format. For ASTC, use [astc-encoder](https://github.com/ARM-software/astc-encoder).
	**/
	public static function fromImageCompressed(name:String, ?params:FoxTextureParams):FoxTexture {
		if(FoxCache.textures().exists(name)) return FoxCache.textures().get(name);

		var isDataUrl = StringTools.startsWith(name, "data:");
		if(!Assets.exists(name) && !isDataUrl) {
			FoxLog.warning('FoxTexture', 'Could not load compressed image: ${name} (Not found.)');
			return null;
		}

		var foxTex = new FoxTexture();

		if(params != null) {
			foxTex.wrapMode = params.wrapMode ?? FoxWrapMode.CLAMP;
			foxTex.filter = params.filter ?? FoxTextureFilter.LINEAR;
			foxTex.mipFilter = params.mipFilter ?? FoxMipFilter.MIPNONE;
		}
		
		foxTex.assetsKey = name;
		#if foxlite_verbose
		FoxLog.log("FoxTexture", "Add texture to cache: " + (StringTools.startsWith(name, "data:") ? "<Base64URL_String>" : name));
		#end
		FoxCache.textures().set(name, foxTex);

		function onBytesLoaded(bytes:haxe.io.Bytes) {
			if(bytes == null) {
				FoxLog.warning('FoxTexture', 'Could not create compressed image: ${name} (ImageBytes error.)');
				FoxCache.textures().remove(name);
				return;
			}

			var magic = bytes.getInt32(0);
			var result = switch(magic) {
				case 0x20534444: __fromDDSBytes(bytes, foxTex); // DDS
				case 0x5CA1AB13: __fromASTCBytes(bytes, foxTex); // ASTC (astcenc)
				default: {
					FoxLog.warning('FoxTexture', 'Could not create compressed image: ${name} (Unrecognized compressed texture. Header: ${bytes.getString(0, 4)})');
					false;
				}
			}
			if(!result) FoxCache.textures().remove(name);
			// We added it earlier but let the user know that it did load correctly (also only do it if we actually created it)
			#if foxlite_verbose
			else FoxLog.log("FoxTexture", "Add compressed texture to cache: " + (StringTools.startsWith(name, "data:") ? "<Base64URL_String>" : name));
			#end
		}

		function onBytesError(e:Dynamic) {
			FoxLog.warning('FoxTexture', 'Could not create compressed image: ${name} ($e)');
			FoxCache.textures().remove(name);
		}

		if(isDataUrl) {
			// We can load it right away
			var components = name.split(',');
			
			var bytes = Base64.decode(components[1]);
			onBytesLoaded(bytes); 
		}
		else {
			// If we're on the main thread, load it async, else lime's own thread pool system clashes with itself (bruh)
			if(ThreadPool.isMainThread() && !FoxRenderer.forceSyncLoading) {
				var future = Assets.loadBytes(name);
				future.onComplete(onBytesLoaded);
				future.onError(onBytesError);
			}
			else
				onBytesLoaded(Assets.getBytes(name));
		}

		return foxTex;
	}

	/**
		Reference: https://learn.microsoft.com/en-us/windows/win32/direct3ddds/dx-graphics-dds-pguide
	**/
	@:dox(hide) @:noCompletion public static function __fromDDSBytes(bytes:haxe.io.Bytes, outTex:FoxTexture) {
		if(bytes.length < 128 || bytes.getInt32(0) != 0x20534444) {
			FoxLog.warning('FoxTexture', 'Invalid DDS image: ${outTex.assetsKey} (Bad magic number.)');
			return false;
		}
		var height = bytes.getInt32(12);
		var width = bytes.getInt32(16);
		var fourCC = bytes.getString(84, 4);
		if((bytes.getInt32(80) & 0x4) == 0 || !["DXT1", "DXT3", "DXT5", "ATI1", "BC4U", "BC4S", "ATI2", "BC5U", "BC5S", "ETC1", "ETC2", "ETCA", "DX10"].contains(fourCC)) {
			FoxLog.warning('FoxTexture', 'Could not create compressed image: ${outTex.assetsKey} (DDS is uncompressed or has an unsupported FourCC: $fourCC)');
			return false;
		}
		if(fourCC == "ETCA") bytes.blit(84, haxe.io.Bytes.ofString("ET2A"), 0, 4); // Compressonator and bgfx name it differently

		function task() {
			// bgfx reads the format and mipmaps from the file
			var context = FoxRenderer.getContext();
			var bgfx = context.bgfx;
			@:privateAccess var tex = new Texture(context, width, height, cast 1, false, 0);
			tex.__textureID = bgfx.createTexture(bgfx.copy(UInt8Array.fromBytes(bytes), bytes.length), haxe.Int64.make(0, 0));
			outTex.__mipsOf = tex.__textureID;
			outTex.takeGL(tex);
		}

		if(FoxRenderer.forceSyncLoading)
			task();
		else
			FoxRenderer.runTaskAtNextDraw(task);
		return true;
	}

	/**
		Reference: https://github.com/ARM-software/astc-encoder/blob/main/Docs/FileFormat.md
		The format doesn't have mipmaps
	**/
	@:dox(hide) @:noCompletion public static function __fromASTCBytes(bytes:haxe.io.Bytes, outTex:FoxTexture) {
		function task() {
			var tex = FoxRenderer.getContext().createASTCTexture(bytes);
			if(!tex.supported) {
				FoxLog.warning('FoxTexture', 'Could not create compressed image: ${outTex.assetsKey} (Its ASTC format is not supported.)');
				return;
			}
			outTex.__mipsOf = tex.__textureID;
			outTex.takeGL(tex);
		}

		if(FoxRenderer.forceSyncLoading)
			task();
		else
			FoxRenderer.runTaskAtNextDraw(task);
		return true;
	}

	/**
		Creates a texture on the GPU, this texture can be used as a render target.

		For a friendly list of available formats, check MDN's [texImage2D() types](https://developer.mozilla.org/en-US/docs/Web/API/WebGLRenderingContext/texImage2D#type). 
	**/
	public static function create(width:Int, height:Int, format:String="rgba", type:String="unsigned_byte"):FoxTexture {
		var tex = FoxTexture.wrapGL(FoxRenderer.createTextureStorage(width, height, format, type));
		tex.__format = format.toUpperCase();
		tex.__type = type.toUpperCase();
		return tex;
	}

	/**
		Lighter version of fromBitmapData()
	
		Note: Use this **if** the bitmap data **already has a GPU texture attached** to it.
	*/
	public static function wrap(bitmap:BitmapData):FoxTexture {
		var texture = new FoxTexture();
		texture.take(bitmap);
		return texture;
	}

	/*
	* For wrapping GLTextures 
	*/
	public static function wrapGL(glTexture:TextureBase):FoxTexture {
		var texture = new FoxTexture();
		texture.glTexture = glTexture;
		return texture;
	}

}