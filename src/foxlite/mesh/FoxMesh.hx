package foxlite.mesh;


import foxlite.math.FoxMathUtil;
import flixel.math.FlxMath;
import foxlite.culling.BoundingBox;
import foxlite.material.FoxMaterial;
import foxlite.mesh.buffer.FoxVertexBuffer;
import foxlite.mesh.buffer.FoxIndexBuffer;
import foxlite.mesh.buffer.FoxVertexBufferType;
import foxlite.polyfill.TypedArray;
import foxlite.renderer.FoxRenderer;
import lime.math.Vector2;
import lime.utils.ArrayBufferView;
import openfl.display3D.Context3D;
import openfl.geom.Vector3D;
import lime.utils.Float32Array;
import lime.utils.UInt16Array;

class FoxMesh {

	/**
		An array containing vertex buffers for this mesh.

		Access them via `buffers[FoxVertexBufferType.<type>]`

		These buffers represent Level of Detail 0
	**/
	public var buffers:Array<FoxVertexBuffer> = [
		null, null, null, null, null, null,
		null
	];

	/**
		An array containing levels of detail for this mesh, from the most to the least detailed. The first one is `buffers`.

		Fill it with `generateLods()`, or add the buffers of your own meshes: `mesh.lods.push(lowPolyMesh.buffers)`
	**/
	public var lods:Array<Array<FoxVertexBuffer>>;

	// Made by generateLods(), they are only for the current vertices and indices
	var __generatedLods:Array<FoxIndexBuffer> = [];

	/**
		The shapes this mesh can blend to, models choose how much of each one with `shapeWeights`
	**/
	public var shapeKeys:Array<FoxShapeKey> = [];

	// The buffers without shapes and the ones that replace them, by FoxVertexBufferType
	var __shapeSources:Array<FoxVertexBuffer> = null;
	var __shapeWeights:Array<Float> = [];
	var __shapeBounds:BoundingBox = null;

	/**
		The buffer usage pattern for optimization purposes. Set it to true if you're updating mesh buffers constantly

		__Note:__ This will be applied on the next call to `setArrays()`.
	**/
	public var bufferUsage:Int = 0x88E4; // Only for initialization, corresponds to FoxRenderer.STATIC_DRAW

	public var material(default, set):FoxMaterial = null;
	public var assetsKey:String = null;
	public var bounds:BoundingBox = null;

	public var context:Context3D = null;
	public var __isCopy:Bool = false;

	/**
		Mesh is considered loaded when the vertex array is atleast loaded
	**/
	public var loaded(get, never):Bool;

	function get_loaded():Bool {
		return buffers[FoxVertexBufferType.VERTICES]?.loaded ?? false;
	}

	public function new(?mat:FoxMaterial):Void {
		context = FoxRenderer.getContext();
		this.material = mat;
		FoxRenderer.allocationsThisFrame += 1;
		lods = [buffers];
	}

	/*
	*  Handy functions to update mesh data
	*/ 
	
	/**
		Writes buffer data on the GPU

		@param type The buffer to write to
		@param data The data array
	**/
	public function setBuffer(type:FoxVertexBufferType, data:Array<Float>) {
		setBufferRaw(type, TypedArray.Float32Array(cast data));
		FoxRenderer.allocationsThisFrame += 1;
	}

	/**
		Writes buffer data on the GPU using an existing `ArrayBufferView`.
		This method runs faster than `setBuffer`
	**/
	public function setBufferRaw(type:FoxVertexBufferType, data:ArrayBufferView) {
		buffers[type]?.uploadFromTypedArray(data);
	}

	/**
		Same as `setBuffer()` but exclusive to the Index buffer

		__Note:__ This uses a UInt16Array internally, if your model has meshes with over 65k unique vertices, consider using 
		`setIndexBufferBig()` instead
	**/
	public function setIndexBuffer(data:Array<Int>) {
		setIndexBufferRaw(TypedArray.UInt16Array(cast data));
		FoxRenderer.allocationsThisFrame += 1;
	}

	public function setIndexBufferBig(data:Array<Int>) {
		setIndexBufferRaw(TypedArray.UInt32Array(cast data));
		FoxRenderer.allocationsThisFrame += 1;
	}

