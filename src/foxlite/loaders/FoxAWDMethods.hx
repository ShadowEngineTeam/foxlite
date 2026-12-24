package foxlite.loaders;

import haxe.ds.IntMap;
import haxe.ds.StringMap;

@:dox(hide) typedef AWDMethod = {type:Int, p:Map<Int, Dynamic>}

/**
	Turns the methods of Away3D's materials into the code of a simple shader, check `FoxShader.fromCode()`.
	`FoxAWDLoader` uses it.
**/
class FoxAWDMethods {
	public var flags:Array<String> = [];
	public var params:Map<String, Dynamic> = new StringMap();

	// The ID of the block of each uniform
	public var textures:Map<String, Int> = new StringMap();
	public var cubemaps:Map<String, Int> = new StringMap();
	public var projectors:Map<String, Int> = new StringMap();

	public var outline:Map<Int, Dynamic> = null;

	var globals:String = "";
	var fragment:String = "";
	var shade:String = "";
	var finish:String = "";
	var count:Int = 0;

	// If a block exists
	var hasTexture:Int->Bool;
	var hasCubemap:Int->Bool;
	var hasProjector:Int->Bool;

	public function new(hasTexture:Int->Bool, hasCubemap:Int->Bool, hasProjector:Int->Bool) {
		this.hasTexture = hasTexture;
		this.hasCubemap = hasCubemap;
		this.hasProjector = hasProjector;
	}

	/**
		The code of the shader, `null` if it isn't needed
	**/
	public function getCode():String {
		if(fragment == "" && shade == "" && finish == "") return null;
		var code = globals;
		if(fragment != "") code += 'void fragment(inout FoxSurface s) {\n$fragment}\n';
		if(shade != "") code += 'void shade(inout FoxLight l) {\n$shade}\n';
		if(finish != "") code += 'void finish(inout vec4 color, FoxSurface s) {\nvec3 view = -normalize(viewPosition.xyz);\n$finish}\n';
		return code;
	}

	/**
		The properties of the material that ours don't have
	**/
	public function addProperties(p:Map<Int, Dynamic>) {
		var ambient:Float = p.get(15) ?? 1.0;
		var color = rgb(p.get(16) ?? 0xFFFFFF);
		if(ambient != 1 || color[0] != 1 || color[1] != 1 || color[2] != 1)
			fragment += 's.ambient *= ${uniform("vec3", "ambient", [for(c in color) c * ambient])};\n';

		if(hasTexture(p.get(17) ?? 0)) { // The lights change it for the normal one
			fragment += "s.ambient = vec3(0.0);\n";
			finish += 'color.rgb += texture2D(${texture("ambientMap", p.get(17))}, s.uv).rgb * (1.0 - clamp(s.light, 0.0, 1.0));\n';
		}
		if(hasTexture(p.get(21) ?? 0)) // Red is the strength, green the gloss
			fragment += '{ vec4 map = texture2D(${texture("specularMap", p.get(21))}, s.uv);\ns.specular *= map.r;\ns.roughness = 1.0 - (1.0 - s.roughness) * sqrt(map.g); }\n';
		count++;
	}

