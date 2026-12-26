package foxlite;

import foxlite.FoxLayer;
import foxlite.FoxObject;
import foxlite.FoxShader;
import foxlite.loaders.FoxJSONLoader;
import foxlite.loaders.FoxOBJLoader;
import foxlite.material.FoxMaterial;
import foxlite.mesh.FoxMesh;
import foxlite.mesh.buffer.FoxVertexBufferType;
import foxlite.renderer.FoxRenderer;
import foxlite.skin.FoxSkinData;
import openfl.display3D.Context3D;
import openfl.geom.Matrix3D;
import foxlite.culling.BoundingBox;
import foxlite.culling.FrustumPlanes;

class FoxModel extends FoxObject implements IFoxCullable {

	public var layers:FoxLayer;

	public var context:Context3D;

	//// IFoxCullable
	/**
		If enabled, this will perform frustum culling, meaning this object will disable its rendering when it's not
		visible by the camera. If you have many many objects on-screen that shouldn't be visible off-screen,
		keep this enabled
	**/
	public var frustumCulling:Bool;

	/**
		If true, this object will not call `update()`. Keep in mind this will disable
		any logic you've put here if extending this class.
	**/
	public var deactivateWhenCulled:Bool = false;

	/**
		The scale for the meshes extents, increase this if your object gets culled too early,
		for example when a shader moves its vertices
	**/
	public var cullMargin:Float = 1;

	/**
		This value is set per-camera at draw time, indicating if the model has been culled

		To disable these calculations, set `frustumCulling` to disabled
	**/
	public var culled:Bool = false;

	/**
		If enabled, each mesh is also tested on its own, which helps when they're far away from each other (i.e: big maps
		as a single model).

		It has no effect in instanced, skinned or billboard models.
	**/
	public var perMeshCulling:Bool = false;
	////

	/**
		The current level of detail for this mesh

		Can be changed to swap LODs at runtime (if the meshes have any)

		This has no effect if the meshes have no LODs
	**/
	public var curLod:Int = 0;

	/**
		If enabled, `curLod` is chosen for each camera by how big the model is on the screen.

		`generateLods()` enables it. This has no effect in `FoxInstancedModel`, its instances can be anywhere.
	**/
	public var autoLod:Bool = false;

	/**
		Models smaller than this start using LODs when `autoLod` is enabled, 1 is as tall as the screen.

		Each LOD after the first one needs half the size of the previous.
	**/
	public var lodSize:Float = 0.5;

	/**
		Precalculated bounds for all meshes of this model

		Updates when a mesh is added/removed

		__Note:__ Vertex data updated manually are not accounted for this,
		you'd have to rebuild the mesh bounds via `fromExtents()`
	**/
	public var cacheBounds:BoundingBox = new BoundingBox();

	/**
		The bounds of this model in the world with its margin, updated when it's drawn
	**/
	public var worldBounds:BoundingBox = new BoundingBox();

	/**
		If the size of this model is known, it can't be culled otherwise
	**/
	public var hasBounds(get, never):Bool;

	function get_hasBounds():Bool {
		final e = cacheBounds.extents;
		return e.x > 0 || e.y > 0 || e.z > 0;
	}

	/**
		This is the object's transform from a previous frame, used for motion vector calculations.
		
		Having to calculate previous transforms on empty objects is a bit pointless, so that's why this is here.
	**/
	public var __prevTransform:Matrix3D = new Matrix3D();

	/**
		The draw groups from a scene this object will be drawn on.

		Used mainly to separate meshes in passes in an optimized manner.

		__Note:__ When changing this array manually, always set `FoxRenderer.mustRebuildDrawGroups` to `true`
		to ensure proper updating.

		There are dedicated functions for this below:

		- `addToDrawGroup(group)`
		- `removeFromDrawGroup(group)`
		- `setDrawGroupAt(i, group)`

	**/
	public var groups(default, set):Array<Int> = [0];

	private function set_groups(v:Array<Int>) {
		this.groups = v;
		FoxRenderer.mustRebuildDrawGroups = true;
		return v;
	}

