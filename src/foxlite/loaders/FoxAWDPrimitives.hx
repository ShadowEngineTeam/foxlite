package foxlite.loaders;

@:dox(hide) typedef AWDShape = {
	vertices:Array<Float>,
	normals:Array<Float>,
	uvs:Array<Float>,
	indices:Array<Int>
}

/**
	The shapes that AWD 2.1 files can have instead of vertices, like Away3D makes them
**/
class FoxAWDPrimitives {

	/**
		@param type 1 to 7: plane, cube, sphere, cylinder, cone, capsule and torus
		@param p The properties of the file
		@returns The shape, `null` if the type doesn't exist
	**/
	public static function build(type:Int, p:Map<Int, Dynamic>):AWDShape {
		function number(key:Int, value:Float):Float return p.get(key) ?? value;
		function int(key:Int, value:Int):Int return p.get(key) ?? value;
		function bool(key:Int, value:Bool):Bool return int(key, value ? 1 : 0) != 0;

		var shape:AWDShape = {vertices: [], normals: [], uvs: [], indices: []};
		var isUpright = true;
		switch(type) {
			case 1: {
				var w = number(101, 100) / 2, h = number(102, 100) / 2;
				face(shape, int(301, 1), int(302, 1), [w, 0, 0], [0, 0, -h], [0, 0, 0], [0, 0, 1, 1]);
				if(bool(702, false)) face(shape, int(301, 1), int(302, 1), [-w, 0, 0], [0, 0, -h], [0, 0, 0], [0, 0, 1, 1]);
				isUpright = bool(701, true);
			}
			case 2: {
				var w = number(101, 100) / 2, h = number(102, 100) / 2, d = number(103, 100) / 2;
				var sw = int(301, 1), sh = int(302, 1), sd = int(303, 1);
				// The texture can have the 6 sides in 3 columns and 2 rows
				var tile = (column:Int, row:Int) -> bool(701, true) ? [column / 3, row / 2, 1 / 3, 1 / 2] : [0.0, 0, 1, 1];
				face(shape, sw, sh, [w, 0, 0], [0, h, 0], [0, 0, d], tile(1, 1));
				face(shape, sw, sh, [-w, 0, 0], [0, h, 0], [0, 0, -d], tile(2, 0));
				face(shape, sw, sd, [w, 0, 0], [0, 0, -d], [0, h, 0], tile(1, 0));
				face(shape, sw, sd, [w, 0, 0], [0, 0, d], [0, -h, 0], tile(0, 0));
				face(shape, sd, sh, [0, 0, d], [0, h, 0], [-w, 0, 0], tile(0, 1));
				face(shape, sd, sh, [0, 0, -d], [0, h, 0], [w, 0, 0], tile(2, 1));
			}
			case 3, 6: {
				var radius = number(101, 50);
				var offset = type == 6 ? number(102, 100) / 2 : 0;
				var rows = int(302, type == 6 ? 15 : 12);
				revolve(shape, int(301, 16), [for(i in 0...rows + 1) {
					var angle = Math.PI * i / rows;
					var r = Math.sin(angle), y = Math.cos(angle);
					[r * radius, y * radius + (i <= rows >> 1 ? offset : -offset), r, y];
				}]);
				isUpright = bool(701, true);
			}
			case 4, 5: {
				var isCone = type == 5;
				var top = isCone ? 0 : number(101, 50), bottom = number(isCone ? 101 : 102, 50);
				var height = number(isCone ? 102 : 103, 100);
				var columns = int(301, 16), rows = int(302, 1);
				var length = Math.sqrt(height * height + (bottom - top) * (bottom - top));
				revolve(shape, columns, [for(i in 0...rows + 1) [top + (bottom - top) * i / rows, height / 2 - height * i / rows, height / length, (bottom - top) / length]]);
				if(!isCone && bool(701, true)) revolve(shape, columns, [[0, height / 2, 0, 1], [top, height / 2, 0, 1]]);
				if(bool(isCone ? 701 : 702, true)) revolve(shape, columns, [[bottom, -height / 2, 0, -1], [0, -height / 2, 0, -1]]);
				isUpright = bool(isCone ? 702 : 703, true);
			}
			case 7: {
				var radius = number(101, 50), tube = number(102, 50);
				var rows = int(302, 8);
				revolve(shape, int(301, 16), [for(i in 0...rows + 1) {
					var angle = Math.PI * 2 * i / rows;
					[radius + tube * Math.cos(angle), -tube * Math.sin(angle), Math.cos(angle), -Math.sin(angle)];
				}]);
				isUpright = bool(701, true);
			}
			default: return null;
		}

		if(!isUpright) for(list in [shape.vertices, shape.normals]) for(v in 0...Std.int(list.length / 3)) {
			var y = list[v * 3 + 1];
			list[v * 3 + 1] = -list[v * 3 + 2];
			list[v * 3 + 2] = y;
		}
		return shape;
	}

	// A rectangle from its center, tile is where it is in the texture: x, y, width and height
	static function face(shape:AWDShape, columns:Int, rows:Int, right:Array<Float>, up:Array<Float>, center:Array<Float>, tile:Array<Float>) {
		var normal = [right[1] * up[2] - right[2] * up[1], right[2] * up[0] - right[0] * up[2], right[0] * up[1] - right[1] * up[0]];
		var length = Math.sqrt(normal[0] * normal[0] + normal[1] * normal[1] + normal[2] * normal[2]);
		grid(shape, columns, rows, (u, v) -> {
			for(c in 0...3) {
				shape.vertices.push(center[c] + right[c] * (u * 2 - 1) + up[c] * (1 - v * 2));
				shape.normals.push(length == 0 ? 0 : normal[c] / length);
			}
			shape.uvs.push(tile[0] + tile[2] * u);
			shape.uvs.push(tile[1] + tile[3] * v);
		});
	}

	// Each point of the profile is its radius, height and normal, from top to bottom
	static function revolve(shape:AWDShape, columns:Int, profile:Array<Array<Float>>) {
		grid(shape, columns, profile.length - 1, (u, v) -> {
			var point = profile[Math.round(v * (profile.length - 1))];
			var x = Math.cos(u * Math.PI * 2), z = -Math.sin(u * Math.PI * 2);
			for(value in [point[0] * x, point[1], point[0] * z]) shape.vertices.push(value);
			for(value in [point[2] * x, point[3], point[2] * z]) shape.normals.push(value);
			shape.uvs.push(u);
			shape.uvs.push(v);
		});
	}

	static function grid(shape:AWDShape, columns:Int, rows:Int, point:(u:Float, v:Float)->Void) {
		var first = Std.int(shape.vertices.length / 3);
		for(y in 0...rows + 1) for(x in 0...columns + 1) point(x / columns, y / rows);
		for(y in 0...rows) for(x in 0...columns) {
			var a = first + y * (columns + 1) + x;
			var b = a + columns + 1;
			for(index in [a, b, b + 1, a, b + 1, a + 1]) shape.indices.push(index);
		}
	}
}
