package foxlite.physics;

#if (cpp && !macro)
import cpp.Float32;
import cpp.Pointer;
import cpp.UInt64;
import foxlite.FoxModel;
import foxlite.math.FoxMathUtil;
import openfl.geom.Matrix3D;
import openfl.geom.Vector3D;

typedef FoxSoftOptions = {
	?mass:Float, // Of all of it, 1 by default
	?thickness:Float, // How far it stays from others, 0.03 by default, or the radius of a rope
	?stiffness:Float, // How little it stretches, from 0 to 1, 1 by default
	?bending:Float, // How little it bends, from 0 to 1, 0 by default
	?keepShape:Float, // How much it goes back to its shape, from 0 to 1, for things like jelly. 0 by default
	?friction:Float, // From 0 to 1, 0.5 by default
	?damping:Float, // 0.5 by default
	?category:Int, // The bits of what it is, 1 by default
	?mask:Int // The bits of what it touches, everything by default
}

/**
	Cloth, a rope or something soft, make it with `addSoftBody()` or `addRope()` of `FoxPhysicsWorld`.

	Only its vertices touch other things, so it needs enough of them. It doesn't touch other soft bodies.
**/
class FoxSoftBody {
	public final world:FoxPhysicsWorld;
	public final model:FoxModel;

	public var __destroyed:Bool = false;

	final __id:UInt64;
	final mesh:FoxSoftMesh;
	final radius:Float;

	static inline final SIDES = 8;
	static final matrix:Matrix3D = new Matrix3D();
	static final values:Array<Float32> = [for(_ in 0...16) 0];

	public function new(world:FoxPhysicsWorld, id:UInt64, model:FoxModel, meshIndex:Int, count:Int, radius:Float) {
		this.world = world;
		this.model = model;
		this.radius = radius;
		__id = id;
		mesh = new FoxSoftMesh(model, meshIndex, count);
	}

	/**
		Holds what is around a point

		@param radius How far from the point, it has to reach at least one vertex
		@param body What it follows, it stays still if it isn't set. Add the shapes of the body first
	**/
	public function attach(point:Vector3D, radius:Float=0.01, ?body:FoxPhysicsBody):FoxSoftBody {
		if(__destroyed || (body != null && body.__destroyed)) return this;
		var id:UInt64 = body == null ? 0 : @:privateAccess body.__id;
		if(FoxPhysics.attachSoft(__id, point.x, point.y, point.z, radius, id) == 0)
			FoxLog.warning("FoxSoftBody", 'There is nothing of "${model.name}" to attach near ${point}');
		return this;
	}

	/**
		Lets go of everything that it's attached to
	**/
	public function detach() {
		if(!__destroyed) FoxPhysics.detachSoft(__id);
	}

	/**
		Pushes all of it once. For wind, call it in every `physicsUpdate()` with the force multiplied by the time
	**/
	public function applyImpulse(x:Float, y:Float, z:Float) {
		if(!__destroyed) FoxPhysics.pushSoft(__id, x, y, z);
	}

	public function __apply(amount:Float) {
		if(@:privateAccess model.__destroyed) {
			destroy();
			return;
		}
		matrix.copyRawDataFrom(model.transform.rawData);
		FoxMathUtil.glslInverseMat4(matrix);
		var m = matrix.rawData;
		for(i in 0...16) values[i] = m[i];
		var pointer = Pointer.ofArray(values).constRaw, positions = FoxSoftMesh.pointer(mesh.positions), normals = FoxSoftMesh.pointer(mesh.normals);
		if(radius > 0) FoxPhysics.getRope(__id, amount, pointer, radius, SIDES, positions, normals);
		else FoxPhysics.getSoft(__id, amount, pointer, positions, normals);
		mesh.upload();
	}

	/**
		Removes it from the world, the model has its mesh back
	**/
	public function destroy() {
		if(__destroyed) return;
		__destroyed = true;
		world.softBodies.remove(this);
		mesh.destroy();
		FoxPhysics.destroySoft(__id);
	}
}
#end
