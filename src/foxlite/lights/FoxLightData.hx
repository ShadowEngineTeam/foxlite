package foxlite.lights;

import flixel.util.FlxColor;
import foxlite.math.FoxMathUtil;
import openfl.geom.Rectangle;
import openfl.geom.Matrix3D;
import foxlite.texture.FoxTextureBuffer;
import foxlite.FoxCamera;
import foxlite.lights.FoxDirectionalLight;
import foxlite.lights.FoxLightType;
import foxlite.lights.FoxPointLight;
import foxlite.lights.FoxSpotLight;
import foxlite.lights.uniform.UniformDirectionalLight;
import foxlite.lights.uniform.UniformPointLight;
import foxlite.lights.uniform.UniformSpotLight;
import foxlite.lights.uniform.UniformAreaLight;
import foxlite.polyfill.VectorFactory;
import foxlite.renderer.FoxRenderer;
import foxlite.texture.FoxFramebuffer;
import foxlite.texture.FoxTexture;
import foxlite.texture.FoxTextureFilter;
import haxe.ds.BalancedTree;
import openfl.Vector;
import openfl.geom.Vector3D;

class FoxLightData {

	public static var MAX_DIRECTIONAL_LIGHTS  =  4;
	public static var MAX_POINT_LIGHTS 	  	  = 16;
	public static var MAX_SPOT_LIGHTS 		  =  8;
	public static var MAX_AREA_LIGHTS 		  =  8;

	public final directionalLights:Array<FoxDirectionalLight> = [];
	public final orderedPointLights:BalancedTree<Float, FoxPointLight> = new BalancedTree();
	public final orderedSpotLights:BalancedTree<Float, FoxSpotLight> = new BalancedTree();
	public final orderedAreaLights:BalancedTree<Float, FoxAreaLight> = new BalancedTree();
	public final shadowLights:Array<FoxBaseLight> = [];

	// Data
	public final directionalLightBuffer:Array<UniformDirectionalLight> = [];
	public final pointLightBuffer:Array<UniformPointLight> = [];
	public final spotLightBuffer:Array<UniformSpotLight> = [];
	public final areaLightBuffer:Array<UniformAreaLight> = [];

	public var lightCount:Array<Int> = [0, 0, 0, 0];

	// The light of each uniform, by their type
	final sentLights:Array<Array<FoxBaseLight>> = [[], [], [], []];

	static inline var PROJECTOR_SIZE:Int = 20; // A matrix and a region

	/**
		The projectors of the shadows, in the same order as `shadowLights`
	**/
	public var shadowCasterData:FoxTextureBuffer = new FoxTextureBuffer(
		Std.int((MAX_DIRECTIONAL_LIGHTS + MAX_SPOT_LIGHTS + (MAX_POINT_LIGHTS + MAX_AREA_LIGHTS) * 6) * PROJECTOR_SIZE / 4), 4);

	var projectorCount:Int = 0;
	var warnedFull:Bool = false;
	final usedTiles:Array<Int> = [0, 0, 0]; // By atlas
	final firstTiles:Array<Int> = []; // By shadow

	/*
		Shadow targets, used exclusively for shadowmaps.

		This is a depth texture containing portions of shadowmaps for lights.

		Due to platform texture size limits, this is a tradeoff between shadow
		texture size and how many shadows there can be at once.
	*/
	public var directionalShadowAtlas = FoxFramebuffer.createShadowMap(2, 2);
	public var spotShadowAtlas = FoxFramebuffer.createShadowMap(2, 2);
	public var pointShadowAtlas = FoxFramebuffer.createShadowMap(2, 2); // For area lights too, 6 regions each

	/**
		If there's something with `castColoredShadows` in the shadow maps
	**/
	public var coloredShadows(default, null):Bool = false;
	static inline final COLOR_FORMAT:String = "RGBA16F";

	/**
		The max width of the whole `shadowMapAtlas`. The shadowmap will expand to this size.
	**/
	public var shadowMapMaxWidth(default, set):Int = 4096;

	/**
		The max height of the whole `shadowMapAtlas`. The shadowmap will expand to this size.
	**/
	public var shadowMapMaxHeight:Int = 4096;

