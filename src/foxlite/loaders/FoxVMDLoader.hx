package foxlite.loaders;

import foxlite.animation.FoxAnimation;
import foxlite.animation.FoxAnimationTrack;
import foxlite.animation.FoxEaseType;
import foxlite.animation.FoxLerp;
import foxlite.animation.FoxTrackType;
import foxlite.mmd.FoxMMD;
import haxe.ds.StringMap;
import haxe.io.Bytes;
import haxe.io.Path;
import lime.utils.Assets;
import openfl.geom.Vector3D;

private typedef VMDKey = {
	time:Float,
	values:Array<Float>,
	curves:Array<Array<Float>> // x1, y1, x2 and y2 of how it gets here from the one before
}

/**
	Loads the `.vmd` motions of MikuMikuDance, use `FoxMMD.addMotion()` for the ones of models.
**/
class FoxVMDLoader {

	static inline final SCALE = 0.08; // The meters of a unit
	static inline final RATE = 30;

	final bytes:Bytes;
	var position = 0;

	function new(bytes:Bytes) {
		this.bytes = bytes;
	}

	/**
		@param mmd The model that uses it, its bones have to be in their original pose
		@param animation The name of the animation, the one of the file without its extension if it isn't set
	**/
	public static function load(name:String, mmd:FoxMMD, ?animation:String):FoxAnimation {
		var output = new FoxAnimation(animation ?? Path.withoutDirectory(Path.withoutExtension(name)));
		return read(name, loader -> loader.readModel(output, mmd)) ? output : null;
	}

	/**
		Loads the motion of a camera. It has the tracks `camera:position`, `camera:rotation` and `camera:fov`:

		```haxe
		var player = new FoxAnimationPlayer(FoxVMDLoader.loadCamera("motions/camera.vmd"));
		for(property in ["position", "rotation", "fov"]) player.link('camera:$property', camera, property);
		camera.animation = player;
		player.play("camera");
		```
	**/
	public static function loadCamera(name:String, ?animation:String):FoxAnimation {
		var output = new FoxAnimation(animation ?? Path.withoutDirectory(Path.withoutExtension(name)));
		return read(name, loader -> loader.readCamera(output)) ? output : null;
	}

	static function read(name:String, load:FoxVMDLoader->Void):Bool {
		var path = FoxLoaderUtil.filePath(name);
		var bytes:Bytes = Assets.exists(path) ? Assets.getBytes(path) : null;
		if(bytes == null || bytes.length < 50) {
			FoxLog.warning('FoxVMDLoader', 'Could not load "$name" (${bytes == null ? "Not found" : "Load error"}.)');
			return false;
		}
		var header = FoxShiftJIS.read(bytes, 0, 30);
		if(!StringTools.startsWith(header, "Vocaloid Motion Data")) {
			FoxLog.warning('FoxVMDLoader', '"$name" is not a VMD file');
			return false;
		}
		var loader = new FoxVMDLoader(bytes);
		loader.position = header == "Vocaloid Motion Data file" ? 40 : 50; // After the name of the model
		try load(loader) catch(e) {
			FoxLog.warning('FoxVMDLoader', 'Could not load "$name", it is broken or incomplete ($e)');
			return false;
		}
		return true;
	}

	inline function readInt():Int {
		position += 4;
		return bytes.getInt32(position - 4);
	}

	inline function readFloat():Float {
		position += 4;
		return bytes.getFloat(position - 4);
	}

	// Many files end before the last ones
	function readCount(size:Int):Int {
		if(position + 4 > bytes.length) return 0;
		var count = readInt();
		if(count < 0 || count > (bytes.length - position) / size) throw "Unexpected end";
		return count;
	}

	function skip(size:Int) {
		var count = readCount(size);
		position += count * size;
	}

	// The names of the bones, without the ones that aren't in the model
	static function findName(name:String, length:Int, names:Iterator<String>):String {
		// They only have 15 bytes
		var output:String = null;
		for(other in names) {
			if(other == name) return other;
			if(length == 15 && output == null && StringTools.startsWith(other, name)) output = other;
		}
		return output;
	}

	function readName():{name:String, length:Int} {
		var length = 0;
		while(length < 15 && bytes.get(position + length) != 0) length++;
		var name = FoxShiftJIS.read(bytes, position, 15);
		position += 15;
		return {name: name, length: length};
	}

