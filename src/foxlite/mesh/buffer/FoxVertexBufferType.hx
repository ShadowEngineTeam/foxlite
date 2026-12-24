package foxlite.mesh.buffer;

abstract FoxVertexBufferType(Int) from Int to Int {
	public inline static final VERTICES = 0;
	public inline static final UVS = 1;
	public inline static final NORMALS = 2;
	public inline static final TANGENTS = 3;
	public inline static final COLORS = 4;
	public inline static final WEIGHTS = 5;
	public inline static final BONE_INDICES = 6;
	public inline static final INDICES = 7;
	public inline static final SKIN_CENTERS = 8; // For SPHERICAL_SKINNING
	public inline static final SKIN_OFFSETS = 9;

	@:from public static function fromString(bufType:String):FoxVertexBufferType {
		bufType = bufType.toLowerCase();
		return switch(bufType) {
			case "vertices": FoxVertexBufferType.VERTICES;
			case "uvs": FoxVertexBufferType.UVS;
			case "normals": FoxVertexBufferType.NORMALS;
			case "tangents": FoxVertexBufferType.TANGENTS;
			case "colors": FoxVertexBufferType.COLORS;
			case "weights": FoxVertexBufferType.WEIGHTS;
			case "bone_indices": FoxVertexBufferType.BONE_INDICES;
			case "indices": FoxVertexBufferType.INDICES;
			case "skin_centers": FoxVertexBufferType.SKIN_CENTERS;
			case "skin_offsets": FoxVertexBufferType.SKIN_OFFSETS;
			default: throw "Invalid string value";
		}
	}

	@:to public static function toString(bufType:FoxVertexBufferType):String {
		return switch(bufType) {
			case FoxVertexBufferType.VERTICES: "vertices";
			case FoxVertexBufferType.UVS: "uvs";
			case FoxVertexBufferType.NORMALS: "normals";
			case FoxVertexBufferType.TANGENTS: "tangents";
			case FoxVertexBufferType.COLORS: "colors";
			case FoxVertexBufferType.WEIGHTS: "weights";
			case FoxVertexBufferType.BONE_INDICES: "bone_indices";
			case FoxVertexBufferType.INDICES: "indices";
			case FoxVertexBufferType.SKIN_CENTERS: "skin_centers";
			case FoxVertexBufferType.SKIN_OFFSETS: "skin_offsets";
			default: throw "Invalid enum type";
		}
	}
}