	/**
		The size of light shadowmap atlas. Must be a PowerOf2 for optimal packing.
		This also limits the number of shadows you can have based on
		how many regions can be packed inside the shadow map atlas.

		In short, this is the 'Shadow texture size' for each light, but
		the bigger it is, the less shadows you can have.
	**/
	public var directionalLightShadowMapSize(default, set):Int = 1024;

	/**
		Calculated tiles for directional lights.

		This value is result of `Math.floor(shadowMapMaxWidth / directionalLightShadowMapSize)`

	**/
	public var tiles0:Int = 0;

	/**
		The size of light shadowmap atlas. Must be a PowerOf2 for optimal packing.
		This also limits the number of shadows you can have based on
		how many regions can be packed inside the shadow map atlas.

		In short, this is the 'Shadow texture size' for each light, but
		the bigger it is, the less shadows you can have.
	**/
	public var pointLightShadowMapSize(default, set):Int = 512;

	/**
		Calculated tiles for point lights.

		This value is result of `Math.floor(shadowMapMaxWidth / pointLightShadowMapSize)`
	**/
	public var tiles1:Int = 0;

	/**
		The size of light shadowmap atlas. Must be a PowerOf2 for optimal packing.
		This also limits the number of shadows you can have based on
		how many regions can be packed inside the shadow map atlas.

		In short, this is the 'Shadow texture size' for each light, but
		the bigger it is, the less shadows you can have.
	**/
	public var spotLightShadowMapSize(default, set):Int = 512;
	
	/**
		Calculated tiles for point lights.

		This value is result of `Math.floor(shadowMapMaxWidth / spotLightShadowMapSize)`
	**/
	public var tiles2:Int = 0;

	private function set_shadowMapMaxWidth(v:Int):Int {
		this.tiles0 = Math.floor(v / this.directionalLightShadowMapSize);
		this.tiles1 = Math.floor(v / this.pointLightShadowMapSize);
		this.tiles2 = Math.floor(v / this.spotLightShadowMapSize);
		this.shadowMapMaxWidth = v;
		return v;
	}

	private function set_directionalLightShadowMapSize(v:Int):Int {
		this.tiles0 = Math.floor(this.shadowMapMaxWidth / v);
		this.directionalLightShadowMapSize = v;
		return v;
	}

	private function set_pointLightShadowMapSize(v:Int):Int {
		this.tiles1 = Math.floor(this.shadowMapMaxWidth / v);
		this.pointLightShadowMapSize = v;
		return v;
	}

	private function set_spotLightShadowMapSize(v:Int):Int {
		this.tiles2 = Math.floor(this.shadowMapMaxWidth / v);
		this.spotLightShadowMapSize = v;
		return v;
	}

	public function new() {
		// Initialize buffers
		for(i in 0...FoxLightData.MAX_DIRECTIONAL_LIGHTS) directionalLightBuffer.push(new UniformDirectionalLight());
		for(i in 0...FoxLightData.MAX_POINT_LIGHTS) pointLightBuffer.push(new UniformPointLight());
		for(i in 0...FoxLightData.MAX_SPOT_LIGHTS) spotLightBuffer.push(new UniformSpotLight());
		for(i in 0...FoxLightData.MAX_AREA_LIGHTS) areaLightBuffer.push(new UniformAreaLight());

		// Some OpenGL ES drivers say they support more, but then everything is in the shadow
		var maxTexSize = Std.int(Math.min(FoxRenderer.getContext().bgfx.getCaps().limits.maxTextureSize, 8192));
		shadowMapMaxWidth = maxTexSize;
		shadowMapMaxHeight = maxTexSize;
		FoxRenderer.allocationsThisFrame += (
			FoxLightData.MAX_DIRECTIONAL_LIGHTS + FoxLightData.MAX_POINT_LIGHTS +
			FoxLightData.MAX_SPOT_LIGHTS + FoxLightData.MAX_AREA_LIGHTS
		) + 5;
	}

	public static function staticInit() {}

