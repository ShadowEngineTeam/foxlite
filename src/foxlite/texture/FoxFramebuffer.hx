
// A framebuffer that can hold any sort of values, for deferred renderers and storage

package foxlite.texture;

import StringTools;
import foxlite.polyfill.TypedArray;
import foxlite.renderer.FoxRenderer;
import foxlite.FoxLog;
import foxlite.texture.FoxTexture;
import foxlite.material.FoxDepthCompareMode;
import lime.graphics.bgfx.BGFXAttachment;
import lime.graphics.bgfx.BGFXFrameBuffer;
import lime.graphics.bgfx.BGFXTexture;
import lime.graphics.bgfx.BGFXTextureFormat;
import lime.utils.UInt8Array;
import openfl.display3D.Context3D;
import openfl.display3D.textures.Texture;
import openfl.display3D.textures.CubeTexture;
import openfl.errors.RangeError;

/**
	A framebuffer that can be used as target for rendering.

	There is no pre-defined width and height, instead, the textures provided
	with `setColorTexture()` and `setDepthTexture()` defines the target resolution.
	**/
class FoxFramebuffer {
	
	/**
		Only holds the size, for compatibility with Context3D
	**/
	public var glTexture:Texture = null;
	public var depthBuffer:FoxTexture = null;
	public var colorBuffers:Array<FoxTexture> = [];
	public var hasDepth:Bool = false;
	public var hasStencil:Bool = false;
	public var context:Context3D = null;

	/**
		The output index of each color buffer
	**/
	public var drawBuffers:Array<Int> = [];

	// Made when they're needed, by cubemap side
	var __handles:Array<BGFXFrameBuffer> = [];
	var __attached:Array<BGFXTexture> = [];

	public var width(get, null):Int;
	public var height(get, null):Int;

	function get_width():Int {
		return glTexture.__width;
	}

	function get_height():Int {
		return glTexture.__height;
	}

	public function new() {
		FoxRenderer.allocationsThisFrame += 2;
		context = FoxRenderer.getContext();

		@:privateAccess glTexture = new Texture(context, 2, 2, cast 1, false, 0);
	}

	/**
		Gets the bgfx framebuffer with the current textures
	**/
	public function __getHandle(side:Int=0):BGFXFrameBuffer {
		// To match the indices of the shader outputs
		var order = [for(i in 0...drawBuffers.length) i];
		order.sort((a, b) -> drawBuffers[a] - drawBuffers[b]);
		var textures = [for(i in order) colorBuffers[i]];
		if(depthBuffer != null) textures.push(depthBuffer);
		if(textures.length == 0) return null;

		var changed = textures.length != __attached.length;
		if(!changed) for(i => texture in textures) if(texture.glTexture?.__textureID != __attached[i]) changed = true;
		if(changed) {
			__destroyHandles();
			__attached = [for(texture in textures) texture.glTexture?.__textureID];
		}
		if(__attached.contains(null)) return null;

		if(__handles[side] == null) {
			var attachments:Array<BGFXAttachment> = [for(i => texture in __attached) {
				handle: texture,
				layer: side,
				flags: i < colorBuffers.length ? 1 : 0 // Makes mipmaps if it has them, depth can't
			}];
			__handles[side] = context.bgfx.createFrameBufferFromAttachments(attachments, false);
		}
		return __handles[side];
	}

	function __destroyHandles() {
		for(handle in __handles) if(handle != null) context.bgfx.destroyFrameBuffer(handle);
		__handles.resize(0);
		__attached.resize(0);
	}

	function __canAttach(texture:FoxTexture):Bool {
		if(texture == null) return true;
		if(Std.isOfType(texture.glTexture, CubeTexture) != isCubemap()) throw "Invalid texture!";
		if(texture.glTexture.__textureFlags & context.bgfx.TEXTURE_RT != 0) return true;
		FoxLog.warning("FoxFramebuffer", "Only textures made with create() can be attached to a framebuffer!");
		return false;
	}

	/**
		If the first color buffer has no alpha channel
	**/
	public function isOpaque():Bool {
		return colorBuffers.length > 0 && @:privateAccess StringTools.startsWith(colorBuffers[0].__format ?? "", "RGB")
			&& @:privateAccess !StringTools.startsWith(colorBuffers[0].__format, "RGBA");
	}

	/**
		Attaches a depth texture to this framebuffer.

		Setting `texture` to null removes the attachment.

		@param texture A valid `FoxTexture`
		@returns `true` if the framebuffer attachment has been successful
	**/
	public function setDepthTexture(?texture:FoxTexture, withStencil:Bool=true):Bool {
		if(!__canAttach(texture)) return false;
		hasDepth = texture != null;
		hasStencil = withStencil && hasDepth && @:privateAccess StringTools.endsWith(texture.__format ?? "", "STENCIL8");
		depthBuffer = texture;
		return true;
	}

	/**
		Attaches a color texture to this framebuffer, you can also specify a color buffer output (first attachment MUST be 0)

		Setting `texture` to null removes the attachment.

		@param texture A valid `FoxTexture`
		@returns `true` if the framebuffer attachment has been successful
	**/
	public function setColorTexture(index:Int, ?texture:FoxTexture):Bool {
		if(!__canAttach(texture)) return false;

		var idx = drawBuffers.indexOf(index);
		if(texture != null) {
			if(idx == -1) {
				drawBuffers.push(index);
				colorBuffers.push(texture);
			}
			else colorBuffers[idx] = texture;

			// To have some level of compatibility with Context3D, adapt the resolution of buffer0
			if(index == 0) __setSize(texture);
		}
		else if(idx != -1) {
			drawBuffers.splice(idx, 1);
			colorBuffers.splice(idx, 1);
		}
		return true;
	}