	/**
		Meshes that will be rendered by this model, they
		inherit this model transform.

		__Note:__ When changing this array manually, always set `FoxRenderer.mustRebuildDrawGroups` to `true`
		to ensure proper updating.

		There are dedicated functions for this below:

		- `setMeshAt(i, mesh)`
		- `addMesh(mesh)`
		- `removeMesh(mesh)`
		- `removeMeshByIndex(mesh)`
	**/
	public var meshes(default, set):Array<FoxMesh> = [];

	private function set_meshes(v:Array<FoxMesh>) {
		this.meshes = v;
		if(v != null) buildMeshBoundsCache();
		FoxRenderer.mustRebuildDrawGroups = true;
		return v;
	}

	/**
		How much of each shape key of the meshes to use, by their index. Usually from 0 to 1, but any value works
	**/
	public var shapeWeights:Array<Float> = null;

	/**
		If set, this material will be applied to every mesh of this model when rendering.
	**/
	public var materialOverride:FoxMaterial = null;

	/**
		If set, this material will be applied over every mesh of this model.

		This will draw the meshes again using this material.
	**/
	public var materialOverlay:FoxMaterial = null;

	/**
		An array for each mesh which can have an overriden material.

		Set it to its respective index to override it. Null to remove it.
	**/
	public var perMeshMaterialOverride:Array<FoxMaterial> = [];

	/**
		An array for each mesh which can have an overlay material.

		Set it to its respective index to override it. Null to remove it.
	**/
	public var perMeshMaterialOverlay:Array<FoxMaterial> = [];

	/**
		The skin associated with this mesh, assigned when added to a `FoxArmature`
	**/
	public var skin:FoxSkinData = null;

	/**
		Wheter or not cast shadows (rendering in the shadow pass)
	**/
	public var castShadows:Bool = true;

	/**
		If true, this model will cast colored shadows, useful
		for tinted transluscent objects (stained glass, liquids, fabric).

		The less transparent the material is, the more it colors the light.

		Requires `castShadows` to be true, and a material that uses foxlite's shaders.
	**/
	public var castColoredShadows:Bool = false;

	public function new(x:Float=0, y:Float=0, z:Float=0, layers:FoxLayer=0x1, ?groups:Array<Int>, culling:Bool=true):Void {
		super(x, y, z);
		this.layers = layers;
		if(groups != null) this.groups = groups;
		frustumCulling = culling;
		context = FoxRenderer.getContext();
		name = "FoxModel";
	}

	public override function update(dt:Float) {
		if(FoxRenderer.calculateMotionVectors) __prevTransform.copyRawDataFrom(transform.rawData);
		if(skin != null) skin.needsUpdate = true; // Request updating for the armature
		super.update(dt);
	}

	public override function pushDrawData(scene:FoxScene) {
		for(i=>mesh in meshes) {
			var mat = perMeshMaterialOverride[i] ?? materialOverride ?? mesh.material ?? FoxRenderer.MISSING_MATERIAL;
			if(mat != null) scene.addToDrawGroups(mat, mesh, groups, this);
		}
		// For overlay, add another node
		if(materialOverlay != null) for(mesh in meshes) {
			scene.addToDrawGroups(materialOverlay, mesh, groups, this);
		}
		// For overlay-per-mesh
		if(perMeshMaterialOverlay.length > 0) for(i=>mesh in meshes) {
			var mat = perMeshMaterialOverlay[i];
			if(mat != null) scene.addToDrawGroups(mat, mesh, groups, this);
		}
	}

	public override function isVisible():Bool {
		return super.isVisible() && !culled;
	}

	public override function isActive():Bool {
		return super.isActive() && !(deactivateWhenCulled && culled);
	}

	// Just a proxy to make things easier
	public function renderMesh(mesh:FoxMesh, shader:FoxShader) {
		FoxRenderer.drawMesh(context, mesh, shader, curLod);
	}

	public function isInstanced() {
		return false;
	}

	public inline function addMesh(mesh:FoxMesh) {
		if(mesh != null) {
			meshes.push(mesh);
			if(mesh.bounds != null) cacheBounds.expand(mesh.bounds);
			FoxRenderer.mustRebuildDrawGroups = true;
		}
	}

	public inline function setMeshAt(index:Int, mesh:FoxMesh) {
		meshes[index] = mesh;
		buildMeshBoundsCache();
		FoxRenderer.mustRebuildDrawGroups = true;
	}

