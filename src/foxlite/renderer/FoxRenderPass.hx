/*
*    ___           __ _ _       
*   / __\__/\__/\_/ /(_) |_ ___ 
*  / _\/ _ \ \/ // / | | __/ _ \
* / / | (_) >  </ /__| | ||  __/
* \/   \___/_/\_\____/_|\__\___| by dwdvIl
*                              
* 	     -- FoxRenderPass --
* 
* Customizable render passes for all!
* A render pass is like compositing:
* You render what you want, with a shader or material applied globally
* To any texture you want, using any camera you want, and then you can use
* that framebuffer texture in any shader or model
* Very useful for compositing and deferred rendering!
*
*/

package foxlite.renderer;

import foxlite.flixel.FlxTypedSignalImpl;
import Reflect;
import foxlite.FoxCamera;
import foxlite.FoxLayer;
import foxlite.FoxShader;
import foxlite.culling.BoundingBox;
import foxlite.culling.FrustumPlanes;
import foxlite.lights.FoxBaseLight;
import foxlite.lights.FoxLightData;
import foxlite.lights.FoxLightType;
import foxlite.loaders.FoxLoaderUtil;
import foxlite.material.FoxMaterial;
import foxlite.math.FoxMathUtil;
import foxlite.mesh.FoxMesh;
import foxlite.renderer.FoxRenderer;
import foxlite.system.FoxDrawTree;
import foxlite.system.FoxDrawTreeNode;
import foxlite.texture.FoxCubemapSide;
import foxlite.texture.FoxFramebuffer;
import foxlite.texture.FoxMipFilter;
import lime.math.Vector2;
import openfl.geom.Rectangle;
import openfl.ui.GameInput;

class FoxRenderPass {

	public var name:String = "FoxRenderPass";

	/**
		The name of the target `FoxFramebuffer` in the scene.
	**/
	public var target:String = "default";
	public var clearColor:Array<Float> = [1, 1, 1, 1];
	public var useCameraColor:Bool = false;
	public var clear:Bool = true;

	/**
		If true, it will clear the shadow map before rendering shadows.
		If you have objects split in 2 passes, set this to false to prevent clearing
		the previous rendered objects' shadow texture
	**/
	public var clearShadowMap:Bool = true;

	/**
		Wheter or not to clear the depth and stencil buffers.

		Note: This only works when `clear` is `false`, as clearing those buffers are essential for 3D rendering.
	**/
	public var clearDepthAndStencil:Bool = true;
	public var enabled:Bool = true;

	/**
		 Shader to use for all models on this pass
	**/
	public var shader:FoxShader = null;

	/**
		If set, everything will be drawn using this material, 
		the shader on the original material WILL be used, unless
		`shader` is set in this pass.
	**/
	public var material:FoxMaterial = null; 
	
	// If both shader and material are null,
	// everything will be rendered with their own materials and shaders

	public var groups:Array<Int> = [];

	/**
		This is the portion of the screen where contents will be rendered.

		Useful if you want to offset the screen, scale it or
		create split screens in a single render texture.

		Call `setEmpty()` to use the framebuffer size (only applies to attachment 0)

		__Note:__ By default, the region starts at the bottom left of the screen,
		as opposed to Flixel's top right.
	**/
	public var region:Rectangle = new Rectangle();

	/**
		Render region for the shadow map.

		Check `region` for details.
	**/
	public var __shadowMapRegion:Rectangle = new Rectangle();

	/**
		If it isn't empty, nothing is drawn outside of this portion of the screen. It starts at the bottom left, like `region`.

		__Note:__ Clearing the framebuffer ignores it.
	**/
	public var scissor:Rectangle = new Rectangle(0, 0, 0, 0);

	// Holder value for iResolution uniform
	var iResolution:Vector2 = new Vector2();

	var visibleNode = new FoxDrawTreeNode(null);
	var lightPlanes = new FrustumPlanes();
	var sidePlanes = new FrustumPlanes();

	public var onPrePass:FlxTypedSignalImpl<()->Void> = new FlxTypedSignalImpl();
	public var onPostPass:FlxTypedSignalImpl<()->Void> = new FlxTypedSignalImpl();
	public var onShadowPrePass:FlxTypedSignalImpl<()->Void> = new FlxTypedSignalImpl();
	public var onShadowPostPass:FlxTypedSignalImpl<()->Void> = new FlxTypedSignalImpl();

