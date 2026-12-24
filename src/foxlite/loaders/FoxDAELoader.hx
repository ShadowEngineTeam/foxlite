package foxlite.loaders;

import foxlite.loaders.FoxGLTFLoader.GLTFData;
import haxe.ds.StringMap;
import haxe.io.Path;
import lime.utils.Assets;
import openfl.geom.Matrix3D;
import openfl.geom.Vector3D;

private typedef DAESource = {names:Array<String>, values:Array<Float>, stride:Int};
private typedef DAEInput = {semantic:String, source:String, offset:Int, set:Int};
private typedef DAEPart = {symbol:String, vertices:Array<Float>, normals:Array<Float>, uvs:Array<Float>, colors:Array<Float>, indices:Array<Int>, places:Array<Int>};
private typedef DAEStep = {sid:String, type:String, values:Array<Float>};

/**
	Loads `.dae` files (COLLADA): models, skeletons, shape keys, animations and lights. They're in meters and with +Y as up.
**/
class FoxDAELoader {

	final root:Xml;
	final ids:Map<String, Xml> = new StringMap();
	final builder:FoxGLTFBuilder = new FoxGLTFBuilder();

	final sources:Map<String, DAESource> = new StringMap();
	final geometries:Map<String, Array<DAEPart>> = new StringMap();
	final materials:Map<String, Int> = new StringMap();
	final steps:Map<String, {node:Int, steps:Array<DAEStep>}> = new StringMap(); // The transforms of the nodes that have an id
	final nodes:Map<String, Int> = new StringMap(); // By id, sid and name
	final instances:Array<{node:Int, xml:Xml}> = [];
	final morphs:Map<String, {nodes:Array<Int>, weights:Array<Float>}> = new StringMap(); // By the id of their weights

	public static function load(name:String, ?extraShaderFlags:Array<String>, ?customShaderPath:String):GLTFData {
		var path = FoxLoaderUtil.filePath(name);
		if(!Assets.exists(path)) {
			FoxLog.warning('FoxDAELoader', 'Could not load "$name" (Not found.)');
			return null;
		}
		var xml:Xml = null;
		try xml = Xml.parse(Assets.getText(path)).firstElement() catch(e) FoxLog.warning('FoxDAELoader', 'Could not load "$name" ($e)');
		if(xml == null || local(xml) != "COLLADA") {
			FoxLog.warning('FoxDAELoader', '"$name" is not a COLLADA file');
			return null;
		}
		var loader = new FoxDAELoader(xml);
		loader.read();
		return loader.builder.build(name, extraShaderFlags, customShaderPath);
	}

	function new(root:Xml) {
		this.root = root;
		addIds(root);
	}

	function addIds(xml:Xml) {
		var id = xml.get("id");
		if(id != null && !ids.exists(id)) ids.set(id, xml);
		for(child in xml.elements()) addIds(child);
	}

	// ------------- XML -------------

	static function local(xml:Xml):String {
		return xml.nodeName.substr(xml.nodeName.indexOf(":") + 1);
	}

	static function children(xml:Xml, name:String):Array<Xml> {
		return xml == null ? [] : [for(child in xml.elements()) if(local(child) == name) child];
	}

	// The first one in a path like "technique_common/accessor"
	static function find(xml:Xml, path:String):Xml {
		for(name in path.split("/")) xml = children(xml, name)[0];
		return xml;
	}

	static function text(xml:Xml):String {
		return xml == null ? "" : StringTools.trim([for(child in xml) if(child.nodeType != Xml.Element && child.nodeType != Xml.Comment) child.nodeValue].join(""));
	}

	static function words(xml:Xml):Array<String> {
		var content = text(xml), output = [], start = -1;
		for(i in 0...content.length + 1) {
			if(i < content.length && StringTools.fastCodeAt(content, i) > 32) {
				if(start == -1) start = i;
			}
			else if(start != -1) {
				output.push(content.substring(start, i));
				start = -1;
			}
		}
		return output;
	}

