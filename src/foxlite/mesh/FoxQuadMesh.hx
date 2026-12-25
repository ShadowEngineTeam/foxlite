package foxlite.mesh;

import foxlite.material.FoxMaterial;
import foxlite.mesh.FoxMesh;
import foxlite.mesh.FoxQuadFace;

/**
	Helper to create a simple quad facing an orientation. It can have more vertices, for things like cloth
**/
class FoxQuadMesh extends FoxMesh {
	public function new(width:Float, height:Float, material_:FoxMaterial=null, face:FoxQuadFace=FoxQuadFace.Z, ?usage:Int, segmentsX:Int=1, segmentsY:Int=1) {
		super();
		material = material_;
		build(width, height, face, usage, segmentsX, segmentsY);
	}

	public function build(width:Float, height:Float, face:FoxQuadFace, ?usage:Int, segmentsX:Int=1, segmentsY:Int=1) {
		var w2 = width / 2;
		var h2 = height / 2;

		var vertices:Array<Float> = switch(face) {
			case FoxQuadFace.X: [
				0, -w2,  h2,
				0,  w2,  h2,
				0,  w2, -h2,
				0, -w2, -h2
			];
			case FoxQuadFace.Y: [
				-w2, 0,  h2,
				 w2, 0,  h2,
				 w2, 0, -h2,
				-w2, 0, -h2
			];
			case FoxQuadFace.Z: [
				-w2,  h2, 0,
				 w2,  h2, 0,
				 w2, -h2, 0,
				-w2, -h2, 0
			];
			case _: [];
		}

		var normals:Array<Float> = switch(face) {
			case FoxQuadFace.X: [
				1, 0, 0,
				1, 0, 0,
				1, 0, 0,
				1, 0, 0
			];
			case FoxQuadFace.Y: [
				0, 1, 0,
				0, 1, 0,
				0, 1, 0,
				0, 1, 0
			];
			case FoxQuadFace.Z: [
				0, 0, 1,
				0, 0, 1,
				0, 0, 1,
				0, 0, 1
			];
			case _: [];
		}

		var uvtData:Array<Float> = [
			0, 0,
			1, 0,
			1, 1,
			0, 1
		];

		var indices = [
			0, 1, 2, 
			0, 2, 3
		];

		if((segmentsX > 1 || segmentsY > 1) && vertices.length > 0) {
			var corners = vertices, normal = normals.slice(0, 3), row = segmentsX + 1;
			vertices = []; normals = []; uvtData = []; indices = [];
			for(y in 0...segmentsY + 1) for(x in 0...row) {
				var u = x / segmentsX, v = y / segmentsY, i = y * row + x;
				for(c in 0...3) {
					vertices.push(corners[c] + (corners[3 + c] - corners[c]) * u + (corners[9 + c] - corners[c]) * v);
					normals.push(normal[c]);
				}
				uvtData.push(u);
				uvtData.push(v);
				if(x < segmentsX && y < segmentsY) for(k in [i, i + 1, i + 1 + row, i, i + 1 + row, i + row]) indices.push(k);
			}
		}

		if(usage != null) bufferUsage = usage;
		setArrays(vertices, uvtData, indices, material, normals, null, null, null, vertices.length > 65535 * 3);
		calculateBounds(vertices);
	}
}