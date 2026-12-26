# Instancing

[Guide](README.md) | Previous: [Animation](animation.md) | Next: [Shaders](shaders.md)

A `FoxInstancedModel` draws the same meshes many times at once, which is much faster than having a model for each. It's for grass, crowds, particles and bullets.

```haxe
var stars = new FoxInstancedModel(1000);
stars.addMesh(new FoxCubeMesh(0.1, 0.1, 0.1, FoxMaterial.createMinimal(["SOLID"])));
scene.add(stars);

for(i in 0...stars.instanceCount) {
	var position = new Vector3D(FlxG.random.float(-5, 5), FlxG.random.float(-5, 5), FlxG.random.float(-5, 5));
	stars.setInstanceTransformSeparate(i, position);
	stars.setInstanceFlxColor(i, FlxColor.fromHSB(i % 360, 0.7, 1));
}
```

![A thousand cubes of many colors](images/instancing.png)

`setInstanceTransformSeparate(i, position, rotation, scale)` has the rotation in radians, and the last two can be left out. If you already have a `Matrix3D`, `setInstanceTransform(i, matrix)` is faster.

All of them move with the model too.

## Changing them

`updateMode` is how the changes are sent to the GPU. The right one depends on what you change in each frame:

| `FoxInstanceUpdateMode` | Sends | Use it when you change |
| --- | --- | --- |
| `ONE_BY_ONE` | Each one on its own, the default | Only a few |
| `CHUNK` | From the first to the last that changed | Some that are next to each other |
| `CLUSTERS` | Each group of close ones | Some groups that are far from each other |
| `ALL` | Everything | Most of them |

```haxe
stars.updateMode = FoxInstanceUpdateMode.ALL;
```

It's in `foxlite.instancing`.

## How many

`instanceCount` can be changed at any time to draw fewer of them. Going over the number that it was made with makes new space for them, and **all the transforms and colors are lost**. Make it with the most that you'll need:

```haxe
var bullets = new FoxInstancedModel(500);
bullets.instanceCount = 0; // None yet

bullets.instanceCount = 20; // The first 20, without losing anything
```

To remove one from the middle, copy the last one over it and lower the count.

## What to know

- They aren't [culled](performance.md#culling) or changed to simpler [levels of detail](models.md#levels-of-detail) on their own. Split big fields into some models and hide the far ones.
- Shadows, lights and custom shaders work with them.
- With `DISABLE_INSTANCE_COLOR` in the flags of the material, the color can be used for something else in a shader.

Next: [Shaders](shaders.md)