	public inline function removeMesh(mesh:FoxMesh) {
		if((FoxRenderer.mustRebuildDrawGroups = meshes.remove(mesh))) {
			buildMeshBoundsCache();
		}
	}

	public inline function removeMeshByIndex(index:Int) {
		if(index < 0 || index >= meshes.length) return;
		meshes.splice(index, 1);
		buildMeshBoundsCache();
		FoxRenderer.mustRebuildDrawGroups = true;
	}

	public inline function addToDrawGroup(group:Int) {
		if(groups.contains(group)) return;
		groups.push(group);
		FoxRenderer.mustRebuildDrawGroups = true;
	}

	public inline function removeFromDrawGroup(group:Int) {
		if(!groups.contains(group)) return;
		groups.remove(group);
		FoxRenderer.mustRebuildDrawGroups = true;
	}

	public inline function setDrawGroupAt(index:Int, group:Int) {
		groups[index] = group;
		FoxRenderer.mustRebuildDrawGroups = true;
	}

	/**
		Sets how much of a shape key to use

		@param name The name of the shape key
		@param weight Usually from 0 to 1, but any value works
		@returns If there's a shape key with that name
	**/
	public function setShapeKey(name:String, weight:Float):Bool {
		var index = getShapeKeyIndex(name);
		if(index == -1) return false;
		shapeWeights ??= [];
		while(shapeWeights.length < index) shapeWeights.push(0);
		shapeWeights[index] = weight;
		return true;
	}

	/**
		Gets how much of a shape key is being used
	**/
	public function getShapeKey(name:String):Float {
		return shapeWeights == null ? 0 : (shapeWeights[getShapeKeyIndex(name)] ?? 0);
	}

	function getShapeKeyIndex(name:String):Int {
		for(mesh in meshes) for(i => key in mesh.shapeKeys) if(key.name == name) return i;
		return -1;
	}

	/**
		Shortcut to get a material from a mesh by index
	**/
	public function getMaterial(meshIdx:Int):FoxMaterial {
		return meshes[meshIdx]?.material;
	}

	/**
		Shortcut to assign a material to a mesh by index
	**/
	public function setMaterial(meshIdx:Int, mat:FoxMaterial) {
		var m:FoxMesh = meshes[meshIdx];
		if(m != null) m.material = mat;
	}

	/**
		Shortcut to get an overriden material from a mesh by index
	**/
	public function getMeshMaterialOverride(meshIdx:Int):FoxMaterial {
		return perMeshMaterialOverride[meshIdx];
	}

	/**
		Shortcut to assign an overriden material from a mesh by index
	**/
	public function setMeshMaterialOverride(meshIdx:Int, mat:FoxMaterial) {
		if(meshIdx < perMeshMaterialOverride.length)
			perMeshMaterialOverride[meshIdx] = mat;
	}

	/**
		Shortcut to get an overriden material from a mesh by index
	**/
	public function getMeshMaterialOverlay(meshIdx:Int):FoxMaterial {
		return perMeshMaterialOverlay[meshIdx];
	}

	/**
		Shortcut to assign an overriden material from a mesh by index
	**/
	public function setMeshMaterialOverlay(meshIdx:Int, mat:FoxMaterial) {
		if(meshIdx < perMeshMaterialOverlay.length)
			perMeshMaterialOverlay[meshIdx] = mat;
	}

	/**
		Loads a FoxLite JSON model
	**/
	public function loadJSON(name:String) {
		var data = FoxJSONLoader.loadModel(name);
		if(data == null) return null;
		this.meshes = data.meshes;
		return data;
	}

	public function loadOBJ(name:String, ?extraShaderFlags:Array<String>, ?customShaderPath:String) {
		var data = FoxOBJLoader.load(name, extraShaderFlags, customShaderPath);
		if(data == null) return null;
		meshes = data.meshes;
		return data;
	}