	public function setIndexBufferRaw(data:ArrayBufferView) {
		buffers[FoxVertexBufferType.INDICES]?.uploadFromTypedArray(data);
	}

	/**
		Updates buffer data on the GPU

		Use this to set portions of it or are updating data constantly.
		Tip: Make sure the buffer is set to `FoxRenderer.DYNAMIC_DRAW` on its usage.

		@param type The buffer to update
		@param data The data array
		@param offset The index of the buffer where to start writing `data`
	**/
	public function updateBuffer(type:FoxVertexBufferType, data:Array<Float>, offset:Int=0) {
		var buffer = buffers[type];
		if(buffer == null) return;
		offset *= buffer.bytesPerElement;
		var packed = TypedArray.Float32Array(cast data);
		buffer.updateFromTypedArray(packed, offset);
		FoxRenderer.allocationsThisFrame += 1;
	}

	/**
		Same as `updateBuffer()` but exclusive to the Index buffer
	**/
	public function updateIndexBuffer(data:Array<Int>, offset:Int=0) {
		var buffer = buffers[FoxVertexBufferType.INDICES];
		if(buffer == null) return;
		offset *= buffer.bytesPerElement; // Offset is actually in bytes
		var packed = TypedArray.UInt16Array(cast data);
		buffer.updateFromTypedArray(packed, offset);
		FoxRenderer.allocationsThisFrame += 1;
	}

	/**
		Same as `updateBuffer()` and `updateIndexBuffer()`, but there's no data copying to a typed array,
		instead, you provide it.

		This method is faster than the other ones, but needs more setup.
	**/
	public inline function updateBufferRaw(type:FoxVertexBufferType, data:ArrayBufferView, byteOffset:Int=0) {
		buffers[type]?.updateFromTypedArray(data, byteOffset);
	}

	public inline function disposeBuffer(type:FoxVertexBufferType) {
		buffers[type]?.dispose();
	}

