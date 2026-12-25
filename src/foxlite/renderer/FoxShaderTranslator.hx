package foxlite.renderer;

import StringTools;
import haxe.ds.StringMap;

/**
	A uniform of a translated shader. `registers` is how many vec4 one element takes, `struct` uniforms are split
	in one of these per field.
**/
typedef FoxShaderUniform = {
	name:String,       // The name in GLSL, "directionalLights" for all the fields of a struct
	field:String,      // The struct field, or null
	type:String,
	size:Int,
	isArray:Bool,
	register:String,   // The name bgfx knows it by
	registers:Int
}

typedef FoxShaderSampler = {name:String, type:String, register:String, slot:Int}

typedef FoxTranslatedShader = {
	vertex:String,
	fragment:String,
	varyingDef:String,
	uniforms:Array<FoxShaderUniform>,
	samplers:Array<FoxShaderSampler>,
	attributes:Array<String>
}

/**
	Translates a pair of GLSL shaders to the shader language of bgfx, which is GLSL-like but compiles to HLSL, SPIR-V, Metal or GLSL.

	Differences this takes care of:
	- Only `main()` can access attributes, varyings and `gl_*`: they are copied from/to globals
	- Uniforms are only vec4 and vec4 arrays: anything else (matrices, struct arrays...) is packed in them
	- A matrix is stored as its transpose in HLSL, this way `m[i]` and `mat4(a, b, c, d)` are columns in every language,
	and the only thing that changes is the order of a product (`fl_mul`)
	- Varyings can't be matrices nor arrays: they are split
	- Clip space and the framebuffer origin match OpenGL

	shortcut: no `switch` fallthrough checks, integer textures nor uniform blocks, add them when a shader needs them.
**/
class FoxShaderTranslator {

	/**
		The `__VERSION__` shaders see, it is the last one with `attribute`, `varying` and `gl_FragColor`
	**/
	public static inline final GLSL_VERSION = 130;

	/**
		@param homogeneousDepth Whether the depth of the clip space goes from -1 to 1 as in OpenGL, instead of 0 to 1
		@param originBottomLeft Whether the first row of a framebuffer is the bottom one as in OpenGL
		@param isLine If it's for the quads of `FoxLineBuffer`, `u_foxLine` is how much of the screen the lines take and then its size
	**/
	public static function translate(vertex:String, fragment:String, homogeneousDepth:Bool, originBottomLeft:Bool, isLine:Bool=false):FoxTranslatedShader {
		var frag = new FoxShaderStage(new FoxPreprocessor(false).process(fragment), false);
		var vert = new FoxShaderStage(new FoxPreprocessor(true).process(vertex), true);

		// Sampler slots are shared by both stages
		var samplers:Array<FoxShaderSampler> = [];
		var uniforms:Array<FoxShaderUniform> = [];
		for(stage in [frag, vert]) {
			for(s in stage.usedSamplers()) {
				if(!Lambda.exists(samplers, o -> o.name == s.name))
					samplers.push({name: s.name, type: s.type, register: 'fs_${s.name}', slot: samplers.length});
			}
			for(u in stage.usedUniforms())
				if(!Lambda.exists(uniforms, o -> o.register == u.register)) uniforms.push(u);
		}

		// Only the varyings that both stages use take an interpolator
		var varyings:Array<{name:String, type:String, expr:String, qualifier:String}> = [];
		for(v in frag.usedVaryings()) {
			if(!vert.hasVarying(v.name)) continue;
			for(part in v.parts) {
				varyings.push({name: 'v_fox${varyings.length}', type: part.type, expr: part.expr, qualifier: v.qualifier});
			}
		}

		var attributes = vert.usedAttributes();
		var def = new StringBuf();
		for(i => v in varyings) def.add('${v.qualifier}${v.type} ${v.name} : TEXCOORD$i;\n');
		for(name in attributes) for(input in FoxShaderStage.ATTRIBUTES.get(name)) def.add('${input.type} ${input.name} : ${input.semantic};\n');

		if(isLine) def.add('vec4 a_texcoord7 : TEXCOORD7;\n');

		return {
			vertex: vert.build(varyings, samplers, homogeneousDepth, originBottomLeft, isLine),
			fragment: frag.build(varyings, samplers, homogeneousDepth, originBottomLeft, isLine),
			varyingDef: def.toString(),
			uniforms: uniforms,
			samplers: samplers,
			attributes: attributes
		};
	}
}

private enum abstract FoxTokenKind(Int) {
	var IDENT = 0;
	var INT = 1;
	var FLOAT = 2;
	var PUNCT = 3;
}

private class FoxToken {
	public final text:String;
	public final kind:FoxTokenKind;
	public final hidden:Array<String>; // Macros that this token came from, they can't expand again

	public function new(text:String, kind:FoxTokenKind, ?hidden:Array<String>) {
		this.text = text;
		this.kind = kind;
		this.hidden = hidden;
	}

	static final PUNCTUATION = ["<<=", ">>=", "++", "--", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "==", "!=", "<=", ">=", "&&", "||", "^^", "<<", ">>", "##"];

	public static function read(line:String, output:Array<FoxToken>) {
		var i = 0, l = line.length;
		inline function at(p:Int):Int return p < l ? StringTools.fastCodeAt(line, p) : 0;
		inline function isDigit(c:Int):Bool return c >= '0'.code && c <= '9'.code;
		inline function isLetter(c:Int):Bool return (c >= 'a'.code && c <= 'z'.code) || (c >= 'A'.code && c <= 'Z'.code) || c == '_'.code;

		while(i < l) {
			var c = at(i), start = i;
			if(c <= ' '.code) {
				i++;
			}
			else if(isLetter(c)) {
				while(isLetter(at(i)) || isDigit(at(i))) i++;
				output.push(new FoxToken(line.substring(start, i), IDENT));
			}
			else if(isDigit(c) || (c == '.'.code && isDigit(at(i + 1)))) {
				var isFloat = false;
				if(c == '0'.code && (at(i + 1) | 32) == 'x'.code) {
					i += 2;
					while(isDigit(at(i)) || isLetter(at(i))) i++;
				}
				else {
					while(isDigit(at(i)) || at(i) == '.'.code) {
						if(at(i) == '.'.code) isFloat = true;
						i++;
					}
					if((at(i) | 32) == 'e'.code) {
						isFloat = true;
						i++;
						if(at(i) == '+'.code || at(i) == '-'.code) i++;
						while(isDigit(at(i))) i++;
					}
				}
				var text = line.substring(start, i);
				while((at(i) | 32) == 'f'.code || (at(i) | 32) == 'l'.code || (at(i) | 32) == 'u'.code) {
					if((at(i) | 32) == 'f'.code) isFloat = true;
					i++;
				}
				if(isFloat) {
					if(StringTools.startsWith(text, ".")) text = '0$text';
					if(StringTools.endsWith(text, ".")) text += "0";
					if(text.indexOf(".") == -1 && text.toLowerCase().indexOf("e") == -1) text += ".0";
					text = StringTools.replace(StringTools.replace(text, ".e", ".0e"), ".E", ".0e");
				}
				output.push(new FoxToken(text, isFloat ? FLOAT : INT));
			}
			else {
				var text = line.charAt(i);
				for(p in PUNCTUATION) if(line.substr(i, p.length) == p) {
					text = p;
					break;
				}
				i += text.length;
				output.push(new FoxToken(text, PUNCT));
			}
		}
	}
}

private typedef FoxMacro = {params:Array<String>, body:Array<FoxToken>}

