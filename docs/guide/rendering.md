# Rendering

[Guide](README.md) | Previous: [Shaders](shaders.md) | Next: [Physics](physics.md)

## How a frame is drawn

- A scene has **render targets**, which are textures to draw in. The one called `default` is what's shown.
- Each model is in one or more **draw groups**, which are numbers. Everything starts in group 0.
- Each camera has **passes**. A pass draws some groups into a target.

A new camera has a single pass that draws group 0 into `default`. That's enough until you want effects.

```haxe
var second = scene.addDrawGroup(); // Groups have to be made first, this is 1
model.groups = [second];
cam.passes.push(new FoxRenderPass([second], "default", {clear: false, clearDepthAndStencil: false}));
```

Passes are done in order. What a pass can change:

| | |
| --- | --- |
| `clear`, `clearColor` | If the target is cleared first, and its color as `[r, g, b, a]` |
| `useCameraColor` | Clears it with the `bgColor` of the camera instead |
| `clearDepthAndStencil` | When `clear` is off, forgets how far things were, so what's drawn now is always in front |
| `material`, `shader` | Draws everything with this one |
| `region` | The part of the target to draw in |
| `scissor` | Hides what's outside of it, without moving anything |
| `enabled` | |
| `onPrePass`, `onPostPass` | Signals |

`region` and `scissor` start at the **bottom** left of the target.

## Post-processing

The scene is drawn into `default`, and a `FoxPostProcess` draws that picture into another target with a shader.

`assets/shaders/vignette.vert`:

```glsl
#pragma opengl
#include "foxlite/inc/composite.vert"
```

`assets/shaders/vignette.frag`:

```glsl
#pragma opengl
#include "foxlite/inc/foxlite.glsl"
#include "foxlite/inc/material.glsl"

uniform float strength;

void main(void) {
	vec4 picture = texture2D(bitmap, foxlite_TexCoordv);
	float border = distance(foxlite_TexCoordv, vec2(0.5));
	gl_FragColor = vec4(picture.rgb * (1.0 - border * strength), 1.0);
}
```

```haxe
var after = scene.addDrawGroup();
scene.renderTargets.set("post", FoxFramebuffer.create2D(FlxG.width, FlxG.height));

var vignette = new FoxPostProcess(FoxShader.fromAsset("vignette"));
vignette.input = scene.renderTargets.get("default").colorBuffers[0];
vignette.material.setParam("strength", 1.2);
vignette.groups = [after];
scene.add(vignette);

cam.passes.push(new FoxRenderPass([after], "post"));
scene.setOutputDisplay("post"); // Shows this one instead
```

![The first scene with darker borders](images/post.png)

`FoxPostProcess` is in `foxlite.post`. For many effects, chain them: each one needs its own group and target, and has the previous target as its `input`. A target can't be read while it's being drawn to.

More textures go in `vignette.samplers`.

## Drawing to a texture

Like a TV, or a security camera:

```haxe
scene.renderTargets.set("tv", FoxFramebuffer.create3D(512, 288));

var recorder = new FoxCamera(5, 3, 5, 0xFF000000);
recorder.setAngle(-20, 45, 0);
recorder.aspect = (512 / 288) / (FlxG.width / FlxG.height); // It has the shape of the scene otherwise
recorder.passes = [new FoxRenderPass([0], "tv", {useCameraColor: true})];
scene.foxCameras.insert(0, recorder); // Before the main one, which shows it

var screen = FoxMaterial.createMinimal(null, ["bitmap" => scene.renderTargets.get("tv").colorBuffers[0]]);
screen.setUVScale(1, -1).setUVOffset(0, 1); // Targets are upside down, compared to images
```

The TV can't be in what `recorder` sees, use [layers](objects-and-cameras.md#layers) or groups to hide it.

`create2D` has no depth, so it's only for post-processing. `create3D` does. For more precision, `create3D(512, 288, true, "float")`.

### Everything around

A cubemap has 6 sides, so it can hold what's around a point. The camera is turned to each side on its own:

```haxe
scene.renderTargets.set("around", FoxFramebufferCubemap.create3D(512));

var probe = new FoxCamera(0, 1, 0, 0xFF203040);
probe.passes = [new FoxRenderPass([0], "around", {useCameraColor: true})];
scene.foxCameras.insert(0, probe);

scene.add(new FoxCubemapSky(scene.renderTargets.get("around").colorBuffers[0]));
```

It draws the scene 6 times. If nothing moves, set `probe.visible = false` after the first frame.

## Split screen

```haxe
var half = FlxG.width / 2;
var first = cam.passes[0];
first.region.setTo(0, 0, half, FlxG.height);
cam.aspect = 0.5;

var other = new FoxCamera(0, 2, 5, 0xFF402020);
other.aspect = 0.5;
other.passes[0].clear = false; // Or it would erase the first one
other.passes[0].region.setTo(half, 0, half, FlxG.height);
scene.foxCameras.push(other);
```

## More than a color

`FoxFramebuffer.createDeferred(width, height, 2)` has many textures at once. With the `FORWARDPLUS` flag, the basic shader also writes the normal and how metallic it is to the second one, for effects like screen space reflections.

Motion vectors, with `FoxRenderer.calculateMotionVectors` and the `FORWARDPLUS_MOTION` flag, are experimental.

## Reading pixels

```haxe
var pixels = scene.renderTargets.get("default").readPixels(0, 0, 1, 1);
trace(pixels[0], pixels[1], pixels[2]);
```

It waits for the GPU, so don't do it in every frame. It only works with targets of 8 bits, and not with cubemaps.

## From a file

```json
[
	{"name": "world", "target": "default", "groups": [0], "clear": "default"},
	{"name": "effect", "target": "post", "groups": [1], "clear": [0, 0, 0, 1]}
]
```

```haxe
cam.loadPassesFromAsset("data/passes.json");
```

The `"default"` of `clear` is the color of the camera. The targets and groups still have to be made in Haxe.

Next: [Physics](physics.md)
