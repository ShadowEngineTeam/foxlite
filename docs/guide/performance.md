# Performance and problems

[Guide](README.md) | Previous: [Physics](physics.md)

## Seeing what's slow

```haxe
add(new FoxRenderMetrics());
```

It shows how much is being drawn. `FoxRenderer.drawCalls` and `FoxRenderer.verticesDrawn` have the same numbers. Always measure a release build, debug ones are much slower.

If a smaller scene (`new FoxScene(640, 360)`) is much faster, the pixels are what's slow: simplify the materials. If it isn't, there are too many draws or the game logic is slow.

## What helps the most

1. **Share materials.** Meshes with the same one are drawn together.
2. **Fewer lights.** Each one is calculated in every pixel. Lower the limits with [flags](materials.md#flags) if you only use a few.
3. **Fewer shadows.** Point and area lights draw everything 6 more times.
4. **Use the minimal shader** for what doesn't need lights, like skies and particles.
5. **Use [instancing](instancing.md)** for many copies.
6. **Hide the backs** of closed models with `FoxTriangleFace.BACK`.
7. **Use [levels of detail](models.md#levels-of-detail)** for models with many triangles.
8. **Use compressed textures**, `.astc` for phones and `.dds` for computers.

For phones, this is a good start. Set it before making any material:

```haxe
FoxShader.GLOBAL_FLAGS = [
	"MAX_DIRECTIONAL_LIGHTS=1", "MAX_POINT_LIGHTS=2", "MAX_SPOT_LIGHTS=1", "MAX_AREA_LIGHTS=0",
	"SHADOW_FILTER_LQ", "NO_ALPHA_SCISSOR"
];
```

## Culling

Models outside of the view aren't drawn. It's on by default, and it depends on the bounds of their meshes.

| | |
| --- | --- |
| `model.frustumCulling = false` | Always draws it |
| `model.cullMargin = 2` | Makes its bounds twice as big, for shaders that move the vertices |
| `model.perMeshCulling = true` | Also tests each mesh, for big maps in a single model |
| `cam.doFrustumCulling = false` | Turns it off for a camera |

## Loading without stopping

Shaders are compiled on other threads as soon as their material is made, and are kept on the disk. Make all of the materials while loading, and there won't be a pause when they're first seen.

`FoxCache` tells how much is ready:

```haxe
var textures = FoxCache.texturesLoaded(), shaders = FoxCache.shadersCompiled();
trace('${textures.loaded.length} of ${textures.total} textures, ${shaders.compiled.length} of ${shaders.total} shaders');
```

## Choosing the renderer

Set an environment variable before opening the game to try another one:

```bash
SDL_LIME_BGFX_RENDERER=vulkan ./Game
```

It can be `d3d11`, `d3d12`, `vulkan`, `metal`, `opengl` or `opengles`. The log says which one is used.

## When something looks wrong

| What happens | What to check |
| --- | --- |
| Nothing is drawn | Is there a camera in `scene.foxCameras`? Is it looking at -Z, and the model in front of it? Was `FoxRenderer.initLibs()` called? |
| Everything is the same color, without shades | `ambientLight` is white by default |
| It's black | There are no lights, or the normals are missing. Try `UNSHADED` |
| The texture isn't there | Remove the `SOLID` flag, and look for the path in the log |
| Black and purple squares | The texture couldn't be found or isn't loaded yet |
| A model disappears near the borders | Raise its `cullMargin`, or call `calculateBounds` for your own meshes |
| You see through a model | Its triangles are backwards, or a transparent material needs `depthWrite = false` and a higher `renderPriority` |
| Surfaces flicker where they touch | Raise the `near` of the camera and lower its `far` |
| Stripes on what's lit | Raise the `shadowBias` or `shadowNormalBias` of the light |
| Shadows are cut | Raise `shadowDistance` |
| Everything looks like lines | `FoxRenderer.debugWireframe` is more than 0. It's useful to see the triangles! |
| A change in `meshes` or `groups` does nothing | After changing the array itself, set `FoxRenderer.mustRebuildDrawGroups = true` |

If it's a bug, report it with the log, the renderer and a small example.

[Back to the guide](README.md)