/**
	The GLSL preprocessor: resolves every directive and macro of a source.
**/
private class FoxPreprocessor {

	var macros:Map<String, FoxMacro> = new StringMap();

	public function new(isVertex:Bool) {
		for(d in ['__VERSION__ ${FoxShaderTranslator.GLSL_VERSION}', 'FOXLITE_BGFX 1', isVertex ? 'VERTEX' : 'FRAGMENT']) define(d);
	}

	function define(text:String) {
		var tokens:Array<FoxToken> = [];
		var name = ~/^\w+/;
		if(!name.match(text)) return;
		var rest = name.matchedRight();
		var params:Array<String> = null;
		// It only takes arguments if there's no space before the parenthesis
		if(StringTools.startsWith(rest, "(")) {
			var end = rest.indexOf(")");
			params = [for(p in rest.substring(1, end).split(",")) if(StringTools.trim(p) != "") StringTools.trim(p)];
			rest = rest.substr(end + 1);
		}
		FoxToken.read(rest, tokens);
		macros.set(name.matched(0), {params: params, body: tokens});
	}

	static function stripComments(source:String):String {
		source = StringTools.replace(StringTools.replace(source, "\r", ""), "\\\n", " ");
		var out = new StringBuf();
		var i = 0, l = source.length;
		while(i < l) {
			var c = StringTools.fastCodeAt(source, i);
			var next = i + 1 < l ? StringTools.fastCodeAt(source, i + 1) : 0;
			if(c == '/'.code && next == '/'.code) {
				while(i < l && StringTools.fastCodeAt(source, i) != '\n'.code) i++;
			}
			else if(c == '/'.code && next == '*'.code) {
				var end = source.indexOf("*/", i + 2);
				if(end == -1) end = l;
				out.add(" ");
				for(j in i...end) if(StringTools.fastCodeAt(source, j) == '\n'.code) out.add("\n");
				i = end + 2;
			}
			else {
				out.addChar(c);
				i++;
			}
		}
		return out.toString();
	}

	public function process(source:String):Array<FoxToken> {
		var output:Array<FoxToken> = [];
		var pending:Array<FoxToken> = []; // A macro call can take many lines, so everything between directives is expanded at once
		var directive = ~/^\s*#\s*(\w+)\s*(.*)$/;
		var states:Array<{active:Bool, taken:Bool, parent:Bool}> = [];
		var active = true;

		function flush() {
			for(t in expand(pending)) output.push(t);
			pending = [];
		}

		for(line in stripComments(source).split("\n")) {
			if(!StringTools.startsWith(StringTools.ltrim(line), "#")) {
				if(active) FoxToken.read(line, pending);
				continue;
			}
			if(!directive.match(line)) continue; // A # alone is valid

			var name = directive.matched(1);
			var text = StringTools.trim(directive.matched(2));
			switch(name) {
				case "if", "ifdef", "ifndef":
					var value = active && switch(name) {
						case "ifdef": macros.exists(text);
						case "ifndef": !macros.exists(text);
						default: condition(text);
					}
					flush();
					states.push({active: value, taken: value, parent: active});
					active = value;
				case "elif", "else":
					var state = states[states.length - 1];
					if(state == null) throw '#$name without #if';
					flush();
					active = state.parent && !state.taken && (name == "else" || condition(text));
					if(active) state.taken = true;
				case "endif":
					var state = states.pop();
					if(state == null) throw "#endif without #if";
					flush();
					active = state.parent;
				case "define" if(active):
					flush();
					define(text);
				case "undef" if(active):
					flush();
					macros.remove(text);
				case "error" if(active):
					throw '#error $text';
				default: // version, extension, pragma, line
			}
		}
		flush();
		return output;
	}

	function expand(input:Array<FoxToken>):Array<FoxToken> {
		var output:Array<FoxToken> = [];
		var stack = input.copy();
		stack.reverse();

		while(stack.length > 0) {
			var token = stack.pop();
			var mac = token.kind == IDENT ? macros.get(token.text) : null;
			if(mac == null || (token.hidden != null && token.hidden.contains(token.text))) {
				output.push(token);
				continue;
			}

			var args:Array<Array<FoxToken>> = null;
			if(mac.params != null) {
				var open = stack[stack.length - 1];
				if(open == null || open.text != "(") {
					output.push(token);
					continue;
				}
				stack.pop();
				args = [[]];
				var depth = 1;
				while(true) {
					var t = stack.pop();
					if(t == null) throw 'Unterminated call to the macro ${token.text}';
					if(t.text == "(" || t.text == "[") depth++;
					else if(t.text == ")" || t.text == "]") depth--;
					if(depth == 0) break;
					if(t.text == "," && depth == 1) args.push([]);
					else args[args.length - 1].push(t);
				}
				args = args.map(expand);
			}

			var hidden = token.hidden == null ? [token.text] : token.hidden.concat([token.text]);
			var body:Array<FoxToken> = [];
			for(t in mac.body) {
				var param = mac.params == null ? -1 : mac.params.indexOf(t.text);
				if(param == -1) body.push(new FoxToken(t.text, t.kind, hidden));
				else for(a in args[param] ?? []) body.push(new FoxToken(a.text, a.kind, a.hidden == null ? hidden : a.hidden.concat(hidden)));
			}
			// Pasted tokens
			var i = 1;
			while(i < body.length - 1) {
				if(body[i].text != "##") {
					i++;
					continue;
				}
				var pasted:Array<FoxToken> = [];
				FoxToken.read(body[i - 1].text + body[i + 1].text, pasted);
				body = body.slice(0, i - 1).concat(pasted).concat(body.slice(i + 2));
			}
			body.reverse();
			for(t in body) stack.push(t);
		}
		return output;
	}

	function condition(text:String):Bool {
		text = ~/\bdefined\s*(?:\(\s*(\w+)\s*\)|(\w+))/g.map(text, e -> macros.exists(e.matched(1) ?? e.matched(2)) ? " 1 " : " 0 ");
		var tokens:Array<FoxToken> = [];
		FoxToken.read(text, tokens);
		return new FoxConstant(expand(tokens)).value() != 0;
	}
}

/**
	Calculates constant integer expressions, for `#if` and array sizes.
**/
private class FoxConstant {

	var tokens:Array<FoxToken>;
	var names:Map<String, Int>;
	var pos:Int = 0;

	static final LEVELS = [["||"], ["&&"], ["==", "!="], ["<", ">", "<=", ">="], ["+", "-"], ["*", "/", "%"]];

	public function new(tokens:Array<FoxToken>, ?names:Map<String, Int>) {
		this.tokens = tokens;
		this.names = names;
	}

	public function value():Int {
		return binary(0);
	}

	function binary(level:Int):Int {
		if(level == LEVELS.length) return unary();
		var a = binary(level + 1);
		while(pos < tokens.length && LEVELS[level].contains(tokens[pos].text)) {
			var op = tokens[pos++].text;
			var b = binary(level + 1);
			a = switch(op) {
				case "||": a != 0 || b != 0 ? 1 : 0;
				case "&&": a != 0 && b != 0 ? 1 : 0;
				case "==": a == b ? 1 : 0;
				case "!=": a != b ? 1 : 0;
				case "<": a < b ? 1 : 0;
				case ">": a > b ? 1 : 0;
				case "<=": a <= b ? 1 : 0;
				case ">=": a >= b ? 1 : 0;
				case "+": a + b;
				case "-": a - b;
				case "*": a * b;
				case "/": b == 0 ? 0 : Std.int(a / b);
				default: b == 0 ? 0 : a % b;
			}
		}
		return a;
	}