	static function floats(xml:Xml):Array<Float> {
		return [for(word in words(xml)) Std.parseFloat(word)];
	}

	static function ints(xml:Xml):Array<Int> {
		return [for(word in words(xml)) Std.parseInt(word) ?? 0];
	}

	function resolve(url:String):Xml {
		return url == null ? null : ids.get(StringTools.urlDecode(StringTools.startsWith(url, "#") ? url.substr(1) : url));
	}

	function getSource(url:String):DAESource {
		var xml = resolve(url);
		if(xml == null) return null;
		var id = xml.get("id");
		if(!sources.exists(id)) {
			var accessor = find(xml, "technique_common/accessor"), array = resolve(accessor?.get("source"));
			if(array == null) for(child in xml.elements()) if(StringTools.endsWith(local(child), "_array")) array = child;
			if(array == null) return null;
			var stride = Std.parseInt(accessor?.get("stride") ?? "1") ?? 1, offset = Std.parseInt(accessor?.get("offset") ?? "0") ?? 0;
			var isNumber = local(array) == "float_array" || local(array) == "int_array";
			sources.set(id, {stride: stride, values: isNumber ? floats(array).slice(offset) : null, names: isNumber ? null : words(array).slice(offset)});
		}
		return sources.get(id);
	}

	static function getInputs(xml:Xml):Array<DAEInput> {
		return [for(input in children(xml, "input")) {
			semantic: input.get("semantic"), source: input.get("source"), offset: Std.parseInt(input.get("offset") ?? "0") ?? 0, set: Std.parseInt(input.get("set") ?? "0") ?? 0
		}];
	}

	// ------------- Scene -------------

	function read() {
		var scene = resolve(find(root, "scene/instance_visual_scene")?.get("url")) ?? find(root, "library_visual_scenes/visual_scene");
		var unit = Std.parseFloat(find(root, "asset/unit")?.get("meter") ?? "1");
		if(Math.isNaN(unit) || unit <= 0) unit = 1;
		var half = Math.sqrt(0.5);
		var top = builder.addNode({name: scene?.get("name") ?? "Scene", scale: [unit, unit, unit], rotation: switch(text(find(root, "asset/up_axis"))) {
			case "Z_UP": [-half, 0, 0, half];
			case "X_UP": [0, 0, half, half];
			default: [0, 0, 0, 1.];
		}});
		for(node in children(scene, "node")) readNode(node, top, 0);
		// Skeletons can be after their models
		for(instance in instances) readInstance(instance.node, instance.xml);
		readAnimations();
	}

	function readNode(xml:Xml, parent:Int, depth:Int) {
		if(xml == null || depth > 100) return; // An instance inside of itself
		var transforms:Array<DAEStep> = [for(child in xml.elements()) if(["matrix", "translate", "rotate", "scale"].contains(local(child))) {sid: child.get("sid"), type: local(child), values: floats(child)}];
		var id = xml.get("id"), name = xml.get("name") ?? id ?? xml.get("sid") ?? "Node";
		var index = builder.addNode({name: name, matrix: getMatrix(transforms)}, parent);
		if(id != null) steps.set(id, {node: index, steps: transforms});
		for(key in ['id:$id', 'sid:${xml.get("sid")}', 'name:$name']) if(!nodes.exists(key)) nodes.set(key, index);

		for(child in xml.elements()) switch(local(child)) {
			case "node": readNode(child, index, depth + 1);
			case "instance_node": readNode(resolve(child.get("url")), index, depth + 1);
			case "instance_geometry", "instance_controller": instances.push({node: index, xml: child});
			case "instance_light": readLight(resolve(child.get("url")), index);
		}
	}