	public function prepareLights(camera:FoxCamera) {
		shadowLights.resize(0);
		projectorCount = 0;
		for(i in 0...3) usedTiles[i] = 0;
		var i:Int = 0;
		for(light in directionalLights) {
			if(i >= FoxLightData.MAX_DIRECTIONAL_LIGHTS) break;

			var buf = directionalLightBuffer[i];
			sentLights[FoxLightType.DIRECTIONAL][i] = light;
			var c = buf.color;
			c.copyFrom(light.color);
			c.scaleBy(light.energy);
			camera.__invViewMatrix.transformVectorToOutput(light.direction, buf.direction); // invView * direction

			addShadow(light, buf.shadowData);

			i += 1;
		}
		lightCount[FoxLightType.DIRECTIONAL] = i;

		i = 0;
		for(light in orderedPointLights) {
			if(i >= FoxLightData.MAX_POINT_LIGHTS) break;
			
			var c = pointLightBuffer[i].color;
			sentLights[FoxLightType.POINT][i] = light;
			c.copyFrom(light.color);
			c.scaleBy(light.energy);
			c.w = light.range;

			var p = pointLightBuffer[i].position;
			camera.viewMatrix.transformVectorToOutput(light.globalPosition, p); // view * position
			p.w = light.attenuation;

			addShadow(light, pointLightBuffer[i].shadowData);
			i += 1;
		}
		lightCount[FoxLightType.POINT] = i;

		i = 0;
		for(light in orderedSpotLights) {
			if(i >= FoxLightData.MAX_SPOT_LIGHTS) break;

			var buf = spotLightBuffer[i];
			sentLights[FoxLightType.SPOT][i] = light;
			var c = buf.color;
			c.copyFrom(light.color);
			c.scaleBy(light.energy);
			c.w = light.range;

			var p = buf.position;
			camera.viewMatrix.transformVectorToOutput(light.globalPosition, p); // view * position
			p.w = light.attenuation;

			var d = buf.direction;
			camera.__invViewMatrix.transformVectorToOutput(light.direction, d); // invView * direction
			d.w = Math.cos(light.angle * FoxMathUtil.degToRad);

			addShadow(light, buf.shadowData);
			i += 1;
		}
		lightCount[FoxLightType.SPOT] = i;

		i = 0;
		for(light in orderedAreaLights) {
			if(i >= FoxLightData.MAX_AREA_LIGHTS) break;

			var c = areaLightBuffer[i].color;
			sentLights[FoxLightType.AREA][i] = light;
			c.copyFrom(light.color);
			c.scaleBy(light.energy);
			c.w = light.range;

			var p = areaLightBuffer[i].position;
			camera.viewMatrix.transformVectorToOutput(light.globalPosition, p); // view * position
			p.w = light.attenuation;

			var d = areaLightBuffer[i].direction;
			camera.__invViewMatrix.transformVectorToOutput(light.direction, d); // invView * direction
			d.w = light.getSdfRange();

			var s = areaLightBuffer[i].sdfData;
			s.copyFrom(light.sdfData);
			s.w = light.sdfData.w;

			addShadow(light, areaLightBuffer[i].shadowData);
			i += 1;
		}
		lightCount[FoxLightType.AREA] = i;

		// Shadowmap atlas tiling
		if(shadowLights.length > 0) {
			prepareShadowLights();
			shadowCasterData.updateGPU();
		}
	}

	/**
		Puts a light in the shadow maps

		@param shadowData What the shader needs, its first value is -1 if it doesn't have a shadow
	**/
	function addShadow(light:FoxBaseLight, shadowData:Vector3D) {
		shadowData.x = -1;
		if(!light.shadow) return;

		var type = light.getType(), size = getShadowMapSize(type), tiles = getTiles(type), count = light.getProjectorCount();
		var end = usedTiles[atlasOf(type)] + count;
		var height = Math.ceil(end / tiles) * size;
		if(tiles == 0 || height > shadowMapMaxHeight) {
			if(!warnedFull) FoxLog.warning("FoxLightData", "There's no space for more shadows, reduce the size of the shadow maps");
			warnedFull = true;
			return;
		}
		growShadowMapBound(getShadowAtlas(type), Std.int(Math.min(end, tiles)) * size, height);

		shadowData.setTo(projectorCount, light.shadowOpacity, light.shadowBlur);
		shadowData.w = light.shadowNormalBias;
		firstTiles[shadowLights.length] = end - count;
		shadowLights.push(light);
		usedTiles[atlasOf(type)] = end;
		projectorCount += count;
	}