	function unary():Int {
		var token = tokens[pos++];
		if(token == null) return 0;
		return switch(token.text) {
			case "!": unary() == 0 ? 1 : 0;
			case "-": -unary();
			case "+": unary();
			case "(":
				var v = binary(0);
				pos++;
				v;
			default: token.kind == IDENT ? names?.get(token.text) ?? 0 : Std.parseInt(token.text) ?? Std.int(Std.parseFloat(token.text));
		}
	}
}

private typedef FoxExpr = {s:String, t:String, ?literal:Bool}
private typedef FoxGlobal = {kind:String, type:String, size:Int, qualifier:String, isArray:Bool}
private typedef FoxFunction = {ret:String, params:Array<String>}
private typedef FoxVaryingPart = {type:String, expr:String}

/**
	Parses a preprocessed stage and writes it again for bgfx. Types are tracked to tell apart matrix products and scalar constructors.
**/
private class FoxShaderStage {

	// What each foxlite attribute reads
	public static final ATTRIBUTES:Map<String, Array<{type:String, name:String, semantic:String}>> = [
		"foxlite_Position" => [{type: "vec4", name: "a_position", semantic: "POSITION"}],
		"foxlite_TexCoord" => [{type: "vec2", name: "a_texcoord0", semantic: "TEXCOORD0"}],
		"foxlite_Normal" => [{type: "vec3", name: "a_normal", semantic: "NORMAL"}],
		"foxlite_Tangent" => [{type: "vec4", name: "a_tangent", semantic: "TANGENT"}],
		"foxlite_Color" => [{type: "vec4", name: "a_color0", semantic: "COLOR0"}],
		"foxlite_BoneWeight" => [{type: "vec4", name: "a_weight", semantic: "BLENDWEIGHT"}],
		"foxlite_BoneIndex" => [{type: "vec4", name: "a_indices", semantic: "BLENDINDICES"}],
		"foxlite_SkinCenter" => [{type: "vec4", name: "a_texcoord5", semantic: "TEXCOORD5"}],
		"foxlite_SkinOffset" => [{type: "vec3", name: "a_texcoord6", semantic: "TEXCOORD6"}],
		"foxlite_InstanceData" => [
			{type: "vec4", name: "i_data0", semantic: "TEXCOORD31"},
			{type: "vec4", name: "i_data1", semantic: "TEXCOORD30"},
			{type: "vec4", name: "i_data2", semantic: "TEXCOORD29"},
			{type: "vec4", name: "i_data3", semantic: "TEXCOORD28"}
		]
	];

	static final TYPES = [
		"void", "float", "int", "uint", "bool",
		"vec2", "vec3", "vec4", "ivec2", "ivec3", "ivec4", "uvec2", "uvec3", "uvec4", "bvec2", "bvec3", "bvec4",
		"mat2", "mat3", "mat4", "sampler2D", "samplerCube", "sampler2DShadow"
	];
	static final PRECISIONS = ["lowp", "mediump", "highp", "invariant", "smooth", "centroid", "precise"];
	static final ASSIGNMENTS = ["=", "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>="];
	static final BINARY = [["||"], ["^^"], ["&&"], ["|"], ["^"], ["&"], ["==", "!="], ["<", ">", "<=", ">="], ["<<", ">>"], ["+", "-"], ["*", "/", "%"]];

	var isVertex:Bool;
	var tokens:Array<FoxToken>;
	var pos:Int = 0;

	var globals:Map<String, FoxGlobal> = new StringMap();
	var globalNames:Array<String> = []; // In order, so the output is always the same
	var used:Map<String, Bool> = new StringMap();
	var scopes:Array<Map<String, String>> = [];
	var structs:Map<String, Array<{name:String, type:String}>> = new StringMap();
	var functions:Map<String, Array<FoxFunction>> = new StringMap();
	var constants:Map<String, Int> = new StringMap();
	var returnType:String = "void";
	var fragmentOutputs:Int = 0;
	var usesInverse:Bool = false;

	// Only what main() reaches is written. "" is the code outside of functions
	var current:String = "";
	var uses:Map<String, Array<String>> = ["" => []];

	var structCode:StringBuf = new StringBuf();
	var code:Array<{owner:String, text:String}> = [];

	public function new(tokens:Array<FoxToken>, isVertex:Bool) {
		this.tokens = tokens;
		this.isVertex = isVertex;
		while(pos < tokens.length) topLevel();
		reach("");
		reach("main");
	}

	function reach(name:String) {
		for(n in uses.get(name) ?? []) {
			if(used.exists(n)) continue;
			used.set(n, true);
			if(StringTools.endsWith(n, "()")) reach(n.substr(0, n.length - 2));
		}
	}

	// ------------------------------- Types -------------------------------

	static function components(type:String):Int {
		return switch(type) {
			case "float", "int", "uint", "bool": 1;
			case _ if(type.indexOf("vec") != -1): Std.parseInt(type.charAt(type.length - 1));
			default: 0;
		}
	}

	static inline function isMatrix(type:String):Bool {
		return type == "mat4" || type == "mat3" || type == "mat2";
	}

	static inline function matrixSize(type:String):Int {
		return Std.parseInt(type.charAt(3));
	}

	static inline function isFloating(type:String):Bool {
		return type == "float" || type == "vec2" || type == "vec3" || type == "vec4" || isMatrix(type);
	}

	static function vectorType(base:String, size:Int):String {
		if(size == 1) return base;
		return switch(base) {
			case "int": 'ivec$size';
			case "uint": 'uvec$size';
			case "bool": 'bvec$size';
			default: 'vec$size';
		}
	}

	static function scalarType(type:String):String {
		return switch(type.charAt(0)) {
			case "i": "int";
			case "u": "uint";
			case "b": "bool";
			default: "float";
		}
	}

	static function elementType(type:String):String {
		var bracket = type.indexOf("[");
		if(bracket != -1) return type.substr(0, bracket);
		if(isMatrix(type)) return 'vec${matrixSize(type)}';
		return scalarType(type);
	}

	static function registerCount(type:String):Int {
		return isMatrix(type) ? matrixSize(type) : 1;
	}

	static function isSampler(type:String):Bool {
		return StringTools.startsWith(type, "sampler");
	}

	inline function isType(name:String):Bool {
		return TYPES.contains(name) || structs.exists(name);
	}

	// Every name of the shader takes a prefix, or else it could be a keyword or a function in another language
	static inline function rename(name:String):String {
		return "f_" + StringTools.replace(name, "__", "_u_");
	}

	function typeName(type:String):String {
		return structs.exists(type) ? rename(type) : type;
	}

	// ------------------------------- Tokens -------------------------------

	inline function peek(offset:Int = 0):String {
		return pos + offset < tokens.length ? tokens[pos + offset].text : "";
	}

	function accept(text:String):Bool {
		if(peek() != text) return false;
		pos++;
		return true;
	}

	function expect(text:String) {
		if(!accept(text)) {
			var near = [for(i in (pos > 12 ? pos - 12 : 0)...(pos + 6)) if(i < tokens.length) (i == pos ? ">>>" : "") + tokens[i].text].join(" ");
			throw 'Expected "$text" but found "${peek()}" near: $near';
		}
	}

	function identifier():String {
		if(pos >= tokens.length || tokens[pos].kind != IDENT) expect("identifier");
		return tokens[pos++].text;
	}

