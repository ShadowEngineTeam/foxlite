package foxlite.animation.layering;

import haxe.ds.StringMap;
import foxlite.animation.data.FoxTrackData;
import foxlite.animation.layering.FoxBaseNode;
import foxlite.animation.FoxAnimationBlender;
import foxlite.material.FoxBlendMode;
import foxlite.math.FoxMathUtil;

/**
	Provides an animation source to the animation blender
**/
class FoxBlendSource extends FoxBaseNode {

	public var animName:String = "";
	public var time:Float = 0;
	public var timeScale:Float = 1;
	public var reverse:Bool = false;
	public var loop:Bool = false;
	var __goingBack:Bool = false; // The other direction of a ping-pong
	var __seekIndex:Int = -1;

	/**
		@param anim The name of the animation in the player's library
		@param loop Wheter or not loop the animation
		@param reverse Wheter or not play it in reverse
	**/
	public function new(anim:String, loop:Bool=false, reverse:Bool=false) {
		super();
		animName = anim;
		this.loop = loop;
		this.reverse = reverse;
	}

	public override function process(blender:FoxAnimationBlender) {
		var player = blender.player;
		var animation = player.library.get(animName);
		if(animation == null) return;

		initialize(player.trackData.get(animName));
		
		time = loop && !animation.pingPong && time != animation.duration ? FoxMathUtil.glslMod(time, animation.duration) : FoxMathUtil.glslClamp(time, 0, animation.duration);
		var backwards = reverse != __goingBack;
		player.interpolateTracks(time, backwards ? -1 : 1, animation, data, false, __seekIndex);

		time += (backwards ? -blender.delta : blender.delta) * timeScale;
		if(!backwards && time > animation.duration || backwards && time < 0) { // End hit
			if(loop && animation.pingPong) {
				time = FoxMathUtil.glslClamp(backwards ? -time : 2 * animation.duration - time, 0, animation.duration);
				__goingBack = !__goingBack;
			}
			if(loop) __seekIndex = reverse != __goingBack ? 0xFFFFFFF : 0;
		}
		else __seekIndex = -1;
	}
}