	/**
		Gets the expanded combined bounding box of all meshes inside this model

		@param output the Bounding Box where to store the result
	**/
	public override function computeBounds(output:BoundingBox):Void {
		super.computeBounds(output);
		// Use a temporary bounding box because what we're accumulating is not local space, but global space
		// In the future maybe change this if transforms are separated so there's a local and a global
		final tmpBox = BoundingBox.__tempBounds;
		if(skin == null || skin.bones.length == 0) cacheBounds.getTransformed(transform, tmpBox);
		else {
			// Vertices are always between where each of their bones would move them
			tmpBox.zero();
			for(bone in skin.bones) tmpBox.expand(cacheBounds.getTransformed(bone.skinTransform, __boneBounds));
			tmpBox.getTransformed(transform, tmpBox);
		}
		__isBillboard = isBillboard();
		if(__isBillboard) {
			// It turns around its center
			final size = tmpBox.extents.length + tmpBox.center.subtract(transform.position).length;
			tmpBox.extents.setTo(size, size, size);
		}
		output.expand(tmpBox);
	}

	static final __boneBounds:BoundingBox = new BoundingBox();
	var __isBillboard:Bool = false;

	/**
		If a mesh of this model can be seen, it's always `true` without `perMeshCulling`
	**/
	public function isMeshVisible(mesh:FoxMesh, planes:FrustumPlanes, viewMatrix:Matrix3D):Bool {
		if(!perMeshCulling || !frustumCulling || mesh.bounds == null || __isBillboard || isInstanced()
			|| (skin != null && skin.bones.length > 0)) return true;
		var box = mesh.bounds.getTransformed(transform, BoundingBox.__tempBounds);
		if(cullMargin != 1) box.extents.scaleBy(cullMargin);
		return planes.overlapsBox(box.getTransformed(viewMatrix, BoundingBox.__tempBounds2));
	}

	function isBillboard():Bool {
		for(i => mesh in meshes)
			if((perMeshMaterialOverride[i] ?? materialOverride ?? mesh?.material)?.shader?.__isBillboard) return true;
		return false;
	}

	public function buildMeshBoundsCache() {
		cacheBounds.zero();
		for(mesh in meshes) if(mesh?.bounds != null) cacheBounds.expand(mesh.bounds);
	}

	public override function draw(camera:FoxCamera) {
		super.draw(camera);
		culled = false;
		if(shapeWeights != null) {
			var changed = false;
			for(mesh in meshes) if(mesh.shapeKeys.length > 0 && mesh.applyShapeWeights(shapeWeights)) changed = true;
			if(changed) buildMeshBoundsCache();
		}
		if(!hasBounds) return;

		worldBounds.zero();
		computeBounds(worldBounds);
		if(cullMargin != 1) worldBounds.extents.scaleBy(cullMargin);

		if(autoLod) updateLod(camera, worldBounds.getTransformed(camera.viewMatrix, BoundingBox.__tempBounds2).center.length);
		if(frustumCulling && camera.doFrustumCulling) testAndCull(camera);
	}

	/**
		Performs frustum culling by checking the sorrounding bounding box against a camera frustum
	**/
	public override function testAndCull(camera:FoxCamera) {
		culled = !camera.frustumPlanes.overlapsBox(worldBounds.getTransformed(camera.viewMatrix, BoundingBox.__tempBounds2));
	}

	/**
		Generates LODs for the meshes that don't have any and enables `autoLod`, check `FoxMesh.generateLods()`
	**/
	public function generateLods(count:Int=3, ratio:Float=0.5) {
		for(mesh in meshes) if(mesh.lods.length == 1) mesh.generateLods(count, ratio);
		autoLod = true;
	}

	function updateLod(camera:FoxCamera, distance:Float) {
		final radius = worldBounds.extents.length;
		var size = radius * camera.projectionMatrix.rawData[5];
		if(!camera.orthogonal) size /= Math.max(distance - radius, camera.near);

		var lod = getLodFor(size);
		if(lod > curLod) lod = Std.int(Math.max(curLod, getLodFor(size * 1.1))); // So it doesn't flicker between two of them
		curLod = lod;
	}

	function getLodFor(size:Float):Int {
		var last = 0;
		for(mesh in meshes) if(mesh.lods.length > last + 1) last = mesh.lods.length - 1;
		var lod = 0;
		var limit = lodSize;
		while(lod < last && size < limit) {
			lod++;
			limit *= 0.5;
		}
		return lod;
	}

	public override function destroy() {
		if(shapeWeights != null && meshes != null) for(mesh in meshes) mesh.disposeShapes();
		meshes = null;
		super.destroy();
	}
}