# Pinsetter maintenance in the simulator

These are game controls and simulated checks. Real equipment requires the applicable
Brunswick instructions and site safety procedures.

## Use field service

As the mechanic, press **E** on a supported mounting and open **F → Field service**.
The [meter and connector guide](../docs/FIELD_SERVICE.md) explains the test points,
voltage logging, Sandbox exercises and linked failures. Use the
[drive workshop guide](../docs/MECHANICAL_SERVICE.md) for belt tension,
motor brakes, bearings and table support. All actions are virtual.

## Choose the difficulty

| Level | What happens in the simulator |
|---|---|
| Beginner | Guided repairs allow skipped steps. |
| Intermediate | You can still proceed. An amber reminder and a running count show where you skipped safety steps. |
| Expert and Expert Challenge | Set the lane to STOP with either stop switch for service. Crossing the front beam trips the pair. |

At every level, **Field service** requires a stop before making changes.
Stop both lanes before working on AS or P1 in Field service or gripping
a ball in the shared accelerator. Each lane accepts either the NEXGEN
switch or the rear mechanic’s stop. A fault display alone does
not change the stop switches. The simulator lets you leave **MAIN POWER**
on and omit lockout, including on Expert. This is a gameplay simplification.
The [Brunswick CE manual](../docs/GS_TRACEABILITY.md#configuration-and-evidence)
describes separate guarding and isolation procedures for actual equipment.

To change the level during a session, press **Esc**, choose the difficulty and
click **Apply level**. Expert Challenge stays on Expert. Saving preserves the
difficulty, Intermediate audit count and repair progress. The audit has no
score penalty. At every level, you can press **SET** or **RESET** to retry
any code without logging an inspection or repair. If you used the power
controls, restore them before restarting.

## Start a practice shift

Select **Fault settings** in the menu or press **F6**. Save a profile
and start Bowling Center Operations or Sandbox as a mechanic. With automatic
practice on, each machine starts cycling at a different time. Use the
[practice guide](../docs/FAULT_PROBABILITIES.md) for a repeatable four-lane
exercise. The F6 journal can hide causes until you finish the repair.

## Read the two red lamps above a lane

They sit in the bottom right corner of the masking unit.

| Lamps on the masking unit | The lane |
|---|---|
| Left | waits for the first throw |
| Left and right | waits for the second throw |
| Right | belongs to the mechanic: it shows an error, a stop switch is off, it is being repaired or tested, or it has not been started again |
| None | is off |

During a repair the right lamp stays on while you cut the power, until the machine runs again.
The other lane of the pair loses the same power, so both of its lamps go dark. With a padlock on
the main switch and no error on either lane, both lanes of the pair show the right lamp.

![Lane 01 waits for a first throw, lane 02 for a second one, lane 03 is under repair and lane 04 is off](../docs/reports/images/ball_lights.jpg)

## Set or reset pins

Aim at the lane's control on the catwalk or at the rear of the machine and press **R**. **N** also opens the lane 01 panel. Wait for the machine to finish its stroke.

At the rear, look beside the elevator. The **NEXGEN** toggle faces the walkway and mirrors the STOP/RUN switch on the catwalk. The side facing the ladder has **SET** at the top, **RESET** in the middle and the independent mechanic's stop switch at the bottom.

For **MAIN POWER**, face the machines from the rear grating. The cabinet to the right of
lane **01** serves **01/02**. The one to the right of **03** serves **03/04**. The emergency
stop and blue **RESTART** button are on that cabinet. **PHOTO RESTART** stays below
the odd lane’s rear controls beside the ladder.

![The 01/02 power cabinet on the right side of lane 01, clear of both red plates](../docs/images/gs-side-power.jpg)

![Rear controls on lane 01 with the two buttons and both switches visible](../docs/images/gs-rear-controls.png)

- **SET** repeats the last standing pin combination. If only the 10-pin stood after ball one, SET puts just that pin back. Without a previous leave, it sets ten.
- **RESET** sweeps and sets all ten on a ready machine. Neither key advances the score. Use SET to return to the spare before bowling the second ball.
- When the panel shows **Retry** and a code, either key tests the machine again. The display shows the fault it detects, even if the code has changed.

## Restart a stopped lane

Either stop switch turns off the machine and its pin light. They stay off when you return the switch to **RUN**.

1. Leave the machine. If you switched off **MAIN POWER**, remove any lockout with **K** and restore power with **R**. If the panel asks for a restart, press **PHOTO RESTART** when prompted, then the blue **RESTART** on the rear safety panel.
2. Return both the mechanic's switch and the **NEXGEN** switch to **RUN**. If **PF** appears while **NEXGEN** is already at **RUN**, move it to **STOP** and back to **RUN** once. **PF** can remain on the display until you press a start key.
3. With power ready and both switches at **RUN**, press **SET** or **RESET** at the rear box or on the catwalk. If the controller detects a fault immediately, the code reappears and the pin light stays off.

For a timed retry the machine and pin light come back on while the controller watches the sensors. If the problem persists, the machine stops and the light goes out again. EL allows 5 seconds and EJ allows 6 seconds for an elevator pulse. Training gives 01–10 and 50–59 40 seconds. Manual gives holders 90 seconds and evaluates detector misses at the diagnostic sample. In Manual mode, a repaired holder or elevator waits for a switch closure or an EC pulse before verification can pass. A [BA jam](#ba-and-the-shared-accelerator) can trip again after 4 seconds of powered blockage.

Either key resumes a paused cycle. If the machine was idle, **SET** restores the last leave and **RESET** sets a full rack. After a pair power cut, restart each lane separately.

## Find the J1 pin in the simulator

Choose **Mechanic Training → J1 → Pin in the table → Start as mechanic** to begin with a jammed pin. Starting as the bowler triggers the jam on your first ball.

1. Facing down the lane, look under the back-left corner of the setting table above the 7-pin spot. The stuck pin angles down through the opening. On Beginner, tap **C** twice to crawl and aim up at its striped neck. You can also crouch on the ramp beside the table.
2. When the prompt reads **Grab stuck pin**, press **E**. Put the pin down away from the table and leave the machine.
3. With power ready and both switches at **RUN**, press **SET** or **RESET**. Each press rechecks TS1. If the display reports **J1 detected again**, the machine and pin light stay off. You can retry without cycling either switch.

The other J1 buttons, **Random** and the other modes can produce J1 from an adjustment or an electrical fault. If there is no obstruction, inspect the TS1 mechanism, switch and wiring in the simulator.

## Clear code 75 in the simulator

The sweep is the red bar across the front of the lane. A ball or pin in its path can keep it from coming down. A ball that bounces away can leave the guard free to finish lowering.

1. On Expert, use **R** to set the affected lane to **STOP** at its rear box or on the catwalk. Wait for motion to stop.
2. At the front of the lane, tap **C** twice to crawl under the catwalk. Aim at the trapped ball or pin and press **E**. For a hidden pin, aim at the bar just above it, press **E** to lift the bar and press **E** again to pull the pin out.
3. Use **E** to place a ball on the pit belt or put a pin down clear of the sweep. A ball that hit the sweep stays in the scene through a change of role. It can roll to the door while the lane is off. Restart the lane to send it back to the rack.
4. To check the other side, face the middle of the stationary bar with empty hands. Press **J** when the crossing prompt appears. Leave the machine and follow the [restart steps](#restart-a-stopped-lane) for each stopped lane.

With nothing under the bar, look at where it stands. A bar that stayed up has a dead release solenoid or broken solenoid wiring. A bar that lies all the way down has a broken wire at the G switch. Test these parts from the side aisle beside the distributor ([list](#test-the-part-behind-a-code)).

## Take a pin from the machine

In mechanic mode, aim at an exposed pin and press **E**. You can take a pin
from the elevator, belts, distributor, table holders or tongs while the
simulated machine is moving. On Beginner and Intermediate you can reach
these pins from farther away. Press **E** to drop a pin or **left click** to toss it.
At a teal sock chute marker, **right-click** or press **Q** to align and
feed the pin. The hand turns the pin from its current grip, steadies it
at the opening and lets gravity take it. Repeat the input to cancel
before release. In close-up, use **Q**.

![The glove lining up a pin with the right sock chute during an EL stop](../docs/images/gs-sock-reach.png)

The pin stays part of its lane's supply of 22. Put it back on that lane's pit
transport band or upper belts to return it to circulation. Once your pin clears
an empty holder, the pin that waits in the slot right above it drops in. Without
one, the number of the holder comes up as a code after 40 seconds (90 in Manual
timing). The extra pins that ride round fill the first open slot on their way.
Put the pin back and press **SET** or **RESET**. Standing pins that count toward
the score stay on the deck.

## Kick the pit board in the simulator

The dark board across the back of the pit stops a thrown ball from
entering the pin elevator. Pins lying flat can pass underneath.

In mechanic mode, stand on the rear grating with empty hands. Look
through the opening beside the elevator guard and aim just above the red
plate. Step within 0.95 m of the board. When **Kick pit board** appears,
press **R**, **left click** or **D-pad right**. On Expert, set that lane
to **STOP** and wait for the belt to stop first.

![The crosshair on the back of the pit board, above the red feed plate](../docs/images/gs-pit-board-kick.png)

The board swings into the pit. A ball against it can rebound and knock
loose a trapped pin. With the belt running, the pin can roll underneath
to the elevator and the ball can move sideways to the accelerator door.
If the lane is stopped, [restart it](#restart-a-stopped-lane) to resume
feeding. A pin already caught behind the board may need a separate
[red plate kick](#kick-a-red-elevator-plate).

## Look over the ball cushion

1. In mechanic mode, stand on the rear grating with empty hands. Line up
   with either opening beside the elevator. Aim at the dark board or the
   red plate below it. Step closer until **Look over cushion** appears.
2. Press **V** or click the right stick. Look around with the mouse or
   right stick. **W** leans farther in and **S** backs out. Your feet
   stay on the grating.
3. Aim at an exposed pin or ball and **left click**, or press controller **A**.
   **E** works too.
   For a ball already moving through the shared return, set **both lanes
   to STOP** and let the ball settle. Use the mini door for a ball inside
   the accelerator.
4. Let the item lift clear of the belt, then hold **S** to bring it back
   over the board. If it catches, adjust your aim or lean forward to
   reposition it. Press **E** to let go, or **left click** again to toss it. Back out all the way or
   press **V** to leave the view.

![Looking down over the cushion with the crosshair on a loose pin on the gray belt](../docs/images/gs-pit-reach.png)

## Kick a red elevator plate

In mechanic mode, stand at the back of the lane with empty hands. Aim low
at either red plate beside the elevator guard. Get within 0.95 m and press
**R**, **left click** or **D-pad right** when **Kick red plate** appears.
On Expert, set the lane to **STOP** first, wait for motion to stop and
[restart the lane](#restart-a-stopped-lane) after the kick.

A centered pin rolls straight toward the elevator. A side pin can ride
against the angled red plate and roll inward. Pins can bump or pile up
here. When one slips off the pile, the moving belt brings it back for
another pass. Each empty shovel scoops up one pin from the steel ramp.

Kick the plate on the side where the pin is stuck. If a pin is balanced
on the very top edge, a kick can knock it behind the plate. To lift it
by hand, tap **C** to crouch on the grating, aim at the exposed pin and
press **E**. For a pin on the far side of the board,
[look over the cushion](#look-over-the-ball-cushion).

Watch the marks on the pins as they land. A glancing hit can send a pin
sideways, and its head can swing around as the belt catches the belly.
A blocked pin can keep rolling in place. After it clears the red plate,
its speed and spin determine how quickly it rolls down the ramp.

## Free a shark jam in the simulator

EL means the pin count switch has stayed closed for five seconds. A switch or wiring fault can also cause EL with no pin present. The diagnosis comes from the [GS-Series troubleshooting manual](https://brunswickbowling.nyc3.cdn.digitaloceanspaces.com/production/document-library/Service-Manuals/Pinsetters/GS/BB_Service_Service-Manuals_GS-Service-Manual-Troubleshooting_47-902739-000.pdf), pages 6-5 and 6-12. The two crossed pins and the hand motions are simulation choices.

Look from the elevator toward the entrance to the shark fin. In a guide jam, a pin sticks back across the feed and blocks the next pin. The waiting pin holds up the white count rod. A pin resting on top of the fin alone leaves the feed clear. If the rod stays up with no pin touching it, select the pin count switch with **E** and choose **F → Inspect**. A binding switch can be adjusted in the simulator with **F → Adjust**. Press **I** for the remaining EL checks.

1. On Beginner and Intermediate, stand beside the distributor and press **E** while aiming at either trapped pin or the nearby guide. Aiming at the guide takes the waiting pin first. Pulling the leading pin first lets the waiting pin settle onto the belts. On Expert, stop the affected lane in the simulator and get close enough to reach the pin directly.
2. Use **E** to put the pin down or **left click** to toss it while aiming. Each pin can bounce, turn, hit a guard or knock into the other pin. If the pin has no room to clear the machinery, move back before releasing it.
3. Return each pin to the same lane's pit transport band or upper belts. A stopped belt leaves the pin loose. A pin resting against a rail can be picked up again. The switch stays closed until both pins are clear. On Beginner and Intermediate, pulling both pins before the five seconds expire prevents the stop. If EL has already appeared, leave the machine and [restart the lane](#restart-a-stopped-lane) with **SET** or **RESET**.

The two jammed pins come from the lane's 22. A running belt takes over on physical contact and guides the pin along the machine path. Returning a pin downstream of the count switch skips that switch. The pit curtain absorbs impacts as a fixed surface. Saving during a repair preserves which pin remains jammed. As with the other loose lane pins, loading rebuilds the rack and circulation inventory without replaying a throw in flight.

## Free a pin stuck in the elevator

**EJ** comes up when a pin keeps the elevator from moving for six seconds. Look in two places:

- **Underneath.** A pin lies across the lower shaft, and a shovel coming down the back presses on it.
- **At the top.** A rising shovel presses a pin against the gray bracket. A pin can also hang in the corner behind it.

1. Set the lane to **STOP**. Expert requires it.
2. Take off the [rear elevator guard](#select-and-service-a-part) with **E** and put it down on clear floor.
3. Aim at the pin and press **E**. The shovel that holds it covers most of it from behind. You can aim straight through its fingers. Pull with the mouse or with the wheel, and turn it with the right mouse button. If a shovel holds it, the elevator turns back a little while you pull.
4. A pin from underneath comes out through the rear opening. A pin under the top bracket cannot pass the frame. Once it is loose, let go with **E**. It drops onto the next shovel and rides up after the restart.
5. Refit the guard first. With the guard off, a pin that you put back can catch under the raised shutter.
6. Set the lane to **RUN** and press **SET** or **RESET**. A restart alone does not free a stuck pin.

The manual has the mechanic turn the elevator back for a flipped shovel (`bb_om_47_902005_gbr`, p. 38). That it also loosens a stuck pin is a gameplay assumption.

## Walk the route

1. Press **M** for mechanic mode. Use **WASD** down the left aisle to the rear
   grating. The red ladders serve **01/02** and **03/04**. The guard between
   02 and 03 closes the division between pairs.
2. For repairs, aim at the lane's switches and press **R** to operate them.
   To practice a power cycle, use **R** on the pair's **MAIN POWER**
   switch. With the switch off, **K** or the action menu applies or removes
   the optional lockout device. In the simulator you can use the ladders
   and climb back onto the front catwalk while the machine runs.
3. Face the ladder with empty hands. Press **Space** to climb. On the landing,
   press **B** to turn sideways. The normal body cannot pass between the
   frames. Walk along the tread above the accelerator. Mouse look stays free
   while climbing, turning and walking.
4. Turn onto the numbered front catwalk. With empty hands at the striped
   edge, press **J** for **Climb Down**. Facing the blue panel, you can also
   use **Space** or the right shoulder button. You land in a crawl.
   Move under the machinery with **WASD**. Walking off the edge still works.
   Tap **C** a third time to stand when clear. **Shift** stands directly from a crouch.
5. Crawl back to the opening with your hands free. Look up at the red edge
   and press **E** for **Climb Up**. You can stay low without pressing **B**.
   If you’re already standing or crouching, look down at the same edge.
   The mechanic automatically tucks in to fit the opening.
   The game checks your reach, handholds, headroom and landing, then checks
   for new obstacles throughout the climb. On Intermediate a beam crossing adds one audit reminder.
6. Use either pair's walkway to return. Normal walking resumes automatically
   at a clear exit. Face the rear aisle and press **Space** to descend.
   The short red steps at lane 01 also connect the catwalk to the side aisle.

Change **Toggle Sideways Movement** in the controls menu. **Esc** cancels
rebinding and **Reset** restores **B**. The binding persists in
`user://controls.cfg`.

![Climb Down prompt at the striped edge of the front catwalk](../docs/images/gs-climb-down.png)

## Select and service a part

Aim the dot and press **E** to select a part. A second press on that part
selects its registered parent when available. Open **F** for actions.
The usual hand limit is 1.10 m from the player's eye. Some controls on the
playable lane can also be operated remotely. A display can be read at a distance.

Keep the dot on the visible mounting and open
**F → Mounted parts** to reach behind it. This models reaching around a
small fitting. The visible surface and the part must both be within reach.
The menu stays on the same machine and station and never chooses the cause
for the player. Each action still goes through the simulation's repair rules.

| Visible mounting | Fittings |
|---|---|
| Pin holder or detector plate | Same station's solenoid and switch |
| Switch B, C or D | Switch A and magnetic activator on the same cluster |
| Sweep release | Release solenoid and G switch on the same lane |
| Square shaft or tong clutch | Tong drive gears |

Removable covers still have to come off. Aim at the cover and use **E** to
pick it up. Aim at a clear surface and press **E** again to set it down.
For the rear elevator guard, look down at the panel on the floor and press
**E** to pick it back up. Face the empty mount and press **E** to refit it.
After loading a save, look behind that lane on the mechanic room floor.

### Test the part behind a code

One code can come from different parts. In Mechanic Training each cause has its own button, and **Random** leaves it to you to find the one that is broken. Nothing in the way? Test the parts below with the ohmmeter (**F → Measure**). Use **F → Replace** on the part that reads `shorted` or `open_circuit`, and **F → Connect** on a loose plug.

| Code | Also test | Where you reach it |
|---|---|---|
| 01–10 | Holder switch, holder solenoid | Under or beside the table: **E** on the detector plate with the number of the code, then **F → Mounted parts** |
| P0 | OOR switch | Platform over the shared ball return |
| P0, 67 | OOR wiring | Crouched on the distributor |
| 60 | Table motor | Side of the table, standing |
| 60, 70 | A switch wiring | Under the table |
| 61, 62, 71 | B or C switch wiring | Platform over the shared ball return |
| 63, 73 | D switch wiring | Under the table |
| 64 | Sweep motor and its plug | Side aisle beside the distributor |
| 64 | Sweep motor wiring | Front catwalk |
| 64 | SM switch wiring | Under the table |
| 65, 75 | G switch wiring | Side aisle beside the distributor |
| 66 | Spotting tong solenoid | Crouched beside the table |
| 66, 76 | ST switch wiring, ST switch plug (76) | Under the table |
| 75 | Release solenoid and its wiring | Side aisle beside the distributor, standing |
| 90 | SM switch, when the sweep already stands at the front | Under the front of the table, near the sweep drive |

The repair guide (**I**) lists the same steps for the code on the display.

### Code 65 and the G switch

The simulator reports 65 when the controller reads the sweep as down while it expects the sweep to be up.

1. On the numbered front catwalk, face the pins and crouch with **C** near the left side of the affected lane. Look down at the [bracket just below the sweep release](../docs/images/gs-65-switch.png).
2. Press **E** on the G switch bracket and open **F**. If you selected the release, keep aiming there and choose **Mounted parts → G switch**. If you selected the wire, press **E** again on it to select its parent switch.
3. In Beginner, choose **Equip ohmmeter**. At any level, you can cycle **T** or **G** to the ohmmeter before opening **F**. Choose **Measure** to get a reading.
4. If the reading shows a short circuit, choose **Replace** on the G switch. Reopen **F** if necessary. You can also collect a spare from bin 06 left of the workbench and install it with **E**.
5. Follow the restart prompts. With power ready and both lane switches at **RUN**, press **R** on **SET** or **RESET** at the back or on the catwalk. Check that 65 clears.

![G switch short circuit and the highlighted Replace action in Beginner](../docs/images/gs-65-meter.png)

### BA and the shared accelerator

See [Drive health and maintenance](../docs/DRIVE_CONDITIONS.md) for motor cooling and the difference between a blocked channel and a lost AS signal.

All four pits slope toward their own accelerator door in the simulation.
Even with the power off, a ball can roll up to the closed door. A second
ball waits behind it. The balls resume their trip in order when the lane
and return are running again. During manual door service, the simulator
pauses this roll so a ball you pull out stays clear.

An unloaded pin in the accelerator leaves the motor running. If the pin
travels under the lane and stops balls near the lift, the result is a
[ball jam](../docs/NATIVE_RETURN.md#underfloor-ball-return) with no error
code. Use the plunger by the rack for that jam in the simulator.

In **Mechanic Training**, choose **BA** and **Ball stuck, lane 01**, **lane 02**
or **both lanes** for a lodged ball. Choose **Two balls stuck**
to practice removing a new delivery trapped behind an older ball.
Choose **Ball blocked by a pin**
for a stray pin trapping lane 01’s ball. Four seconds of
stalling under power overheats the simulated drive and triggers BA.
**AS cable unplugged** and **AS cable broken** trip BA with an
empty channel. **Random** draws one of all seven. In Sandbox, use **F9** and
choose the lane beside **Lodge a ball in the return**.

In the simulator, an overload at one entrance can stop just that lane. Its partner
can keep running, but the two lanes share a return and balls can queue up
until the obstruction clears. A shared trip or AS cable fault stops both.
If a running lane gets no ball back and shows no code, look at the ball door
of the other lane. A pin lying in it keeps this lane's door shut. Take the pin
out, or start that machine again.

1. To grip a ball in the simulator, set **both lanes of that pair** to **STOP** at the rear NEXGEN switches or on the catwalk. Use **01 and 02** or **03 and 04**. If one lane is still at RUN, the grip prompt names it. A BA trip alone leaves the switches unchanged. Wait for the return and ball to stop.
2. Use **E** on the rear ladder, turn toward clear rear flooring and press **E** to park it. Tap **C** to crouch facing the channel. The game extends your reach to 2.15 m for this jam.
3. Aim at either mini door. The numbered circles show the lane and door position. The highlighted label tells you which door you’re targeting. Press **R** to open or close it. **E** also opens a closed door. Each panel swings inward 90°. Both panels use the same space, so switching sides closes the first door before the other opens. Clear any ball in the opening or pin holding the door open before switching.

   For a closer look, face the open door and choose [**Inspect deeper**](../docs/images/gs-ba-two-balls.png) with **V** or a right-stick click. Use **W** and **S** or the left stick to [lean in and back out](../docs/images/gs-ba-inspect.png). The bar shows how far you’ve leaned in. You can still look around, grip a ball and drag it out. Back all the way out or press **V** or **Esc** to restore your original view. The door stays open.

   **Start with the object nearest you.** If a pin is behind one or more balls, drag those balls out first. Aim at the pin, hold the **left mouse button** and **drag down** to slide it out. You can also press **E**. Both work from the gap behind the ladder, without stepping closer. Back out, turn away from the door and tap **E** to put it down.

   If [a pin is in front of the ball](../docs/images/gs-ba-pin.png), drag or take the pin out first. You can stay in **Inspect deeper** and aim at the ball with the removed pin still in hand. Hold the **left mouse button** to prop the door with that pin and grip the ball in one step, or press **E** to prop the door first. The game blocks restart until you retrieve the pin.
4. Aim at the open doorway you want to use. You can also aim at the ball and check the lane shown in the grip prompt. Hold the **left mouse button** and **drag down** to draw the ball back along the channel. You can press **E** to grip it first. At the door, follow the [direction shown on screen](../docs/images/gs-ba-drag.png) and **drag left or right** through the opening. Release the mouse button to let go of the ball. Once clear of the opening, the ball drops onto the belt by that lane’s cushion. If it’s still in the channel or doorway, aim at the ball or open door and drag again to continue where you left off.
   If a ball is in the rear pocket between you and the open panel, drag down through the rear opening, then sideways to set it down on the walkway.

   **For two balls**, release the first on the belt and leave the mini door open. Aim at the next ball or the floor inside the opening and start a new drag. Keep pulling sideways to push the first ball along the belt with the second. If a ball is wedged against the housing, ease back and change direction. You can let go and grip a ball again while it’s still in the opening.

   A stopped ball is available even when an AS cable fault caused BA. Releasing the mouse, stepping away or returning either lane to RUN lets go of the ball. A moving ball keeps rolling until friction or contact stops it. The five-second reset timer controls the BA latch. You can grip a stationary ball as soon as both lanes are at STOP and the door is open.
5. For [two trapped balls](../docs/images/gs-ba-two-balls.png), clear the nearest one first. Check for a pin between the balls. When the display shows [1 ball left](../docs/images/gs-ba-one-left.png), aim at the open door or ball again and [repeat the drag](../docs/images/gs-ba-second-pull.png). Remove any pins you uncover.
6. Once the channel is clear, back out. If a pin is propping a door, aim at it and press **E** to retrieve it. Put it down away from the door. Aim at the open doorway and press **R** to [close it](../docs/images/gs-ba-close.png). Both doors must be closed for restart. **R** also operates either mini door on an empty stopped channel. If the AS cable is faulty, it still needs repair after you remove the ball.
7. In Beginner and Intermediate, you can retry a cleared jam immediately with the switches at RUN. Press **SET** or **RESET** on each affected lane. If a ball rolls back, a cold return trips after four seconds of powered blockage. Residual heat can shorten this time.
8. For Expert or an AS cable fault, follow the [restart steps](#restart-a-stopped-lane). Refit a removed ladder on Expert. **Return clear** means the obstruction is gone. If a countdown is pending, hold the indicated **NEXGEN STOP/RUN switches** at **STOP** together for five seconds. The rear mechanic switches alone do not run this timer. Restore **RUN** and press **SET** or **RESET** separately on each stopped lane.

**Simulated safety warning.** With a pin in hand, pressing **E** on the open mini door wedges the pin in it. The game flags this as unsafe and blocks restart. Aim at that pin and press **E** to remove it, put it down away from the door, then close the door with **R**. An unblocked door also closes when you walk away.

## Pinsetter spacing

The work area diagrams in [GS-Series Operations and Service Manual](../data/documentation/SOURCES.md)
47-902735-000, Safety pp. 7–12, and the [GS-X operator manual](../data/documentation/SOURCES.md)
47-902005-GBR, pp. 28–36, show the rear approach, platform over the accelerator,
front access and under-table area. [Parts catalog](../data/documentation/SOURCES.md)
47-902712-000, pp. 2D–3D and 50N–51N, shows the ladder mount and walkway.
The paired walkway uses the catalog length for item 3, part 47-085943-001.
The bridge, side extension, widths, heights, joints, ladder profile and body
dimensions below are scene fits or gameplay assumptions, in metres.

| Feature | Scene dimensions |
|---|---|
| Lane centres along x | 0, 1.860, 3.520, 5.380 |
| Shared accelerator and ladder centres | 0.930, 4.450 |
| Front catwalk | Two 3.380 sections, 0.140 steel bridge and 0.610 aisle extension, 0.380 deep |
| Front edges | Machine side z = −17.232, panel side z = −16.852 |
| Open slot to masking panel | 0.504 |
| Each lengthwise plate | 3.268 long, about 0.268 between frame faces |
| Toe boards | 0.013 each, leaving about 0.242 clear |
| Landing and corner | 0.420 at the ladder, 0.360 at the catwalk, 0.120 transitions |
| Treads | 0.052 thick, top y = 0.600, underside y = 0.548 |
| Vertical ladders | Four rungs, about 0.250 across the rails, 0.055 deep, 1.032 rise |
| Normal body | 0.60 diameter, 1.66 standing height or 1.10 crouched |
| Turned body | 0.52 shoulders, 0.23 depth between paired machines, 0.30 at the front |
| Crawl | 0.40 diameter, 0.41 high with eyes at 0.29, narrower on one side between frames |

The two longitudinal treads use measured frame faces. The front bridge and
both front platforms share one collision surface to prevent seam catches.
The game uses a fixed mask with a permanent opening. Some manufacturer
illustrations show lifting or folding access instead.

## Implementation and verification

- `scripts/player/service_catwalk.gd` and `maintenance_passage.gd` build the
  plates, guard and mounts. `rear_ladder.gd` tracks installed, carried and
  parked ladders, validates placement and restores saved state. Older saves
  with a third ladder discard the retired 02/03 entry.
- `sideways_stance.gd` uses the direction of travel and tread footprint to
  rotate a rounded hull through 18 checked steps in 0.15 seconds. The
  controller restores a normal capsule only after checking clearance.
  The crawl collision shape represents the upper body. Legs behind the
  player and contact between the player and loose pins or balls are omitted.
- `catwalk_mantle.gd` checks two handholds, two footings, a 0.75 m reach and
  clearance along the pull-up. `player_controller.gd` checks the live climb
  path and keeps the shoulders independent of the camera.
- `tests/game/test_maintenance_routes.gd`, `test_service_catwalk.gd` and
  `test_removable_ladder.gd` exercise the routes and save migration.
  `test_procedure_reach.gd` walks the loaded scene with simulated inputs and
  checks each distinct diagnostic and repair target and action on lane 01.
  It measures physical access, including the mounting menu and the removable
  Nexgen cover. A reachable action can still be refused for the wrong tool,
  unsafe state or procedure order. The staged P0, 75 and 01–10 cases also
  check the actual grab ray, the Expert stop requirement and removal into the hand.
