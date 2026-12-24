package foxlite.mesh;

import foxlite.mesh.buffer.FoxVertexBuffer;
import foxlite.mesh.buffer.FoxVertexBufferType;
import haxe.ds.StringMap;

/**
	Removes triangles from a mesh without making new vertices, used to generate LODs.

	Edges are collapsed into one of their ends, those that change the shape the least go first.
	Reference: Garland & Heckbert, "Surface Simplification Using Quadric Error Metrics"

	Vertices in the same position are a single point here, a corner is the vertex that a triangle uses in it.
	A point with many vertices (a texture seam or a hard edge) can only move along it.
**/
class FoxMeshSimplifier {

	static inline final BORDER_WEIGHT = 10.0;
	static inline final QUADRIC = 10; // Values of a symmetric 4x4 matrix

	var points:Array<Int> = [];         // The point of each vertex
	var positions:Array<Float> = [];    // xyz of each point
	var quadrics:Array<Float> = [];     // QUADRIC values for each point, how far a position is from its surface
	var corners:Array<Int> = [];        // 3 vertices for each triangle, -1 if it was removed
	var triangles:Array<Array<Int>>;    // The triangles of each point
	var borders:Array<Bool>;            // If a point is at the end of an open surface
	var count:Int = 0;                  // Of triangles left

	/**
		@returns The indices of each LOD, there are fewer than `lods` if it can't be simplified more
	**/
	public static function simplify(buffers:Array<FoxVertexBuffer>, lods:Int, ratio:Float):Array<Array<Int>> {
		var mesh = new FoxMeshSimplifier(buffers);
		var output = [];
		for(_ in 0...lods) {
			var before = mesh.count;
			mesh.reduce(Std.int(before * ratio));
			if(mesh.count == 0 || mesh.count > before * (1 + ratio) * 0.5) break; // Not even half of what was asked
			output.push(mesh.corners.filter(v -> v != -1));
		}
		return output;
	}

	function new(buffers:Array<FoxVertexBuffer>) {
		var vertices = buffers[FoxVertexBufferType.VERTICES];
		var readers = [];
		for(i => buffer in buffers) {
			// Tangents come from the rest
			if(buffer == null || !buffer.loaded || i == FoxVertexBufferType.INDICES || i == FoxVertexBufferType.TANGENTS) continue;
			readers.push({read: buffer.getReader(false), size: buffer.components, length: buffer.data.length});
		}

		// Finds the vertices that are the same, or only in the same position
		var same = new StringMap<Int>(), places = new StringMap<Int>();
		var vertexCount = Std.int(vertices.data.length / vertices.components);
		var first = [];
		var read = vertices.getReader(false);
		for(v in 0...vertexCount) {
			var x = read(v * vertices.components), y = read(v * vertices.components + 1), z = read(v * vertices.components + 2);
			var place = '$x,$y,$z';
			var point = places.get(place);
			if(point == null) {
				point = Std.int(positions.length / 3);
				places.set(place, point);
				positions.push(x);
				positions.push(y);
				positions.push(z);
			}
			points.push(point);

			var key = new StringBuf();
			for(reader in readers) for(c in 0...reader.size) {
				var index = v * reader.size + c;
				key.add(index < reader.length ? reader.read(index) : 0);
				key.add(",");
			}
			var vertex = same.get(key.toString());
			if(vertex == null) same.set(key.toString(), vertex = v);
			first.push(vertex);
		}

		var indices = buffers[FoxVertexBufferType.INDICES];
		var index = indices.getReader(false);
		for(t in 0...Std.int(indices.data.length / 3)) {
			var a = Std.int(index(t * 3)), b = Std.int(index(t * 3 + 1)), c = Std.int(index(t * 3 + 2));
			if(a >= vertexCount || b >= vertexCount || c >= vertexCount) continue;
			if(points[a] == points[b] || points[b] == points[c] || points[c] == points[a]) continue;
			corners.push(first[a]);
			corners.push(first[b]);
			corners.push(first[c]);
			count++;
		}

		findTriangles();
		quadrics = [for(_ in 0...triangles.length * QUADRIC) 0.0];
		for(t in 0...count) {
			var n = normalOf(point(t, 0), point(t, 1), point(t, 2));
			var length = Math.sqrt(n[0] * n[0] + n[1] * n[1] + n[2] * n[2]);
			if(length == 0) continue;
			for(c in 0...3) addPlane(point(t, c), n, point(t, 0), length * 0.5);

			// Open borders get a wall, so they don't shrink
			for(c in 0...3) {
				var a = point(t, c), b = point(t, (c + 1) % 3);
				if(countShared(a, b) != 1) continue;
				var x = at(b, 0) - at(a, 0), y = at(b, 1) - at(a, 1), z = at(b, 2) - at(a, 2);
				var wall = [y * n[2] - z * n[1], z * n[0] - x * n[2], x * n[1] - y * n[0]];
				var weight = (x * x + y * y + z * z) * BORDER_WEIGHT;
				addPlane(a, wall, a, weight);
				addPlane(b, wall, a, weight);
			}
		}
	}

	function reduce(target:Int) {
		while(count > target) {
			findTriangles();
			var edges = [];
			for(t in 0...Std.int(corners.length / 3)) {
				if(corners[t * 3] == -1) continue;
				for(c in 0...3) {
					var a = point(t, c), b = point(t, (c + 1) % 3);
					edges.push({from: a, to: b, cost: getCost(a, b)});
					// The other triangle of the edge adds the opposite way
					if(borders[a] && borders[b]) edges.push({from: b, to: a, cost: getCost(b, a)});
				}
			}
			edges.sort((a, b) -> a.cost < b.cost ? -1 : (a.cost > b.cost ? 1 : 0));

			// Only the best ones, others may be better after them
			var before = count;
			var locked = [for(_ in 0...triangles.length) false];
			var best = Std.int(edges.length / 3);
			for(i => edge in edges) {
				if(count <= target || (i > best && count < before)) break;
				if(!locked[edge.from] && !locked[edge.to]) collapse(edge.from, edge.to, locked);
			}
			if(count == before) break;
		}
	}