	static function multiply(a:Array<Float>, b:Array<Float>):Array<Float> {
		return [for(column in 0...4) for(row in 0...4) a[row] * b[column * 4] + a[row + 4] * b[column * 4 + 1] + a[row + 8] * b[column * 4 + 2] + a[row + 12] * b[column * 4 + 3]];
	}

	// They're written by rows
	static function transpose(m:Array<Float>):Array<Float> {
		return [for(column in 0...4) for(row in 0...4) m[row * 4 + column] ?? (row == column ? 1 : 0)];
	}

	static function getMatrix(steps:Array<DAEStep>):Array<Float> {
		var output = [1., 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1];
		for(step in steps) {
			var v = step.values;
			output = multiply(output, switch(step.type) {
				case "matrix": transpose(v);
				case "translate": [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, v[0], v[1], v[2], 1];
				case "scale": [v[0], 0, 0, 0, 0, v[1], 0, 0, 0, 0, v[2], 0, 0, 0, 0, 1];
				default:
					var size = Math.sqrt(v[0] * v[0] + v[1] * v[1] + v[2] * v[2]), angle = v[3] * Math.PI / 180;
					if(size == 0) size = 1;
					var x = v[0] / size, y = v[1] / size, z = v[2] / size, s = Math.sin(angle), c = Math.cos(angle), t = 1 - c;
					[t * x * x + c, t * x * y + s * z, t * x * z - s * y, 0, t * x * y - s * z, t * y * y + c, t * y * z + s * x, 0, t * x * z + s * y, t * y * z - s * x, t * z * z + c, 0, 0, 0, 0, 1];
			});
		}
		return output;
	}

	function readLight(xml:Xml, parent:Int) {
		for(type in ["directional", "point", "spot"]) {
			var light = find(xml, 'technique_common/$type');
			if(light == null) continue;
			builder.json.extensions ??= {KHR_lights_punctual: {lights: ([]:Array<Dynamic>)}};
			var lights:Array<Dynamic> = builder.json.extensions.KHR_lights_punctual.lights;
			var angle = floats(find(light, "falloff_angle"))[0] ?? 90;
			lights.push({type: type, color: floats(find(light, "color")).slice(0, 3), outerConeAngle: angle * 0.5 * Math.PI / 180});
			builder.addNode({name: xml.get("name") ?? type, extensions: {KHR_lights_punctual: {light: lights.length - 1}}}, parent);
		}
	}

	// ------------- Models -------------

