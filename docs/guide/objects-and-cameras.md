# Objects and cameras

[Guide](README.md) | Previous: [Getting started](getting-started.md) | Next: [Models](models.md)

Models, lights, cameras, bones and groups are all a `FoxObject`, so they're moved in the same way.

## Moving

```haxe
model.setPosition(0, 1, -3);
model.y += 0.5;
model.setAngle(0, 90, 0); // In degrees
model.rotation.y = Math.PI / 2; // The same, in radians
model.setScale(2, 2, 2);
model.pivot = new Vector3D(0, 1, 0); // It's turned and scaled around this point
```

In HScript, `+=` may not work with `angleX`, `angleY` and `angleZ`. Write `model.angleY = model.angleY + 10` there.

## Parents and groups

An object with a parent moves, turns and scales with it. A `FoxObjectGroup` is the easiest way to do it:

```haxe
var car = new FoxObjectGroup();
var wheel = new FoxModel(1, 0, 0);
car.add(wheel);
scene.add(car);

car.setPosition(0, 0, -10); // The wheel goes too
```

Objects can be found by their `name`, which model files fill in:

```haxe
var door:FoxObject = car.getFirstByName("Door");
```

You can also set `parent` yourself. Add the parent to the scene before its children, so it's updated first.

### In the world

`position` is inside the parent. `globalPosition`, `globalRotation` and `globalScale` are in the world, and can be changed too:

```haxe
var where = wheel.globalPosition;
wheel.globalPosition = new Vector3D(0, 5, 0); // It goes there, wherever the car is
```

Set the whole vector: changing only the `x` of what they return does nothing. They have the values of the last time the object was updated.

## Showing and hiding

| | |
| --- | --- |
| `visible` | If it's drawn |
| `active` | If it's updated |
| `scene.remove(object)` | Takes it out, it can be added again |
| `object.destroy()` | Frees it |

## Layers

They choose which cameras see which models, like a minimap that only shows some things. Each layer is a bit, from 0 to 31, and everything starts in layer 0:

```haxe
model.layers = FoxLayer.layer(1);
cam.modelLayers = FoxLayer.get([0, 1]); // This camera sees both layers
```

## Cameras

```haxe
var cam = new FoxCamera(0, 2, 5, 0xFF000000);
cam.setAngle(-15, 0, 0);
cam.fov = 70;
cam.far = 200;
scene.foxCameras.push(cam);
```

| | |
| --- | --- |
| `fov` | How much it sees, in degrees. 90 by default |
| `near`, `far` | Nothing closer or farther than this is drawn. Keep them as tight as you can, it makes the depth more precise |
| `bgColor` | The background. It's transparent by default, so the sprites behind the scene can be seen |
| `orthogonal` | Without perspective, then `fov` is how many units it sees |
| `environment` | [Fog, sky and ambient light](materials.md#environment) only for this camera |

These two come with controls:

- `FoxFPSCamera` walks around. Set `inputDir` for a gamepad or touch buttons, or `enableControls = false` for cutscenes.
- `FoxOrbitCamera` turns around the center, the mouse wheel changes its `distance`.

### Between the screen and the world

```haxe
// Where something is on the screen, for a name tag
var point = cam.getFlixelScreenPoint(model.globalPosition, FlxG.width, FlxG.height);
nameTag.setPosition(point.x, point.y);
point.put();
```

To click on things, use the [raycasts of physics](physics.md#raycasts).

## Flixel in 3D

`FoxFlxSprite` puts a `FlxSprite` in the world with its animations. Update the sprite yourself, or add it to the state with `visible = false`:

```haxe
var sprite = new FlxSprite();
sprite.makeGraphic(100, 100, 0xFFFF0000);
var flat = new FoxFlxSprite(sprite);
flat.setPosition(0, 1, 0);
scene.add(flat);
```

A pixel is `pixelSize` units, 0.01 by default. Its position is the one of its top left corner, like in Flixel. It gets lights and shadows, to have the same colors as the sprite use another material:

```haxe
var flat = new FoxFlxSprite(sprite, FoxMaterial.createMinimal());
```

It's in `foxlite.flixel`, like these:

- `FoxDirectionalSound` makes a `FlxSound` get quieter and pan with the distance to the camera. Only mono sounds can pan.
- `FoxRenderMetrics` shows how much is being drawn, add it to the state.

```haxe
var engine = new FoxDirectionalSound(sound);
engine.range = 50;
engine.parent = car;
scene.add(engine);
engine.play();
```

Next: [Models](models.md)