	function __setSize(texture:FoxTexture) {
		glTexture.__width = texture.width;
		glTexture.__height = texture.height;
	}

	/**
		Warning! This will resize all color buffers aswell as the depth and stencil buffers if attached!

		Intended for output framebuffers only!
	**/
	public function resize(newWidth:Int, newHeight:Int) {
		if(newWidth == width && newHeight == height) {
			return;
		}
		for(texture in colorBuffers) texture.resize(newWidth, newHeight);
		depthBuffer?.resize(newWidth, newHeight);
		if(colorBuffers.length > 0) __setSize(colorBuffers[0]);
	}

	/**
		Reads a region of the framebuffer texture in the GPU and stores it in a buffer.

		__Note:__ This operation is slow, it waits for the GPU to finish! It only works with textures of 8 bits per channel.

		The first row is the bottom one.

		@param x The X coordinate of the region 
		@param y The Y coordinate of the region
		@param width The Width of the region
		@param height The Height of the region
		@param output (Optional) If set, data will be written to this buffer

	**/
	public function readPixels(x:Int=0, y:Int=0, ?width:Int, ?height:Int, ?output:UInt8Array):UInt8Array {
		var source = colorBuffers[drawBuffers.indexOf(0)]?.glTexture;
		if(source?.__textureID == null || source.__format != BGFXTextureFormat.RGBA8) {
			FoxLog.warning("FoxFramebuffer", "Only color buffers of 8 bits per channel can be read!");
			return null;
		}
		if(width == null) width = this.width - x;
		if(height == null) height = this.height - y;

		var buffer = output ?? new UInt8Array(width*height*4);
		FoxRenderer.__readTexture(source, x, y, width, height, buffer);
		return buffer;
	}

	public function isCubemap():Bool {
		return false;
	}

	public function destroy(destroyBuffers:Bool=false) {
		__destroyHandles();
		drawBuffers.resize(0);
		if(destroyBuffers) {
			depthBuffer?.destroy();
			for(c in colorBuffers) c.destroy();
		}
		depthBuffer = null;
		colorBuffers.resize(0);
	}

	/**
		Convenience method to create a 2D framebuffer (no depth nor stencil attached)
	**/
	public static function create2D(width:Int, height:Int, alphaChannel:Bool=true, type:String="unsigned_byte"):FoxFramebuffer {
		var fb = new FoxFramebuffer();
		var color = FoxTexture.create(width, height, alphaChannel ? "rgba" : "rgb", type);
		fb.setColorTexture(0, color);
		return fb;
	}

	/**
		Convenience method to create a 3D framebuffer (depth+stencil buffers attached)
	**/
	public static function create3D(width:Int, height:Int, alphaChannel:Bool=true, type:String="unsigned_byte"):FoxFramebuffer {
		var fb = new FoxFramebuffer();
		var depth = FoxTexture.create(width, height, "DEPTH24_STENCIL8", "UNSIGNED_INT_24_8");
		var color = FoxTexture.create(width, height, alphaChannel ? "rgba" : "rgb", type);

		depth.filter = FoxTextureFilter.NEAREST;
		fb.setDepthTexture(depth);
		fb.setColorTexture(0, color);
		return fb;
	}

	/**
		Convenience method to create a Deferred 3D framebuffer

		Deferred Rendering is a technique where lighting calculations are postponed
		until after all the geometry has been processed.

		To do this we need multiple buffers to store information and combine them in the
		passes.

		By default, FoxLite shaders and passes are all Forward Rendered, meaning
		lighting happens when the geometry is rendered.

		__Note:__ Alpha channel will be always available for extra storage.

		If `bufferCount` is 0, only the depth buffer will be attached to the framebuffer, which may not work on all platforms.
	**/
	public static function createDeferred(width:Int, height:Int, bufferCount:Int=1, precision:String="32F"):FoxFramebuffer {
		final maxColorAttachments = FoxRenderer.getContext().bgfx.getCaps().limits.maxFBAttachments;
		if(bufferCount > maxColorAttachments) throw new RangeError('Too many color attachments. ($bufferCount of $maxColorAttachments)');
		var fb = new FoxFramebuffer();
		var depth = FoxTexture.create(width, height, "DEPTH24_STENCIL8", "UNSIGNED_INT_24_8");
		depth.filter = FoxTextureFilter.NEAREST;
		fb.setDepthTexture(depth);

		for(i in 0...bufferCount) {
			var color = FoxTexture.create(width, height, "rgba" + precision, "float");
			fb.setColorTexture(i, color);
		}
		return fb;
	}

	/**
		Convenience method to create a shadowmap with the minimal amount of memory usage

		This creates a depth texture and a single channel color texture for compatibility.
	**/
	public static function createShadowMap(width:Int, height:Int):FoxFramebuffer {
		var fb = new FoxFramebuffer();
		var depth = FoxTexture.create(width, height, "DEPTH_COMPONENT24", "unsigned_int");
		depth.filter = FoxTextureFilter.LINEAR; // Enable hardware PCF
		depth.compareMode = FoxDepthCompareMode.LESS_EQUAL;

		fb.setDepthTexture(depth, false);

		fb.setColorTexture(0, FoxTexture.create(width, height, "r8"));
		return fb;
	}
}