	/**
		Creates buffers and uploads data to the GPU.

		@param vertices Positions (xyz)
		@param uvtData Texture coordinates (u,v)
		@param indices Vertex index (i)
		@param material_ The material for this mesh
		@param normals Vertex normals (x,y,z)
		@param colors Vertex colors (r,g,b,a)
		@param weights Skin weights (w1,w2,w3,w4)
		@param influences Joints (j1, j2, j3, j4)
		@param bigIndices Use ~4.3 billion vertex pointers per index instead of 65536 (UInt32 instead of UInt16)
		@param bigInfluence Use 65536 influence pointers per joint instead of 256 (UInt16 instead of UInt8)
	**/
	public function setArrays(?vertices:Array<Float>, ?uvtData:Array<Float>, ?indices:Array<Int>, ?material_:FoxMaterial, ?normals:Array<Float>, ?colors:Array<Float>, ?weights:Array<Float>, ?influences:Array<Int>, bigIndices:Bool=false, bigInfluence:Bool=false) {
		if(material_ != null) material = material_;
		disposeGeneratedLods();
		disposeShapes();

		if(vertices?.length > 0) {
			disposeBuffer(FoxVertexBufferType.VERTICES);
			var buffer:FoxVertexBuffer = new FoxVertexBuffer(Std.int(vertices.length / 3), 3);
			buffer.usage = bufferUsage;
			buffers[FoxVertexBufferType.VERTICES] = buffer;
			setBuffer(FoxVertexBufferType.VERTICES, vertices); // Upload to GPU
			FoxRenderer.allocationsThisFrame += 1;
		}

		if(uvtData?.length > 0) {
			disposeBuffer(FoxVertexBufferType.UVS);
			var buffer:FoxVertexBuffer = new FoxVertexBuffer(Std.int(uvtData.length / 2), 2);
			buffer.usage = bufferUsage;
			buffers[FoxVertexBufferType.UVS] = buffer;
			setBuffer(FoxVertexBufferType.UVS, uvtData); // Upload to GPU
			FoxRenderer.allocationsThisFrame += 1;
		}

		if(indices?.length > 0) {
			disposeBuffer(FoxVertexBufferType.INDICES);
			var buffer:FoxIndexBuffer = new FoxIndexBuffer(indices.length, 1);
			buffer.usage = bufferUsage;
			buffers[FoxVertexBufferType.INDICES] = buffer;
			if(bigIndices) 
				setIndexBufferBig(indices);
			else
				setIndexBuffer(indices); 
			FoxRenderer.allocationsThisFrame += 1;
		}

		if(normals?.length > 0) {
			disposeBuffer(FoxVertexBufferType.NORMALS);
			disposeBuffer(FoxVertexBufferType.TANGENTS);

			var normalBuffer:FoxVertexBuffer = new FoxVertexBuffer(Std.int(normals.length / 3), 3);
			var tangentBuffer:FoxVertexBuffer = new FoxVertexBuffer(Std.int(normals.length / 3), 4);
			FoxRenderer.allocationsThisFrame += 2;

			normalBuffer.usage = bufferUsage;
			tangentBuffer.usage = bufferUsage;

			buffers[FoxVertexBufferType.NORMALS] = normalBuffer;
			buffers[FoxVertexBufferType.TANGENTS] = tangentBuffer;

			// Upload to GPU
			setBuffer(FoxVertexBufferType.NORMALS, normals);
			var tangents = FoxMesh.computeTangents(vertices, uvtData, normals, indices);
			if(tangents != null) setBuffer(FoxVertexBufferType.TANGENTS, tangents);
		}

		if(colors?.length > 0) {
			disposeBuffer(FoxVertexBufferType.COLORS);
			var buffer:FoxVertexBuffer = new FoxVertexBuffer(Std.int(colors.length / 4), 4);
			buffer.usage = bufferUsage;
			buffers[FoxVertexBufferType.COLORS] = buffer;
			setBuffer(FoxVertexBufferType.COLORS, colors); // Upload to GPU
			FoxRenderer.allocationsThisFrame += 1;
		}
		
		// For skinning

		if(weights?.length > 0) {
			disposeBuffer(FoxVertexBufferType.WEIGHTS);
			var buffer:FoxVertexBuffer = new FoxVertexBuffer(Std.int(weights.length / 4), 4);
			buffer.usage = bufferUsage;
			buffers[FoxVertexBufferType.WEIGHTS] = buffer;
			setBuffer(FoxVertexBufferType.WEIGHTS, weights); // Upload to GPU
			FoxRenderer.allocationsThisFrame += 1;
		}

		if(influences?.length > 0) {
			disposeBuffer(FoxVertexBufferType.BONE_INDICES);
			var buffer:FoxVertexBuffer = new FoxVertexBuffer(Std.int(influences.length / 4), 4);
			buffer.usage = bufferUsage;
			buffers[FoxVertexBufferType.BONE_INDICES] = buffer;
			setBufferRaw(FoxVertexBufferType.BONE_INDICES, bigInfluence ? TypedArray.UInt16Array(influences) : TypedArray.UInt8ClampedArray(influences));
			FoxRenderer.allocationsThisFrame += 2;
		}
	}

