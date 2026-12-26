# Getting started

[Guide](README.md) | Next: [Objects and cameras](objects-and-cameras.md)

## Installing

This version of foxlite draws with [bgfx](https://github.com/bkaradzic/bgfx) instead of OpenGL, so it needs a Lime and an OpenFL that have it. The ones of HaxeFoundation don't.

```bash
haxelib git lime https://github.com/ShadowEngineTeam/lime
haxelib git openfl https://github.com/ShadowEngineTeam/openfl
haxelib git flixel https://github.com/ShadowEngineTeam/flixel
haxelib git hxcpp https://github.com/ShadowEngineTeam/libhxcpp
haxelib git foxlite https://github.com/ShadowEngineTeam/foxlite
```

Then add it to your `Project.xml`, or to the `haxelibs` of your `project.hxp`:

```xml
<haxelib name="foxlite" />
```

It runs on Direct3D 11 and 12, Vulkan, Metal, OpenGL and OpenGL ES. FBX files, MikuMikuDance physics and the [physics](physics.md) engine only work on native targets.

## A first scene

A `FoxScene` is a sprite that shows a 3D world. You add things to it like in any Flixel state, and it needs at least one camera.

```haxe
import flixel.FlxG;
import flixel.FlxState;
import foxlite.FoxModel;
import foxlite.FoxScene;
import foxlite.extras.FoxFPSCamera;
import foxlite.lights.FoxDirectionalLight;
import foxlite.material.FoxMaterial;
import foxlite.mesh.FoxCubeMesh;
import foxlite.mesh.FoxQuadFace;
import foxlite.mesh.FoxQuadMesh;
import foxlite.renderer.FoxRenderer;

class PlayState extends FlxState {
	var scene:FoxScene;
	var cam:FoxFPSCamera;
	var cube:FoxModel;

	override function create() {
		super.create();
		FoxRenderer.initLibs(); // Once is enough, but calling it again does nothing

		scene = new FoxScene(FlxG.width, FlxG.height);
		scene.scrollFactor.set();
		scene.environment.ambientLight = 0xFF404050;
		add(scene);

		cam = new FoxFPSCamera(0, 1.5, 4, 0xFF203040);
		cam.fov = 70;
		scene.foxCameras.push(cam);

		var orange = FoxMaterial.createBasic(["SOLID"]).setColor(0xFFFF8040);
		cube = new FoxModel(0, 1, 0);
		cube.addMesh(new FoxCubeMesh(1, 1, 1, orange));
		scene.add(cube);

		var gray = FoxMaterial.createBasic(["SOLID"]).setColor(0xFFC0C0C0);
		var floor = new FoxModel();
		floor.addMesh(new FoxQuadMesh(10, 10, gray, FoxQuadFace.Y));
		scene.add(floor);

		var sun = new FoxDirectionalLight(0, 0, 0, 0xFFFFFFFF, 1, true, 20);
		sun.setAngle(-50, 30, 0);
		scene.add(sun);
	}

	override function update(elapsed:Float) {
		super.update(elapsed);
		cube.angleY += 60 * elapsed;
	}
}
```

![An orange cube with a shadow over a gray floor](images/start.png)

`FoxFPSCamera` can be moved with WASD, Shift to go faster, and by dragging with the mouse or a finger.

`SOLID` is a [flag](materials.md#flags) for materials without a texture.

## How space works

- X goes right, **Y goes up** and Z goes **towards you**. A camera that isn't turned looks at -Z.
- The size of a unit is up to you. [Physics](physics.md) work best if it's a meter.
- `rotation` is in radians. `setAngle()`, `angleX`, `angleY` and `angleZ` are in degrees.
- Colors are Flixel's, with their alpha: `0xFFFF8040`.

## Files

Files are looked for in `assets/`:

| What | Where `"name"` is |
| --- | --- |
| Models, JSON and motions | `assets/name`, with the extension |
| `FoxTexture.fromImage()` | `assets/images/name.png` |
| `FoxTexture.fromImageRaw()` | `name`, the whole path with the extension |
| Shaders | `assets/shaders/name.glsl`, or `name.vert` and `name.frag` |

Friday Night Funkin' engines have their own folders for mods. Give foxlite the class that finds their files, it only needs a `getPath` function:

```haxe
FoxLoaderUtil.initPathClass(Paths);
```

## Changing the size

The scene is drawn at the size that you gave it, whatever the size of the window is. To change it:

```haxe
scene.setupBuffers(1920, 1080);
```

A smaller size is an easy way to make a game faster, scale the sprite up after that.

## Cleaning up

Destroying a scene destroys everything that's inside of it. Flixel does it when the state changes, if the scene was added to the state.

Textures, meshes and shaders loaded from files are kept in `FoxCache`, so loading them again is instant. They're freed when the state changes, unless you turn it off:

```haxe
FoxCache.instance.freeResourcesOnStateSwitch = false;
FoxCache.instance.freeResources(); // Now it has to be done by you
```

Next: [Objects and cameras](objects-and-cameras.md)