	/**
		@returns `false` if it's unknown or something of it is missing
	**/
	public function add(method:AWDMethod):Bool {
		var p = method.p;
		inline function number(key:Int, value:Float):Float return p.get(key) ?? value;
		inline function int(key:Int, value:Int):Int return p.get(key) ?? value;
		var first = int(1, 0);
		var needsTexture = [52, 54, 152, 404, 407].contains(method.type);
		var needsCubemap = [1, 403, 408, 410].contains(method.type);
		if(needsTexture && !hasTexture(first) || needsCubemap && !hasCubemap(first)) return false;

		switch(method.type) {
			// ------------- Ambient -------------
			case 1: fragment += 's.ambient += textureCube(${cubemap("map", first)}, viewToWorld(s.normal)).rgb;\n';

			// ------------- Diffuse -------------
			case 51: fragment += "s.color = vec4(vec3(1.0 - dot(s.color, vec4(1.0, 1.0 / 255.0, 1.0 / 65025.0, 1.0 / 16581375.0))), 1.0);\n";
			case 52: shade += 'l.diffuse = texture2DLod(${texture("map", first)}, vec2((dot(l.direction, l.normal) * 0.5 + 0.5) * l.falloff), 0.0).rgb;\n';
			case 53:
				var wrap = uniform("float", "wrap", 1 / (number(101, 5) + 1));
				shade += 'l.diffuse = vec3(clamp((dot(l.direction, l.normal) + $wrap) / ($wrap + 1.0), 0.0, 1.0) * l.falloff);\n';
			case 54:
				var map = global("vec3", "light");
				fragment += '$map = texture2D(${texture("map", first)}, s.uv).rgb;\n';
				if(int(401, 10) == 1) finish += 'color.rgb += $map * s.color.rgb;\n';
				else shade += 'l.diffuse *= $map;\n';
			case 55:
				var levels = uniform("float", "levels", Math.max(int(401, 3), 2)), smooth = uniform("float", "smoothness", Math.max(number(101, 0.1), 0.0001));
				shade += '{ vec3 level = l.diffuse * $levels, high = floor(level) / ($levels - 1.0);
l.diffuse = clamp(mix(high - 1.0 / ($levels - 1.0), high, clamp(fract(level) / $smooth, 0.0, 1.0)), 0.0, 1.0); }\n';
			case 56:
				// shortcut: everything is as thin as paper, it needs the depth from the light to know how thick it is
				var amount = uniform("float", "amount", Math.min(number(101, 0.2) * number(102, 1), 1)), color = uniform("vec3", "color", rgb(int(601, 0xFFFFFF)));
				shade += 'l.diffuse = mix(l.diffuse, $color * l.falloff, $amount * (0.5 - 0.5 * dot(l.direction, l.normal)));\n';

			// ------------- Specular -------------
			case 101:
				flags.push("NORMAL_MAP"); // For the tangents
				shade += "{ vec3 tangent = normalize(TBN[0]);
float a = dot(tangent, l.direction), b = dot(tangent, l.view);
l.specular = vec3(pow(max(sqrt(max(1.0 - a * a, 0.0)) * sqrt(max(1.0 - b * b, 0.0)) - a * b, 0.0), l.shininess) * l.falloff); }\n";
			case 102:
				shade += "{ float side = dot(l.direction, l.normal) * 2.0;
vec3 ray = (l.normal * side - l.direction) * clamp(side + 1.0, 0.0, 1.0);
l.specular = vec3(pow(clamp(dot(ray, l.view), 0.0, 1.0), l.shininess) * l.falloff); }\n";
			case 103:
				var cut = uniform("float", "cutoff", number(101, 0.5)), smooth = uniform("float", "smoothness", Math.max(number(102, 0.1), 0.0001));
				shade += 'l.specular *= clamp((l.specular - $cut) / $smooth, 0.0, 1.0);\n';
			case 104:
				var normal = int(701, 1) != 0 ? "l.normal" : "normalize(l.direction + l.view)";
				shade += 'l.specular *= ${fresnel('dot(l.view, $normal)', number(101, 5), number(102, 0.1))};\n';

			// ------------- Normals -------------
			case 152:
				flags.push("NORMAL_MAP");
				var offset = uniform("vec4", "offset", [0, 0, 0, 0]);
				fragment += 's.normal = normalize(TBN * normalize(texture2D(normalMap, s.uv + $offset.xy).xyz + texture2D(${texture("map", first)}, s.uv + $offset.zw).xyz - 1.0));\n';

			// ------------- Effects -------------
			case 401:
				var m:Array<Float> = p.get(101);
				if(m == null || m.length < 20) return false;
				var rows = [for(r in 0...4) uniform("vec4", 'row$r', m.slice(r * 5, r * 5 + 4))];
				finish += 'color = vec4(${[for(row in rows) 'dot(color, $row)'].join(", ")}) + ${uniform("vec4", "offset", [m[4], m[9], m[14], m[19]])};\n';
			case 402:
				var color = int(601, 0), offset = rgb(color);
				offset.push((color >>> 24) / 255);
				finish += 'color = color * ${uniform("vec4", "scale", [number(102, 1), number(103, 1), number(104, 1), number(101, 1)])} + ${uniform("vec4", "offset", offset)};\n';
			case 403, 410:
				var amount = uniform("float", "amount", number(101, 1));
				if(method.type == 410) amount += " * " + fresnel("dot(view, s.normal)", 5, 0);
				if(hasTexture(int(2, 0))) amount += ' * texture2D(${texture("mask", int(2, 0))}, s.uv)' + (method.type == 403 ? "" : ".r");
				finish += 'color = mix(color, textureCube(${cubemap("map", first)}, viewToWorld(reflect(-view, s.normal))), vec4($amount));\n';
			case 404: finish += 'color.rgb ${int(401, 10) == 1 ? "+" : "*"}= texture2D(${texture("map", first)}, s.uv).rgb;\n';
			case 405:
				if(!hasProjector(first)) return false;
				var matrix = global("uniform mat4", "matrix"), map = global("uniform sampler2D", "map"), id = 'method$count';
				projectors.set(id, first);
				var blended = switch(int(401, 10)) {
					case 1: "color.rgb + picture.rgb";
					case 10: "color.rgb * picture.rgb";
					default: "mix(color.rgb, picture.rgb, picture.a)";
				};
				finish += '{ vec4 place = $matrix * vec4((vec4(viewPosition.xyz, 1.0) * invView).xyz, 1.0);
