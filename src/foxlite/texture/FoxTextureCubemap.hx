package foxlite.texture;

import foxlite.renderer.FoxRenderer;
import foxlite.texture.FoxCubemapSide;
import foxlite.texture.FoxTexture;
import openfl.display.BitmapData;
import openfl.display3D.Context3DTextureFormat;
import openfl.display3D.textures.CubeTexture;

class FoxTextureCubemap extends FoxTexture {

	/**
		Sets the pixels of one side, all sides must be squares of the same size. Mipmaps are not supported
	**/
	public function setSideFromBitmapData(data:BitmapData, side:FoxCubemapSide, format:Context3DTextureFormat=Context3DTextureFormat.BGRA, mipmaps:Bool=false) {
		if(data?.image == null) return;
		if(glTexture == null) glTexture = FoxRenderer.createTextureCubemapStorage(data.width);
		if(data.width != glTexture.__width || data.height != glTexture.__height) {
			FoxLog.warning("FoxTextureCubemap", 'A side of ${data.width}x${data.height} does not fit in a cubemap of size ${glTexture.__width}');
			return;
		}
		// Older OpenFL versions create a new texture for each side
		var image = data.image.clone();
		image.format = RGBA32;
		image.premultiplied = true;
		var bgfx = context.bgfx;
		bgfx.updateTextureCube(glTexture.__textureID, 0, side, 0, 0, 0, data.width, data.height, bgfx.copy(image.data));
	}

	public static function wrapGL(glTexture:CubeTexture):FoxTextureCubemap {
		var texture = new FoxTextureCubemap();
		texture.glTexture = glTexture;
		return texture;
	}

	/*
	* Create on GPU
	*/
	public static function create(size:Int, format:String="rgba", type:String="unsigned_byte"):FoxTextureCubemap {
		var tex = FoxTextureCubemap.wrapGL(FoxRenderer.createTextureCubemapStorage(size, format, type));
		tex.__format = format.toUpperCase();
		tex.__type = type.toUpperCase();
		return tex;
	}

	public override function resize(width:Int, height:Int):FoxTextureCubemap {
		if(__format == null || __type == null) {
			FoxLog.warning("FoxTexture", "Wrapped/Loaded textures cannot be resized!!!");
			return this;
		}
		glTexture?.dispose();
		glTexture = FoxRenderer.createTextureCubemapStorage(width, __format, __type);
		return this;
	}

	public override function take(bitmap:BitmapData) {}
}