	/**
		Creates a new render pass
		
		@param drawGroups The groups that will be drawn by this pass
		@param target The FoxScene's Render Target name
		@param properties (Optional) Pass an object to initialize the pass properties
	**/
	public function new(?drawGroups:Array<Int>, _target:String="default", ?properties:Dynamic) {
		if(drawGroups != null) for(g in drawGroups) groups.push(g);
		target = _target;

		if(properties != null) for(v in Reflect.fields(properties)) {
			Reflect.setField(this, v, Reflect.field(properties, v));
		}
	}

	/**
		Renders what the camera sees

		@param side If `framebuffer` is a cubemap, the side to render to
	**/
	public function pass(camera:FoxCamera, drawGroups:Array<FoxDrawTree>, framebuffer:FoxFramebuffer, side:FoxCubemapSide=5) {
		var context = framebuffer.context;
		var visibilityLayers = camera.modelLayers;

		var isCubemap = framebuffer.isCubemap();
		if(isCubemap) sidePlanes.fromProjection(camera.projectionMatrix);

		function isVisible(m:FoxModel, mesh:FoxMesh):Bool {
			if(visibilityLayers & m.layers == 0) return false;
			if(camera.doFrustumCulling && !m.isMeshVisible(mesh, isCubemap ? sidePlanes : camera.frustumPlanes, camera.viewMatrix)) return false;
			// What was culled is for where the camera looks at
			return isCubemap ? !m.frustumCulling || !camera.doFrustumCulling || !m.hasBounds
				|| sidePlanes.overlapsBox(m.worldBounds.getTransformed(camera.viewMatrix, BoundingBox.__tempBounds2)) : !m.culled;
		}

		FoxRenderer.setTarget(framebuffer, side);
		onPrePass.dispatch();

		if(clear) {
			if(useCameraColor) {
				var c = camera.bgColor;
				FoxRenderer.clear(((c >> 16) & 0xFF) / 255, ((c >> 8) & 0xFF) / 255, (c & 0xFF) / 255, ((c >> 24) & 0xFF) / 255);
			}
			else {
				var c:Array<Float> = clearColor;
				FoxRenderer.clear(c[0], c[1], c[2], c[3]);
			}
		}
		else if(clearDepthAndStencil) FoxRenderer.clearDepthStencil();
		FoxRenderer.setViewport(Std.int(region.x), Std.int(region.y), Std.int(region.width), Std.int(region.height));
		FoxRenderer.setScissorRect(scissor);

		for(g in groups) {
			var tree = drawGroups[g];
			if(tree == null) continue;
			for(data in tree) { // in-order
				if(!filter(data, isVisible)) continue;

				var mat = material ?? data.material ?? FoxRenderer.MISSING_MATERIAL;
				var matShader = shader ?? mat.shader ?? FoxRenderer.MISSING_SHADER;

				if(matShader == null) {
					continue; // Please assign a shader...
				}

				// Compiles it if it's new, then updates material params
				FoxRenderer.useShader(matShader);
				setGlobals(mat, matShader, camera, framebuffer);

				if(matShader.__hasLights) {
					(mat.lightData ?? camera.lightData)?.updateShaderLights(matShader, mat.lights);
				}
				FoxRenderer.useMaterial(context, mat, matShader);

				// Set camera transforms
				matShader.setMatrix4("projection", camera.projectionMatrix);
				matShader.setMatrix4("invProjection", camera.__invProjectionMatrix);
				
				matShader.setMatrix4("view", camera.viewMatrix);
				matShader.setMatrix4("invView", camera.__invViewMatrix);
				if(FoxRenderer.calculateMotionVectors) matShader.setMatrix4("prevView", camera.__prevViewMatrix);

				render(visibleNode, matShader, visibilityLayers);
			}
		}

		FoxRenderer.setScissorRect(null);

		// Generate mipmaps for framebuffer textures with mipmap filtering enabled
		for(tex in framebuffer.colorBuffers) if(tex.mipFilter != FoxMipFilter.MIPNONE) tex.generateMipmaps();

		onPostPass.dispatch();
	}

