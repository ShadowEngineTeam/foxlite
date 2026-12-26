# Lights and shadows

[Guide](README.md) | Previous: [Materials](materials.md) | Next: [Animation](animation.md)

Materials made with `createBasic` get lights. Lower the `ambientLight` first, it's white by default and hides them:

```haxe
scene.environment.ambientLight = 0xFF202020;
```

## The lights

```haxe
var sun = new FoxDirectionalLight(0, 0, 0, 0xFFFFF0E0, 1);
sun.setAngle(-50, 30, 0);
scene.add(sun);

var lamp = new FoxPointLight(0, 3, 0, 0xFFFFC080, 2, 10); // 2 of energy, reaches 10 units
scene.add(lamp);

var flashlight = new FoxSpotLight(0, 2, 5, 0xFFFFFFFF, 3, 20, 1, 30); // A cone of 30 degrees
scene.add(flashlight);

var tube = new FoxAreaLight(0, 2, -3, 0xFF80C0FF, 1, FoxAreaLightShape.BOX, 5);
tube.setBox(3, 0.1, 0.1);
scene.add(tube);
```

| Light | |
| --- | --- |
| `FoxDirectionalLight` | The sun. Its position doesn't matter, only its angle |
| `FoxPointLight` | Goes everywhere, like a lamp |
| `FoxSpotLight` | A cone, `angle` is how wide it is |
| `FoxAreaLight` | A shape that glows: `setBox`, `setSphere`, `setTorus`, `setCappedTorus`, `setLink` or `setHexagonalPrism` |

Like cameras, lights that aren't turned point at -Z, and an X angle of -90 points down.

- `energy` is how strong it is, and `colorHex` its color.
- `range` is how far it reaches, and `attenuation` how quickly it gets weaker.

A material can get 4 directional, 16 point, 8 spot and 8 area lights at once, the [flags](materials.md#flags) change it. To choose which ones it gets:

```haxe
material.lights = [lamp];
```

## Shadows

```haxe
sun.shadow = true;
sun.shadowDistance = 40;
```

They work with all the lights. The scene is drawn again for each one: once for directional and spot lights, and 6 times for point and area lights.

| | |
| --- | --- |
| `shadowOpacity` | How dark it is, from 0 to 1 |
| `shadowBlur` | How soft its edges are |
| `shadowBias`, `shadowNormalBias` | Raise them if there are stripes on what's lit, lower them if shadows are apart from what makes them |
| `shadowDistance` | Only in directional lights, how many units around the camera have shadows. Smaller is sharper |

The quality depends on the size of the shadow maps of the camera:

```haxe
cam.lightData.directionalLightShadowMapSize = 2048; // 1024 by default
cam.lightData.spotLightShadowMapSize = 1024; // 512 by default
cam.lightData.pointLightShadowMapSize = 1024; // For each of the 6 sides, 512 by default
```

Use powers of 2. They share a big texture, so the bigger they are, the fewer shadows fit. The log says when one doesn't.

To leave a model out:

```haxe
model.castShadows = false;
```

## Colored shadows

Light that goes through a model with `castColoredShadows` gets its color, like stained glass:

```haxe
var pane = FoxMaterial.createBasic(["SOLID"]).setColor(0x80FF2020);
pane.blendMode = FoxBlendMode.MIX;
pane.depthWrite = false;

var glass = new FoxModel(0, 1, 0);
glass.addMesh(new FoxQuadMesh(2, 2, pane));
glass.castColoredShadows = true;
scene.add(glass);
```

![Light through panes of colored glass](images/colored-shadows.png)

The more opaque the material is, the more it colors the light. The colors of many panes are multiplied.

Next: [Animation](animation.md)