	function readModel(output:FoxAnimation, mmd:FoxMMD) {
		// ------------- Bones -------------
		var keys:Map<String, Array<VMDKey>> = new StringMap(), found:Map<String, String> = new StringMap();
		var rests:Map<String, Array<Float>> = new StringMap();
		for(bone in @:privateAccess mmd.data.bones) rests.set(bone.name, bone.offset);
		for(_ in 0...readCount(111)) {
			var name = readName();
			if(!found.exists(name.name)) found.set(name.name, findName(name.name, name.length, rests.keys()));
			var bone = found.get(name.name), time = readInt() / RATE;
			var values = [for(_ in 0...7) readFloat()], curves = position;
			position += 64;
			if(bone == null) continue;
			// Z and the rotation are read from the second copy, the first one can have if the physics are enabled there
			var starts = [curves, curves + 1, curves + 17, curves + 18];
			if(!keys.exists(bone)) keys.set(bone, []);
			keys.get(bone).push({
				time: time, values: [values[0] * SCALE, values[1] * SCALE, -values[2] * SCALE, -values[3], -values[4], values[5], values[6]],
				curves: [for(c in 0...4) [bytes.get(starts[c]), bytes.get(curves + 4 + c), bytes.get(curves + 8 + c), bytes.get(curves + 12 + c)]]
			});
		}
		for(bone => list in keys) {
			sort(list);
			var rest = rests.get(bone);
			for(key in list) {
				for(c in 0...3) key.values[c] += rest[c];
				var size = Math.sqrt(key.values[3] * key.values[3] + key.values[4] * key.values[4] + key.values[5] * key.values[5] + key.values[6] * key.values[6]);
				if(size == 0) key.values[6] = size = 1;
				for(c in 3...7) key.values[c] /= size;
			}
			addTrack(output, '$bone:position', FoxTrackType.VECTOR3D, list, [0, 1, 2], [0, 1, 2], 0.0002);
			addTrack(output, '$bone:quaternion', FoxTrackType.QUATERNION, list, [3, 4, 5, 6], [3, 3, 3, 3], 0.001);
		}

		// ------------- Morphs -------------
		var morphKeys:Map<String, Array<VMDKey>> = new StringMap();
		found.clear();
		for(_ in 0...readCount(23)) {
			var name = readName(), time = readInt() / RATE, weight = readFloat();
			if(!found.exists(name.name)) found.set(name.name, findName(name.name, name.length, mmd.morphs.keys()));
			var morph = found.get(name.name);
			if(morph == null) continue;
			if(!morphKeys.exists(morph)) morphKeys.set(morph, []);
			morphKeys.get(morph).push({time: time, values: [weight], curves: null});
		}
		for(morph => list in morphKeys) {
			sort(list);
			var track:FoxAnimationTrack<Float> = output.addTrack('morph:$morph', FoxTrackType.FLOAT);
			for(key in list) track.addFrame(key.time, key.values[0]);
			extend(output, list);
		}

		skip(61); // Camera
		skip(28); // Light
		skip(9); // Shadows

		// ------------- Inverse kinematics -------------
		var tracks:Map<String, FoxAnimationTrack<Bool>> = new StringMap();
		for(_ in 0...readCount(9)) {
			var time = readInt() / RATE;
			position++; // If the model is visible
			for(_ in 0...readInt()) {
				var name = FoxShiftJIS.read(bytes, position, 20), enabled = bytes.get(position + 20) != 0;
				position += 21;
				if(!mmd.iks.exists(name)) continue;
				if(!tracks.exists(name)) tracks.set(name, output.addTrack('ik:$name', FoxTrackType.BOOL));
				tracks.get(name).addFrame(time, enabled);
			}
		}
		for(track in tracks) track.frames.sort((a, b) -> Reflect.compare(a.time, b.time));
	}

	function readCamera(output:FoxAnimation) {
		skip(111);
		skip(23);
		var keys:Array<VMDKey> = [];
		for(_ in 0...readCount(61)) {
			var time = readInt() / RATE, values = [for(_ in 0...7) readFloat()], curves = position;
			position += 24;
			var fov = readInt();
			position++; // If it has perspective
			// Where it looks at, its rotation, how far it is and its field of view
			keys.push({
				time: time, values: [values[1] * SCALE, values[2] * SCALE, -values[3] * SCALE, values[4], values[5], -values[6], -values[0] * SCALE, fov],
				curves: [for(c in 0...6) [bytes.get(curves + c * 4), bytes.get(curves + c * 4 + 2), bytes.get(curves + c * 4 + 1), bytes.get(curves + c * 4 + 3)]]
			});
		}
		if(keys.length == 0) throw "It doesn't have a camera";
		sort(keys);

		// It turns around where it looks at
		function place(v:Array<Float>):Array<Float> {
			var distance = v[6], x = v[3], y = v[4];
			return [v[0] + distance * Math.sin(y) * Math.cos(x), v[1] - distance * Math.sin(x), v[2] + distance * Math.cos(y) * Math.cos(x)];
		}
		addTrack(output, "camera:position", FoxTrackType.VECTOR3D, keys, [0, 1, 2, 3, 4, 5, 6], [0, 1, 2, 3, 3, 3, 4], 0.002, place, true);
		addTrack(output, "camera:rotation", FoxTrackType.VECTOR3D, keys, [3, 4, 5], [3, 3, 3], 0.001, null, true);
		addTrack(output, "camera:fov", FoxTrackType.FLOAT, keys, [7], [5], 0.05, null, true);
	}