	function arraySize():Int {
		if(!accept("[")) return 0;
		var start = pos;
		while(peek() != "]" && pos < tokens.length) pos++;
		var size = new FoxConstant(tokens.slice(start, pos), constants).value();
		expect("]");
		return start == pos - 1 ? -1 : size;
	}

	// ------------------------------- Globals -------------------------------

	function topLevel() {
		if(accept(";")) return;
		if(peek() == "precision") {
			while(!accept(";")) pos++;
			return;
		}
		if(peek() == "struct") return structDeclaration();

		var kind = "global", qualifier = "";
		while(true) {
			switch(peek()) {
				case "layout":
					while(!accept(")")) pos++;
					continue;
				case "const": kind = "const";
				case "uniform": kind = "uniform";
				case "attribute": kind = "attribute";
				case "varying": kind = "varying";
				case "in": kind = isVertex ? "attribute" : "varying";
				case "out": kind = isVertex ? "varying" : "output";
				case "flat", "noperspective": qualifier = peek() + " ";
				case p if(PRECISIONS.contains(p)):
				default: break;
			}
			pos++;
		}

		var type = identifier();
		if(!isType(type)) throw 'Unknown type "$type"';
		var typeSize = arraySize();
		if(peek(1) == "(" && kind == "global") return functionDeclaration(type);

		do {
			var name = identifier();
			var size = arraySize();
			if(size == 0) size = typeSize;
			var init:FoxExpr = null;
			if(accept("=")) {
				if(kind == "const" && type == "int" && size == 0) {
					var end = pos;
					while(tokens[end].text != ";" && tokens[end].text != ",") end++;
					constants.set(name, new FoxConstant(tokens.slice(pos, end), constants).value());
				}
				init = initializer(type);
				if(size == -1) size = init.t.indexOf("[") == -1 ? 1 : Std.parseInt(init.t.substr(init.t.indexOf("[") + 1));
			}
			if(!globals.exists(name)) globalNames.push(name);
			globals.set(name, {kind: kind, type: type, size: size == 0 ? 1 : size, qualifier: qualifier, isArray: size != 0});
			if(kind == "output") fragmentOutputs = Std.int(Math.max(fragmentOutputs, outputIndex(name) + (size == 0 ? 1 : size)));
			if(kind == "global" || kind == "const") {
				// Direct3D takes much longer to compile arrays that could change
				var modifier = kind == "const" && size != 0 ? "FL_CONST" : "FL_GLOBAL";
				code.push({owner: name, text: '$modifier ${variable(type, name, size, init)};\n'});
			}
		} while(accept(","));
		expect(";");
	}

	function structDeclaration() {
		expect("struct");
		var name = identifier();
		var fields:Array<{name:String, type:String}> = [];
		expect("{");
		while(!accept("}")) {
			while(PRECISIONS.contains(peek())) pos++;
			var type = identifier();
			do {
				var field = identifier();
				var size = arraySize();
				fields.push({name: field, type: size == 0 ? type : '$type[$size]'});
			} while(accept(","));
			expect(";");
		}
		expect(";");
		structs.set(name, fields);
		structCode.add('struct ${rename(name)} {\n');
		for(f in fields) structCode.add('\t${declare(f.type, rename(f.name))};\n');
		structCode.add('};\n');
	}

	// "vec4[2]", "name" -> vec4 name[2]
	function declare(type:String, name:String):String {
		var bracket = type.indexOf("[");
		return bracket == -1 ? '${typeName(type)} $name' : '${typeName(type.substr(0, bracket))} $name${type.substr(bracket)}';
	}

	function variable(type:String, name:String, size:Int, init:FoxExpr):String {
		if(size == 0) return '${typeName(type)} ${rename(name)}' + (init == null ? "" : ' = ${coerce(init, type)}');
		if(init == null) return '${typeName(type)} ${rename(name)}[$size]';
		return 'ARRAY_BEGIN(${typeName(type)}, ${rename(name)}, $size) ${init.s} ARRAY_END()';
	}

	function functionDeclaration(ret:String) {
		var name = identifier();
		if(!uses.exists(name)) uses.set(name, []);
		var params:Array<String> = [];
		var text:Array<String> = [];
		var scope:Map<String, String> = new StringMap();
		expect("(");
		while(!accept(")")) {
			if(accept(",")) continue;
			var qualifier = "";
			while(["in", "out", "inout", "const"].contains(peek()) || PRECISIONS.contains(peek())) {
				if(peek() == "out" || peek() == "inout") qualifier = peek() + " ";
				pos++;
			}
			var type = identifier();
			if(type == "void") continue;
			var size = arraySize();
			var param = tokens[pos].kind == IDENT ? identifier() : 'unnamed${params.length}';
			if(size == 0) size = arraySize();
			if(size != 0) type = '$type[$size]';
			params.push(type);
			scope.set(param, type);
			text.push(qualifier + declare(type, rename(param)));
		}

		var overloads = functions.get(name);
		if(overloads == null) functions.set(name, overloads = []);
		overloads.push({ret: ret, params: params});

		var header = '${typeName(ret)} ${rename(name)}(${text.join(", ")})';
		if(accept(";")) {
			code.push({owner: '$name()', text: '$header;\n'});
			return;
		}
		returnType = ret;
		current = name;
		scopes.push(scope);
		code.push({owner: '$name()', text: '$header ${block()}\n'});
		scopes.pop();
		current = "";
	}

	// ------------------------------- Statements -------------------------------

	function block():String {
		var out = new StringBuf();
		expect("{");
		scopes.push(new StringMap());
		out.add("{\n");
		while(!accept("}")) out.add('${statement()}\n');
		out.add("}");
		scopes.pop();
		return out.toString();
	}

	function statement():String {
		switch(peek()) {
			case "{": return block();
			case ";":
				pos++;
				return ";";
			case "if":
				pos++;
				expect("(");
				var out = 'if (${expression().s}) ';
				expect(")");
				out += statement();
				if(accept("else")) out += ' else ${statement()}';
				return out;
			case "while":
				pos++;
				expect("(");
				var condition = expression().s;
				expect(")");
				return 'while ($condition) ${statement()}';
			case "do":
				pos++;
				var body = statement();
				expect("while");
				expect("(");
				var condition = expression().s;
				expect(")");
				expect(";");
				return 'do $body while ($condition);';
			case "for":
				pos++;
				expect("(");
				scopes.push(new StringMap());
				var init = peek() == ";" ? "" : simpleStatement();
				expect(";");
				var condition = peek() == ";" ? "" : expression().s;
				expect(";");
				var step = peek() == ")" ? "" : expression().s;
				expect(")");
				var out = 'for ($init; $condition; $step) ${statement()}';
				scopes.pop();
				return out;
			case "switch":
				pos++;
				expect("(");
				var value = expression().s;
				expect(")");
				return 'switch ($value) ${block()}';
			case "case":
				pos++;
				var value = ternary().s;
				expect(":");
				return 'case $value:';
			case "default":
				pos++;
				expect(":");
				return "default:";
			case "return":
				pos++;
				var out = peek() == ";" ? "return" : 'return ${coerce(expression(), returnType)}';
				expect(";");
				return '$out;';
			case "break", "continue", "discard":
				var out = identifier();
				expect(";");
				return '$out;';
			default:
				var out = simpleStatement();
				expect(";");
				return '$out;';
		}
	}