vec4 picture = texture2D($map, place.xy / place.w * vec2(0.5, -0.5) + 0.5);
color.rgb = mix(color.rgb, $blended, step(0.0, place.w)); }\n';
			case 406:
				var color = uniform("vec3", "color", rgb(int(601, 0xFFFFFF)));
				finish += 'color.rgb = mix(color.rgb, $color, ${uniform("float", "strength", number(101, 0.4))} * pow(1.0 - clamp(dot(view, s.normal), 0.0, 1.0), ${uniform("float", "power", number(102, 2))}));\n';
			case 407: fragment += 's.color.a *= texture2D(${texture("map", first)}, s.uv).r;\n';
			case 408:
				var index = number(101, 0.1), map = cubemap("map", first);
				var index = uniform("vec3", "refraction", [for(c in 102...105) index + number(c, 0.01)]);
				var color = [for(c in ["r", "g", "b"]) 'textureCube($map, viewToWorld(refract(-view, s.normal, $index.$c))).$c'].join(", ");
				finish += 'color.rgb = mix(color.rgb, vec3($color), ${uniform("float", "amount", number(105, 1))});\n';
			case 409: outline = p;
			case 411:
				var min = number(101, 0);
				finish += 'color = mix(color, vec4(${uniform("vec3", "color", rgb(int(601, 0x808080)))}, 1.0), clamp((-viewPosition.z - ${uniform("float", "start", min)}) * ${uniform("float", "scale", 1 / Math.max(number(102, 1000) - min, 0.0001))}, 0.0, 1.0));\n';
			default: return false;
		}
		count++;
		return true;
	}

	function fresnel(angle:String, power:Float, reflectance:Float):String {
		return 'mix(${uniform("float", "reflectance", reflectance)}, 1.0, pow(max(1.0 - $angle, 0.0), ${uniform("float", "fresnel", power)}))';
	}

	function global(type:String, name:String):String {
		name = 'method${count}_$name';
		globals += '$type $name;\n';
		return name;
	}

	function uniform(type:String, name:String, value:Dynamic):String {
		name = global('uniform $type', name);
		params.set(name, value);
		return name;
	}

	function texture(name:String, id:Int):String {
		name = global("uniform sampler2D", name);
		textures.set(name, id);
		return name;
	}

	function cubemap(name:String, id:Int):String {
		name = global("uniform samplerCube", name);
		cubemaps.set(name, id);
		return name;
	}

	static function rgb(color:Int):Array<Float> {
		return [((color >> 16) & 0xFF) / 255, ((color >> 8) & 0xFF) / 255, (color & 0xFF) / 255];
	}
}
