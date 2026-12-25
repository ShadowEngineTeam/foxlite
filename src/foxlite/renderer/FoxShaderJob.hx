package foxlite.renderer;

import foxlite.renderer.FoxShaderTranslator;
import haxe.ds.StringMap;
import haxe.io.Bytes;
import lime.graphics.bgfx.BGFXProgram;
import lime.graphics.bgfx.BGFXShaderType;
import lime.utils.UInt8Array;
import openfl.display3D._internal.ShaderCache;

#if (target.threaded && (!emscripten || HXCPP_WASM_PTHREADS))
import sys.thread.Mutex;
import sys.thread.Thread;
#end

/**
	Translates and compiles a shader, on another thread if it's queued. The results are kept in OpenFL's `ShaderCache`.
**/
class FoxShaderJob {
	public var translated(default, null):FoxTranslatedShader;

	final vertexSource:String;
	final fragmentSource:String;
	final name:String;
	final isLine:Bool;

	var vertex:Bytes;
	var fragment:Bytes;
	var error:String;
	var done:Bool = false;

	public function new(vertexSource:String, fragmentSource:String, ?name:String, isLine:Bool = false) {
		this.vertexSource = vertexSource;
		this.fragmentSource = fragmentSource;
		this.name = name ?? "<anonymous>";
		this.isLine = isLine;
	}

	/**
		Makes the program, only from the main thread. If another thread is compiling it, this waits for it.

		Returns `null` if it fails, with the errors in the log.
	**/
	public function finish():BGFXProgram {
		cancel();
		run();
		if(error != null) {
			FoxLog.warning("FoxRenderer", error);
			return null;
		}

		var bgfx = FoxRenderer.getContext().bgfx;
		inline function create(bytes:Bytes) return bgfx.createShader(bgfx.copy(UInt8Array.fromBytes(bytes), bytes.length));
		return bgfx.createProgram(create(vertex), create(fragment), true);
	}

	function compile() {
		var bgfx = FoxRenderer.getContext().bgfx, caps = bgfx.getCaps();
		try {
			translated = FoxShaderTranslator.translate(vertexSource, fragmentSource, caps.homogeneousDepth, caps.originBottomLeft, isLine);
		} catch(e:haxe.Exception) {
			error = 'Error translating the shader $name: ${e.message}';
			return;
		}
		vertex = getBytes(translated.vertex, true);
		if(vertex != null) fragment = getBytes(translated.fragment, false);
	}

	function getBytes(source:String, isVertex:Bool):Bytes {
		var bgfx = FoxRenderer.getContext().bgfx;
		var key = ShaderCache.getKey(bgfx, source, translated.varyingDef, isVertex);
		var bytes = ShaderCache.load(key);
		if(bytes == null) {
			bytes = bgfx.compileShaderString(isVertex ? BGFXShaderType.VERTEX : BGFXShaderType.FRAGMENT, source, translated.varyingDef);
			if(bytes == null) error = 'Error compiling the ${isVertex ? "vertex" : "fragment"} shader of $name:\n${bgfx.getLastShaderMessage()}';
			else ShaderCache.save(key, bytes, new StringMap());
		}
		return bytes;
	}

	#if (target.threaded && (!emscripten || HXCPP_WASM_PTHREADS))
	// shortcut: a single thread, as lime compiles one shader at a time. Use more if it ever does several
	static final waiting:Array<FoxShaderJob> = [];
	static final waitingMutex = new Mutex();
	static var working = false;

	final mutex = new Mutex();

	function run() {
		mutex.acquire();
		if(!done) {
			try compile() catch(e:haxe.Exception) error = 'Error compiling the shader $name: ${e.message}';
			done = true;
		}
		mutex.release();
	}

	/**
		Starts it on another thread, after the ones queued before
	**/
	public function queue() {
		waitingMutex.acquire();
		waiting.push(this);
		var start = !working;
		working = true;
		waitingMutex.release();
		if(start) Thread.create(work);
	}

	/**
		Takes it out of the queue, unless it already started
	**/
	public function cancel() {
		waitingMutex.acquire();
		waiting.remove(this);
		waitingMutex.release();
	}

	static function work() {
		while(true) {
			waitingMutex.acquire();
			var job = waiting.shift();
			if(job == null) working = false;
			waitingMutex.release();
			if(job == null) return;
			job.run();
		}
	}
	#else
	function run() {
		if(!done) compile();
		done = true;
	}

	public function queue() {}

	public function cancel() {}
	#end
}
