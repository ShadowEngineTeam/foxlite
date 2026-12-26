<p width="100%" align="center">
<img src="assets/images/foxlite.png" alt="Foxlite logo" width="512" />
</p>

Foxlite is a hardware-accelerated 3D renderer made in Haxe that aims to leverage Flixel's and Lime's capabilities to beyond what's intended.
Its main feature it's its open and flexible rendering pipeline, designed to render from the simplest of scenes to full-on Forward+ graphics.

### Foxlite is still on its early stage!
Many things can change throughout its lifecycle, many things are way too simple or limited, and many things can break! If you want to request or add a feature, we welcome you to doing so!

## Features

- [x] ***Really easy setup:*** It takes inspiration from flixel's way of setting up scenes, plus my own ideas for less confusing code; It's very easy to get started!
 - [x] ***Multi-platform support:*** Runs anywhere. Mobile, web browsers, desktop environments and probably consoles aswell. It uses a comprehensive polyfill system to add parity between OpenGL and OpenGL ES.
 - [x] ***glTF Support:*** Foxlite supports most of the GLTF 2.0 specification, so you can load models, animations, armatures and lights! It also supports ***binary glTF (.glb)*** and ***embedded glTF***.
 - [x] ***Completely open Rendering Pipeline:*** About 90% of Foxlite is made of classes that use instanced implementations for rendering, meaning you can create custom classes and assign them to anything to suit your graphical needs.
 - [x] ***Dynamic lights and shadows, and.. Area lights?:*** Foxlite supports area lights... What?? What do you mean they can *"change shape"*? Area lights can indeed change their shape at runtime! Anywhere from a sphere, to a cube, to a cylinder to a hexagon and more!
 - [x] ***Cool Material system:*** Unlike Godot, Foxlite materials aren't determined by a shader, instead materials push values to *a* shader, this means you can swap shaders at any point and use the same material! Materials also include their own custom settable environment as well, such as sky textures and fog distances and colors!
	Materials are also part of Foxlite's batching system, meaning grouping meshes into the same material can help performance.
 - [x] ***Skeletal animations and instancing:*** Animated models and millions of polygons on screen!
 - [x] ***Motion vectors and Forward+ shaders:*** Want to go nuts and add motion blur and raytracing to your game? You're more than welcome to do so!
 - [x] ***Easy render pass system:*** Foxlite has a robust render pass system that's very easy to setup and work around it. It uses a similar approach to how ShaderToy and Minecraft Shaders have multiple buffer/composite stages, but you can filter what model to render on what stage aswell! (Psst, I heard you can also use a global material and shader for all objects in the render pass aswell)
 - [x] ***Custom Animation Engine:*** Made from the ground up, it's designed to be a very easy way of creating animations in Foxlite, this also includes ***Animation Layering*** and 3 mix nodes to suit the very basics! This animation engine can also be used to animate **any object** using its very handy linking system!

	*And for those who only want to use this animation engine and forget about the renderer, you can do it aswell! It's completely standalone!* 
 - [x] And more!


### TODOS
- [x] Attribute system rework (allow for custom attribute buffer types, [glTF 2.0 spec](https://registry.khronos.org/glTF/specs/2.0/glTF-2.0.html#meshes))
- [x] Cubemap rendering for passes and shadows as well (Point light and Area light)

	- Use a `FoxFramebufferCubemap` as the target of a pass to render everything around the camera, for reflections or a `FoxCubemapSky`
	- `light.shadow = true` works with all the lights
	- Models with `castColoredShadows` color the light that goes through them, like stained glass
- [x] Use a general texture projector system for shadows (reduces varying count for old GPUs)
- [x] LOD system (tessellation is not available, so it has to be done manually)

	- `model.generateLods()` makes them and uses them by how big the model is on the screen, you can also supply your own
- [x] Shape keys support for gltf models
- [x] Simplify custom shaders (QOL improvements like function overriding)

	- A single `shaders/<name>.glsl` with a `vertex` and/or `fragment` function, check [Shaders](docs/guide/shaders.md)
- [x] Frustum culling
- [x] Physics with [Bullet](https://github.com/bulletphysics/bullet3), only for native targets (C++)

	- `var world = new FoxPhysicsWorld(); scene.physicsWorld = world;` then `world.add(model, FoxPhysicsBodyType.DYNAMIC).addBox(1, 1, 1);`
	- Shapes are `addBox`, `addSphere`, `addCapsule`, `addHull` and `addMesh` (for static bodies), and sensors with `{sensor: true}`
	- `world.raycast(from, to)` finds bodies, `body.onHit`, `onContactBegin` and `onSensorEnter` tell when they touch
	- `world.addSoftBody(model)` makes cloth and soft things, `world.addRope(from, to)` makes ropes, and `attach(point, 0.01, body)` holds them
- [x] MikuMikuDance models with their physics, soft bodies too (only for native targets)
- [x] Away3D's AWD1/2 models support (`FoxAWDLoader.load`, with their material effects, cameras, skyboxes and projectors)
- [x] More model formats: FBX (only for native targets), VRM, PMX, PMD, DAE, STL and PLY (`FoxModelLoader.load`)
- [ ] Foxlite Godot export plugin

## Installation

It needs Haxe 4.3 or newer, and versions of Lime, OpenFL and Flixel that have bgfx:

```bash
haxelib git lime https://github.com/ShadowEngineTeam/lime
haxelib git openfl https://github.com/ShadowEngineTeam/openfl
haxelib git flixel https://github.com/ShadowEngineTeam/flixel
haxelib git hxcpp https://github.com/ShadowEngineTeam/libhxcpp
haxelib git foxlite https://github.com/ShadowEngineTeam/foxlite
```

On your `Project.xml`, under `<project>` add this line:

```xml
<haxelib name="foxlite"/>
```

## Guide

**[Read the guide](docs/guide/README.md)**, it goes from a first cube to physics, custom shaders and post-processing.

This version has things that the original foxlite doesn't, so the API docs of that one don't match. To make them for this one, install [dox](https://github.com/HaxeFoundation/dox) with `haxelib install dox` and run `docs/docs.sh`, or `docs\docs.bat` on Windows. They'll be in `pages`.

## Setting up for Haxelib (dev)

1. Clone this repository to a directory

2. On a terminal, type:

```bash

haxelib dev foxlite <your directory>

```

3. Include it in your haxeflixel `Project.xml` by adding `<haxelib name="foxlite"/>` under `<project>`
  

## License

  

FoxLite is free, open source software licensed under the [MIT License](https://github.com/dwdvIl/foxlite/blob/master/LICENSE)