	/**
		Changes a light of `shadowLights` to one of its projectors
	**/
	public function setProjector(index:Int, projector:Int) {
		var light = shadowLights[index];
		var type = light.getType(), size = getShadowMapSize(type), tiles = getTiles(type), atlas = getShadowAtlas(type);
		light.setProjector(projector, (Math.fceil(light.shadowBlur) + 1) / size);

		var tile = firstTiles[index] + projector;
		var r = light.shadowAtlasRect;
		r.setTo(tile % tiles, Std.int(tile / tiles), 1);
		r.w = size;
		r.scaleBy(size);

		// UV map region
		var uv = light.shadowAtlasUV;
		uv.x = r.x / atlas.width;
		uv.y = r.y / atlas.height;
		uv.z = uv.x + r.z / atlas.width;
		uv.w = uv.y + r.w / atlas.height;
	}

	function prepareShadowLights() {
		var pos = 0;
		for(i => light in shadowLights) for(projector in 0...light.getProjectorCount()) {
			setProjector(i, projector);
			shadowCasterData.setMatrix4(pos, light.viewProjection);
			for(c in 0...4) { // The bias moves what's lit closer to the light
				var z = pos + c * 4 + 2;
				shadowCasterData.setFloat(z, shadowCasterData.getFloat(z) - 2 * light.shadowBias * shadowCasterData.getFloat(z + 1));
			}
			shadowCasterData.setVector4(pos + 16, light.shadowAtlasUV);
			pos += PROJECTOR_SIZE;
		}
	}

	// Point and area lights are in the same one
	static inline function atlasOf(type:FoxLightType):Int {
		return type == FoxLightType.AREA ? FoxLightType.POINT : type;
	}

	public function getShadowAtlas(lightType:FoxLightType):FoxFramebuffer {
		return switch(lightType) {
			case FoxLightType.DIRECTIONAL: directionalShadowAtlas;
			case FoxLightType.SPOT: spotShadowAtlas;
			default: pointShadowAtlas;
		}
	}

	function getShadowMapSize(lightType:FoxLightType):Int {
		return switch(lightType) {
			case FoxLightType.DIRECTIONAL: directionalLightShadowMapSize;
			case FoxLightType.SPOT: spotLightShadowMapSize;
			default: pointLightShadowMapSize;
		}
	}

	function getTiles(lightType:FoxLightType):Int {
		return switch(lightType) {
			case FoxLightType.DIRECTIONAL: tiles0;
			case FoxLightType.SPOT: tiles2;
			default: tiles1;
		}
	}

	public function growShadowMapBound(map:FoxFramebuffer, width:Int, height:Int) {
		if(width > map.width || height > map.height) map.resize(Std.int(Math.max(width, map.width)), Std.int(Math.max(height, map.height)));
	}

