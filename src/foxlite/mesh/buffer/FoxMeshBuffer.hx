package foxlite.mesh.buffer;

import foxlite.mesh.buffer.FoxVertexBufferType;
import foxlite.polyfill.TypedArray;
import foxlite.renderer.FoxRenderer;
import lime.graphics.bgfx.BGFXAttrib;
import lime.graphics.bgfx.BGFXAttribType;
import lime.graphics.bgfx.BGFXDynamicVertexBuffer;
import lime.utils.ArrayBufferView;
import lime.utils.Float32Array;
import lime.utils.Int8Array;
import lime.utils.Int16Array;
import lime.utils.Int32Array;
import lime.utils.UInt8Array;
import lime.utils.UInt16Array;
import lime.utils.UInt32Array;

/**
	The vertex attributes of a mesh packed in a single GPU buffer, it only has those that shaders asked for.
**/
class FoxMeshBuffer {

	// By FoxVertexBufferType
	static final ATTRIBUTES:Array<BGFXAttrib> = [
		BGFXAttrib.POSITION, BGFXAttrib.TEXCOORD0, BGFXAttrib.NORMAL, BGFXAttrib.TANGENT, 
		BGFXAttrib.COLOR0, BGFXAttrib.WEIGHT, BGFXAttrib.INDICES
	];
	static final COMPONENTS:Array<Int> = [3, 2, 3, 4, 4, 4, 4];

	var sources:Array<FoxVertexBuffer>;
	var versions:Array<Int> = [for(_ in COMPONENTS) -1];
	var mask:Int = 0;
	var count:Int = 0;
	var stride:Int = 0; // In floats
	var handle:BGFXDynamicVertexBuffer = null;
	var packed:Float32Array = null; // Only kept if the mesh changes constantly

	function new(buffers:Array<FoxVertexBuffer>) {
		sources = [for(i in 0...COMPONENTS.length) buffers[i]];
	}

	/**
		Gets the updated buffer of a mesh

		@param buffers The buffers of a mesh LOD
		@param mask The attributes to have, a bit for each `FoxVertexBufferType`
	**/
	public static function get(buffers:Array<FoxVertexBuffer>, mask:Int):BGFXDynamicVertexBuffer {
		var vertices = buffers[FoxVertexBufferType.VERTICES];
		if(vertices == null || !vertices.loaded) return null;

		for(buffer in vertices.__meshBuffers) if(buffer.isFor(buffers)) return buffer.update(mask);

		// A buffer was replaced, or it's a mesh that shares its vertices
		vertices.__meshBuffers = vertices.__meshBuffers.filter(b -> {
			if(!Lambda.exists(b.sources, s -> s != null && s.version > 0 && !s.hasData)) return true;
			b.dispose();
			return false;
		});
		var buffer = new FoxMeshBuffer(buffers);
		vertices.__meshBuffers.push(buffer);
		return buffer.update(mask);
	}

	function isFor(buffers:Array<FoxVertexBuffer>):Bool {
		for(i => source in sources) if(source != buffers[i]) return false;
		return true;
	}

	function update(mask:Int):BGFXDynamicVertexBuffer {
		var context = FoxRenderer.context;
		var bgfx = context.bgfx;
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
		if(all) packed = new Float32Array(count * stride);

		var offset = 0;
		for(i => size in COMPONENTS) {
			if(this.mask & (1 << i) == 0) continue;
			var source = sources[i];
			if(all || (source != null && versions[i] != source.version)) pack(source, offset, size);
			versions[i] = source?.version ?? -1;
			offset += size;
		}

		if(isNew) {
			if(handle != null) bgfx.destroyDynamicVertexBuffer(handle);
			var layout = bgfx.createVertexLayout();
			layout.begin(bgfx.getRendererType());
			for(i => size in COMPONENTS) if(this.mask & (1 << i) != 0) layout.add(ATTRIBUTES[i], size, BGFXAttribType.FLOAT);
			layout.end();
			handle = bgfx.createDynamicVertexBufferMem(bgfx.copy(packed), layout);
			FoxRenderer.allocationsThisFrame += 1;
		}
		else bgfx.updateDynamicVertexBuffer(handle, 0, bgfx.copy(packed));

		if(vertices.usage == FoxRenderer.STATIC_DRAW) packed = null;
		return handle;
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

		inline function read(get:Int->Float, max:Float) {
			var scale = source.normalized ? 1 / max : 1;
			for(v in 0...available) for(c in 0...from) output[v * stride + offset + c] = get(v * given + c) * scale;
		}

		var data:ArrayBufferView = source.data;
		switch(source.type) {
			case TypedArray.Float32:
				var a:Float32Array = cast data;
				for(v in 0...available) for(c in 0...from) output[v * stride + offset + c] = a[v * given + c];
			case TypedArray.Int8:
				var a:Int8Array = cast data;
				read(i -> a[i], 127);
			case TypedArray.Int16:
				var a:Int16Array = cast data;
				read(i -> a[i], 32767);
			case TypedArray.Int32:
				var a:Int32Array = cast data;
				read(i -> a[i], 2147483647);
			case TypedArray.Uint16:
				var a:UInt16Array = cast data;
				read(i -> a[i], 65535);
			case TypedArray.Uint32:
				var a:UInt32Array = cast data;
				read(i -> a[i], 4294967295.0);
			default:
				var a:UInt8Array = cast data;
				read(i -> a[i], 255);
		}
	}

	public function dispose() {
		if(handle != null) FoxRenderer.getContext().bgfx.destroyDynamicVertexBuffer(handle);
		handle = null;
		packed = null;
	}
}
