package foxlite.lights;

import flixel.util.FlxColor;
import foxlite.FoxCamera;
import foxlite.lights.FoxBaseLight;
import foxlite.lights.FoxLightType;
import foxlite.math.FoxMathUtil;
import foxlite.renderer.FoxRenderer;
import openfl.geom.Vector3D;

class FoxPointLight extends FoxBaseLight {

	public var attenuation:Float;
	public var range(default, set):Float;

	function set_range(v:Float):Float {
		if(v == this.range) return v;
		this.range = v;
		FoxMathUtil.perspectiveMatrix(this.projectionMatrix, 90, 1, 0.05, v);
		return v;
	}

	public function new(x:Float=0, y:Float=0, z:Float=0, color:FlxColor=0xFFFFFFFF, energy:Float=1, range:Float=5, attenuation:Float=1, shadow:Bool=false) {
		super(x, y, z, color, energy, shadow);
		this.range = range;
		this.attenuation = attenuation;
		name = "FoxPointLight";
		shadowNormalBias = 0.02;
	}

	public override function getType():FoxLightType {
		return FoxLightType.POINT;
	}

	public override function getProjectorCount():Int {
		return 6;
	}

	// One for each side of a cube around it, it doesn't rotate with the light
	public override function setProjector(index:Int, border:Float=0) {
		FoxMathUtil.cubemapViewMatrix(viewMatrix, index, globalPosition);
		var projection = projectionMatrix.rawData.__array;
		projection[0] = projection[5] = 1 - border * 2; // The FOV is 90, a bit more fits in it
		viewProjection.copyRawDataFrom(viewMatrix.rawData);
		viewProjection.append(projectionMatrix);
	}

	public override function draw(camera:FoxCamera) {
		super.draw(camera);
		if(camera.lightData != null) setToLightData(camera);
	}

	public override function setToLightData(camera:FoxCamera) {
		var lightData = camera.lightData;
		var distance = Vector3D.distance(globalPosition, camera.globalPosition);
		
		// Offset the light so we don't end up overwriting our entries
		while(lightData.orderedPointLights.exists(distance)) 
			distance += 0.01; 
		
		lightData.orderedPointLights.set(distance, this);
		FoxRenderer.allocationsThisFrame += 1; // Account for tree node
	}
}