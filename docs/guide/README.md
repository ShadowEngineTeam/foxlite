# Foxlite guide

Everything you need to put 3D in a HaxeFlixel game with foxlite, from a first cube to your own shaders and render passes.

| Page | What's in it |
| --- | --- |
| [Getting started](getting-started.md) | Installing it, a first scene, how space works, cleaning up |
| [Objects and cameras](objects-and-cameras.md) | Moving things, parents, groups, layers, cameras, Flixel sprites and sounds in 3D |
| [Models](models.md) | Loading files, your own meshes, levels of detail, avatars and MikuMikuDance |
| [Materials](materials.md) | Colors, textures, transparency, reflections, fog, skies, lines, JSON materials |
| [Lights and shadows](lights-and-shadows.md) | The four lights, shadows, colored shadows |
| [Animation](animation.md) | Playing, making and mixing animations |
| [Instancing](instancing.md) | Drawing thousands of copies of something |
| [Shaders](shaders.md) | Changing how things look with GLSL |
| [Rendering](rendering.md) | Passes, post-processing, mirrors, split screen, reading pixels |
| [Physics](physics.md) | Bodies, shapes, contacts, cloth and ropes |
| [Performance and problems](performance.md) | Making it faster, and what to check when something looks wrong |

If you're new, read the first two pages in order. The others can be read when you need them.

## About the examples

They are parts of a state, like the one in [Getting started](getting-started.md). `scene`, `cam`, `model` and `material` are a `FoxScene`, a `FoxCamera`, a `FoxModel` and a `FoxMaterial` that were made before.

These imports cover most of them:

```haxe
import foxlite.*;
import foxlite.animation.*;
import foxlite.extras.*;
import foxlite.group.*;
import foxlite.lights.*;
import foxlite.loaders.*;
import foxlite.material.*;
import foxlite.mesh.*;
import foxlite.renderer.*;
import foxlite.sky.*;
import foxlite.texture.*;
import openfl.geom.Vector3D;
```
