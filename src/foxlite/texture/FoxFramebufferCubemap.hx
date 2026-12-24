package foxlite.texture;

import foxlite.renderer.FoxRenderer;
import foxlite.texture.FoxFramebuffer;
import foxlite.texture.FoxTextureFilter;
import lime.utils.UInt8Array;

class FoxFramebufferCubemap extends FoxFramebuffer {

	public function new() {
		super();
	}

	// Not supported
	public override function readPixels(x:Int = 0, y:Int = 0, ?width:Int, ?height:Int, ?output:UInt8Array):UInt8Array {return null; }

	public override function isCubemap():Bool {
		return true;
	}

	/**
		Creates a framebuffer with a cubemap attached, this is 6 textures (one for each face of the cube) for color and depth each
	**/
	public static function create3D(size:Int, alphaChannel:Bool=true, type:String="unsigned_byte"):FoxFramebufferCubemap {
		var fb = new FoxFramebufferCubemap();
		var colorCube = FoxTextureCubemap.create(size, alphaChannel ? "rgba" : "rgb", type);
		var depthCube = FoxTextureCubemap.create(size, "DEPTH24_STENCIL8", "UNSIGNED_INT_24_8");

		depthCube.filter = FoxTextureFilter.NEAREST;
		fb.setDepthTexture(depthCube, true);
		fb.setColorTexture(0, colorCube);
		return fb;
	}

	public static function createShadowCubemap(size):FoxFramebufferCubemap {
		var fb = new FoxFramebufferCubemap();
		var depthCube = FoxTextureCubemap.create(size, "DEPTH_COMPONENT24", "unsigned_int");
		depthCube.filter = FoxTextureFilter.NEAREST;
		fb.setDepthTexture(depthCube, false);

		fb.setColorTexture(0, FoxTextureCubemap.create(size, "r8"));
		return fb;
	}
}