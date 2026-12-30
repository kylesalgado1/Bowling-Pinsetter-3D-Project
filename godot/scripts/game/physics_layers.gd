class_name PhysicsLayers
extends RefCounted
## Collision layer bits used by the Track 3 scenes (one place, so scenes agree).

## Lane, pinsetter and environment steel, including the moving rigid links.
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
## The pinsetter table's parts (holders, tongs, detector plates). Scoring pins skip them:
## the GLB's convex hulls of the table enclose the space each pin stands in, so a set pin would be
## knocked over by its own holder as the table rises. The table moves pins only by carrying them
## (PinDeck grip and holders). Handled service pins still hit the table.
const TABLE: int = 1 << 6
## Pins in the table grip or holders, isolated during the stroke like TABLE.
## Pins on the elevator, belts, shark and distributor remain on PINS.
const CARRIED_PIN: int = 1 << 7
## A grab handle: the collider of an object a fault left wedged in the machine (StuckObject). Only
## the interaction ray sees it (nothing has it in its mask): it is there to be pointed at and
## grabbed, never to push or hold anything. gameplay_assumption.
const PICKABLE: int = 1 << 8
## A loose item the mechanic took out of the machine (StuckObject debris): it falls and rests on
## WORLD floors. Single-pin debris also contacts other pins and balls but
## is outside the inventory. The shark uses the actual deck pins instead.
const LOOSE: int = 1 << 9
## The seamless contact plane used only by the rolling ball (BowlingLane).
const ROLLING_SURFACE: int = 1 << 10
## Exact walking collision for machine parts with a separate pin-contact hull.
const WALK_DETAIL: int = 1 << 11
## Supplemental pin contact at the shark belts and flexible pit curtain.
## Separate from WORLD so neither walking nor ball delivery is obstructed.
const PIN_CONTACT: int = 1 << 12
## Narrow queries for the moving count rod and the fin during guided feed.
const SHARK_ROD: int = 1 << 13
const SHARK_FIN: int = 1 << 14
## Pins in the hands can stop other pins without intercepting the aim ray.
const HELD_PIN: int = 1 << 15
## The moving plank stays solid to balls throughout both strokes.
## Its WORLD/TABLE bit still changes to let swept pins clear the pit.
const SWEEP_BOARD: int = 1 << 16
## Rear lip of the ball accelerator. The aiming ray can still reach the ball.
const BALL_STOP: int = 1 << 17
## What the interaction ray may hit (components are on WORLD and TABLE; props and pins too).
const INTERACTION_MASK: int = WORLD | TABLE | PINS | CARRIED_PIN | BALL | PICKABLE | LOOSE
