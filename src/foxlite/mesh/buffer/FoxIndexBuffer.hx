package foxlite.mesh.buffer;

import foxlite.polyfill.TypedArray;
import lime.graphics.bgfx.BGFXDynamicIndexBuffer;
import lime.utils.UInt8Array;
import lime.utils.UInt16Array;

class FoxIndexBuffer extends FoxVertexBuffer {

	var handle:BGFXDynamicIndexBuffer = null;
	var uploadedVersion:Int = -1;
	var uploadedLength:Int = 0;
	var uploadedType:Int = 0;

	/**
		Gets the updated buffer on the GPU
	**/
	public function getHandle():BGFXDynamicIndexBuffer {
		if(!loaded || uploadedVersion == version) return handle;
		var bgfx = context.bgfx;

		var data = this.data;
		if(bytesPerElement == 1) { // Not available in most of the graphics APIs
			var bytes:UInt8Array = cast data;
			var shorts = new UInt16Array(bytes.length);
			for(i in 0...bytes.length) shorts[i] = bytes[i];
			data = shorts;
		}

		if(handle != null && uploadedLength == data.byteLength && uploadedType == type)
			bgfx.updateDynamicIndexBuffer(handle, 0, bgfx.copy(data));
		else {
			if(handle != null) bgfx.destroyDynamicIndexBuffer(handle);
			handle = bgfx.createDynamicIndexBufferMem(bgfx.copy(data), bytesPerElement == 4 ? bgfx.BUFFER_INDEX32 : 0);
		}
		uploadedVersion = version;
		uploadedLength = data.byteLength;
		uploadedType = type;
		return handle;
	}

	public override function dispose() {
		super.dispose();
		if(handle != null) context.bgfx.destroyDynamicIndexBuffer(handle);
		handle = null;
		uploadedVersion = -1;
	}
}
