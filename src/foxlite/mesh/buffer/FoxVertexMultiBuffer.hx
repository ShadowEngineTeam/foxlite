package foxlite.mesh.buffer;

import foxlite.mesh.buffer.FoxVertexBuffer;
import lime.graphics.bgfx.BGFXAttrib;
import lime.graphics.bgfx.BGFXAttribType;
import lime.graphics.bgfx.BGFXDynamicVertexBuffer;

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
		Gets the updated buffer on the GPU, with a vec4 for each region

		shortcut: every region must be a vec4 of floats without gaps, as in `FoxInstanceData`. Pack them if another layout is needed.
	**/
	public function getHandle():BGFXDynamicVertexBuffer {
		if(!hasData || uploadedVersion == version) return handle;
		var bgfx = context.bgfx;
		if(handle != null && uploadedLength == data.byteLength) bgfx.updateDynamicVertexBuffer(handle, 0, bgfx.copy(data));
		else {
			if(handle != null) bgfx.destroyDynamicVertexBuffer(handle);
			var layout = bgfx.createVertexLayout();
			layout.begin(bgfx.getRendererType());
			for(i in 0...regions.length) layout.add(BGFXAttrib.TEXCOORD0 + i, 4, BGFXAttribType.FLOAT);
			layout.end();
			handle = bgfx.createDynamicVertexBufferMem(bgfx.copy(data), layout);
		}
		uploadedVersion = version;
		uploadedLength = data.byteLength;
		return handle;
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