	function simpleStatement():String {
		var start = pos;
		while(peek() == "const" || PRECISIONS.contains(peek())) pos++;
		var isDeclaration = pos != start || (isType(peek()) && (tokens[pos + 1].kind == IDENT || (peek(1) == "[" && peek(2) != "]" && peek(4) != "(")));
		if(!isDeclaration) return expression().s;

		var out:Array<String> = [];
		var type = identifier();
		var typeSize = arraySize();
		do {
			var name = identifier();
			var size = arraySize();
			if(size == 0) size = typeSize;
			var init = accept("=") ? initializer(type) : null;
			if(size == -1) size = Std.parseInt(init.t.substr(init.t.indexOf("[") + 1));
			scopes[scopes.length - 1].set(name, size == 0 ? type : '$type[$size]');
			out.push(variable(type, name, size, init));
		} while(accept(","));
		return out.join("; ");
	}

	// ------------------------------- Expressions -------------------------------

	function initializer(type:String):FoxExpr {
		if(peek() != "{") return assignment();
		pos++;
		var values:Array<String> = [];
		while(!accept("}")) if(!accept(",")) values.push(coerce(initializer(type), type));
		return {s: values.join(", "), t: '$type[${values.length}]'};
	}

	function coerce(e:FoxExpr, type:String):String {
		if(e.t == type || !isFloating(type) || (e.t != "int" && e.t != "uint")) return e.s;
		if(e.literal) return '${e.s}.0';
		return 'float(${e.s})';
	}

	function expression():FoxExpr {
		var e = assignment();
		while(accept(",")) {
			var next = assignment();
			e = {s: '${e.s}, ${next.s}', t: next.t};
		}
		return e;
	}

	function assignment():FoxExpr {
		var left = ternary();
		if(!ASSIGNMENTS.contains(peek())) return left;
		var op = tokens[pos++].text;
		var right = assignment();
		if(op == "*=" && isMatrixProduct(left.t, right.t)) return {s: '${left.s} = fl_mul(${left.s}, ${right.s})', t: left.t};
		return {s: '${left.s} $op ${coerce(right, left.t)}', t: left.t};
	}

	function ternary():FoxExpr {
		var condition = binary(0);
		if(!accept("?")) return condition;
		var a = assignment();
		expect(":");
		var b = assignment();
		var type = isFloating(a.t) ? a.t : b.t;
		return {s: '(${condition.s} ? ${coerce(a, type)} : ${coerce(b, type)})', t: type};
	}

	static inline function isMatrixProduct(a:String, b:String):Bool {
		return (isMatrix(a) && components(b) != 1) || (isMatrix(b) && components(a) != 1);
	}

	function binary(level:Int):FoxExpr {
		if(level == BINARY.length) return unary();
		var a = binary(level + 1);
		while(BINARY[level].contains(peek())) {
			var op = tokens[pos++].text;
			var b = binary(level + 1);
			var type = components(b.t) > components(a.t) ? b.t : a.t;
			if(isFloating(a.t) != isFloating(b.t) && components(a.t) == components(b.t)) type = isFloating(a.t) ? a.t : b.t;

			if(op == "*" && isMatrixProduct(a.t, b.t)) {
				type = isMatrix(a.t) ? b.t : a.t;
				a = {s: 'fl_mul(${a.s}, ${b.s})', t: type};
				continue;
			}
			if(isMatrix(a.t) || isMatrix(b.t)) type = isMatrix(a.t) ? a.t : b.t;

			var isTest = false;
			switch(op) {
				case "==", "!=" if(components(type) > 1):
					a = {s: op == "==" ? 'all(equal(${a.s}, ${b.s}))' : 'any(notEqual(${a.s}, ${b.s}))', t: "bool"};
					continue;
				case "^^":
					a = {s: '((${a.s}) != (${b.s}))', t: "bool"};
					continue;
				case "==", "!=", "<", ">", "<=", ">=", "&&", "||": isTest = true;
				default:
			}
			a = {s: '${coerce(a, type)} $op ${coerce(b, type)}', t: isTest ? "bool" : type};
		}
		return a;
	}

	function unary():FoxExpr {
		switch(peek()) {
			case "-", "+", "!", "~", "++", "--":
				var op = tokens[pos++].text;
				var e = unary();
				// Avoids making a -- out of two -
				return {s: StringTools.startsWith(e.s, op.charAt(0)) ? '$op(${e.s})' : '$op${e.s}', t: e.t, literal: e.literal && op != "!"};
			default: return postfix(primary());
		}
	}

	function postfix(e:FoxExpr):FoxExpr {
		while(true) {
			switch(peek()) {
				case "[":
					pos++;
					var index = expression();
					expect("]");
					e = {s: '${e.s}[${index.s}]', t: elementType(e.t)};
				case ".":
					pos++;
					e = field(e, identifier());
				case "++", "--":
					e = {s: '${e.s}${tokens[pos++].text}', t: e.t};
				default: return e;
			}
		}
	}

	function field(e:FoxExpr, name:String):FoxExpr {
		if(name == "length" && peek() == "(") {
			pos += 2;
			return {s: e.t.substring(e.t.indexOf("[") + 1, e.t.length - 1), t: "int", literal: true};
		}
		var fields = structs.get(e.t);
		if(fields != null) {
			for(f in fields) if(f.name == name) return {s: '${e.s}.${rename(name)}', t: f.type};
			throw '"${e.t}" has no field "$name"';
		}
		if(components(e.t) == 1) return e; // GLSL can't swizzle a scalar
		var swizzle = "";
		for(i in 0...name.length) {
			var c = name.charAt(i);
			var stpq = "stpq".indexOf(c);
			swizzle += stpq == -1 ? c : "xyzw".charAt(stpq); // HLSL only has xyzw and rgba
		}
		return {s: '${e.s}.$swizzle', t: vectorType(scalarType(e.t), name.length)};
	}

	function primary():FoxExpr {
		var token = tokens[pos];
		if(token == null) throw "Unexpected end of the shader";
		if(token.kind == INT || token.kind == FLOAT) {
			pos++;
			return {s: token.text, t: token.kind == INT ? "int" : "float", literal: token.kind == INT};
		}
		if(accept("(")) {
			var e = expression();
			expect(")");
			return {s: '(${e.s})', t: e.t};
		}

		var name = identifier();
		if(name == "true" || name == "false") return {s: name, t: "bool"};

		if(isType(name)) {
			if(peek() == "[") { // Array constructor
				arraySize();
				expect("(");
				var values = arguments().map(a -> coerce(a, name));
				return {s: values.join(", "), t: '$name[${values.length}]'};
			}
			expect("(");
			return constructor(name, arguments());
		}

		if(accept("(")) return call(name, arguments());
		return variableAccess(name);
	}

	function arguments():Array<FoxExpr> {
		var args:Array<FoxExpr> = [];
		while(!accept(")")) if(!accept(",")) args.push(assignment());
		return args;
	}

	function outputIndex(name:String):Int {
		var index = 0;
		for(n in globalNames) {
			if(n == name) break;
			if(globals.get(n).kind == "output") index += globals.get(n).size;
		}
		return index;
	}

	inline function use(name:String) {
		uses.get(current).push(name);
	}