	/**
		Calculates tangents for a set of mesh data.

		Tangents are used along normals for accurate lighting effects using normal maps.

		Note: The output returns a 4-component array. This is XYZ = Tangent and W = Binormal handedness.

		This method is based on a simplified version of the MikkTSpace algorithm  from [This StackOverflow Answer](https://stackoverflow.com/a/66918075)
	**/
	public static function computeTangents(vertices:Array<Float>, uvtData:Array<Float>, normals:Array<Float>, indices:Array<Int>, normalize:Bool=false):Array<Float> {
		if(uvtData == null || uvtData.length == 0) return null;
		
		var tangents:Array<Float> = [];
		var tl = Std.int(vertices.length/3*4);
		tangents.resize(tl); // Make 4-component per vertex
		for(i in 0...tl) tangents[i] = 0; // I really wish fill() method existed here...

		var n:Vector3D = new Vector3D();

		var v1:Vector3D = new Vector3D();
		var v2:Vector3D = new Vector3D();

		var t1:Vector2 = new Vector2();
		var t2:Vector2 = new Vector2();
		
		// Auxiliary
		var v0:Vector3D = new Vector3D();
		var t0:Vector2 = new Vector2();

		FoxRenderer.allocationsThisFrame += 8;
		
		for(l in 0...indices.length) {
			var m:Int = Std.int(l/3) * 3;
			var o:Int = l % 3; 
			var i = indices[l];
    		var j = indices[(o + 1) % 3 + m];
    		var k = indices[(o + 2) % 3 + m];

			var vi = i*3, vj = j*3, vk = k*3;
			var ti = i*2, tj = j*2, tk = k*2;
			var tg = i*4;

			n.setTo(normals[vi], normals[vi+1], normals[vi+2]);
			
			// Aux vectors
			v0.setTo(vertices[vi], vertices[vi+1], vertices[vi+2]);
			t0.setTo(uvtData[ti], uvtData[ti+1]);

			// vec3 v1 = positions[j] - positions[i]
			v1.setTo(vertices[vj], vertices[vj+1], vertices[vj+2]);
			v1.decrementBy(v0);

			// vec3 v2 = positions[k] - positions[i]
			v2.setTo(vertices[vk], vertices[vk+1], vertices[vk+2]);
			v2.decrementBy(v0);

			// vec2 t1 = texCoords[j] - texCoords[i]
			t1.setTo(uvtData[tj], uvtData[tj+1]);
			t1.subtract(t0, t1);

			// vec2 t2 = texCoords[k] - texCoords[i]
			t2.setTo(uvtData[tk], uvtData[tk+1]);
			t2.subtract(t0, t2);

			// Is the texture flipped?
			var uv2xArea = t1.x * t2.y - t1.y * t2.x; // Cross product, not available in Vector2
			if(Math.abs(uv2xArea) < 1e-8) continue;
			
			var flip = FlxMath.signOf(uv2xArea);

			// 'flip' or '-flip'; depends on the handedness of the space.
			//if(tangents[ti+3] != 0 && tangents[ti+3] != -flip) inconsistentUVs += 1;
			tangents[tg+3] = -flip;

			// Project triangle onto tangent plane
			v0.copyFrom(n); // aux normal
			v0.scaleBy(v1.dotProduct(n));
			v1.decrementBy(v0); // v1 -= n * dot(v1, n);

			v0.copyFrom(n); // aux normal
			v0.scaleBy(v2.dotProduct(n));
			v2.decrementBy(v0); // v2 -= n * dot(v2, n);

			// Tangent is object space direction of texture coordinates
			v0.copyFrom(v1);
			v0.scaleBy(t2.y);  // v1 * t2.y
			n.copyFrom(v2);    // We don't need n anymore so use it as temp variable
			n.scaleBy(t1.y);   // v2* t1.y
			v0.decrementBy(n); // v1 * t2.y - v2 * t1.y
			v0.scaleBy(flip);
			v0.normalize();

			// Use angle between projected v1 and v2 as weight
			var size = v1.length * v2.length;
			if(size == 0) continue;
			var angle:Float = Math.acos(Math.max(-1, Math.min(1, v1.dotProduct(v2) / size)));
			v0.scaleBy(angle);
			// Initialize (for dynamic targets)
			tangents[tg  ] += v0.x;
			tangents[tg+1] += v0.y;
			tangents[tg+2] += v0.z;
		}
		// To save performance in HScript, normalization happens in the vertex shader instead
		// Set normalize to true to use this
		if(normalize) {
			for(i in 0...indices.length) {
				var tg = indices[i] * 4;
				n.setTo(tangents[tg], tangents[tg+1], tangents[tg+2]);
				n.normalize(); // normalize xyz, keep w

				tangents[tg  ] = n.x;
				tangents[tg+1] = n.y;
				tangents[tg+2] = n.z;
			}
		}

		return tangents;
	}