	function readInstance(node:Int, xml:Xml) {
		var geometry = resolve(xml.get("url")), skin:Xml = null, morph:Xml = null;
		while(geometry != null && local(geometry) == "controller") {
			skin ??= find(geometry, "skin");
			morph ??= find(geometry, "morph");
			var next = resolve((find(geometry, "skin") ?? find(geometry, "morph"))?.get("source"));
			geometry = next == geometry ? null : next;
		}
		if(geometry == null) return;
		var parts = getParts(geometry);
		if(parts.length == 0) return;

		var bindings:Map<String, String> = new StringMap();
		for(material in children(find(xml, "bind_material/technique_common"), "instance_material")) bindings.set(material.get("symbol"), material.get("target"));

		var weights = skin == null ? null : readWeights(skin);
		var bind = skin == null || find(skin, "bind_shape_matrix") == null ? null : transpose(floats(find(skin, "bind_shape_matrix")));
		function transform(values:Array<Float>, w:Float):Array<Float> {
			if(bind == null) return values;
			return [for(v in 0...Std.int(values.length / 3)) for(c in 0...3) values[v * 3] * bind[c] + values[v * 3 + 1] * bind[c + 4] + values[v * 3 + 2] * bind[c + 8] + bind[c + 12] * w];
		}

		// Its shapes
		var shapes:Array<{name:String, positions:Array<Float>}> = [], shapeWeights:DAESource = null, weightsURL:String = null, isRelative = morph?.get("method") == "RELATIVE";
		if(morph != null) for(input in getInputs(find(morph, "targets"))) {
			var source = getSource(input.source);
			if(input.semantic == "MORPH_TARGET" && source?.names != null) for(name in source.names) {
				var target = resolve(name), positions = getPositions(target);
				if(positions != null) shapes.push({name: target.get("name") ?? name, positions: positions.values});
			}
			if(input.semantic == "MORPH_WEIGHT") {
				shapeWeights = source;
				weightsURL = input.source;
			}
		}
		var base = getPositions(geometry);

		var primitives:Array<Dynamic> = [];
		for(part in parts) {
			var attributes:Dynamic = {POSITION: builder.addFloats(transform(part.vertices, 1), "VEC3"), NORMAL: builder.addFloats(transform(part.normals, 0), "VEC3")};
			if(part.uvs != null) attributes.TEXCOORD_0 = builder.addFloats(part.uvs, "VEC2");
			if(part.colors != null) attributes.COLOR_0 = builder.addFloats(part.colors, "VEC4");
			if(weights != null) {
				attributes.JOINTS_0 = builder.addJoints([for(v in part.places) for(i in 0...4) weights.joints[v * 4 + i] ?? 0]);
				attributes.WEIGHTS_0 = builder.addFloats([for(v in part.places) for(i in 0...4) weights.weights[v * 4 + i] ?? 0], "VEC4");
			}
			primitives.push({
				attributes: attributes, indices: builder.addIndices(part.indices), material: getMaterial(bindings.get(part.symbol) ?? part.symbol),
				// shortcut: the light stays like in the original shape, use the normals of the targets if big shapes look flat
				targets: shapes.length == 0 ? null : [for(shape in shapes) {
					POSITION: builder.addFloats(transform([for(v in part.places) for(c in 0...3) (shape.positions[v * base.stride + c] ?? 0) - (isRelative ? 0 : base.values[v * base.stride + c])], 0), "VEC3")
				}]
			});
		}
		var name = geometry.get("name") ?? geometry.get("id");
		var model:Dynamic = {name: name, mesh: builder.addMesh(name, primitives, [for(shape in shapes) shape.name])};
		if(shapes.length > 0) model.weights = [for(i in 0...shapes.length) shapeWeights?.values[i] ?? 0];
		if(weights != null) {
			var skeletons = [for(skeleton in children(xml, "skeleton")) steps.get(StringTools.replace(text(skeleton), "#", ""))?.node];
			var bones = [for(name in weights.names) findBone(name, skeletons)];
			if(!bones.contains(null)) model.skin = builder.addSkin(bones, weights.binds);
			else FoxLog.warning('FoxDAELoader', 'The bone "${weights.names[bones.indexOf(null)]}" of "$name" does not exist');
		}
		var index = builder.addNode(model, node);
		if(weightsURL != null && shapes.length > 0) {
			var id = weightsURL.substr(1);
			if(!morphs.exists(id)) morphs.set(id, {nodes: [], weights: model.weights});
			morphs.get(id).nodes.push(index);
		}
	}

	// Many skeletons can have the same names, it starts with the ones that the model says
	function findBone(name:String, skeletons:Array<Null<Int>>):Null<Int> {
		function sidInside(xml:Xml):Xml {
			if(xml == null || xml.get("sid") == name) return xml;
			for(child in children(xml, "node")) {
				var found = sidInside(child);
				if(found != null) return found;
			}
			return null;
		}
		for(skeleton in skeletons) if(skeleton != null) for(id => item in steps) if(item.node == skeleton) {
			var xml = sidInside(ids.get(id));
			if(xml != null && xml.get("id") != null && steps.exists(xml.get("id"))) return steps.get(xml.get("id")).node;
		}
		return nodes.get('sid:$name') ?? nodes.get('id:$name') ?? nodes.get('name:$name');
	}