	function variableAccess(name:String):FoxExpr {
		var i = scopes.length;
		while(--i >= 0) {
			var type = scopes[i].get(name);
			if(type != null) return {s: rename(name), t: type};
		}

		switch(name) {
			case "gl_Position", "gl_FragCoord":
				use(name);
				return {s: 'fl_$name', t: "vec4"};
			case "gl_FrontFacing":
				use(name);
				return {s: 'fl_$name', t: "bool"};
			case "gl_FragColor":
				if(fragmentOutputs == 0) fragmentOutputs = 1;
				return {s: "fl_FragData[0]", t: "vec4"};
			case "gl_FragData":
				expect("[");
				var start = pos;
				while(peek() != "]") pos++;
				var index = new FoxConstant(tokens.slice(start, pos), constants).value();
				expect("]");
				if(index >= fragmentOutputs) fragmentOutputs = index + 1;
				return {s: 'fl_FragData[$index]', t: "vec4"};
			default:
		}

		var g = globals.get(name);
		if(g == null) throw 'Unknown identifier "$name"';
		use(name);
		if(isSampler(g.type)) return {s: 'fs_$name', t: g.type};
		if(g.kind == "output") {
			var index = outputIndex(name);
			if(!g.isArray) return {s: g.type == "vec4" ? 'fl_FragData[$index]' : 'fl_FragData[$index].${"xyzw".substr(0, components(g.type))}', t: g.type};
			expect("[");
			var e = expression();
			expect("]");
			return {s: 'fl_FragData[$index + ${e.s}]', t: g.type};
		}
		if(g.kind == "uniform" && g.isArray && peek() == "[") {
			pos++;
			var e = expression();
			expect("]");
			return {s: 'fl_get_$name(${e.s})', t: g.type};
		}
		return {s: rename(name), t: g.isArray ? '${g.type}[${g.size}]' : g.type};
	}

	function constructor(type:String, args:Array<FoxExpr>):FoxExpr {
		if(structs.exists(type)) {
			// HLSL has no struct constructors
			return {s: 'fl_make_$type(${[for(i => a in args) coerce(a, structs.get(type)[i].type)].join(", ")})', t: type};
		}
		if(args.length == 0) throw 'Empty constructor of "$type"';
		var first = args[0];
		var size = components(type);
		var floating = isFloating(type);

		if(args.length == 1) {
			var argSize = components(first.t);
			if(isMatrix(type)) {
				if(first.t == type) return first;
				var n = matrixSize(type);
				if(isMatrix(first.t)) return {s: 'fl_$type(${first.s})', t: type};
				if(argSize == 1) return {s: '$type(${[for(i in 0...n * n) i % (n + 1) == 0 ? coerce(first, "float") : "0.0"].join(", ")})', t: type};
			}
			else if(size > 1 && argSize == 1) {
				// HLSL needs every component
				if(floating) return {s: '${type}_splat(${first.t == "bool" ? 'float(${first.s})' : coerce(first, "float")})', t: type};
				return {s: '$type(${[for(_ in 0...size) first.s].join(", ")})', t: type};
			}
			else if(size > 0 && argSize > size) return {s: '$type((${first.s}).${"xyzw".substr(0, size)})', t: type};
		}
		return {s: '$type(${args.map(a -> floating && a.t == "int" && a.literal ? coerce(a, "float") : a.s).join(", ")})', t: type};
	}

	function call(name:String, args:Array<FoxExpr>):FoxExpr {
		var overloads = functions.get(name);
		if(overloads != null) {
			use('$name()');
			var best:FoxFunction = null;
			for(f in overloads) {
				if(f.params.length != args.length) continue;
				if(best == null) best = f;
				var exact = true;
				for(i => p in f.params) if(p != args[i].t) exact = false;
				if(exact) {
					best = f;
					break;
				}
			}
			if(best != null) return {s: '${rename(name)}(${[for(i => a in args) coerce(a, best.params[i])].join(", ")})', t: best.ret};
		}
		return builtin(name, args);
	}

	function builtin(name:String, args:Array<FoxExpr>):FoxExpr {
		if(args.length == 0) throw 'Unknown function "$name"';
		var first = args[0].t;
		if(isSampler(first)) return sample(name, args);

		// The largest argument is the type of the result in most of them
		var type = first;
		for(a in args) if(components(a.t) > components(type) || (isFloating(a.t) && !isFloating(type))) type = a.t;
		if(isFloating(type)) args = [for(a in args) {s: coerce(a, type), t: isFloating(a.t) ? a.t : "float"}];

		// The arguments must match in some of the implementations of bgfx
		inline function splat(e:FoxExpr):String {
			return components(type) > 1 && components(e.t) == 1 ? '${type}_splat(${e.s})' : e.s;
		}
		var list = args.map(a -> a.s).join(", ");

		return switch(name) {
			case "length", "distance", "dot", "determinant": {s: '$name($list)', t: "float"};
			case "any", "all": {s: '$name($list)', t: "bool"};
			case "not": {s: 'not($list)', t: type};
			case "lessThan", "lessThanEqual", "greaterThan", "greaterThanEqual", "equal", "notEqual":
				{s: '$name($list)', t: 'bvec${components(type)}'};
			case "atan": {s: args.length == 2 ? 'atan2($list)' : 'atan($list)', t: type};
			case "mix", "mod", "min", "max", "clamp", "step", "smoothstep", "pow": {s: '$name(${args.map(a -> splat(a)).join(", ")})', t: type};
			case "dFdy": {s: 'fl_dFdy($list)', t: type};
			case "fma": {s: '(${args[0].s} * ${args[1].s} + ${args[2].s})', t: type};
			case "inverse":
				usesInverse = true;
				{s: 'fl_inverse($list)', t: type};
			case "transpose", "abs", "sign", "floor", "ceil", "round", "trunc", "fract", "sqrt", "inversesqrt", "exp", "exp2", "log", "log2",
				"sin", "cos", "tan", "asin", "acos", "sinh", "cosh", "tanh", "radians", "degrees", "normalize", "reflect", "refract", "cross",
				"faceforward", "dFdx", "fwidth", "isnan", "isinf":
				{s: '$name($list)', t: type};
			default: throw 'Unknown function "$name(${args.map(a -> a.t).join(", ")})"';
		}
	}

	function sample(name:String, args:Array<FoxExpr>):FoxExpr {
		var sampler = args[0].s;
		var coord = args[1]?.s;
		var third = args.length > 2 ? coerce(args[2], "float") : null;
		var isLod = StringTools.endsWith(name, "Lod") || StringTools.endsWith(name, "LodEXT");
		var isProj = name.indexOf("Proj") != -1;

		if(name == "textureSize") return {s: 'ivec2(textureSize($sampler, 0))', t: "ivec2"};
		if(name == "texelFetch") return {s: 'texelFetch($sampler, $coord, ${args[2].s})', t: "vec4"};

		switch(args[0].t) {
			case "sampler2DShadow":
				var e = isProj ? 'shadow2DProj($sampler, $coord)' : 'shadow2D($sampler, $coord)';
				// The old functions return a vector
				return StringTools.startsWith(name, "shadow2D") ? {s: 'vec4_splat($e)', t: "vec4"} : {s: e, t: "float"};
			case "samplerCube":
				if(isLod || isVertex) return {s: 'textureCubeLod($sampler, $coord, ${isLod ? third : "0.0"})', t: "vec4"};
				return {s: third == null ? 'textureCube($sampler, $coord)' : 'textureCubeBias($sampler, $coord, $third)', t: "vec4"};
			default:
				if(isProj) return {s: 'texture2DProj($sampler, $coord)', t: "vec4"};
				if(isLod || isVertex) return {s: 'texture2DLod($sampler, $coord, ${isLod ? third : "0.0"})', t: "vec4"};
				return {s: third == null ? 'texture2D($sampler, $coord)' : 'texture2DBias($sampler, $coord, $third)', t: "vec4"};
		}
	}

	// ------------------------------- Output -------------------------------