	/**
		Renders all models in shadow mode, this makes use of the `SHADOW_PASS` preprocessor
		in the shaders, and lights matrices.

		@param tintStart If there are models with `castColoredShadows`, what `FoxLightData.getTintStart()` gives for the light
	**/
	public function shadowPass(light:FoxBaseLight, camera:FoxCamera, drawGroups:Array<FoxDrawTree>, shadowFramebuffer:FoxFramebuffer, tintStart:Float=0) {
		var context = shadowFramebuffer.context;
		var glTex = shadowFramebuffer.glTexture;
		var visibilityLayers = camera.modelLayers;

		FoxRenderer.setTarget(shadowFramebuffer);
		onShadowPrePass.dispatch();
		if(clearShadowMap) FoxRenderer.clearDepthStencil();

		FoxRenderer.setViewport(Std.int(__shadowMapRegion.x), Std.int(__shadowMapRegion.y), Std.int(__shadowMapRegion.width), Std.int(__shadowMapRegion.height));

		var viewMatrix = light.viewMatrix;
		lightPlanes.fromProjection(light.projectionMatrix);

		for(isColored in (tintStart > 0 ? [false, true] : [false])) for(g in groups) {
			if(drawGroups[g] == null) continue;
			for(data in drawGroups[g]) {
				var mat = data.material ?? FoxRenderer.MISSING_MATERIAL;
				if(!mat.depthTest) continue; // Skip non-depth tested meshes

				// Filter by models that can cast shadows and the light can see, even if the camera can't
				if(!filter(data, (m, mesh) -> m.castShadows && (tintStart > 0 && m.castColoredShadows) == isColored && visibilityLayers & m.layers != 0
					&& (!m.frustumCulling || !m.hasBounds || lightPlanes.overlapsBox(m.worldBounds.getTransformed(viewMatrix, BoundingBox.__tempBounds2)))
					&& m.isMeshVisible(mesh, lightPlanes, viewMatrix))) continue;

				var matShader = shader ?? mat.shader ?? FoxRenderer.MISSING_SHADER;

				if(matShader == null) {
					continue; // Please assign a shader...
				}
				else matShader = matShader.shadow;
				FoxRenderer.useShader(matShader);

				iResolution.setTo(glTex.__width, glTex.__height);
				matShader.setVector2("iResolution", iResolution);

				FoxRenderer.useMaterialForShadow(context, mat, matShader, isColored ? tintStart : 0);
				
				// Render from the perspective of the light source
				matShader.setMatrix4("projection", light.projectionMatrix);
				matShader.setMatrix4("view", viewMatrix);
				
				render(visibleNode, matShader, visibilityLayers);
			}
		}
		onShadowPostPass.dispatch();
	}

	public function passShadowLights(lightData:FoxLightData, camera:FoxCamera, drawGroups:Array<FoxDrawTree>) {
		var shadowLights = lightData.shadowLights;
		var prevClear = clearShadowMap;
		clearShadowMap = false;
		if(prevClear && shadowLights.length > 0) lightData.clearShadowMaps();

		var colored = shadowLights.length > 0 && hasColoredShadows(camera, drawGroups);
		if(colored) lightData.enableColoredShadows();

		for(i=>light in shadowLights) {
			var shadowMapAtlas = lightData.getShadowAtlas(light.getType());
			for(projector in 0...light.getProjectorCount()) {
				lightData.setProjector(i, projector);
				var r = light.shadowAtlasRect;
				__shadowMapRegion.setTo(r.x, r.y, r.z, r.w);
				shadowPass(light, camera, drawGroups, shadowMapAtlas, colored ? lightData.getTintStart(light.getType()) : 0);
			}
		}
		clearShadowMap = prevClear;
	}

	function hasColoredShadows(camera:FoxCamera, drawGroups:Array<FoxDrawTree>):Bool {
		for(g in groups) if(drawGroups[g] != null) for(data in drawGroups[g]) for(m in data.models)
			if(m.castColoredShadows && m.castShadows && camera.modelLayers & m.layers != 0) return true;
		return false;
	}