	function collapse(from:Int, to:Int, locked:Array<Bool>) {
		var own = triangles[from];
		var shared = own.filter(t -> hasPoint(t, to));
		if(shared.length == 0 || shared.length > 2 || (borders[from] && shared.length != 1)) return;

		// Which vertex replaces each one, only known for those that share a triangle
		var old = [], replacement = [];
		for(t in shared) {
			var a = cornerAt(t, from), b = cornerAt(t, to);
			var index = old.indexOf(a);
			if(index == -1) {
				old.push(a);
				replacement.push(b);
			}
			else if(replacement[index] != b) return;
		}

		for(t in own) {
			if(shared.contains(t)) continue;
			if(!old.contains(cornerAt(t, from))) return;

			// It can't turn around, or become a line
			var a = point(t, 0), b = point(t, 1), c = point(t, 2);
			var before = normalOf(a, b, c);
			var after = normalOf(a == from ? to : a, b == from ? to : b, c == from ? to : c);
			var lengths = Math.sqrt((before[0] * before[0] + before[1] * before[1] + before[2] * before[2])
				* (after[0] * after[0] + after[1] * after[1] + after[2] * after[2]));
			if(before[0] * after[0] + before[1] * after[1] + before[2] * after[2] <= lengths * 0.2) return;
		}

		// Both ends can only have the shared triangles in common, the surface would touch itself otherwise
		var around = getAround(from);
		var common = 0;
		for(p in getAround(to)) if(around.contains(p)) common++;
		if(common != shared.length) return;

		for(t in own) {
			if(shared.contains(t)) {
				for(c in 0...3) corners[t * 3 + c] = -1;
				count--;
				continue;
			}
			for(c in 0...3) if(point(t, c) == from) {
				corners[t * 3 + c] = replacement[old.indexOf(corners[t * 3 + c])];
				break;
			}
		}
		for(i in 0...QUADRIC) quadrics[to * QUADRIC + i] += quadrics[from * QUADRIC + i];
		locked[from] = locked[to] = true;
		for(p in around) locked[p] = true;
	}

	function findTriangles() {
		triangles = [for(_ in 0...Std.int(positions.length / 3)) []];
		for(i => v in corners) if(v != -1) triangles[points[v]].push(Std.int(i / 3));

		borders = [for(_ in triangles) false];
		for(t in 0...Std.int(corners.length / 3)) {
			if(corners[t * 3] == -1) continue;
			for(c in 0...3) {
				var a = point(t, c), b = point(t, (c + 1) % 3);
				if(countShared(a, b) == 1) borders[a] = borders[b] = true;
			}
		}
	}

	function getAround(p:Int):Array<Int> {
		var around = [];
		for(t in triangles[p]) for(c in 0...3) {
			var other = point(t, c);
			if(other != p && !around.contains(other)) around.push(other);
		}
		return around;
	}

	function countShared(a:Int, b:Int):Int {
		var shared = 0;
		for(t in triangles[a]) if(hasPoint(t, b)) shared++;
		return shared;
	}

	inline function point(t:Int, c:Int):Int {
		return points[corners[t * 3 + c]];
	}

	inline function at(p:Int, axis:Int):Float {
		return positions[p * 3 + axis];
	}

	inline function hasPoint(t:Int, p:Int):Bool {
		return point(t, 0) == p || point(t, 1) == p || point(t, 2) == p;
	}

	inline function cornerAt(t:Int, p:Int):Int {
		return corners[t * 3 + (point(t, 0) == p ? 0 : (point(t, 1) == p ? 1 : 2))];
	}

	// As long as twice the area
	function normalOf(a:Int, b:Int, c:Int):Array<Float> {
		var x1 = at(b, 0) - at(a, 0), y1 = at(b, 1) - at(a, 1), z1 = at(b, 2) - at(a, 2);
		var x2 = at(c, 0) - at(a, 0), y2 = at(c, 1) - at(a, 1), z2 = at(c, 2) - at(a, 2);
		return [y1 * z2 - z1 * y2, z1 * x2 - x1 * z2, x1 * y2 - y1 * x2];
	}

	function addPlane(p:Int, normal:Array<Float>, inside:Int, weight:Float) {
		var length = Math.sqrt(normal[0] * normal[0] + normal[1] * normal[1] + normal[2] * normal[2]);
		if(length == 0) return;
		var x = normal[0] / length, y = normal[1] / length, z = normal[2] / length;
		var plane = [x, y, z, -(x * at(inside, 0) + y * at(inside, 1) + z * at(inside, 2))];
		var i = p * QUADRIC;
		for(row in 0...4) for(column in row...4) quadrics[i++] += plane[row] * plane[column] * weight;
	}

	// The error of moving a point to where the other is
	function getCost(from:Int, to:Int):Float {
		var position = [at(to, 0), at(to, 1), at(to, 2), 1];
		var a = from * QUADRIC, b = to * QUADRIC;
		var cost = 0.0;
		for(row in 0...4) for(column in row...4)
			cost += (quadrics[a++] + quadrics[b++]) * position[row] * position[column] * (row == column ? 1 : 2);
		return cost;
	}
}
