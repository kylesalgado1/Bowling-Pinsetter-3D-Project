class_name PhysicsLayers
extends RefCounted
## Collision layer bits used by the Track 3 scenes (one place, so scenes agree).

## Lane, pinsetter, environment: everything static or kinematic from the GLBs.
const WORLD: int = 1 << 0
## Bowling pins (22 rigid bodies, SPEC section 6: pins travel the whole pin path).
const PINS: int = 1 << 1
## Bowling balls.
const BALL: int = 1 << 2
## The walking player.
const PLAYER: int = 1 << 3
## Trigger volumes (foul line, gutters, ball detector, pit collector). Areas only.
const SENSORS: int = 1 << 4
## The bowler's sliding foot: the only body the foul line sensor sees.
const FOOT: int = 1 << 5
## The pinsetter table's parts (holders, tongs, detector plates). Pins do not collide with them:
## the GLB's convex hulls of the table enclose the space each pin stands in, so a set pin would be
## knocked over by its own holder as the table rises. The table moves pins only by carrying them
## (PinDeck grip and holders). gameplay_assumption.
const TABLE: int = 1 << 6
## A pin the machine carries (table grip, pin holder, path, distributor). It belongs to the
## table's motion like the table itself, so free pins do not collide with it (same reason as
## TABLE). gameplay_assumption.
const CARRIED_PIN: int = 1 << 7
## A grab handle: the collider of an object a fault left wedged in the machine (StuckObject). Only
## the interaction ray sees it (nothing has it in its mask): it is there to be pointed at and
## grabbed, never to push or hold anything. gameplay_assumption.
const PICKABLE: int = 1 << 8
## A loose item the mechanic took out of the machine (StuckObject debris): it falls and rests on
## WORLD floors; pins, balls and the player do not collide with it (it never joins the pins'
## physics or PinDeck's counts). gameplay_assumption.
const LOOSE: int = 1 << 9
## The seamless contact plane used only by the rolling ball (BowlingLane).
const ROLLING_SURFACE: int = 1 << 10
## Exact walking collision for machine parts with a separate pin-contact hull.
const WALK_DETAIL: int = 1 << 11
## What the interaction ray may hit (components are on WORLD and TABLE; props and pins too).
const INTERACTION_MASK: int = WORLD | TABLE | PINS | CARRIED_PIN | BALL | PICKABLE | LOOSE