	function readWeights(skin:Xml):{joints:Array<Int>, weights:Array<Float>, names:Array<String>, binds:Array<Float>} {
		var names:Array<String> = [], binds:Array<Float> = [];
		for(input in getInputs(find(skin, "joints"))) {
			var source = getSource(input.source);
			if(input.semantic == "JOINT") names = source?.names ?? [];
			else if(input.semantic == "INV_BIND_MATRIX" && source != null) for(i in 0...Std.int(source.values.length / 16)) binds = binds.concat(transpose(source.values.slice(i * 16, i * 16 + 16)));
		}
		var data = find(skin, "vertex_weights"), inputs = getInputs(data), counts = ints(find(data, "vcount")), values = ints(find(data, "v"));
		var jointOffset = Lambda.find(inputs, i -> i.semantic == "JOINT")?.offset ?? 0, weightInput = Lambda.find(inputs, i -> i.semantic == "WEIGHT");
		var amounts = getSource(weightInput?.source)?.values ?? [], stride = 1;
		for(input in inputs) stride = Std.int(Math.max(stride, input.offset + 1));

		var joints:Array<Int> = [], weights:Array<Float> = [], position = 0;
		for(count in counts) {
			var all = [for(i in 0...count) {joint: values[(position + i) * stride + jointOffset] ?? 0, weight: amounts[values[(position + i) * stride + (weightInput?.offset ?? 1)]] ?? 0.}];
			position += count;
			all = all.filter(a -> a.joint >= 0 && a.weight > 0);
			all.sort((a, b) -> a.weight > b.weight ? -1 : a.weight < b.weight ? 1 : 0);
			all = all.slice(0, 4);
			var total = 0.;
			for(a in all) total += a.weight;
			for(i in 0...4) {
				joints.push(all[i]?.joint ?? 0);
				weights.push(i < all.length ? all[i].weight / total : 0);
			}
		}
		return {joints: joints, weights: weights, names: names, binds: binds};
	}

	function getPositions(geometry:Xml):DAESource {
		var input = Lambda.find(getInputs(find(geometry, "mesh/vertices")), i -> i.semantic == "POSITION");
		return getSource(input?.source);
	}

