# Physics

[Guide](README.md) | Previous: [Rendering](rendering.md) | Next: [Performance and problems](performance.md)

Made with [Bullet](https://github.com/bulletphysics/bullet3), only for native targets. The classes are in `foxlite.physics`.

```haxe
var world = new FoxPhysicsWorld();
scene.physicsWorld = world;

world.add(floor, FoxPhysicsBodyType.STATIC).addBox(10, 0.1, 10);
world.add(crate).addBox(1, 1, 1);
```

A **body** moves a `FoxObject`, and starts where the object is. Its **shapes** are what others touch. They don't have to match the model, simple ones are faster.

Everything is in meters, kilograms and seconds. Things that are too small or too big don't move well.

## Bodies

| `FoxPhysicsBodyType` | |
| --- | --- |
| `DYNAMIC` | Falls and is pushed by others, the default |
| `STATIC` | Never moves, like the ground |
| `KINEMATIC` | You move it, and it pushes others. For platforms and doors |

Don't move the object of a body, tell the body instead:

```haxe
var body = world.add(crate).addBox(1, 1, 1);
body.setPose(new Vector3D(0, 5, 0)); // Somewhere else at once
body.setVelocity(0, 0, -3);
body.applyImpulse(0, 4, 0); // A push, like a jump
body.lock(false, false, false, true, true, true); // Can't turn, so a character doesn't fall over
```

| | |
| --- | --- |
| `gravityScale` | 0 floats |
| `linearDamping`, `angularDamping` | How quickly it stops |
| `bullet` | For small and fast things, so they don't go through others |
| `enabled` | |
| `destroy()` | Removes it, the object stays |

## Shapes

```haxe
body.addSphere(0.5);
body.addCapsule(0.4, 1.8); // Good for characters, its height has the round ends
body.addHull(model.meshes[0]); // Around a mesh, without its holes
ground.addMesh(model.meshes[0]); // The exact mesh, only for static bodies
```

A body can have many. Each one has options:

```haxe
body.addSphere(0.5, {
	density: 2, // Multiplied by its volume, it's the mass
	friction: 0.8,
	restitution: 0.6, // How much it bounces
	offset: new Vector3D(0, 1, 0)
});
```

## Moving all the time

Physics have their own rate, 50 times per second, whatever the frames are. Do what's continuous in `physicsUpdate`:

```haxe
class Platform extends FoxModel {
	public var body:FoxPhysicsBody;
	var time:Float = 0;

	override function physicsUpdate(dt:Float) {
		time += dt;
		body.moveTo(new Vector3D(Math.sin(time) * 3, 1, 0)); // For KINEMATIC bodies
	}
}
```

`applyForce(x, y, z)` is for pushing all the time, and `applyImpulse` for pushing once.

## Knowing when they touch

```haxe
body.onHit.add((other, point, speed) -> trace('Hit at $speed'));
body.onContactBegin.add(other -> trace("Touching"));
body.onContactEnd.add(other -> trace("Not anymore"));
```

A **sensor** doesn't stop anything, it only tells what's inside:

```haxe
var goal = world.add(new FoxObject(0, 0, -20), FoxPhysicsBodyType.STATIC).addBox(4, 4, 1, {sensor: true});
goal.onSensorEnter.add(other -> if(other == body) trace("You win!"));
```

`other.object` is the object of a body.

### What touches what

Each shape has the bits of what it is, and the ones of what it touches:

```haxe
final PLAYER = 2, ENEMY = 4;
body.addSphere(0.5, {category: PLAYER, mask: ~PLAYER}); // Goes through other players
```

## Raycasts

They find what's between two points:

```haxe
var hit = world.raycast(new Vector3D(0, 10, 0), new Vector3D(0, -10, 0));
if(hit != null) trace(hit.point, hit.normal, hit.body.object.name);
```

What's under the mouse:

```haxe
var x = FlxG.mouse.viewX / FlxG.width * 2 - 1, y = 1 - FlxG.mouse.viewY / FlxG.height * 2;
var to = cam.getWorldSpace(new Vector3D(x, y, 1, 1));
to.project();
var hit = world.raycast(cam.globalPosition, to);
```

## Cloth and ropes

The vertices of a mesh move on their own, so it needs enough of them:

```haxe
var flag = new FoxModel(0, 3, 0);
flag.addMesh(new FoxQuadMesh(2, 1, material, FoxQuadFace.Z, null, 20, 10));
scene.add(flag);

var cloth = world.addSoftBody(flag, {mass: 0.5});
cloth.attach(new Vector3D(-1, 3.5, 0)).attach(new Vector3D(-1, 2.5, 0)); // To the pole
cloth.applyImpulse(0, 0, 0.1); // Wind, in physicsUpdate()
```

```haxe
var rope = world.addRope(new Vector3D(0, 5, 0), new Vector3D(0, 2, 0), 0.05, material);
rope.attach(new Vector3D(0, 5, 0)); // To the air
rope.attach(new Vector3D(0, 2, 0), 0.01, body); // To a body
scene.add(rope.model);
```

`{keepShape: 0.2}` makes something soft like jelly. They don't touch other cloths and ropes.

## Speed and precision

| | |
| --- | --- |
| `world.setGravity(0, -9.81, 0)` | |
| `world.updateRate`, `world.timeStep` | Steps per second, and how long each one is. Change both: `100` and `1 / 100` |
| `world.subSteps` | More of them is more stable but slower, 4 by default |

Next: [Performance and problems](performance.md)
