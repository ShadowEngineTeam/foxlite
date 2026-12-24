package foxlite.mesh.buffer;

import foxlite.mesh.buffer.FoxVertexBufferType;
import foxlite.polyfill.TypedArray;
import foxlite.renderer.FoxRenderer;
import lime.graphics.bgfx.BGFXAttrib;
import lime.graphics.bgfx.BGFXAttribType;
import lime.graphics.bgfx.BGFXDynamicVertexBuffer;
import lime.graphics.bgfx.BGFXVertexLayout;
import lime.utils.Float32Array;

/**
	The vertex attributes of a mesh packed in a single GPU buffer, it only has those that shaders asked for.
**/
class FoxMeshBuffer {

	// By FoxVertexBufferType, indices have their own buffer
	static final ATTRIBUTES:Array<BGFXAttrib> = [
		BGFXAttrib.POSITION, BGFXAttrib.TEXCOORD0, BGFXAttrib.NORMAL, BGFXAttrib.TANGENT, 
		BGFXAttrib.COLOR0, BGFXAttrib.WEIGHT, BGFXAttrib.INDICES, BGFXAttrib.INDICES, BGFXAttrib.TEXCOORD5, BGFXAttrib.TEXCOORD6
	];
	static final COMPONENTS:Array<Int> = [3, 2, 3, 4, 4, 4, 4, 0, 4, 3];

	var sources:Array<FoxVertexBuffer>;
	var versions:Array<Int> = [for(_ in COMPONENTS) -1];
	var mask:Int = 0;
	var count:Int = 0;
	var stride:Int = 0; // In floats
	var handle:BGFXDynamicVertexBuffer = null;
	var packed:Float32Array = null; // Only kept if the mesh changes constantly
	var lines:FoxLineBuffer = null;
	var linesNeedUpdate:Bool = true;

	function new(buffers:Array<FoxVertexBuffer>) {
		sources = [for(i => size in COMPONENTS) size == 0 ? null : buffers[i]];
	}

	/**
		Gets the updated buffer of a mesh

		@param buffers The buffers of a mesh LOD
		@param mask The attributes to have, a bit for each `FoxVertexBufferType`
	**/
	public static function get(buffers:Array<FoxVertexBuffer>, mask:Int):BGFXDynamicVertexBuffer {
		return find(buffers)?.update(mask);
	}

	/**
		Gets the updated lines of a mesh as quads
	**/
	public static function getLines(buffers:Array<FoxVertexBuffer>, mask:Int, isStrip:Bool):FoxLineBuffer {
		var buffer = find(buffers);
		if(buffer == null) return null;
		buffer.update(mask);

		var indices:FoxIndexBuffer = cast buffers[FoxVertexBufferType.INDICES];
		buffer.lines ??= new FoxLineBuffer();
		if(buffer.linesNeedUpdate || !buffer.lines.isFor(indices, isStrip)) {
			if(buffer.packed == null) buffer.packAll();
			buffer.lines.update(buffer.packed, buffer.stride, indices, isStrip, () -> buffer.createLayout(true));
			buffer.linesNeedUpdate = false;
			buffer.freePacked();
		}
		return buffer.lines;
	}

	static function find(buffers:Array<FoxVertexBuffer>):FoxMeshBuffer {
		var vertices = buffers[FoxVertexBufferType.VERTICES];
		if(vertices == null || !vertices.loaded) return null;

		for(buffer in vertices.__meshBuffers) if(buffer.isFor(buffers)) return buffer;

		// A buffer was replaced, or it's a mesh that shares its vertices
		vertices.__meshBuffers = vertices.__meshBuffers.filter(b -> {
			if(!Lambda.exists(b.sources, s -> s != null && s.version > 0 && !s.hasData)) return true;
			b.dispose();
			return false;
		});
		var buffer = new FoxMeshBuffer(buffers);
		vertices.__meshBuffers.push(buffer);
		return buffer;
	}