	function getParts(geometry:Xml):Array<DAEPart> {
		var id = geometry.get("id");
		if(geometries.exists(id)) return geometries.get(id);
		var parts:Array<DAEPart> = [], mesh = find(geometry, "mesh");
		var shared = getInputs(find(mesh, "vertices"));
		if(mesh != null) for(xml in mesh.elements()) {
			var type = local(xml);
			if(!["triangles", "polylist", "polygons", "tristrips", "trifans"].contains(type)) continue;
			var inputs:Array<DAEInput> = [], stride = 1;
			for(input in getInputs(xml)) {
				stride = Std.int(Math.max(stride, input.offset + 1));
				if(input.semantic == "VERTEX") for(other in shared) inputs.push({semantic: other.semantic, source: other.source, offset: input.offset, set: 0});
				else inputs.push(input);
			}
			inputs.sort((a, b) -> a.set - b.set);
			function pick(semantic:String) {
				var input = Lambda.find(inputs, i -> i.semantic == semantic), source = getSource(input?.source);
				return source?.values == null ? null : {values: source.values, stride: source.stride, offset: input.offset};
			}
			var position = pick("POSITION"), normal = pick("NORMAL"), uv = pick("TEXCOORD"), color = pick("COLOR");
			if(position == null) continue;

			var part:DAEPart = {symbol: xml.get("material"), vertices: [], normals: [], uvs: uv == null ? null : [], colors: color == null ? null : [], indices: [], places: []};
			var added:Map<String, Int> = new StringMap(), faceCount = 0;
			function add(corners:Array<Int>, start:Int, order:Array<Int>) {
				var face:Array<Float> = null;
				if(normal == null) { // The face is flat if there's nothing else
					var p = [for(i in order.slice(0, 3)) for(c in 0...3) position.values[corners[(start + i) * stride + position.offset] * position.stride + c]];
					var ux = p[3] - p[0], uy = p[4] - p[1], uz = p[5] - p[2], vx = p[6] - p[0], vy = p[7] - p[1], vz = p[8] - p[2];
					face = [uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx];
					var size = Math.sqrt(face[0] * face[0] + face[1] * face[1] + face[2] * face[2]);
					if(size > 0) face = [for(v in face) v / size];
				}
				faceCount++;
				for(i in order) {
					var place = (start + i) * stride;
					var key = [for(s in 0...stride) corners[place + s]].join(",") + (normal == null ? '|$faceCount' : "");
					var index = added.get(key);
					if(index == null) {
						index = part.places.push(corners[place + position.offset]) - 1;
						added.set(key, index);
						for(c in 0...3) {
							part.vertices.push(position.values[corners[place + position.offset] * position.stride + c] ?? 0);
							part.normals.push(normal == null ? face[c] : normal.values[corners[place + normal.offset] * normal.stride + c] ?? 0);
						}
						if(uv != null) {
							var at = corners[place + uv.offset] * uv.stride;
							part.uvs.push(uv.values[at] ?? 0);
							part.uvs.push(1 - (uv.values[at + 1] ?? 0));
						}
						if(color != null) for(c in 0...4) part.colors.push(c < color.stride ? color.values[corners[place + color.offset] * color.stride + c] ?? 1 : 1);
					}
					part.indices.push(index);
				}
			}
			function addPolygon(corners:Array<Int>, start:Int, count:Int) {
				if(count < 3) return;
				var order = count == 3 ? [0, 1, 2] : FoxGLTFBuilder.triangulate([for(i in 0...count) for(c in 0...3) position.values[corners[(start + i) * stride + position.offset] * position.stride + c]]);
				for(t in 0...Std.int(order.length / 3)) add(corners, start, order.slice(t * 3, t * 3 + 3));
			}

			var lists = children(xml, "p");
			// shortcut: the holes of polygons are filled, join them with the outside if a model needs them
			for(hole in children(xml, "ph")) lists = lists.concat(children(hole, "p"));
			for(p in lists) {
				var corners = ints(p), count = Std.int(corners.length / stride);
				switch(type) {
					case "triangles": for(t in 0...Std.int(count / 3)) add(corners, t * 3, [0, 1, 2]);
					case "polylist":
						var start = 0;
						for(size in ints(find(xml, "vcount"))) {
							if(start + size > count) break;
							addPolygon(corners, start, size);
							start += size;
						}
					case "polygons": addPolygon(corners, 0, count);
					case "tristrips": for(t in 0...count - 2) add(corners, t, t % 2 == 0 ? [0, 1, 2] : [1, 0, 2]);
					default: for(t in 1...count - 1) add(corners, 0, [0, t, t + 1]);
				}
			}
			if(part.indices.length > 0) parts.push(part);
		}
		geometries.set(id, parts);
		return parts;
	}

	// ------------- Materials -------------