	function usedOf(kind:String):Array<String> {
		return globalNames.filter(n -> globals.get(n).kind == kind && used.exists(n));
	}

	public function usedSamplers():Array<{name:String, type:String}> {
		return [for(n in usedOf("uniform")) if(isSampler(globals.get(n).type)) {name: n, type: globals.get(n).type}];
	}

	public function usedAttributes():Array<String> {
		return usedOf("attribute").filter(n -> ATTRIBUTES.exists(n));
	}

	public function hasVarying(name:String):Bool {
		return globals.get(name)?.kind == "varying";
	}

	public function usedVaryings():Array<{name:String, qualifier:String, parts:Array<FoxVaryingPart>}> {
		return [for(n in usedOf("varying")) {
			var g = globals.get(n);
			var parts:Array<FoxVaryingPart> = [];
			for(i in 0...g.size) {
				var element = g.isArray ? '${rename(n)}[$i]' : rename(n);
				if(isMatrix(g.type)) for(c in 0...matrixSize(g.type)) parts.push({type: elementType(g.type), expr: '$element[$c]'});
				else parts.push({type: vectorType("float", components(g.type)), expr: element});
			}
			{name: n, qualifier: g.qualifier, parts: parts};
		}];
	}

	public function usedUniforms():Array<FoxShaderUniform> {
		var list:Array<FoxShaderUniform> = [];
		for(n in usedOf("uniform")) {
			var g = globals.get(n);
			if(isSampler(g.type)) continue;
			for(f in structs.get(g.type) ?? [{name: null, type: g.type}]) list.push({
				name: n,
				field: f.name,
				type: f.type,
				size: g.size,
				isArray: g.isArray,
				register: f.name == null ? 'fl_u_$n' : 'fl_u_${n}_${f.name}',
				registers: registerCount(f.type)
			});
		}
		return list;
	}

	// Reads a value of any type from the vec4 registers of its uniform
	static function unpack(type:String, register:Int->String):String {
		if(isMatrix(type)) {
			var n = matrixSize(type);
			return '$type(${[for(i in 0...n) n == 4 ? register(i) : '${register(i)}.${"xyz".substr(0, n)}'].join(", ")})';
		}
		var r = register(0);
		var n = components(type);
		var parts = [for(i in 0...n) '$r.${"xyzw".charAt(i)}'];
		return switch(scalarType(type)) {
			case "float": n == 4 ? r : '$r.${"xyzw".substr(0, n)}';
			case "bool":
				parts = parts.map(p -> '($p != 0.0)');
				n == 1 ? parts[0] : '$type(${parts.join(", ")})';
			case base:
				parts = parts.map(p -> '$base($p)');
				n == 1 ? parts[0] : '$type(${parts.join(", ")})';
		}
	}