	// ------------- Tracks -------------

	static function sort(keys:Array<VMDKey>) {
		keys.sort((a, b) -> Reflect.compare(a.time, b.time));
	}

	static function extend(output:FoxAnimation, keys:Array<VMDKey>) {
		output.duration = Math.max(output.duration, keys[keys.length - 1].time);
	}

	/**
		Curves become as many straight lines as they need

		@param from Which of the values of the keys it uses
		@param curves The curve of each one
		@param error How different it can be
		@param convert From these values to the ones of the track
		@param hasCuts If changes from a frame to the next one are immediate
	**/
	static function addTrack(output:FoxAnimation, name:String, type:FoxTrackType, keys:Array<VMDKey>, from:Array<Int>, curves:Array<Int>, error:Float, ?convert:Array<Float>->Array<Float>, hasCuts:Bool=false) {
		var track:FoxAnimationTrack<Any> = output.addTrack(name, type), isRotation = type == FoxTrackType.QUATERNION;

		function evaluate(a:VMDKey, b:VMDKey, amount:Float):Array<Float> {
			var values:Array<Float>;
			if(isRotation) {
				var w = bezier(b.curves[curves[0]], amount), v = FoxLerp.lerpQuaternion(new Vector3D(a.values[3], a.values[4], a.values[5], a.values[6]), new Vector3D(b.values[3], b.values[4], b.values[5], b.values[6]), w);
				values = [v.x, v.y, v.z, v.w];
			}
			else values = [for(i => c in from) a.values[c] + (b.values[c] - a.values[c]) * bezier(b.curves[curves[i]], amount)];
			return convert == null ? values : convert(values);
		}
		function add(time:Float, v:Array<Float>, ease:FoxEaseType) {
			track.addFrame(time, type == FoxTrackType.FLOAT ? (v[0]:Any) : new Vector3D(v[0], v[1], v[2], v[3] ?? 0), ease);
		}
		// If the values are the same as in a line between others
		function isLine(a:Array<Float>, b:Array<Float>, v:Array<Float>, amount:Float):Bool {
			var sign = 1.;
			if(isRotation) {
				var dot = 0.;
				for(c in 0...4) dot += a[c] * b[c];
				if(dot < 0) sign = -1;
				if(dot * sign < 0.99) return false; // They aren't mixed in a line
			}
			for(c in 0...v.length) if(Math.abs(a[c] + (b[c] * sign - a[c]) * amount - v[c]) > error && (!isRotation || Math.abs(a[c] + (b[c] * sign - a[c]) * amount + v[c]) > error)) return false;
			return true;
		}
		function split(a:VMDKey, b:VMDKey, start:Float, end:Float, first:Array<Float>, last:Array<Float>, depth:Int) {
			var middle = evaluate(a, b, (start + end) / 2);
			if(depth >= 7 || (isLine(first, last, middle, 0.5) && isLine(first, last, evaluate(a, b, start + (end - start) * 0.25), 0.25) && isLine(first, last, evaluate(a, b, start + (end - start) * 0.75), 0.75))) return;
			split(a, b, start, (start + end) / 2, first, middle, depth + 1);
			add(a.time + (b.time - a.time) * (start + end) / 2, middle, FoxEaseType.LINEAR);
			split(a, b, (start + end) / 2, end, middle, last, depth + 1);
		}

		for(i => key in keys) {
			var next = keys[i + 1], value = evaluate(key, key, 1), isCut = hasCuts && next != null && next.time - key.time < 1.5 / RATE;
			add(key.time, value, isCut ? FoxEaseType.ZERO : FoxEaseType.LINEAR);
			// The curves of rotations are always along the same path
			if(next != null && !isCut && !(convert == null && Lambda.foreach(curves, c -> isStraight(next.curves[c])))) split(key, next, 0, 1, value, evaluate(key, next, 1), 0);
		}
		extend(output, keys);
	}

	static inline function isStraight(curve:Array<Float>):Bool {
		return curve[0] == curve[1] && curve[2] == curve[3];
	}

	static function bezier(curve:Array<Float>, x:Float):Float {
		if(x <= 0 || x >= 1 || isStraight(curve)) return x;
		inline function at(a:Float, b:Float, t:Float):Float return ((3 * a - 3 * b + 127) * t * t * t + (3 * b - 6 * a) * t * t + 3 * a * t) / 127;
		var low = 0., high = 1.;
		for(_ in 0...20) {
			var middle = (low + high) / 2;
			if(at(curve[0], curve[2], middle) < x) low = middle;
			else high = middle;
		}
		return at(curve[1], curve[3], (low + high) / 2);
	}
}
