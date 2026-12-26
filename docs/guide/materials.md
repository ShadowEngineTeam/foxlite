# Materials

[Guide](README.md) | Previous: [Models](models.md) | Next: [Lights and shadows](lights-and-shadows.md)

A material is a shader with its textures and values. Meshes that share one are drawn together, so reuse them when you can.

| | |
| --- | --- |
| `FoxMaterial.createBasic(flags)` | Lights, shadows, reflections, fog. For most things |
| `FoxMaterial.createMinimal(flags)` | Only its color and texture, without lights. Much faster |
| `FoxMaterial.createCustom("name", flags)` | [Your own shader](shaders.md) |

```haxe
var gold = FoxMaterial.createBasic(["SOLID"]);
gold.setColor(0xFFFFC040).setRoughness(0.3).setSpecularLevels(1, 0.9, 0.6);
```

![Spheres with different materials](images/materials.png)

## Values

| Function | What it does |
| --- | --- |
| `setColor(color)` | Multiplies the texture and the color of the vertices |
| `setAlpha(alpha)` | How opaque it is, only with a [blend mode](#transparency) |
| `setEmissiveColor(color)` | Light that it gives, even in the dark |
| `setRoughness(0...1)` | How wide its highlights and how blurry its reflections are |
| `setMetallic(0...1)` | How much it reflects |
| `setSpecularLevels(r, g, b)` | How strong its highlights are, and their color |
| `setScattering(amount)` | Light that also gets to its other side, like in leaves |
| `setUVOffset`, `setUVScale`, `setUVRotation` | Move, repeat and turn the texture |

## Textures

```haxe
var bricks = FoxTexture.fromImage("bricks", true, null, {
	wrapMode: FoxWrapMode.REPEAT,
	filter: FoxTextureFilter.LINEAR,
	mipFilter: FoxMipFilter.MIPLINEAR
});
var wall = FoxMaterial.createBasic(["NORMAL_MAP"], [
	"bitmap" => bricks,
	"normalMap" => FoxTexture.fromImage("bricks_normal")
]);
wall.setUVScale(4, 4);
```

- `fromImage("bricks")` is `assets/images/bricks.png`.
- The `true` makes mipmaps, so it doesn't flicker when it's far.
- For pixel art use `FoxTextureFilter.NEAREST`.
- `FoxTexture.fromBitmapData(bitmap)` makes one from a `BitmapData`.
- `FoxTexture.fromImageRaw("assets/images/bricks.dds")` also loads `.dds` and `.astc` files, which use much less memory.

| Texture | Flag | What's in it |
| --- | --- | --- |
| `bitmap` | | The color. If there's none, use the `SOLID` flag |
| `normalMap` | `NORMAL_MAP` | Small details for the lights. Add `NORMAL_SCALE` to change its strength with the `normalScale` value |
| `emissiveMap` | `EMISSIVE_MAP` | Light that it gives, multiplied by `setEmissiveColor` |
| `ormMap` | `ORM_MAP` | Occlusion in red, roughness in green and metallic in blue |

## Flags

Flags turn parts of a shader on or off. They're chosen when the material is made, each combination is compiled once. Some have a value, like `"MAX_POINT_LIGHTS=2"`.

**Color**

| Flag | |
| --- | --- |
| `SOLID` | Doesn't have a texture |
| `VERTEX_COLORS` | Uses the colors of the vertices |
| `NO_ALPHA_SCISSOR` | Ignores `alphaScissor`, faster on phones |
| `ALPHA_DITHER`, `ALPHA_DITHER_FAST` | Transparency made of dots, it doesn't need to be sorted |
| `SCREEN_UV_AS_COORD` | The texture stays in place on the screen |
| `PSX_AFFINE_MAPPING` | Textures bend like in old consoles |

**Lights**

| Flag | |
| --- | --- |
| `UNSHADED` | Doesn't get lights |
| `VERTEX_LIGHTING` | Lights each vertex instead of each pixel. Fast, but it has no shadows or normal maps |
| `NO_SHADOW_CODE` | Doesn't get shadows |
| `NO_DIFFUSE`, `NO_SPECULAR` | Without that part of the light |
| `TOONLIGHT_2`, `TOONLIGHT_3` | Lights with 2 or 3 steps, like a cartoon |
| `RIMLIGHT` | Only lights the borders, with the values `rimLightPower` and `rimLightCurve` |
| `MAX_DIRECTIONAL_LIGHTS`, `MAX_POINT_LIGHTS`, `MAX_SPOT_LIGHTS`, `MAX_AREA_LIGHTS` | How many it can get. 4, 16, 8 and 8 by default |
| `SHADOW_FILTER_LQ`, `SHADOW_FILTER_NONE` | Faster shadows, but not as smooth |

**Surroundings**

| Flag | |
| --- | --- |
| `FOG` | Gets the [fog](#environment). Add `LINEAR_FOG` or `FAST_FOG` to change how it's calculated |
| `SKY_REFLECTIONS` | Reflects the [sky](#skies) where it's metallic |
| `FRESNEL` | Reflects more at its borders, with `SKY_REFLECTIONS` |
| `SKY_RADIANCE` | Is also tinted by the sky, with `SKY_REFLECTIONS` |

**Shape**

| Flag | |
| --- | --- |
| `BILLBOARD` | Always looks at the camera |
| `BILLBOARD_Y` | The same, but only turns sideways, like a tree |
| `BILLBOARD_KEEP_SCALE` | Keeps the scale of the model with any of them |

Flags for everything can be set before making any material:

```haxe
FoxShader.GLOBAL_FLAGS = ["MAX_POINT_LIGHTS=4", "SHADOW_FILTER_LQ"];
```

## Transparency

```haxe
var glass = FoxMaterial.createBasic(["SOLID"]).setColor(0x8080C0FF);
glass.blendMode = FoxBlendMode.MIX;
glass.depthWrite = false;
glass.renderPriority = 10;
```

- `blendMode` is `NONE` by default, which ignores the alpha.
- Without `depthWrite`, what's behind can still be drawn after it.
- Materials with a higher `renderPriority` are drawn later. Transparent things have to be drawn after the opaque ones.

For things with holes, like leaves and fences, discard the pixels with little alpha instead. It's faster, and nothing has to be sorted:

```haxe
material.alphaScissor = 0.5;
```

Other modes are `ADD` for fire and lights, `MULTIPLY`, `SCREEN`, `SUBTRACT` and more in `FoxBlendMode`.

## Sides

Both sides of the triangles are drawn by default. Closed models don't need it, and are faster without their back:

```haxe
material.culling = FoxTriangleFace.BACK;
```

## Environment

The fog, ambient light and sky of a scene. Cameras and materials can have their own.

```haxe
scene.environment.ambientLight = 0xFF303040; // White by default, so everything is fully lit
scene.environment.fogColor = 0xFF8090A0;
scene.environment.fogStart = 10;
scene.environment.fogEnd = 60;
```

Only materials with the `FOG` flag have fog. Use the same color for the `bgColor` of the camera.

## Skies

```haxe
var sky = FoxTexture.fromImage("sky"); // A panorama, twice as wide as it's tall
scene.add(new FoxPanoramaSky(null, sky));
scene.environment.skyTexture = sky; // For reflections
```

A `FoxCubemapSky` uses a different picture for each side. It can't be used for reflections.

```haxe
var sides = FoxTextureCubemap.create(512);
sides.setSideFromBitmapData(bitmap, FoxCubemapSide.TOP); // And the other 5
scene.add(new FoxCubemapSky(sides));
```

## Changing a model

```haxe
model.setMaterial(0, gold); // Changes the mesh, so also other models that share it
model.materialOverride = gold; // Only for this model
model.materialOverlay = glass; // Draws it again over what it has
model.materialOverride = null;
```

## Values for everything

`params` has all the values that the shader gets. Global ones are for all the materials, unless a material has its own:

```haxe
material.setParam("speed", 2.0);
FoxMaterial.setGlobalParam("time", FlxG.game.ticks / 1000);
```

## Stencil

It marks pixels, so that others are only drawn where the mark is, or where it isn't:

```haxe
var mark = new FoxStencilAction(1);
mark.actionOnBothPass = FoxStencilActionType.REPLACE;
hole.stencil = mark; // Writes a 1 where it's drawn

var inside = new FoxStencilAction(1, 0xFF, 0, FoxStencilCompareMode.EQUAL);
hidden.stencil = inside; // Only where there's a 1
hidden.renderPriority = hole.renderPriority + 1;
```

They're in `foxlite.stencil`.

## JSON

Materials can also be in a file, so they can be changed without compiling the game:

```json
{
	"wall": {
		"shader": "foxlite/basic",
		"shaderFlags": ["NORMAL_MAP", "FOG"],
		"textures": {
			"bitmap": {"name": "bricks", "wrapMode": "repeat", "mipFilter": "miplinear"},
			"normalMap": {"name": "bricks_normal", "wrapMode": "repeat"}
		},
		"params": {"uvScale": [4, 4], "uRoughness": 0.8},
		"culling": "back"
	},
	"glass": {
		"shader": "foxlite/basic",
		"shaderFlags": ["SOLID"],
		"params": {"color": [0.5, 0.75, 1, 0.5]},
		"blendMode": "mix",
		"depthWrite": false,
		"renderPriority": 10
	}
}
```

```haxe
var wall:FoxMaterial = FoxMaterial.fromJSON("materials/house.json:wall");
```

The other fields are `alphaScissor`, `colorWrite`, `depthTest`, `depthFunc`, `shadowCulling`, `wireframe`, `lineWidth`, `stencil` and `environment`, with the same names as in Haxe.

Next: [Lights and shadows](lights-and-shadows.md)
