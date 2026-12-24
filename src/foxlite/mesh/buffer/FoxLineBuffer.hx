package foxlite.mesh.buffer;

import foxlite.renderer.FoxRenderer;
import lime.graphics.bgfx.BGFXDynamicIndexBuffer;
import lime.graphics.bgfx.BGFXDynamicVertexBuffer;
import lime.graphics.bgfx.BGFXVertexLayout;
import lime.utils.Float32Array;
import lime.utils.UInt32Array;

/**
	The lines of a mesh as quads, used when they are thicker than a pixel.

	Each vertex has its attributes plus the other end of its line and the side it goes to, the shader does the rest.
**/
class FoxLineBuffer {

	public var vertices:BGFXDynamicVertexBuffer = null;
	public var indices:BGFXDynamicIndexBuffer = null;
	public var count:Int = 0; // Of indices

	var source:FoxIndexBuffer = null;
	var sourceVersion:Int = -1;
	var isStrip:Bool = false;

	public function new() {}

	public function isFor(source:FoxIndexBuffer, isStrip:Bool):Bool {
		return this.source == source && sourceVersion == source.version && this.isStrip == isStrip;
	}

	/**
		@param packed The vertices, which start with their position
		@param stride How many floats a vertex has
	**/
	public function update(packed:Float32Array, stride:Int, source:FoxIndexBuffer, isStrip:Bool, createLayout:Void->BGFXVertexLayout) {
		this.source = source;
		this.isStrip = isStrip;
		sourceVersion = source.version;

		var read = source.getReader(false);
		var length = Std.int(Math.min(source.count, source.data.length));
		var step = isStrip ? 1 : 2;
		var lines = length < 2 ? 0 : (isStrip ? length - 1 : length >> 1);
		var vertexCount = Std.int(packed.length / stride);
		var size = stride + 4;

		var output = new Float32Array(lines * 4 * size);
		var elements = new UInt32Array(lines * 6);
		var v = 0, e = 0;
		for(line in 0...lines) {
			var from = Std.int(read(line * step)), to = Std.int(read(line * step + 1));
			if(from >= vertexCount || to >= vertexCount) continue; // Stays empty

			for(corner in 0...4) {
				var own = (corner < 2 ? from : to) * stride, other = (corner < 2 ? to : from) * stride;
				var start = (v + corner) * size;
				for(i in 0...stride) output[start + i] = packed[own + i];
				for(i in 0...3) output[start + stride + i] = packed[other + i];
				// The direction is the opposite in the other end, and the sides with it
				output[start + stride + 3] = corner == 0 || corner == 3 ? 1 : -1;
			}
			for(i in [0, 1, 2, 2, 1, 3]) elements[e++] = v + i;
			v += 4;
		}

		var bgfx = FoxRenderer.context.bgfx;
		if(vertices != null && count == lines * 6) {
			if(count == 0) return;
			bgfx.updateDynamicVertexBuffer(vertices, 0, bgfx.copy(output));
			bgfx.updateDynamicIndexBuffer(indices, 0, bgfx.copy(elements));
			return;
		}
		dispose();
		count = lines * 6;
		if(count == 0) return;
		vertices = bgfx.createDynamicVertexBufferMem(bgfx.copy(output), createLayout());
		indices = bgfx.createDynamicIndexBufferMem(bgfx.copy(elements), bgfx.BUFFER_INDEX32);
		FoxRenderer.allocationsThisFrame += 1;
	}

	public function dispose() {
		var bgfx = FoxRenderer.getContext().bgfx;
		if(vertices != null) bgfx.destroyDynamicVertexBuffer(vertices);
		if(indices != null) bgfx.destroyDynamicIndexBuffer(indices);
		vertices = null;
		indices = null;
	}
}
