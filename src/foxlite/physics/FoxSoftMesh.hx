package foxlite.physics;

#if (cpp && !macro)
import cpp.Float32;
import cpp.Pointer;
import cpp.RawPointer;
import foxlite.FoxModel;
import foxlite.mesh.FoxMesh;
import foxlite.mesh.buffer.FoxVertexBuffer;
import foxlite.mesh.buffer.FoxVertexBufferType;
import haxe.io.Bytes;
import lime.utils.Float32Array;

/**
	Replaces a mesh of a model with a copy that changes in every frame, for soft bodies
**/
@:dox(hide)
@:access(foxlite.mesh.FoxMesh)
class FoxSoftMesh {
	public final positions:Float32Array;
	public final normals:Float32Array;

	// shortcut: the shape keys of its mesh don't work while it moves, blend them in the targets if a model needs it
	final original:FoxMesh;
	final mesh:FoxMesh;
	final model:FoxModel;
	final index:Int;
	final replaced:Array<FoxVertexBuffer> = [];

	public function new(model:FoxModel, index:Int, count:Int) {
		this.model = model;
		this.index = index;
		original = model.meshes[index];
		mesh = original.copy();
		mesh.shapeKeys = [];
		mesh.bounds = null;
		positions = add(FoxVertexBufferType.VERTICES, 3, count);
		normals = add(FoxVertexBufferType.NORMALS, 3, count);
		model.setMeshAt(index, mesh);
	}

	public function add(type:Int, components:Int, count:Int, ?values:Float32Array):Float32Array {
		var buffer = new FoxVertexBuffer(count, components, true);
		values ??= new Float32Array(count * components);
		buffer.uploadFromTypedArray(values);
		mesh.__replaceBuffer(type, buffer);
		replaced.push(buffer);
		return values;
	}

	public function remove(type:Int) {
		mesh.__replaceBuffer(type, null);
	}

	public function upload() {
		mesh.buffers[FoxVertexBufferType.VERTICES].updateFromTypedArray(positions);
		mesh.buffers[FoxVertexBufferType.NORMALS].updateFromTypedArray(normals);
		mesh.calculateBounds(positions);
		model.buildMeshBoundsCache();
	}

	public static function pointer(values:Float32Array):RawPointer<Float32> {
		return cast Pointer.ofArray((values.buffer:Bytes).getData()).raw;
	}

	/**
		Gives the model its mesh back
	**/
	public function destroy() {
		if(model.meshes != null && model.meshes[index] == mesh) model.setMeshAt(index, original);
		for(buffer in replaced) buffer.dispose();
	}
}
#end