	function getMaterial(url:String):Int {
		var key = url ?? "";
		if(materials.exists(key)) return materials.get(key);
		var xml = resolve(url), effect = resolve(find(xml, "instance_effect")?.get("url")), profile = find(effect, "profile_COMMON"), technique = find(profile, "technique");
		var values:Xml = null;
		if(technique != null) for(type in ["phong", "blinn", "lambert", "constant"]) values ??= find(technique, type);

		function getTexture(texture:Xml):Dynamic {
			var image = findImage(texture?.get("texture"), profile, effect);
			var file = image == null ? null : text(find(image, "init_from/ref") ?? find(image, "init_from"));
			if(file == null || file == "") return null;
			return builder.addTexture(StringTools.replace(StringTools.urlDecode(file), "file://", ""));
		}
		function getColor(name:String):Array<Float> {
			var color = find(values, '$name/color');
			return color == null ? null : floats(color);
		}

		var texture = getTexture(find(values, "diffuse/texture")) ?? getTexture(find(values, "emission/texture"));
		var color = texture != null ? [1., 1., 1.] : (getColor("diffuse") ?? getColor("emission") ?? [1., 1., 1.]).slice(0, 3);

		// How opaque it is
		var alpha = 1., transparent = find(values, "transparent"), amount = floats(find(values, "transparency/float"))[0] ?? 1;
		var transparentColor = getColor("transparent");
		if(transparentColor != null) {
			var mode = transparent.get("opaque") ?? "A_ONE";
			var level = StringTools.startsWith(mode, "A") ? transparentColor[3] ?? 1 : transparentColor[0] * 0.2126 + transparentColor[1] * 0.7152 + transparentColor[2] * 0.0722;
			alpha = StringTools.endsWith(mode, "ZERO") ? 1 - level * amount : level * amount;
		}
		else if(transparent == null) alpha = amount;
		// Some programs write it the other way, nobody wants something invisible
		if(alpha <= 0) alpha = 1;

		var material:Dynamic = builder.addMaterial(xml?.get("name") ?? xml?.get("id") ?? "Material", color.concat([alpha]), texture);
		if(find(transparent, "texture") != null && alpha == 1) material.alphaMode = "MASK";
		var emission = getColor("emission");
		if(emission != null && find(values, "diffuse") != null) material.emissiveFactor = emission.slice(0, 3);
		if(values != null && local(values) == "constant") material.extensions = ({KHR_materials_unlit: {}}:Dynamic);
		var shininess:Null<Float> = floats(find(values, "shininess/float"))[0];
		if(shininess != null && getColor("specular") != null) {
			material.pbrMetallicRoughness.roughnessFactor = 1 - Math.sqrt(Math.min(shininess <= 1 ? shininess * 128 : shininess, 256) / 256);
			material.extensions ??= ({}:Dynamic);
			material.extensions.KHR_materials_specular = {specularColorFactor: getColor("specular").slice(0, 3)};
		}
		for(extra in children(technique, "extra")) {
			var bump = getTexture(find(extra, "technique/bump/texture"));
			if(bump != null) material.normalTexture = bump;
		}
		for(place in [effect, profile, technique]) for(extra in children(place, "extra")) if(text(find(extra, "technique/double_sided")) == "1") material.doubleSided = true;
		materials.set(key, (builder.json.materials:Array<Dynamic>).length - 1);
		return materials.get(key);
	}

	function findImage(name:String, profile:Xml, effect:Xml):Xml {
		for(_ in 0...4) {
			if(name == null) return null;
			var param = Lambda.find(children(profile, "newparam").concat(children(effect, "newparam")), p -> p.get("sid") == name);
			if(param == null) break;
			var image = find(param, "sampler2D/instance_image");
			name = image != null ? image.get("url") : text(find(param, "sampler2D/source") ?? find(param, "surface/init_from"));
		}
		var image = resolve(name);
		return image != null && local(image) == "image" ? image : null;
	}

	// ------------- Animations -------------

