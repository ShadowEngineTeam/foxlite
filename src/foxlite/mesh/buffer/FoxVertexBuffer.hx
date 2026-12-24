package foxlite.mesh.buffer;

import foxlite.polyfill.TypedArray;
import foxlite.renderer.FoxRenderer;
import openfl.display3D.Context3D;
import lime.utils.ArrayBufferView;
import lime.utils.UInt8Array;

/**
	The data of a vertex attribute.

	bgfx can only bind a few buffers at once, so attributes aren't uploaded on their own, instead `FoxMeshBuffer` packs all
	the attributes of a mesh together when it's drawn.
**/
class FoxVertexBuffer {
	
	public var usage:Int;
	public var count:Int;
	public var components:Int;
	public var stride:Int = 0;
	public var bytesPerElement:Int = 0;

	/**
		One of the `TypedArray` types
	**/
	public var type:Int = 0;

	/**
		If buffer data has been set once
	**/
	public var hasData:Bool = false;

	/**
		Increases every time the data changes
	**/
	public var version:Int = 0;

	/**
		The packed buffers made for the meshes that have this buffer as their vertices
	**/
	public var __meshBuffers:Array<FoxMeshBuffer> = [];

	public var loaded(get, never):Bool;

	function get_loaded():Bool {
		return hasData && count > 0 && bytesPerElement != 0;
	}

	/**
		Used at render time, if enabled, values from the byte/short/int range will be normalized from -1 to 1 
		(or 0 to 1 in the case of unsigned)
	**/
	public var normalized:Bool = false;

	var context:Context3D;

	/**
		Holder data for this buffer
	**/
	public var data:ArrayBufferView;

	// The array comes from the user, who may reuse it for another buffer
	var __ownsData:Bool = false;

	/**
		@param elements The total element count
		@param dataPerVertex How many elements per vertex for the attribute
	**/
	public function new(elements:Int, dataPerVertex:Int, dynamicUsage:Bool=false) {
		context = FoxRenderer.getContext();
		count = elements;
		components = dataPerVertex;
		usage = dynamicUsage ? FoxRenderer.DYNAMIC_DRAW : FoxRenderer.STATIC_DRAW;
	}

	public function uploadFromTypedArray(data:ArrayBufferView) {
		bytesPerElement = switch(data.type) {
			case TypedArray.Int8, TypedArray.Uint8, TypedArray.Uint8Clamped: 1;
			case TypedArray.Int16, TypedArray.Uint16: 2;
			case TypedArray.Int32, TypedArray.Uint32, TypedArray.Float32: 4;
			default: throw "Invalid data";
		}
		type = data.type;
		stride = components * bytesPerElement;

		this.data = data;
		__ownsData = false;
		hasData = true;
		version++;
	}

	public function updateFromTypedArray(data:ArrayBufferView, byteOffset:Int=0) {
		if(this.data == null) return;
		if(data != this.data) {
			var length = Std.int(Math.min(data.byteLength, this.data.byteLength - byteOffset));
			if(length <= 0) return;
			if(!__ownsData) {
				// Same type, new storage
				var copy = haxe.io.Bytes.alloc(this.data.byteLength);
				copy.blit(0, this.data.buffer, this.data.byteOffset, copy.length);
				this.data = switch(type) {
					case TypedArray.Float32: new lime.utils.Float32Array(copy);
					case TypedArray.Int8: new lime.utils.Int8Array(copy);
					case TypedArray.Int16: new lime.utils.Int16Array(copy);
					case TypedArray.Int32: new lime.utils.Int32Array(copy);
					case TypedArray.Uint16: new lime.utils.UInt16Array(copy);
					case TypedArray.Uint32: new lime.utils.UInt32Array(copy);
					default: new UInt8Array(copy);
				}
				__ownsData = true;
			}
			(this.data.buffer:haxe.io.Bytes).blit(this.data.byteOffset + byteOffset, data.buffer, data.byteOffset, length);
		}
		version++;
	}

	/**
		Gets a function that reads the elements of the data

		@param normalized If integers become values from -1 to 1 (or 0 to 1 in the case of unsigned)
	**/
	public function getReader(normalized:Bool):Int->Float {
		var data:ArrayBufferView = this.data;
		inline function scale(max:Float):Float return normalized ? 1 / max : 1;
		switch(type) {
			case TypedArray.Float32:
				var a:lime.utils.Float32Array = cast data;
				return i -> a[i];
			case TypedArray.Int8:
				var a:lime.utils.Int8Array = cast data, s = scale(127);
				return i -> a[i] * s;
			case TypedArray.Int16:
				var a:lime.utils.Int16Array = cast data, s = scale(32767);
				return i -> a[i] * s;
			case TypedArray.Int32:
				var a:lime.utils.Int32Array = cast data, s = scale(2147483647);
				return i -> a[i] * s;
			case TypedArray.Uint16:
				var a:lime.utils.UInt16Array = cast data, s = scale(65535);
				return i -> a[i] * s;
			case TypedArray.Uint32:
				var a:lime.utils.UInt32Array = cast data, s = scale(4294967295.0);
				return i -> a[i] * s;
			default:
				var a:UInt8Array = cast data, s = scale(255);
				return i -> a[i] * s;
		}
	}

	public function dispose() {
		for(buffer in __meshBuffers) buffer.dispose();
		__meshBuffers.resize(0);
		hasData = false;
		data = null;
	}
}