	/**
		Blends the shape keys, does nothing if the weights are the same as the last time.

		Models that share a mesh also share its shapes, give each one a `copy()` if they need different weights.

		@param weights How much of each shape key to use
		@returns If the shape changed
	**/
	public function applyShapeWeights(weights:Array<Float>):Bool {
		var changed = false;
		for(i in 0...shapeKeys.length) {
			var weight = weights[i] ?? 0;
			if((__shapeWeights[i] ?? 0) != weight) changed = true;
			__shapeWeights[i] = weight;
		}
		if(!changed || !loaded) return false;

		// shortcut: blended on the CPU, move it to the vertex shader if many big meshes change every frame
		var hasUVs = Lambda.exists(shapeKeys, key -> key.uvs != null);
		if(__shapeSources == null) {
			__shapeSources = buffers.copy();
			__shapeBounds = bounds;
			for(type in SHAPE_BUFFERS) {
				var source = buffers[type];
				if(source == null || !source.loaded || (type == FoxVertexBufferType.UVS && !hasUVs)) continue;
				var buffer = new FoxVertexBuffer(source.count, source.components, true);
				buffer.uploadFromTypedArray(new Float32Array(source.count * source.components));
				__replaceBuffer(type, buffer);
			}
		}

		for(type in SHAPE_BUFFERS) {
			var source = __shapeSources[type];
			if(source == null || !source.loaded || (type == FoxVertexBufferType.UVS && !hasUVs)) continue;
			var size = source.components, count = type == FoxVertexBufferType.UVS ? 2 : 3;
			var output:Float32Array = cast buffers[type].data;
			var read = source.getReader(source.normalized);
			for(i in 0...source.count * size) output[i] = read(i);

			for(k => key in shapeKeys) {
				var weight = __shapeWeights[k];
				var offsets = switch(type) {
					case FoxVertexBufferType.VERTICES: key.vertices;
					case FoxVertexBufferType.NORMALS: key.normals;
					case FoxVertexBufferType.UVS: key.uvs;
					default: key.tangents;
				}
				if(weight == 0 || offsets == null) continue;
				for(v in 0...FlxMath.minInt(source.count, Std.int(offsets.length / count)))
					for(c in 0...count) output[v * size + c] += offsets[v * count + c] * weight;
			}
			buffers[type].updateFromTypedArray(output);
			if(type == FoxVertexBufferType.VERTICES) {
				bounds = null; // The other one can be shared
				calculateBounds(output);
			}
		}
		return true;
	}

	static final SHAPE_BUFFERS:Array<Int> = [FoxVertexBufferType.VERTICES, FoxVertexBufferType.NORMALS, FoxVertexBufferType.TANGENTS, FoxVertexBufferType.UVS];

	/**
		Goes back to the original shape, and frees what `applyShapeWeights()` made
	**/
	public function disposeShapes() {
		__shapeWeights = [];
		if(__shapeSources == null) return;
		for(type in SHAPE_BUFFERS) {
			if(buffers[type] == __shapeSources[type]) continue;
			buffers[type].dispose();
			__replaceBuffer(type, __shapeSources[type]);
		}
		bounds = __shapeBounds;
		__shapeSources = null;
	}

	// Generated LODs use the same vertices
	function __replaceBuffer(type:Int, buffer:FoxVertexBuffer) {
		var previous = buffers[type];
		for(lod in lods) if(lod[type] == previous) lod[type] = buffer;
		buffers[type] = buffer;
	}

	/**
		Returns a vertex buffer of this mesh.

		@param type The buffer type. See `FoxVertexBufferType`
	**/
	@:deprecated public function getBufferByType(type:FoxVertexBufferType):FoxVertexBuffer {
		return buffers[type];
	}

