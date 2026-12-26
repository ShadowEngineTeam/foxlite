# Shaders

[Guide](README.md) | Previous: [Instancing](instancing.md) | Next: [Rendering](rendering.md)

A shader only needs what it changes. Everything else, like lights, shadows, skeletons and instancing, keeps working.

Put this in `assets/shaders/wave.glsl`:

```glsl
uniform float time;

void vertex(inout FoxVertex v) {
	v.position.y += sin(v.position.x * 3.0 + time) * 0.2;
}

void fragment(inout FoxSurface s) {
	s.color.rgb = mix(vec3(0.1, 0.3, 0.8), vec3(0.6, 0.9, 1.0), s.uv.y);
}
```

And use it:

```haxe
var water = FoxMaterial.createCustom("wave", ["SOLID"]);
water.setParam("time", 0.0);

// In update()
water.setParam("time", water.getParam("time") + elapsed);
```

![A plane with waves](images/shader.png)

A mesh needs enough vertices to bend, `new FoxQuadMesh(4, 4, water, FoxQuadFace.Y, null, 40, 40)` has 40 parts in each side. If `vertex` moves it far, raise the `cullMargin` of the model so it isn't hidden too early.

## The functions

All of them are optional, and are called in this order.

### `vertex(inout FoxVertex v)`

| Field | |
| --- | --- |
| `position` | In the space of the model, before anything moves it |
| `normal` | |
| `uv` | |
| `color` | |

### `fragment(inout FoxSurface s)`

| Field | |
| --- | --- |
| `color` | With the texture, before the lights |
| `normal` | In the space of the camera |
| `uv` | Only to be read |
| `roughness`, `metallic`, `specular` | |
| `emission` | Added after the lights and the fog |
| `ambient` | How much ambient light it gets |

### `shade(inout FoxLight l)`

It's called for each light. This makes cartoons:

```glsl
void shade(inout FoxLight l) {
	l.diffuse = vec3(smoothstep(0.45, 0.55, l.diffuse.r));
	l.specular = vec3(0.0);
}
```

| Field | |
| --- | --- |
| `diffuse`, `specular` | How much of the light the surface gets |
| `color` | Of the light, with [colored shadows](lights-and-shadows.md#colored-shadows) |
| `shadow` | Multiplied after this, 0 is in the shadow |
| `direction`, `normal`, `view` | To the light, of the surface and to the camera, in the space of the camera |
| `falloff` | How much of the light gets here |
| `shininess` | |

### `finish(inout vec4 color, FoxSurface s)`

After the lights and reflections, before the fog. `s.light` is how much light it got.

## Values and textures

Declare a `uniform` and set it with the same name:

| GLSL | Haxe |
| --- | --- |
| `float`, `int`, `bool` | `material.setParam("speed", 2.0)` |
| `vec2`, `vec3`, `vec4` | An array, `material.setParam("tint", [1.0, 0.5, 0.0])` |
| `mat4` | A `Matrix3D` |
| `sampler2D` | `material.textures.set("noise", texture)` |

`iResolution` is the size of the screen, and `ScreenUV` where the pixel is in it, from 0 to 1.

## Your own flags

They're like the ones of [materials](materials.md#flags), in capital letters:

```glsl
void fragment(inout FoxSurface s) {
	#ifdef FROZEN
	s.color.rgb = mix(s.color.rgb, vec3(0.7, 0.9, 1.0), 0.6);
	#endif
}
```

```haxe
var ice = FoxMaterial.createCustom("creature", ["FROZEN"]);
```

To change them later, which compiles it again:

```haxe
ice.shader.recompile(["SOLID"]); // Replaces all of its flags
```

Shaders are shared by all the materials with the same name and flags, so it changes all of them.

## Without lights

It's much faster to start from the minimal shader. It only uses the `color` and `emission` of the surface, and doesn't have `shade` and `finish`:

```glsl
#pragma base foxlite/minimal

void fragment(inout FoxSurface s) {
	s.color.rgb = vec3(s.uv, 0.0);
}
```

## From a string

```haxe
var shader = FoxShader.fromCode("void fragment(inout FoxSurface s) { s.color.rgb = 1.0 - s.color.rgb; }", ["SOLID"]);
var inverted = FoxMaterial.create(shader);
```

## A whole shader

For full control, make a `name.vert` and a `name.frag` with their own `main()`. [Post-processing](rendering.md#post-processing) uses them.

They can include files of `assets/shaders`, and the ones of foxlite are always there:

```glsl
#pragma opengl
#include "foxlite/inc/foxlite.glsl"
#include "foxlite/inc/material.glsl"

void main(void) {
	gl_FragColor = texture2D(bitmap, foxlite_TexCoordv);
}
```

It's all translated for the renderer in use, so only write GLSL.

## When it doesn't work

Errors are in the log, with the line of the translated code. The mesh isn't drawn until it's fixed.

- Write decimals with a point: `1.0`, not `1`.
- Give a value to every variable before using it. Some renderers start them at 0, others don't.
- Try it with more than one renderer, [here is how](performance.md#choosing-the-renderer).

Next: [Rendering](rendering.md)