	function isFor(buffers:Array<FoxVertexBuffer>):Bool {
		for(i => source in sources) if(COMPONENTS[i] > 0 && source != buffers[i]) return false;
		return true;
	}

	function update(mask:Int):BGFXDynamicVertexBuffer {
		var bgfx = FoxRenderer.context.bgfx;
		var vertices = sources[FoxVertexBufferType.VERTICES];
		var isNew = handle == null || (mask & ~this.mask) != 0 || count != vertices.count;

		var changed = isNew;
		if(!changed) for(i => source in sources)
			if(source != null && this.mask & (1 << i) != 0 && versions[i] != source.version) changed = true;
		if(!changed) return handle;

		if(isNew) {
			this.mask |= mask;
			count = vertices.count;
			stride = 0;
			for(i => size in COMPONENTS) if(this.mask & (1 << i) != 0) stride += size;
			packed = null;
		}

		var all = packed == null;
		if(all) packAll();
		else forEach((i, offset, size) -> {
			var source = sources[i];
			if(source != null && versions[i] != source.version) pack(source, offset, size);
		});
		for(i => source in sources) versions[i] = source?.version ?? -1;
		linesNeedUpdate = true;

		if(isNew) {
			if(handle != null) bgfx.destroyDynamicVertexBuffer(handle);
			handle = bgfx.createDynamicVertexBufferMem(bgfx.copy(packed), createLayout(false));
			FoxRenderer.allocationsThisFrame += 1;
		}
		else bgfx.updateDynamicVertexBuffer(handle, 0, bgfx.copy(packed));

		freePacked();
		return handle;
	}

	function freePacked() {
		if(sources[FoxVertexBufferType.VERTICES].usage == FoxRenderer.STATIC_DRAW) packed = null;
	}

	function createLayout(isLine:Bool):BGFXVertexLayout {
		var bgfx = FoxRenderer.context.bgfx;
		var layout = bgfx.createVertexLayout();
		layout.begin(bgfx.getRendererType());
		forEach((i, _, size) -> layout.add(ATTRIBUTES[i], size, BGFXAttribType.FLOAT));
		if(isLine) layout.add(BGFXAttrib.TEXCOORD7, 4, BGFXAttribType.FLOAT);
		layout.end();
		return layout;
	}

	// The attributes it has, with where they start and how many floats they take
	inline function forEach(call:(index:Int, offset:Int, size:Int)->Void) {
		var offset = 0;
		for(i => size in COMPONENTS) {
			if(mask & (1 << i) == 0) continue;
			call(i, offset, size);
			offset += size;
		}
	}

	function packAll() {
		packed = new Float32Array(count * stride);
		forEach((i, offset, size) -> pack(sources[i], offset, size));
	}

	function pack(source:FoxVertexBuffer, offset:Int, size:Int) {
		var output = packed, stride = stride;
		var available = 0, given = 0, from = 0;
		if(source != null && source.loaded) {
			given = source.components;
			from = size < given ? size : given;
			available = Std.int(Math.min(count, source.data.length / given));
		}

		// Same as a disabled attribute in OpenGL: 0, 0, 0, 1
		if(available < count || from < size) for(v in 0...count) for(c in (v < available ? from : 0)...size)
			output[v * stride + offset + c] = c == 3 ? 1 : 0;
		if(available == 0) return;

		if(source.type == TypedArray.Float32) {
			var a:Float32Array = cast source.data;
			for(v in 0...available) for(c in 0...from) output[v * stride + offset + c] = a[v * given + c];
			return;
		}
		var read = source.getReader(source.normalized);
		for(v in 0...available) for(c in 0...from) output[v * stride + offset + c] = read(v * given + c);
	}

	public function dispose() {
		if(handle != null) FoxRenderer.getContext().bgfx.destroyDynamicVertexBuffer(handle);
		handle = null;
		packed = null;
		lines?.dispose();
		lines = null;
	}
}