	/**
		Makes simpler versions of this mesh with fewer triangles and adds them to `lods`. They share its vertices,
		so they barely need more memory.

		It takes a while on big meshes, so do it when loading. Set `autoLod` in your models to use them,
		or call `generateLods()` from the model.

		__Note:__ Parts that can't be simplified without breaking the texture or the shading are kept,
		so there can be fewer LODs. Meshes where every triangle has its own normals (flat shading) don't get any.

		@param count How many LODs to make
		@param ratio How many triangles each LOD keeps from the previous one
		@returns How many were made
	**/
	public function generateLods(count:Int=3, ratio:Float=0.5):Int {
		disposeGeneratedLods();
		var source = buffers[FoxVertexBufferType.INDICES];
		if(!loaded || source == null || !source.loaded || (material != null && material.renderMode != FoxRenderer.TRIANGLES)) return 0;

		for(indices in FoxMeshSimplifier.simplify(buffers, count, ratio)) {
			var buffer = new FoxIndexBuffer(indices.length, 1);
			buffer.usage = source.usage;
			buffer.uploadFromTypedArray(source.bytesPerElement == 4 ? TypedArray.UInt32Array(cast indices) : TypedArray.UInt16Array(cast indices));
			var lod = buffers.copy();
			lod[FoxVertexBufferType.INDICES] = buffer;
			lods.push(lod);
			__generatedLods.push(buffer);
			FoxRenderer.allocationsThisFrame += 1;
		}
		return __generatedLods.length;
	}

	function disposeGeneratedLods() {
		if(__generatedLods.length == 0) return;
		lods = lods.filter(lod -> !__generatedLods.contains(cast lod[FoxVertexBufferType.INDICES]));
		for(buffer in __generatedLods) buffer.dispose();
		__generatedLods = [];
	}

	public inline function getLod(lod:Int):Array<FoxVertexBuffer> {
		return lods[FoxMathUtil.glslClampInt(lod, 0, lods.length-1)];
	}

	/*
	* Calculates the bounding box for this mesh, for frusutm culling
	*/
	public function calculateBounds(vertices:Dynamic):BoundingBox {
		if(bounds == null) {
			bounds = new BoundingBox();
			FoxRenderer.allocationsThisFrame += 1;
		}

		var point:Vector3D = FoxMathUtil.__tempVector;
		var min:Vector3D = FoxMathUtil.__tempVector2;
		var max:Vector3D = FoxMathUtil.__tempVector3;
		
		min.setTo(1e7, 1e7, 1e7);
		max.setTo(-1e7, -1e7, -1e7);

		var isArray:Bool = Std.isOfType(vertices, Array);
		var i:Int = 0;
		while(i < vertices.length) {
			if(isArray) 
				point.setTo((vertices:Array<Float>)[i], (vertices:Array<Float>)[i+1], (vertices:Array<Float>)[i+2]);
			else
				point.setTo((vertices:Float32Array)[i], (vertices:Float32Array)[i+1], (vertices:Float32Array)[i+2]);

			min.x = Math.min(min.x, point.x);
			min.y = Math.min(min.y, point.y);
			min.z = Math.min(min.z, point.z);

			max.x = Math.max(max.x, point.x);
			max.y = Math.max(max.y, point.y);
			max.z = Math.max(max.z, point.z);
			i += 3;
		}

		bounds.fromExtents(min, max);
		
		return bounds;
	}

	/** Copies this mesh object, does not create new data on GPU.
	* Use this to use different materials or mix different buffers.
	*
	* Warning! destroying this copy won't free memory on the GPU unless the original is destroyed!
	**/
	public function copy():FoxMesh {
		var mesh = new FoxMesh();
		mesh.lods = [for(lod in lods) lod.copy()];
		mesh.buffers = mesh.lods[0];
		if(__shapeSources != null) for(type in 0...FoxVertexBufferType.INDICES) mesh.__replaceBuffer(type, __shapeSources[type]);
		mesh.shapeKeys = shapeKeys;
		mesh.material = material;
		mesh.assetsKey = null;
		mesh.bounds = __shapeSources != null ? __shapeBounds : bounds;
		mesh.__isCopy = true;
		return mesh;
	}

	public function destroy() {
		disposeShapes();
		if(__isCopy) return;
		disposeGeneratedLods();
		for(b in buffers) b?.dispose();

		if(assetsKey == null) return;
		var cache = FoxCache.meshes().get(assetsKey);
		if(cache != null) {
			cache.remove(this);
			if(cache.length == 0) FoxCache.meshes().remove(assetsKey);
		}
	}

	private function set_material(v:FoxMaterial):FoxMaterial {
		if(v == this.material) return v;
		this.material = v;
		FoxRenderer.mustRebuildDrawGroups = true;
		return v;
	}
}

