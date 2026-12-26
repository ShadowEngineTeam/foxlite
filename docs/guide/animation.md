# Animation

[Guide](README.md) | Previous: [Lights and shadows](lights-and-shadows.md) | Next: [Instancing](instancing.md)

## Playing the ones of a model

```haxe
var fox = FoxModelLoader.load("models/fox.glb").scenes[0];
scene.add(fox);

var player = fox.animation;
player.play("Run");
player.getAnimation("Run").loop = true;
player.timeScale = 1.5;
```

The names are in `player.library`. Everything has an `animation`, but it's `null` if the file has none.

| | |
| --- | --- |
| `play(name, from, reversed)` | Starts it, from a time in seconds if you want |
| `pause()`, `resume()`, `stop()` | |
| `seek(time)` | Goes to a time |
| `time`, `timeScale`, `reverse` | Where it is, how fast it goes and where to |
| `onFinish`, `onLoop`, `onUpdate` | Signals, `player.onFinish.add(() -> trace("done"))` |

## Loops

They're a setting of each animation:

```haxe
var breathe = player.getAnimation("Breathe");
breathe.loop = true;
breathe.pingPong = true; // Goes back and forth instead of starting again
```

## Making your own

An animation has tracks, and each track has keyframes with a time in seconds, a value and an easing:

```haxe
var anim = new FoxAnimation("open", 1);
var angle:FoxAnimationTrack<Float> = anim.addTrack("angle", FoxTrackType.FLOAT);
angle.addFrame(0, 0);
angle.addFrame(1, 90, FoxEaseType.BOUNCE_OUT);

var player = new FoxAnimationPlayer(anim);
player.link("angle", door, "angleY");
door.animation = player;
player.play("open");
```

`link` sends the values of a track to a field of anything, not only of foxlite's objects. If it's a function, it's called with them:

```haxe
player.link("angle", someSprite, "alpha");
player.link("position", door, "setPosition"); // A VECTOR3D track
player.linkObject("door", door); // door:position, door:quaternion and door:scale
```

A player that isn't the `animation` of something in the scene has to be added to it with `scene.add(player)`.

| Track | Value |
| --- | --- |
| `FLOAT`, `INT`, `BOOL` | A number, or `true` and `false` |
| `ANGLE`, `DEGREES` | An angle, it turns through the shortest side |
| `VECTOR2`, `VECTOR3D`, `VECTOR4` | Positions, scales and others |
| `EULER_ANGLES`, `QUATERNION` | Rotations |
| `COLOR` | A `FlxColor` |
| `FUNCTION` | Calls a function when it gets there |

### Without 3D

The players don't need a renderer. A `FoxOfflineScene` only updates things, so they can animate normal sprites:

```haxe
var offline = new FoxOfflineScene();
add(offline);
offline.add(player);
```

### From a file

```json
{
	"open": {
		"duration": 1,
		"loop": "pingpong",
		"tracks": {
			"angle": {"type": "float", "frames": [0, 0, "linear", 1, 90, "bounce_out"]}
		}
	}
}
```

Each keyframe is a time, a value and an easing, one after another. `loop` can also be `true` or `false`.

```haxe
var player = new FoxAnimationPlayer(FoxJSONLoader.loadAnimationLibrary("data/door.json"));
```

## Mixing

A `FoxAnimationBlender` plays many at once, for example to go from walking to running. It has nodes with names, and gives the result of its `output`:

```haxe
var blender = new FoxAnimationBlender(fox.animation);
var mix = new FoxMixNode("walk", "run", 0);
blender.nodes.set("walk", new FoxBlendSource("Walk", true));
blender.nodes.set("run", new FoxBlendSource("Run", true));
blender.nodes.set("mix", mix);
blender.output = mix;
scene.add(blender);

mix.factor = 0.5; // 0 is only walking and 1 only running
```

| Node | |
| --- | --- |
| `FoxBlendSource(animation, loop, reverse)` | Plays an animation |
| `FoxMixNode(a, b, factor)` | Goes from one to the other |
| `FoxAddNode(a, b, factor)` | Adds `b` to `a` |
| `FoxSubtractNode(a, b, factor)` | Takes `b` away from `a` |

They're in `foxlite.animation.layering`. Add the nodes in the order that they have to be calculated. The blender replaces the player, so don't call `play()`.

## Moving bones

Bones are objects too, turn them after the animation to change it:

```haxe
var armature:FoxArmature = cast fox.getFirstByName("Armature");
for(bone in armature.skin.bones) if(bone.name == "Head") bone.setAngle(0, 30, 0);
```

`FoxArmature` is in `foxlite.skin`. A `sword.parent = bone` holds things in a hand.

Next: [Instancing](instancing.md)
