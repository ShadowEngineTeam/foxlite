# Models

[Guide](README.md) | Previous: [Objects and cameras](objects-and-cameras.md) | Next: [Materials](materials.md)

## Loading a file

`FoxModelLoader` loads all the formats:

```haxe
var data = FoxModelLoader.load("models/fox.glb");
var fox = data.scenes[0];
scene.add(fox);
fox.animation?.play("Run");
```

`data` has the `scenes`, `meshes` and `materials` of the file. It's `null` if the file couldn't be loaded, the log says why.

| Format | Good for |
| --- | --- |
| `.glb`, `.gltf` | **Use this one if you can.** Materials, animations, skeletons, shape keys and lights |
| `.vrm` | Avatars, [more below](#avatars) |
| `.fbx` | Like glTF, for models that you can't convert. Only for native targets |
| `.pmx`, `.pmd` | MikuMikuDance, [more below](#mikumikudance) |
| `.dae` | Collada |
| `.awd` | Away3D 1 and 2 |
| `.obj` | Models without animations, with their `.mtl` |
| `.stl`, `.ply` | Only the shape, `.ply` can have colors |

Each format has its own loader too, like `FoxGLTFLoader`, with things that only that format has.

### From Blender

Export with *File > Export > glTF 2.0*, and choose *glTF Binary (.glb)* so everything is in a single file. Before that:

- Apply the scale with Ctrl+A.
- Use *Principled BSDF* materials with image textures. Procedural ones have to be baked first.
- Name your actions, they're the names for `play()`.

### More flags

The materials of a file already have the [flags](materials.md#flags) that they need. You can add more to all of them:

```haxe
var data = FoxModelLoader.load("models/city.glb", ["FOG"]);
```

### Many copies

Files are only read once, but loading a model again makes new objects for it. For a lot of them use [instancing](instancing.md), or share the meshes:

```haxe
var other = new FoxModel(3, 0, 0);
for(mesh in model.meshes) other.addMesh(mesh);
scene.add(other);
```

## Basic shapes

```haxe
model.addMesh(new FoxCubeMesh(1, 2, 1, material));
model.addMesh(new FoxQuadMesh(4, 4, material)); // Faces +Z, like a wall
model.addMesh(new FoxQuadMesh(4, 4, material, FoxQuadFace.Y)); // Faces up, like a floor
```

A model can have many meshes, each with its own material.

## Your own meshes

`setArrays` takes the positions, texture coordinates and indices of the triangles, then the material and the normals. Triangles are counterclockwise when they're seen from the front.

```haxe
var vertices = [-1.0, 0, 0, 1, 0, 0, 0, 1.5, 0];
var uvs = [0.0, 1, 1, 1, 0.5, 0];
var normals = [0.0, 0, 1, 0, 0, 1, 0, 0, 1];

var triangle = new FoxMesh();
triangle.setArrays(vertices, uvs, [0, 1, 2], material, normals);
triangle.calculateBounds(vertices);
model.addMesh(triangle);
```

Without `calculateBounds` the model is never [culled](performance.md#culling). For more than 65535 vertices, check `setIndexBufferBig`.

To change it in every frame, set its `bufferUsage` before `setArrays`:

```haxe
var wave = new FoxMesh();
wave.bufferUsage = FoxRenderer.DYNAMIC_DRAW;
wave.setArrays(vertices, uvs, [0, 1, 2], material, normals);

vertices[7] = 2.0;
wave.updateBuffer(FoxVertexBufferType.VERTICES, vertices);
```

`FoxVertexBufferType` is in `foxlite.mesh.buffer`.

### Lines

```haxe
var lines = new FoxLineMesh(FoxMaterial.createLine(3)); // 3 pixels wide
lines.addLine(new Vector3D(0, 0, 0), new Vector3D(0, 2, 0), 0xFFFF0000, 0xFF0000FF);
lines.build();
model.addMesh(lines);

lines.updateLine(0, new Vector3D(0, 0, 0), new Vector3D(1, 2, 0));
lines.flushUpdates();
```

## Shape keys

They're called morph targets in glTF and are used for faces:

```haxe
model.setShapeKey("Smile", 1); // Usually from 0 to 1
```

Models that share a mesh also share its shape. Give each one a `mesh.copy()` if they need different ones.

## Levels of detail

Models that look small don't need all of their triangles. This makes simpler versions of the meshes, and uses them by how tall the model is on the screen:

```haxe
model.generateLods();
model.lodSize = 0.3; // They start when it's smaller than 30% of the screen
```

It takes a while with big meshes, so do it while loading. You can also make them yourself and add their buffers to `mesh.lods`.

## Avatars

`.vrm` files know the bones and expressions of an avatar, and its hair and clothes move on their own:

```haxe
var vrm = FoxVRMLoader.load("models/avatar.vrm").vrm;
scene.add(vrm.scene);
vrm.setExpression("happy", 1);
vrm.bones.get("head").setAngle(0, 20, 0);
vrm.lookAt = cam;
```

- The expressions of all avatars are `happy`, `angry`, `sad`, `relaxed`, `surprised`, `blink`, `blinkLeft`, `blinkRight`, `aa`, `ih`, `ou`, `ee` and `oh`. Some have more in `vrm.expressions`.
- `vrm.meta` has its author and license. Many avatars don't allow everything, so read it.

## MikuMikuDance

Models have inverse kinematics, morphs, and play `.vmd` motions. Their physics only work on native targets.

```haxe
var miku = FoxPMXLoader.load("models/miku.pmx").mmd;
scene.add(miku.scene);
miku.addMotion("motions/dance.vmd");
miku.scene.animation.play("dance");
miku.setMorph("笑い", 1);
```

After moving the model somewhere else at once, call `miku.resetPhysics()` so its hair doesn't fly.

The motion of a camera is a normal [animation](animation.md):

```haxe
var player = new FoxAnimationPlayer(FoxVMDLoader.loadCamera("motions/camera.vmd", "camera"));
cam.animation = player;
player.link("camera:position", cam, "setPosition");
player.link("camera:rotation", cam, "setRotation");
player.link("camera:fov", cam, "fov");
player.play("camera");
```

Next: [Materials](materials.md)