	/**
		Puts what will be drawn from a node in `visibleNode`

		@returns If there's anything
	**/
	function filter(data:FoxDrawTreeNode, isVisible:(FoxModel, FoxMesh)->Bool):Bool {
		visibleNode.material = data.material;
		visibleNode.meshes.clear();
		visibleNode.models.clear();
		var meshes = data.meshes.iterator();
		for(model in data.models) {
			var mesh = meshes.next();
			if(!isVisible(model, mesh)) continue;
			visibleNode.meshes.add(mesh);
			visibleNode.models.add(model);
		}
		return !visibleNode.models.isEmpty();
	}

	public function render(data:FoxDrawTreeNode, _shader:FoxShader, layers:FoxLayer) {
		var meshIterator = data.meshes.iterator();
		var prevModel:FoxModel = null;
		for(model in data.models) {
			// Check if model is in our allowed list
			var mesh = meshIterator.next();
			if(layers & model.layers == 0) continue;

			if(prevModel != model) {
				prevModel = model;
				_shader.setMatrix4("model", model.transform);
				if(FoxRenderer.calculateMotionVectors) _shader.setMatrix4("prevModel", model.__prevTransform);
						
				// -- Skinned mesh --
				if(_shader.__isSkinned) {
					var skin = model.skin;
					var isSkinned = skin != null && skin.bones.length > 0;
					_shader.setBool("uSkinned", isSkinned);
					_shader.setSampler2D("BONESDATA", isSkinned ? skin.boneData : FoxRenderer.BLACK_PIXEL);
					if(FoxRenderer.calculateMotionVectors)
						_shader.setSampler2D("PREV_BONESDATA", isSkinned ? skin.__prevBoneData : FoxRenderer.BLACK_PIXEL);
				}

				// -- Instanced mesh
				if(_shader.__isInstanced) _shader.setBool("uInstanced", model.isInstanced());
			}
			model.renderMesh(mesh, _shader);
		}
	}

	public function setGlobals(material:FoxMaterial, shader:FoxShader, camera:FoxCamera, framebuffer:FoxFramebuffer) {
		// Set global data
		var env = material.environment ?? camera.environment ?? camera.scene.environment;
		env.setEnvironment(material, shader, camera);

		iResolution.setTo(framebuffer.glTexture.__width, framebuffer.glTexture.__height);
		shader.setVector2("iResolution", iResolution);
	}

	public static function fromAsset(name:String):Array<FoxRenderPass> {
		var data:Array<Dynamic> = FoxLoaderUtil.loadJSON(name);
		#if foxlite_verbose
		FoxLog.log("FoxRenderPass", "LOADING PIPELINE: " + data);
		#end
		if(data == null || data.length == 0) return null;

		var pipeline = [];

		for(pass in data) {
			var renderPass = new FoxRenderPass();
			renderPass.name = pass.name;
			if(pass.target != null) renderPass.target = pass.target;
			if(pass.shader != null) renderPass.shader = FoxShader.fromAsset(pass.shader);
			if(pass.material != null) renderPass.material = FoxMaterial.fromJSON(pass.material); // must be JSON for now
			if(pass.enabled != null) renderPass.enabled = pass.enabled;
			
			// Polytype values
			if(pass.clear is Bool) renderPass.clear = pass.clear;
			if(pass.clear is String) {
				if(pass.clear == "default") renderPass.useCameraColor = true;
				else {
					var c = Std.parseInt(pass.clear);
					renderPass.clearColor = [((c >> 16) & 0xFF) / 255, ((c >> 8) & 0xFF) / 255, (c & 0xFF) / 255, ((c >> 24) & 0xFF) / 255];
				}
			}
			else if(pass.clear is Array) {
				var c = pass.clear;
				renderPass.clear = true;
				renderPass.clearColor = [c[0] ?? 0, c[1] ?? 0, c[2] ?? 0, c[3] ?? 1];
			}
			if(pass.clearDepthAndStencil is Bool) renderPass.clearDepthAndStencil = pass.clearDepthAndStencil;
			if(pass.clearShadowMap is Bool) renderPass.clearShadowMap = pass.clearShadowMap;

			if(pass.groups is Array) {
				renderPass.groups = cast pass.groups;
			}

			pipeline.push(renderPass);
		}

		return pipeline;
	}
}