	/**
		Sends the lights to a shader

		@param only If set, the other ones are left out
	**/
	public function updateShaderLights(shader:FoxShader, ?only:Array<FoxBaseLight>) {
		var counts = [0, 0, 0, 0];
		inline function has(type:FoxLightType, i:Int):Bool return only == null || only.contains(sentLights[type][i]);

		for(l in 0...lightCount[FoxLightType.DIRECTIONAL]) if(has(FoxLightType.DIRECTIONAL, l)) {
			var packed = directionalLightBuffer[l], i = counts[FoxLightType.DIRECTIONAL]++;
			shader.setVector4('directionalLights[$i].color', packed.color);
			shader.setVector4('directionalLights[$i].direction', packed.direction);
			shader.setVector4('directionalLights[$i].shadowData', packed.shadowData);
		}

		for(l in 0...lightCount[FoxLightType.POINT]) if(has(FoxLightType.POINT, l)) {
			var packed = pointLightBuffer[l], i = counts[FoxLightType.POINT]++;
			shader.setVector4('pointLights[$i].color', packed.color);
			shader.setVector4('pointLights[$i].position', packed.position);
			shader.setVector4('pointLights[$i].shadowData', packed.shadowData);
		}

		for(l in 0...lightCount[FoxLightType.SPOT]) if(has(FoxLightType.SPOT, l)) {
			var packed = spotLightBuffer[l], i = counts[FoxLightType.SPOT]++;
			shader.setVector4('spotLights[$i].color', packed.color);
			shader.setVector4('spotLights[$i].position', packed.position);
			shader.setVector4('spotLights[$i].direction', packed.direction);
			shader.setVector4('spotLights[$i].shadowData', packed.shadowData);
		}

		for(l in 0...lightCount[FoxLightType.AREA]) if(has(FoxLightType.AREA, l)) {
			var packed = areaLightBuffer[l], i = counts[FoxLightType.AREA]++;
			shader.setVector4('areaLights[$i].color', packed.color);
			shader.setVector4('areaLights[$i].position', packed.position);
			shader.setVector4('areaLights[$i].direction', packed.direction);
			shader.setVector4('areaLights[$i].sdfData', packed.sdfData);
			shader.setVector4('areaLights[$i].shadowData', packed.shadowData);
		}
		shader.setIntArray("lightCount", counts);

		if(shadowLights.length > 0) { // If there's at least one shadow
			// Caster data
			shader.setSampler2D('shadowCasterData', shadowCasterData);

			// Directional lights
			shader.setSampler2D('shadowtex0', directionalShadowAtlas.depthBuffer);
			shader.setFloatArray('shadowtex0size', [1 / directionalShadowAtlas.width, 1 / directionalShadowAtlas.height]);
			// Point and area lights
			shader.setSampler2D('shadowtex1', pointShadowAtlas.depthBuffer);
			shader.setFloatArray('shadowtex1size', [1 / pointShadowAtlas.width, 1 / pointShadowAtlas.height]);
			// Spot lights
			shader.setSampler2D('shadowtex2', spotShadowAtlas.depthBuffer);
			shader.setFloatArray('shadowtex2size', [1 / spotShadowAtlas.width, 1 / spotShadowAtlas.height]);

			shader.setSampler2D('shadowtint0', directionalShadowAtlas.colorBuffers[0]);
			shader.setSampler2D('shadowtint1', pointShadowAtlas.colorBuffers[0]);
			shader.setSampler2D('shadowtint2', spotShadowAtlas.colorBuffers[0]);
			shader.setFloat('shadowTinted', coloredShadows ? directionalTintStart : 0);
		}
		else { // Cleanup
			var i = shader.textureInput;
			i.remove('shadowCasterData');
			i.remove('shadowtex0');
			i.remove('shadowtex1');
			i.remove('shadowtex2');
			i.remove('shadowtint0');
			i.remove('shadowtint1');
			i.remove('shadowtint2');
		}
	}

	public function clearShadowMaps() {
		coloredShadows = false;
		for(type => used in usedTiles) if(used > 0) {
			FoxRenderer.setTarget(getShadowAtlas(type));
			FoxRenderer.clear(1, 1, 1, 0);
		}
	}

	/**
		The depth of a shadow map that is 0 in its alpha, where how close to the light the colored shadows are is kept.

		Half floats are only precise near 0. That's where perspectives have most of what they see, but directional lights
		have it in the middle.
	**/
	public function getTintStart(type:FoxLightType):Float {
		return type == FoxLightType.DIRECTIONAL ? directionalTintStart : 1;
	}
	var directionalTintStart:Float = 1;

	/**
		Makes the shadow maps in use hold colors too, until they're cleared
	**/
	public function enableColoredShadows() {
		coloredShadows = true;
		directionalTintStart = 0.5;
		for(light in directionalLights) if(light.shadow)
			directionalTintStart = Math.max(directionalTintStart, 0.5 + light.shadowDistance / @:privateAccess light.__depth);
		for(type => used in usedTiles) if(used > 0) {
			var atlas = getShadowAtlas(type);
			if(@:privateAccess atlas.colorBuffers[0].__format == COLOR_FORMAT) continue;
			atlas.colorBuffers[0].destroy();
			var color = FoxTexture.create(atlas.width, atlas.height, COLOR_FORMAT, "float");
			color.filter = FoxTextureFilter.LINEAR;
			atlas.setColorTexture(0, color);
			FoxRenderer.setTarget(atlas);
			FoxRenderer.clear(1, 1, 1, 0, 1, 0, 1);
		}
	}

	public function clearLights() {
		directionalLights.resize(0);
		orderedPointLights.clear();
		orderedSpotLights.clear();
		orderedAreaLights.clear();
	}

	public function destroy() {
		clearLights();
		directionalLightBuffer.resize(0);
		pointLightBuffer.resize(0);
		spotLightBuffer.resize(0);
		areaLightBuffer.resize(0);
		shadowCasterData.destroy();
		directionalShadowAtlas.destroy(true);
		pointShadowAtlas.destroy(true);
		spotShadowAtlas.destroy(true);
		lightCount = null;
	}
}