	function readAnimations() {
		var channels:Map<String, Array<{part:String, times:Array<Float>, values:Array<Float>, stride:Int, isStep:Bool}>> = new StringMap();
		function collect(xml:Xml) {
			for(child in xml.elements()) {
				if(local(child) == "animation") collect(child);
				if(local(child) != "channel") continue;
				var inputs = getInputs(resolve(child.get("source")));
				inline function pick(semantic:String) return getSource(Lambda.find(inputs, i -> i.semantic == semantic)?.source);
				var times = pick("INPUT"), values = pick("OUTPUT"), modes = pick("INTERPOLATION"), target = child.get("target") ?? "";
				if(times?.values == null || values?.values == null || times.values.length == 0) continue;
				var end = target.indexOf("/");
				if(end == -1) end = target.indexOf("(");
				if(end == -1) continue;
				var id = target.substr(0, end);
				if(!channels.exists(id)) channels.set(id, []);
				channels.get(id).push({part: target.substr(end), times: times.values, values: values.values, stride: Std.int(values.values.length / times.values.length), isStep: modes?.names != null && modes.names[0] == "STEP"});
			}
		}
		for(library in children(root, "library_animations")) collect(library);

		// shortcut: curves are lines between their keys, use their tangents if an animation with few keys looks wrong
		function sample(channel:{times:Array<Float>, values:Array<Float>, stride:Int, isStep:Bool}, time:Float, component:Int):Float {
			var times = channel.times, k = 0;
			while(k < times.length - 1 && times[k + 1] <= time) k++;
			var value = channel.values[k * channel.stride + component];
			if(k == times.length - 1 || time <= times[k] || channel.isStep) return value;
			return value + (channel.values[(k + 1) * channel.stride + component] - value) * (time - times[k]) / (times[k + 1] - times[k]);
		}

		for(id => list in channels) {
			var times:Array<Float> = [];
			for(channel in list) times = times.concat(channel.times);
			times.sort((a, b) -> a < b ? -1 : a > b ? 1 : 0);
			times = [for(i => t in times) if(i == 0 || t - times[i - 1] > 0.00001) t];

			var morph = morphs.get(id);
			if(morph != null) {
				var values = [for(t in times) for(i => weight in morph.weights) {
					var channel = Lambda.find(list, c -> c.part == '($i)');
					channel == null ? weight : sample(channel, t, 0);
				}];
				for(node in morph.nodes) builder.addTrack("Animation", node, "weights", times, values);
			}

			var target = steps.get(id);
			if(target == null) continue;
			var translations:Array<Float> = [], rotations:Array<Float> = [], scales:Array<Float> = [], last:Vector3D = null, isUsed = false;
			var original = target.steps.map(s -> s.values);
			for(t in times) {
				for(i => step in target.steps) step.values = original[i].copy();
				for(channel in list) {
					// /sid, /sid.X, /sid(1) or /sid(1)(2)
					var part = new EReg("^/([^.(]+)(?:\\.(\\w+))?(?:\\((\\d+)\\))?(?:\\((\\d+)\\))?$", "");
					if(!part.match(channel.part)) continue;
					var step = Lambda.find(target.steps, s -> s.sid == part.matched(1));
					if(step == null) continue;
					isUsed = true;
					var first = switch(part.matched(2)) {
						case "X": 0;
						case "Y": 1;
						case "Z": 2;
						case "ANGLE": 3;
						default:
							var a = part.matched(3), b = part.matched(4);
							a == null ? 0 : b == null ? Std.parseInt(a) : Std.parseInt(b) * 4 + Std.parseInt(a);
					}
					for(c in 0...channel.stride) step.values[first + c] = sample(channel, t, c);
				}
				var matrix = new Matrix3D(), data = getMatrix(target.steps);
				for(i in 0...16) matrix.rawData[i] = data[i];
				var parts = matrix.decompose(cast 2), rotation = parts[1];
				// The shortest way from the last one
				if(last != null && last.x * rotation.x + last.y * rotation.y + last.z * rotation.z + last.w * rotation.w < 0) {
					rotation.setTo(-rotation.x, -rotation.y, -rotation.z);
					rotation.w = -rotation.w;
				}
				last = rotation;
				for(v in [parts[0].x, parts[0].y, parts[0].z]) translations.push(v);
				for(v in [rotation.x, rotation.y, rotation.z, rotation.w]) rotations.push(v);
				for(v in [parts[2].x, parts[2].y, parts[2].z]) scales.push(v);
			}
			for(i => step in target.steps) step.values = original[i];
			if(!isUsed) continue;
			builder.addTrack("Animation", target.node, "translation", times, translations);
			builder.addTrack("Animation", target.node, "rotation", times, rotations);
			builder.addTrack("Animation", target.node, "scale", times, scales);
		}
	}
}
