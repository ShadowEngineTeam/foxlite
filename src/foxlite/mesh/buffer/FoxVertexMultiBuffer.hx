package foxlite.mesh.buffer;

import foxlite.mesh.buffer.FoxVertexBuffer;
import foxlite.polyfill.TypedArray;
import lime.graphics.bgfx.BGFXAttrib;
import lime.graphics.bgfx.BGFXAttribType;
import lime.graphics.bgfx.BGFXDynamicVertexBuffer;
import lime.utils.Float32Array;

typedef VertexBufferRegion = {
	components:Int,
	offset:Int,
	stride:Int,
	normalized:Bool
}

/**
	An extension to `FoxVertexBuffer` to store multiple attributes in a single buffer
**/
class FoxVertexMultiBuffer extends FoxVertexBuffer {

	static inline final COLUMNS = 4;

	public var regions:Array<VertexBufferRegion> = [];

	var handle:BGFXDynamicVertexBuffer = null;
	var uploadedVersion:Int = -1;
	var uploadedLength:Int = 0;

	/**
		Adds an attribute region for the vertex buffer

		__Note:__ The order of the regions should follow the order of attributes in your shader

		@param dataPerVertex How many elements per vertex for the attribute
		@param stride The number of bytes to skip to reach the next batch, usually calculated as `dataPerVertex*bytesPerElement` plus an offset
		@param offset The byte offset to where start reading the buffer
		@param normalized  if enabled, values from the byte/short/int range will be normalized from -1 to 1 
		(or 0 to 1 in the case of unsigned)
	**/
	public function addRegion(dataPerVertex:Int, stride:Int, offset:Int=0, normalized:Bool=false) {
		regions.push({
			components: dataPerVertex,
			offset: offset,
			stride: stride,
			normalized: normalized
		});
	}

	/**
		Gets the updated buffer on the GPU, with the 4 vec4 that `foxlite_InstanceData` reads
	**/
	public function getHandle():BGFXDynamicVertexBuffer {
		if(!hasData || uploadedVersion == version) return handle;
		var bgfx = context.bgfx;
		var data = isPacked() ? data : pack();
		if(handle != null && uploadedLength == data.byteLength) bgfx.updateDynamicVertexBuffer(handle, 0, bgfx.copy(data));
		else {
			if(handle != null) bgfx.destroyDynamicVertexBuffer(handle);
			var layout = bgfx.createVertexLayout();
			layout.begin(bgfx.getRendererType());
			for(i in 0...COLUMNS) layout.add(BGFXAttrib.TEXCOORD0 + i, 4, BGFXAttribType.FLOAT);
			layout.end();
			handle = bgfx.createDynamicVertexBufferMem(bgfx.copy(data), layout);
		}
		uploadedVersion = version;
		uploadedLength = data.byteLength;
		return handle;
	}

	// If the data can be used as it is
	function isPacked():Bool {
		if(type != TypedArray.Float32 || regions.length != COLUMNS) return false;
		for(i => region in regions)
			if(region.components != 4 || region.offset != i * 16 || region.stride != COLUMNS * 16) return false;
		return true;
	}

	function pack():Float32Array {
		var total = 0;
		for(region in regions) {
			var used = data.byteLength - region.offset - region.components * bytesPerElement;
			if(used >= 0) total = Std.int(Math.max(total, 1 + Std.int(used / strideOf(region))));
		}
		var output = new Float32Array(total * COLUMNS * 4);
		for(column in 0...COLUMNS) {
			var region = regions[column];
			var size = region == null ? 0 : Std.int(Math.min(region.components, 4));
			var read = region == null ? null : getReader(region.normalized);
			for(v in 0...total) for(c in 0...4) {
				var index = c < size ? Std.int((region.offset + v * strideOf(region)) / bytesPerElement) + c : data.length;
				// Same as a missing component in OpenGL: 0, 0, 0, 1
				output[(v * COLUMNS + column) * 4 + c] = index < data.length ? read(index) : (c == 3 ? 1 : 0);
			}
		}
		return output;
	}

	// 0 is for regions without gaps
	inline function strideOf(region:VertexBufferRegion):Int {
		return region.stride > 0 ? region.stride : region.components * bytesPerElement;
	}

	public override function dispose() {
		super.dispose();
		if(handle != null) context.bgfx.destroyDynamicVertexBuffer(handle);
		handle = null;
		uploadedVersion = -1;
	}

	public inline function clearRegions() {
		regions.resize(0);
	}
}