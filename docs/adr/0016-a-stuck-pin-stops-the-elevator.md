# ADR 0016: A stuck pin stops the elevator

- Status: accepted (Track 3, 2026-12-31)
- Approval: Kyle, 2026-12-31: EJ means that a pin keeps the elevator from moving. Either it is stuck underneath, or a shovel presses it firmly against the structure on top.
- Provenance: GS-Series Troubleshooting (`GS-TS-47-902739-000`), p. 6-12, lists a pin caught in the elevator as one of five causes of EJ. It does not say where the pin sits. The two places are Kyle's field experience (2026-12-11 and 2026-12-31). The GS-X Operation Manual (`bb_om_47_902005_gbr`), p. 38, describes how to clear a jam. It has the mechanic turn the elevator back by hand for a flipped shovel. That this also loosens a stuck pin is a `gameplay_assumption`, and so are all forces, distances and speeds here.
- Code: `godot/scripts/mechanics/elevator_drive.gd`, `elevator_flight.gd`, `godot/scripts/sensors/elevator_contact.gd`, `godot/scripts/interaction/hand_grab.gd`, `interaction_system.gd`, `godot/scripts/ui/machine_markers.gd`, `godot/scripts/session/game_session.gd`
- Tests: `test_elevator_jams.gd`, `test_ej_scene.gd`, `test_elevator_contact.gd`, `test_ej_practice.gd` in `godot/tests/game/`

## Context
The chain felt a load only on its way up. A real pin that lay underneath the elevator, or hung in the corner behind the top bracket, did not stop it on any of the four lanes. The chain went on, its shovels were pulled up to 47 mm off their axles, and EJ never came. The exercise showed a pin that only lay on a shovel, and the code came by rule.

## Decision
1. **The whole loop feels a pin.** Past the lifting run the drive measures how far a shovel in contact lags behind its place on the chain. The clutch slips from 3.2 mm and lets go at 6 mm, as it already did for a load on the way up. The controller then misses the EC pulse and shows EJ after six seconds. No timer and no error rule changed.
2. **The pin that stops the chain is the jam.** A pin that fell in by itself counts only once a shovel bears on it so hard that the drive slips. A pin that merely touches a shovel stays an ordinary pin.
3. **The exercise starts with a wedged pin.** It lies where loose pins got stuck, with a shovel pressing on it, also when pins were riding up in the game before. Mechanic Training has a button for each of the two places ([ADR 0017](0017-a-button-for-each-cause.md)).
4. **A clamped pin comes out by hand.** While the pull meets a shovel, it turns the stopped elevator back at 12 cm/s, up to 20 cm. A machine without power counts no pulse from that. From behind, the shovel covers about three quarters of the pin. Its fingers do not take the aim off a pin that lies right behind them. At the top the head shaft hides the middle of the pin, so the yellow ring moves to the part beside it.
5. **A saved game keeps the jam.** The pin and the shovel are fitted to each other again after loading.

## Measured
- 72 loose pins at both places on all four lanes: 49 got stuck, 19 went up or fell clear, and 4 found no room. All 49 brought up EJ 6.0 to 6.1 seconds after the last pulse. A restart alone brought EJ back every time. All lanes ran again without the pin.
- 16 pins dropped down the back: all 16 ended up stuck underneath.
- 48 pins in the corner of the band and at the ball door: the chain never stopped.
- 528 random throws with the same seeds before and after: identical results and no EJ.
- 68 starts of the exercise at random moments of a running game: the pin was wedged every time, and EJ came after 6.0 seconds.
- Pulled out with the real controls on all four lanes: the elevator turned back 13 to 18 cm underneath and 15 to 20 cm at the top. Before, a pin at the top was stuck again after the restart.

## Known
- A pin that hangs loosely under the bracket by itself does not stay there. The shovel pushed it past in 16 of 16 tries. At the bracket a pin gets stuck when a hand put it back into the elevator, or in the exercise. In the corner behind the bracket any loose pin can get stuck.
- A random EJ (**F6**) stops the chain as a pin arrives at the lower shovel. That pin lies on the shovel and is not wedged.
- A random EJ that starts while pins ride up can rarely wedge its pin, because the loaded chain may not jump. In 52 of 55 tries the pin lay loose, and in 2 of them it rolled away before the code came.
- After loading a saved game, a pin from the corner at the top is shown underneath.
- When the machine runs with the rear guard off, about one in five pins that a hand put back catches under the raised shutter. That was so before.
