package foxlite.sky;

import foxlite.FoxCamera;
import foxlite.material.FoxMaterial;
import foxlite.texture.FoxTexture;

/**
	A sky with a different picture for each side, it can also be a `FoxFramebufferCubemap`
**/
class FoxCubemapSky extends FoxPanoramaSky {
	public function new(cubemap:FoxTexture) {
		super(FoxMaterial.createSkyCubemap(cubemap));
		name = "FoxCubemapSky";
	}

	// Reflections of the sky only work with panoramas
	public override function draw(camera:FoxCamera) {}

	private override function set_texture(tex:FoxTexture) {
		material.textures.set("skyCubemap", tex);
		return tex;
	}

	private override function get_texture():FoxTexture {
		return material.textures.get("skyCubemap");
	}
}
