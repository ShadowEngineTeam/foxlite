package foxlite;

import foxlite.math.EulerOrder;
import foxlite.math.FoxMathUtil;
import foxlite.texture.FoxTexture;
import openfl.geom.Matrix3D;

/**
	Projects a texture over the models like a cinema projector, it looks at the same side as a camera.

	Shaders need its `texture` and `matrix`, it goes from the space of the world to the one of the projector.
**/
class FoxTextureProjector extends FoxObject {
	public var texture:FoxTexture;

	/**
		How tall the picture is, in degrees
	**/
	public var fov:Float;

	/**
		How wide the picture is, compared to how tall
	**/
	public var aspect:Float;

	public var near:Float = 0.05;
	public var far:Float = 1000;

	/**
		It's updated in place, so it can be used in the `params` of a material
	**/
	public final matrix:Matrix3D = new Matrix3D();

	final projection:Matrix3D = new Matrix3D();

	public function new(texture:FoxTexture, fov:Float=60, aspect:Float=1) {
		super();
		this.texture = texture;
		this.fov = fov;
		this.aspect = aspect;
		rotationOrder = EulerOrder.ZXY;
		name = "FoxTextureProjector";
	}

	public override function update(dt:Float) {
		super.update(dt);
		FoxMathUtil.perspectiveMatrix(projection, fov, aspect, near, far);
		FoxMathUtil.viewMatrixFromTransform(matrix, transform);
		matrix.append(projection);
	}
}
