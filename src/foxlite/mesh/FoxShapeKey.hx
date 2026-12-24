package foxlite.mesh;

import lime.utils.Float32Array;

/**
	A shape that a `FoxMesh` can blend to, also known as morph target or blend shape.

	It has how much each vertex moves from the original mesh, 3 values for each one (2 for the `uvs`).
**/
class FoxShapeKey {

	public var name:String;
	public var vertices:Float32Array;
	public var normals:Float32Array;
	public var tangents:Float32Array;
	public var uvs:Float32Array;

	public function new(name:String, ?vertices:Float32Array, ?normals:Float32Array, ?tangents:Float32Array, ?uvs:Float32Array) {
		this.name = name;
		this.vertices = vertices;
		this.normals = normals;
		this.tangents = tangents;
		this.uvs = uvs;
	}
}