	public function build(varyings:Array<{name:String, type:String, expr:String, qualifier:String}>, samplers:Array<FoxShaderSampler>, homogeneousDepth:Bool, originBottomLeft:Bool, isLine:Bool):String {
		var out = new StringBuf();
		var main = new StringBuf();
		var varyingNames = varyings.map(v -> v.name);

		if(isVertex) {
			var inputs = [for(n in usedAttributes()) for(i in ATTRIBUTES.get(n)) i.name];
			if(isLine) inputs.push("a_texcoord7");
			if(inputs.length > 0) out.add('$$input ${inputs.join(", ")}\n');
			if(varyings.length > 0) out.add('$$output ${varyingNames.join(", ")}\n');
		}
		else if(varyings.length > 0) out.add('$$input ${varyingNames.join(", ")}\n');

		// For Direct3D, shaders with uniforms that aren't used compile twice, and none of the ones of bgfx are
		out.add('#if BGFX_SHADER_LANGUAGE_HLSL
#define uniform static
#endif
#include "bgfx_shader.sh"
#undef uniform
#if BGFX_SHADER_LANGUAGE_GLSL
#define FL_GLOBAL
#define FL_CONST const
#define fl_mul(_a, _b) ((_a) * (_b))
#define fl_dFdy(_x) dFdy(_x)
#else
#define FL_GLOBAL static
#define FL_CONST static const
#define fl_mul(_a, _b) mul(_b, _a)
#define fl_dFdy(_x) ddy(_x)
#endif
mat2 fl_mat2(mat3 m) { return mat2(m[0].xy, m[1].xy); }
mat2 fl_mat2(mat4 m) { return mat2(m[0].xy, m[1].xy); }
mat3 fl_mat3(mat4 m) { return mat3(m[0].xyz, m[1].xyz, m[2].xyz); }
mat3 fl_mat3(mat2 m) { return mat3(vec3(m[0], 0.0), vec3(m[1], 0.0), vec3(0.0, 0.0, 1.0)); }
mat4 fl_mat4(mat3 m) { return mat4(vec4(m[0], 0.0), vec4(m[1], 0.0), vec4(m[2], 0.0), vec4(0.0, 0.0, 0.0, 1.0)); }
mat4 fl_mat4(mat2 m) { return mat4(vec4(m[0], 0.0, 0.0), vec4(m[1], 0.0, 0.0), vec4(0.0, 0.0, 1.0, 0.0), vec4(0.0, 0.0, 0.0, 1.0)); }
');
		if(usesInverse) out.add(INVERSE);
		if(isVertex && isLine) out.add(LINE);

		for(s in usedSamplers()) {
			var slot = Lambda.find(samplers, o -> o.name == s.name).slot;
			var macroName = switch(s.type) {
				case "samplerCube": "SAMPLERCUBE";
				case "sampler2DShadow": "SAMPLER2DSHADOW";
				default: "SAMPLER2D";
			}
			out.add('$macroName(fs_${s.name}, $slot);\n');
		}

		out.add(structCode.toString());
		for(name => fields in structs) {
			out.add('${rename(name)} fl_make_$name(${[for(i => f in fields) declare(f.type, 'a$i')].join(", ")}) {\n${rename(name)} s;\n');
			for(i => f in fields) out.add('s.${rename(f.name)} = a$i;\n');
			out.add('return s;\n}\n');
		}

		for(u in usedUniforms()) {
			var count = u.size * u.registers;
			out.add(u.isArray || count > 1 ? 'uniform vec4 ${u.register}[$count];\n' : 'uniform vec4 ${u.register};\n');
		}
		for(n in usedOf("uniform")) {
			var g = globals.get(n);
			if(isSampler(g.type)) continue;
			var parts = usedUniforms().filter(u -> u.name == n);
			if(g.isArray) {
				out.add('${typeName(g.type)} fl_get_$n(int i) {\n');
				inline function read(u:FoxShaderUniform):String {
					return unpack(u.type, r -> u.registers == 1 ? '${u.register}[i]' : '${u.register}[i * ${u.registers} + $r]');
				}
				if(parts[0].field == null) out.add('return ${read(parts[0])};\n}\n');
				else {
					out.add('${rename(g.type)} s;\n');
					for(u in parts) out.add('s.${rename(u.field)} = ${read(u)};\n');
					out.add('return s;\n}\n');
				}
				continue;
			}
			out.add('FL_GLOBAL ${typeName(g.type)} ${rename(n)};\n');
			for(u in parts) {
				var target = u.field == null ? rename(n) : '${rename(n)}.${rename(u.field)}';
				main.add('$target = ${unpack(u.type, r -> u.registers == 1 ? u.register : '${u.register}[$r]')};\n');
			}
		}

		// Interpolators and attributes are globals for the shader
		for(kind in ["varying", "attribute"]) for(n in usedOf(kind)) {
			var g = globals.get(n);
			out.add('FL_GLOBAL ${typeName(g.type)} ${rename(n)}' + (g.isArray ? '[${g.size}];\n' : ';\n'));
			if(kind != "attribute") continue;
			var inputs = ATTRIBUTES.get(n);
			if(inputs == null || isMatrix(g.type) != (inputs.length > 1)) continue; // Not something a mesh has, reads zero
			if(inputs.length > 1) main.add('${rename(n)} = ${g.type}(${inputs.map(i -> i.name).join(", ")});\n');
			else {
				var size = components(g.type), given = components(inputs[0].type);
				if(size > given) main.add('${rename(n)} = ${g.type}(${inputs[0].name}${[for(i in given...size) i == 3 ? ", 1.0" : ", 0.0"].join("")});\n');
				else main.add('${rename(n)} = ${g.type}(${inputs[0].name}${size < given ? '.${"xyzw".substr(0, size)}' : ""});\n');
			}
		}
		if(used.exists("gl_Position") || isVertex) out.add('FL_GLOBAL vec4 fl_gl_Position;\n');
		if(used.exists("gl_FragCoord")) {
			out.add('FL_GLOBAL vec4 fl_gl_FragCoord;\n');
			main.add('fl_gl_FragCoord = gl_FragCoord;\n');
		}
		if(used.exists("gl_FrontFacing")) {
			out.add('FL_GLOBAL bool fl_gl_FrontFacing;\n');
			main.add('fl_gl_FrontFacing = ${isLine ? "true" : "gl_FrontFacing"};\n');
		}
		if(!isVertex) out.add('FL_GLOBAL vec4 fl_FragData[${fragmentOutputs == 0 ? 1 : fragmentOutputs}];\n');

		for(c in code) if(c.owner == "main()" || used.exists(c.owner)) out.add(c.text);

		out.add('void main() {\n');
		if(!isVertex) for(v in varyings) out.add('${v.expr} = ${v.name};\n');
		out.add(main.toString());
		out.add('f_main();\n');
		if(isVertex) {
			for(v in varyings) {
				// A varying that this stage declares but never writes
				var name = v.expr.indexOf("[") == -1 ? v.expr : v.expr.substr(0, v.expr.indexOf("["));
				var isWritten = Lambda.exists(usedOf("varying"), n -> rename(n) == name);
				out.add('${v.name} = ${isWritten ? v.expr : (v.type == "float" ? "0.0" : '${v.type}_splat(0.0)')};\n');
			}
			if(isLine && used.exists("foxlite_Position")) {
				// Runs again to know where the other end is
				var type = globals.get("foxlite_Position").type;
				out.add('vec4 position = fl_gl_Position;\n');
				out.add('${rename("foxlite_Position")} = ${type == "vec4" ? "vec4(a_texcoord7.xyz, 1.0)" : '$type(a_texcoord7.${"xyz".substr(0, components(type))})'};\n');
				out.add('f_main();\n');
				out.add('fl_gl_Position = fl_line(position, fl_gl_Position, a_texcoord7.w);\n');
			}
			if(!homogeneousDepth) out.add('fl_gl_Position.z = (fl_gl_Position.z + fl_gl_Position.w) * 0.5;\n');
			if(!originBottomLeft) out.add('fl_gl_Position.y = -fl_gl_Position.y;\n');
			out.add('gl_Position = fl_gl_Position;\n');
		}
		else for(i in 0...(fragmentOutputs == 0 ? 1 : fragmentOutputs)) out.add('gl_FragData[$i] = fl_FragData[$i];\n');
		out.add('}\n');
		return out.toString();
	}

	// An end behind the camera moves to where the line comes into view.
	// shortcut: its colors and UVs stay the same, so they stretch. Give each vertex all the attributes of the other end if that's visible.
	static final LINE = "uniform vec4 u_foxLine;
vec4 fl_line(vec4 a, vec4 b, float side) {
	float da = a.z + a.w, db = b.z + b.w;
	vec4 from = da < 0.0 && db > 0.0 ? mix(a, b, da / (da - db)) : a;
	vec4 to = db < 0.0 && da > 0.0 ? mix(b, a, db / (db - da)) : b;
	vec2 d = (to.xy / to.w - from.xy / from.w) * u_foxLine.zw;
	float size = length(d);
	vec2 normal = size > 0.0 ? vec2(-d.y, d.x) / size : vec2(0.0, 0.0);
	return vec4(from.xy + normal * u_foxLine.xy * side * from.w, from.zw);
}
";

	static final INVERSE = "mat3 fl_inverse(mat3 m) {
	vec3 r0 = cross(m[1], m[2]), r1 = cross(m[2], m[0]), r2 = cross(m[0], m[1]);
	float d = 1.0 / dot(r2, m[2]);
	return transpose(mat3(r0 * d, r1 * d, r2 * d));
}
mat4 fl_inverse(mat4 m) {
	float b00 = m[0][0] * m[1][1] - m[0][1] * m[1][0], b01 = m[0][0] * m[1][2] - m[0][2] * m[1][0];
	float b02 = m[0][0] * m[1][3] - m[0][3] * m[1][0], b03 = m[0][1] * m[1][2] - m[0][2] * m[1][1];
	float b04 = m[0][1] * m[1][3] - m[0][3] * m[1][1], b05 = m[0][2] * m[1][3] - m[0][3] * m[1][2];
	float b06 = m[2][0] * m[3][1] - m[2][1] * m[3][0], b07 = m[2][0] * m[3][2] - m[2][2] * m[3][0];
	float b08 = m[2][0] * m[3][3] - m[2][3] * m[3][0], b09 = m[2][1] * m[3][2] - m[2][2] * m[3][1];
	float b10 = m[2][1] * m[3][3] - m[2][3] * m[3][1], b11 = m[2][2] * m[3][3] - m[2][3] * m[3][2];
	float d = 1.0 / (b00 * b11 - b01 * b10 + b02 * b09 + b03 * b08 - b04 * b07 + b05 * b06);
	return mat4(
		(m[1][1] * b11 - m[1][2] * b10 + m[1][3] * b09) * d, (m[0][2] * b10 - m[0][1] * b11 - m[0][3] * b09) * d,
		(m[3][1] * b05 - m[3][2] * b04 + m[3][3] * b03) * d, (m[2][2] * b04 - m[2][1] * b05 - m[2][3] * b03) * d,
		(m[1][2] * b08 - m[1][0] * b11 - m[1][3] * b07) * d, (m[0][0] * b11 - m[0][2] * b08 + m[0][3] * b07) * d,
		(m[3][2] * b02 - m[3][0] * b05 - m[3][3] * b01) * d, (m[2][0] * b05 - m[2][2] * b02 + m[2][3] * b01) * d,
		(m[1][0] * b10 - m[1][1] * b08 + m[1][3] * b06) * d, (m[0][1] * b08 - m[0][0] * b10 - m[0][3] * b06) * d,
		(m[3][0] * b04 - m[3][1] * b02 + m[3][3] * b00) * d, (m[2][1] * b02 - m[2][0] * b04 - m[2][3] * b00) * d,
		(m[1][1] * b07 - m[1][0] * b09 - m[1][2] * b06) * d, (m[0][0] * b09 - m[0][1] * b07 + m[0][2] * b06) * d,
		(m[3][1] * b01 - m[3][0] * b03 - m[3][2] * b00) * d, (m[2][0] * b03 - m[2][1] * b01 + m[2][2] * b00) * d);
}
";
}
