# Verification Log — GS-Series Troubleshooting (Section 6)

**Source:** `GS-TS-47-902739-000`, Brunswick GS-Series Service Manual, Section 6: Troubleshooting.

| | |
|---|---|
| File | `data/documentation/GS-TS-47-902739-000.pdf` |
| Downloaded | 2026-12-10 from the URL in `docs/SPEC.md` §2 |
| Size | 497,847 bytes, 21 pages |
| sha256 | `3731e987bd2dff6091c38a1132acff4439f155db28023e47e22e17616a2e9569` |
| Page labels | The printed footer label `6-N` is PDF page N (6-1 contents, 6-2 blank, 6-3 to 6-21 content). Pages 6-8 to 6-21 are printed landscape. |

"Verified" in `data/error_codes/error_codes.json` means verified against **this exact file**. A different revision of the manual needs a new check.

## Method (Track 0, 2026-12-10)
- Every page was rendered to an image with macOS PDFKit; landscape pages were rotated upright. Entries were checked against the rendered page, not against extracted text, because the first draft came from text extraction and the landscape pages' text layer is scrambled.
- Each page was checked by two independent readers, one reading the page first and one trying to prove the draft wrong. A third reading (the main session) reconciled the two and re-read pages 6-6 and 6-8 to 6-12 directly.
- A reverse sweep compared Table 6-1 row by row with the registry.
- The Problem/Cause/Corrective Action table was extracted by one reader and checked against the pages by a second.
- All 47 entries are now `extraction_status: "verified"`. Entries that needed fixes are also `verified`, and their changes are listed below. Nothing is left at `needs_page_check`.

## Result: the brief's code list vs the manual

| Brief | In manual | Page (causes) | Table 6-1 extended code | Type | Notes |
|---|---|---|---|---|---|
| P0 | ✅ | 6-8 | `Pin OOR` | Operational | Standard code **P0** (digit zero) per Table 6-1; see below |
| 01–10 | ✅ | 6-8 | `Pin1 Ld` … `Pin10 Ld` | Operational | Pin not loaded within 90 s. One shared row, the same seven causes for every pin |
| 50–59 | ✅ | 6-9 | `Detect10`, `Detect1` … `Detect9` | **Diagnostic-only** | Machine Cycling diagnostics with "Enable 50 Err" = Y. **50 = pin 10**, 51–59 = pins 1–9 (p.6-5 and p.6-9 agree) |
| 60–67 | ✅ | 6-9, 6-10 | `A Found`, `B Found`, `C Found`, `D Found`, `SMFound`, `G Found`, `STFound`, `OORFound` | Operational | Switch made when it should not be |
| 70–76 | ✅ | 6-10, 6-11 | `A Ntfnd`, `B Ntfnd`, `C Ntfnd`, `D Ntfnd`, `SM Ntfnd`, `G Ntfnd`, `STNtfnd` | Operational | Switch expected but not made |
| 90–95 | ✅ | 6-12 (states: Table 6-2, p.6-6) | `Invld 0` … `Invld 5` | Operational | Each code is a combination of switch states |
| J1 | ✅ | 6-12 | `TS1 Jam` | Operational | Rear pin holder swing shaft not back to horizontal |
| J2 | ✅ | 6-12 | `TS2 Jam` | Operational | Table blocked from rising home |
| EL | ✅ | 6-12 | `Pin Cnt` | Operational | Pin count switch closed; Table 6-1 says "shorted for 5 seconds" |
| EJ | ✅ | 6-12 | `ElevJam` | Operational | Switch EC not pulsed within 6 s |
| BA | ✅ | 6-12 | `BA` | Operational | **Nexgen Electronics only. No standard code** |

**Reverse sweep:** Table 6-1 has exactly 47 rows: P0, 01–10, 50–59, 60–67, 70–76, 90–95, EJ, EL, J1, J2, BA. The manual has no codes beyond the brief's list (no 68, 69 or 77–89).

**Not detected by the CPU (p.6-6 note):** some problems are never detected by the Pinsetter CPU, for example ball accelerator problems and scoring errors. Simulate them as symptoms with no displayed code. The Problem/Cause/Corrective Action table below lists such problems.

**Display (p.6-3, p.6-12):** at a stop, the Pinsetter CPU shuts the pinsetter down and turns on a flashing red trouble light on top of the elevator assembly. A code usually shows on the diagnostic display on top of the Nexgen box. Nexgen Electronics displays either the standard code or the extended code, and extended codes are Nexgen Electronics only (p.6-12 footnote).

## P0 standard display code (confirmed)
- **Table 6-1 (p.6-5), the display table:** prints **`P0`** with a digit zero. The glyph is the same narrow oval as the zeros in `01`/`02` below it, and the text layer has the byte `0`.
- **p.6-8 (code description):** prints the same row as **`PO`** with a letter O. This glyph is the same round shape as the O in `Pin OOR`.
- **Adopted:** `P0` from Table 6-1. The manual disagrees with itself, and the entry's `note` records both printings.
- Table 6-1 describes P0 as "Out-of-Range". Table 6-1 is on p.6-5 only; p.6-4 holds Figure 6-1.

## Changes made to `error_codes.json`

### Corrections to codes (manual-driven)
| Code(s) | Draft | Now (per page) |
|---|---|---|
| all | `extraction_status: needs_page_check` | `verified`. A new `standard_code` field holds the standard code as Table 6-1 prints it. `manual_items` ties each cause to the manual's numbered item |
| P0 | Title omitted "table can't pick up pins". Cause 1 read "pin moved off spot **or** under table". Cause components `table`, `deck`, `tower.switch.oor`, `tower.chain` | Title per p.6-8. Cause 1 is one compound cause (pin knocked off its spot **and** table resting on it; power off, clear pins, power on). Cause 2 adds the OOR actuating cam, its wiring and P-1/P-23. Cause 3 is "table racks or the chain lowering mechanism" (the page does not put the chain on the tower) |
| 01–10 | Causes 3, 5 and 7 lost details | Cause 3 adds wiring and the Nexgen Controller. Cause 5 adds the pin holder's open gripper and the check of each pin release lever. Cause 7 is "For Nexgen Electronics" swap the CPU PCB and the interconnecting cables |
| 50–59 | Cause 4 pointed at `tower` | It points at the table's Angle 1/2 adjustments (J2 on p.6-12 calls them "the Angle '1' & '2' adjustment of the table"). Everything else matched |
| 60 | — | Matched; IDs renamed only |
| 61, 63 | — | Matched; wiring added to the shorted-switch cause |
| 62 | Three causes, with the CPU cause last | Manual has **2 numbered items**: the CPU sentence is printed inside item 1. Kept as separate causes (`manual_items` 1, 1, 2) in the manual's order |
| 64 | Extended `SM Found`. Cause 3 listed the H.V. PCB. Cause 4 dropped the wiring | Extended **`SMFound`**. Cause 3 is no power to the motor and/or brake: check the wiring (the page names no PCB). Cause 4 is the SM switch **or** its wiring shorted. Cause 5 adds the roller |
| 65 | Five causes, without details | The 5th cause (G switch or wiring shorted) is an **unnumbered line printed inside item 4**, kept as its own cause with `manual_items: [4]`. Cause 3 adds "misses the sweep during clockwise rotation of the table shaft". Cause 4 adds both sweep arms and both crank links on the sweep shaft |
| 66 | Extended `ST Found` | **`STFound`**. Cause 1 adds "check fuses on the Nexgen CPU PCB". Cause 4 adds "on the square shaft". Cause 5 adds wiring on the table |
| 67 | Extended `OOR Found` | **`OORFound`** |
| 70 | Cause 4 pointed at the H.V. PCB | Reversing fuses on the H.V. PCB (`nexgen.reversing_fuse`). Cause 3 covers wiring connections and the motor/brake connections |
| 71 | — | Extended `B Ntfnd` per Table 6-1 (p.6-10 prints `BNtfnd`, noted) |
| 72 | Six causes | Manual has **7 items; item 7 repeats item 1 word for word**. They are merged into one cause with `manual_items: [1, 7]` |
| 73 | Items 2 and 3 merged as `wiring_or_cpu` | Split into `wiring` (shorted wiring to the Nexgen box) and `cpu`, as numbered in the manual (a line wrap makes them look joined) |
| 74, 75 | — | Matched (75 cause 3 now says "damaged or defective") |
| 76 | Extended `ST Ntfnd`; `out_of_time` as a separate numbered cause | Extended **`STNtfnd`** per Table 6-1 (p.6-11 prints `STNfnd`, noted). `tongs_bind` and `out_of_time` are both printed under **item 5**, kept apart with `manual_items: [5]` |
| 90–95 | **4 causes**. Cause 1 used the failure description's wording. `state_signature` used a `tongs` key | **8 causes**. Added items 4–7: check SM with the sweep forward, G with the sweep up, A with the table up, and ST with the tongs fully open. Cause 1 is now the manual's "check table/sweep/tongs position; sweep fully forward normally restarts". The title uses the failure description. `state_signature` now holds every column of Table 6-2 (see below) |
| EL | Title omitted the threshold | Title adds Table 6-1's "shorted for 5 seconds". Cause 1 points at the shark pin guides |
| EJ | Extended `Elev Jam` | **`ElevJam`** per Table 6-1 (p.6-12 prints `Elev Jam`, noted). Title adds "elevator shovels not rotating properly". Cause 3 adds the transport drive |
| J1 | — | Cause 1 adds "preventing rotation of the swing shafts". Cause 2 adds "the switch is made during proper rotation". Cause 3 adds the TS1 wiring |
| J2 | Cause 2 pointed at `tower` | Cause 2 is the table height adjustment plus the table's Angle 1/2 adjustments and the raised-position height |
| BA | `code: BA`, `extended_code: "Ball Accelerator"` | **No standard code** (`standard_code: null`): Table 6-1's Std. Code cell is blank, and p.6-12 prints `*` (Nexgen only) there. **`extended_code: "BA"`**; "Ball Accelerator" begins the failure description. Table 6-1 describes it as "Accelerator Motor (overload)". `BA` stays the registry key |

### Component ID renames (one consistent set with `data/components/components.json`)
The grammar is `<subsystem>.<component>[.<index>]`, and a whole assembly is `<subsystem>.assembly`.

| Draft ID | New ID | Why |
|---|---|---|
| `table`, `sweep`, `shark`, `elevator`, `distributor`, `ball_accelerator` | `<x>.assembly` | One-segment IDs are not in the grammar |
| `tower` | depends on the cause: `table.angle_adjustment.01/02`, `table.height_adjustment` | The adjustments belong to the table (p.6-12) |
| `deck` | `lane.playing_surface` | p.6-8 says "playing surface of the lane". "Deck" is not in Section 6 |
| `table.pinholder.NN.switch` / `.solenoid` | `table.pinholder_switch.NN` / `table.pinholder_solenoid.NN` | Index must be the last segment |
| `table.tongs`, `table.tongs.solenoid`, `table.tongs.clutch`, `table.tongs.drive_gears`, `table.tongs.switch.st` | `table.spotting_tongs`, `table.tong_solenoid`, `table.tong_clutch`, `table.tong_drive_gears` (+ `table.square_shaft`), `table.switch_st` | Grammar; manual says "spotting tongs" |
| `table.ts1`, `table.ts1.switch` | `table.ts1_mechanism`, `table.switch_ts1` | Grammar |
| `tower.ts2`, `wiring.ts2` | `tower.switch_ts2` (+ `tower.ts2_spring`), `wiring.switch_ts2` | Grammar; Table 6-1 "Jam Switch TS2 (Tower)" |
| `tower.switch.oor` | `tower.switch_oor` (+ `tower.oor_cam`) | Grammar; p.6-10, p.6-21 place it on the tower |
| `tower.chain` | `table.lowering_chain` | p.6-8 "chain lowering mechanism"; no tower placement stated |
| `tower.table_motor`, `tower.table_brake` | `table.motor`, `table.motor_brake` | No mounting location stated; named for what they drive |
| `switch_cluster.a` | `table.switch_a` | p.6-21 lists A apart from "B, C or D (on the switch cluster)"; Table 6-2 groups A with the table. Mounting location TODO(UNVERIFIED) |
| `switch_cluster.b` / `.c` / `.d` | `switch_cluster.switch_b` / `_c` / `_d` | Grammar clarity; p.6-9, p.6-21 put them on the switch cluster |
| `sweep.switch.sm`, `sweep.switch.g` | `sweep.switch_sm`, `sweep.switch_g` | Grammar; Table 6-2 groups them with the sweep assembly |
| `sweep.brake` | `sweep.motor_brake` | Manual says "sweep motor brake" |
| `sweep.release.solenoid` | `sweep.release_solenoid` | Grammar |
| `sweep.board` (code 75) | `sweep.assembly` | "Sweep down on top of a pin or ball" names the sweep, not the board |
| `nexgen.hv_pcb` (blown fuses) | `nexgen.reversing_fuse` | "Reversing fuses on Nexgen High Voltage PCB" |
| unchanged | `nexgen.cpu_pcb`, `nexgen.hv_pcb`, `nexgen.cables`, `shark.pin_count_switch`, `elevator.shovel`, `distributor.motor`, `distributor.motor_belt`, `distributor.rear_shaft`, `sweep.motor`, `sweep.wagon`, `sweep.arms`, `sweep.release`, `table.pin_detector_plate`, `table.stroke_limiter`, `ball_accelerator.as_cable`, `wiring.switch_a/b/d/oor/st`, `wiring.table_motor`, `wiring.sweep_release`, `wiring.pin_count_switch` | Already valid |

SPEC §6 gives `deck.pinholder.07` as an example ID. The manual places pin holders on the setting table, so the registry uses `table.pinholder.07`. `docs/SPEC.md` is left unedited.

## Invalid machine states (Table 6-2, p.6-6)
Every column is a **switch state** or a position. The first column is the Spotting Tongs **switch**, not the tong position. Section 6 does not say which tong position each switch state means.

| Code | Spotting tongs switch | Table position | "A" switch | "G" switch | Sweep | "SM" switch | Sweep forward |
|---|---|---|---|---|---|---|---|
| 90 (Invld 0) | Closed | Home | Closed | Open | Up | Open | Not forward |
| 91 (Invld 1) | Closed | Not home | Open | Open | Up | Open | Not forward |
| 92 (Invld 2) | Closed | Not home | Open | Closed | Down | Open | Not forward |
| 93 (Invld 3) | Open | Home | Closed | Open | Up | Open | Not forward |
| 94 (Invld 4) | Open | Not home | Open | Open | Up | Open | Not forward |
| 95 (Invld 5) | Open | Not home | Open | Closed | Down | Open | Not forward |

What the table shows: A is closed exactly when the table is home. G is closed exactly when the sweep is down. SM is open and the sweep is not forward in all six rows. The diagnostic engine can derive 90–95 from these switch states instead of rolling them at random.

## Switches and sensors (with sources)
| Switch / sensor | Component ID | What the manual says | Source |
|---|---|---|---|
| A | `table.switch_a` | Closed with the table home (up). The sweep motor needs A made to run | Table 6-2 p.6-6; p.6-10 (70); p.6-12 (90–95 cause 3) |
| B | `switch_cluster.switch_b` | Made when the table lowers to detect or set pins; on the switch cluster | p.6-9 (61), p.6-10 (71), p.6-21 |
| C | `switch_cluster.switch_c` | Actuated during the pinsetter cycle by a magnetic switch activator; on the switch cluster | p.6-11 (72), p.6-21 |
| D | `switch_cluster.switch_d` | Made when the table lowers to detect or set pins; on the switch cluster | p.6-11 (73), p.6-21 |
| SM | `sweep.switch_sm` | Sweep motor switch, made with the sweep forward. The table motor needs SM made to run | p.6-9 (64), p.6-11 (74), p.6-12 (90–95 cause 2) |
| G | `sweep.switch_g` | Open with the sweep up ("waiting for a ball"), closed with the sweep down ("ready to sweep") | Table 6-2; p.6-10 (65), p.6-11 (75) |
| ST | `table.switch_st` | Spotting tong switch; actuated means the tongs are open (p.6-10). Expected when the tongs are fully open | p.6-10 (66), p.6-11 (76), p.6-12 |
| OOR | `tower.switch_oor` | Out-of-range switch on the setting table guide tower, actuated by a cam | p.6-8 (P0), p.6-10 (67), p.6-21 |
| TS1 | `table.switch_ts1` | Jam switch: made when the rear pin holder swing shaft cannot return to horizontal. It is also a safety switch | p.6-12 (J1), p.6-14, p.6-15 |
| TS2 | `tower.switch_ts2` | Jam switch on the tower: made when the table is prevented from rising home. It is also a safety switch | p.6-5, p.6-12 (J2), p.6-14, p.6-15 |
| Pin count | `shark.pin_count_switch` | Must not stay closed (EL: shorted for 5 s). Ties to the shark flipping to load pins (p.6-16). "Counts pins passing the shark" is an **inference**, not stated | p.6-5, p.6-12, p.6-16 |
| EC | `elevator.switch_ec` | Pulsed by an elevator pin shovel at least once every 6 s | p.6-12 (EJ), p.6-17 |
| Pin holder switches | `table.pinholder_switch.NN` | Made when a pin drops into the pin holder | p.6-8, p.6-18, p.6-20 |
| Pin detector plate / pin detect switch | `table.pin_detector_plate`, `table.pin_detect_switch` | Detect standing pins; wrong detection height means a wrong score | p.6-9, p.6-16 |
| Photocell | `ball_detector.photocell` | Adjusted as the "ball detector", with a reflector. A camera flash can make the pinsetter cycle on its own | p.6-14, p.6-21 |

**Interlocks to simulate (p.6-12, causes 2–3 of 90–95):** the table motor needs SM made (sweep forward), and the sweep motor needs A made (table up).

**Timers named by the manual:** pin load 90 s (p.6-8), elevator pulse 6 s (p.6-12), pin count closed 5 s (p.6-5). Problem 14 on p.6-17 ("runs for six seconds and then shuts off") matches the 6 s elevator timer.

## SOP — Pinsetter clearing procedure after a stop (pp. 6-3 to 6-6), corrected
1. **Stop the pinsetter, depending on where you approach from.** From the rear, turn off the rear mechanic's stop switch. From the front, set the STOP/RUN switch on top of the Nexgen Controller to STOP. (The draft required both; the manual gives them as alternatives.) (p.6-3)
2. While climbing onto and crossing between pinsetters, look for jammed pins on the shark switch assembly **or** in the distributor. (p.6-3)
3. Read the Diagnostic Display on top of the Nexgen Controller (Figure 6-1) to see why it stopped. (p.6-3) The error symbol shows which switch failed to act normally (p.6-4 text).
4. Clear the jam, repair or replace the failed part, or make the adjustment. (p.6-6)
5. Turn the STOP/RUN switch to RUN. (p.6-6)
6. If the machine won't restart, recheck the display. For an invalid state, return the table (up) or the sweep (forward) to its home position. (p.6-6)

Safety pointers: p.6-3 refers to the safety guidelines in the **Servicing section**, and p.6-6 to the **"Safety Guidelines" at the beginning of the manual**. Neither is in this PDF.

These steps become the shared safety and recovery wrapper around every repair procedure.

**Figure 6-1 (p.6-4), top of the Nexgen Controller:** one controller serves a lane pair (LEFT LANE / RIGHT LANE). It has a diagnostic display, RUN/STOP, SET and RESET per lane, a MODE key, UP/DOWN arrow keys and an ENTER key.

**Cable Repair (p.6-7):** swap a suspect cable with a spare or with one from another pinsetter. To repair one, inspect both ends for bent or broken pins, loose crimps and hold-down springs; ribbon cables generally cannot be repaired and must be replaced. Check continuity with an ohmmeter or the Nexgen box's "SW DIAG" mode, and on long cables jumper two pins at one end. Cable drawings are in the Nexgen section, which this PDF doesn't include.

## Problem / Cause / Corrective Action (pp. 6-13 to 6-21)
These problems show **no error code**. The rows are paraphrased: one reader extracted them and a second checked them against the pages, and the second reader's four wording fixes are applied. The manual numbers problem 6 as 6a and 6b. 29 rows in all.

**1. Ball does not return.** (p.6-13)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Pins are in the accelerator. | Remove the pins. |
| 2 | The adjoining machine's transport band is binding the ball door. | Adjust the transport band. |
| 3 | Ball doors do not move freely. | Adjust or lubricate the ball door. |
| 4 | A pin is stuck between the transport band and the ball cushion board. | Adjust the ball cushion. |
| 5 | Transport band drive belt is broken or slipping. | Replace or weld the belt; see the Servicing section. |
| 6 | Transport band is broken. | Replace the transport band. |
| 7 | Ball door solenoid is faulty. | Replace or adjust the solenoid. |
| 8 | Accelerator flat belt (problem with it). | Tighten or replace the belt as needed. |
| 9 | Ball fell off the transition track. | Remove the capping, retrieve the ball, and clear any obstruction on or near the track. |

**2. Ball door is blocked by pins.** (p.6-13)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Ball cushion is not adjusted properly. | Adjust the ball cushion. |
| 2 | Transport band is loose. | Tighten the transport band. |
| 3 | Transport band drive belt is loose. | Cut off a piece of the belt and weld it back together. |
| 4 | Transport band is worn. | Replace the transport band. |
| 5 | Ball door is not adjusted properly. | Adjust the ball door. |

**3. Pinsetter does not turn on properly.** (p.6-14)

| # | Cause | Corrective action |
|---|---|---|
| 1 | TS1 or TS2 safety switch is actuated. | Find the cause of the trouble, repair it, and restart the machine. |
| 2 | Photocell is not adjusted properly. | Adjust the ball detector. |
| 3 | Switch "A" or "SM" is faulty. | Replace or adjust the switch. |
| 4 | Nexgen Controller main switch off; main power cable unplugged; mechanic's rear stop switch not on. | Turn on all switches; check plugs and connectors. |
| 5 | Main house breaker box (when two pinsetters are down). | Reset the breakers. |
| 6 | Line voltage is incorrect. | Have the line voltage corrected. |
| 7 | Pinsetter is set to the wrong mode. | Set the machine to the proper mode. |

**4. Pinsetter cycles on its own (one cycle only). The manual cautions that a camera flash can trigger this.** (p.6-14)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Photocell is not adjusted properly. | Check for proper hardware and adjust. |
| 2 | Reflector mounting is loose. | Remount with proper hardware and adjust. |
| 3 | Power supply connections are faulty. | Tighten the connections. |
| 4 | Nexgen mode setting is wrong. | Put the pinsetter in 10-pin mode for stand-alone pinsetters, or in Frmwrx mode if attached to the Frameworx scorer. |
| 5 | Incoming 3-phase power has a surge or is out of balance. | As a last resort, consult a qualified electrician to help identify the surge and correct the problem. |

**5. Pinsetter cycles continuously.** (p.6-15)

| # | Cause | Corrective action |
|---|---|---|
| 1 | "SET" switch on the mechanic's rear control box is stuck or faulty. | Replace or repair as needed. |
| 2 | Bowler's reset button is stuck or its cable is shorted. | Check the reset button and cable; repair or replace. |

**6a. No pinsetter motor will operate.** (p.6-15)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Safety switch TS1 or TS2 is actuated. | Find the cause of the trouble, repair it, and restart the machine. |
| 2 | Manager's remote control unit is not turned on (stand-alone pinsetters only). | Turn on the switch. |
| 3 | Nexgen H.V. PCB is faulty. | Replace the Nexgen H.V. PCB (manual misprints 'Relplace'). |

**6b. An individual motor does not operate.** (p.6-15)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Main house breaker box, or faulty power supply connections. | Check the breaker box and tighten power connections. |
| 2 | Cables are faulty. | Check for shorted or loose pins, continuity, and faulty connectors; repair or replace. |
| 3 | Motor is damaged. | Replace the motor. |
| 4 | With everything above checked, the Nexgen CPU or H.V. PCB is faulty. | Power down and exchange the faulty box. |

**7. Pinsetter fails to sweep.** (p.6-15)

| # | Cause | Corrective action |
|---|---|---|
| 1 | A pin is under or on top of the sweep. | Remove the pin. |
| 2 | Switch G, OOR or SM is faulty. | Adjust or replace the switch. |
| 3 | Sweep wagon guide rollers are not adjusted properly. | Adjust the guide rollers. |
| 4 | Sweep drive belt is broken or worn. | Replace the belt. |

**8. Sweep motor keeps running and does not stop.** (p.6-16)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Sweep motor brake is defective. | Adjust the motor. |
| 2 | Switch SM is faulty. | Adjust or replace the switch. |
| 3 | All of the above checked: faulty electronic assemblies, or Nexgen CPU or H.V. PCB. | Power down and swap the faulty box or PCBs. |

**9. Pins jam in the distributor.** (p.6-16)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Oil or grease on the pins or belts. | Clean with an all-purpose cleaner. |
| 2 | Belts are not tensioned correctly and drag in the rails. | Cut out a section of belt, weld it back together, and lubricate the belt. |
| 3 | Distributor belts are off or broken. | Replace or weld the belt. |
| 4 | A pin slider in a pin station is broken. | Replace as needed. |
| 5 | Front distributor and idler gears lack the correct tooth gap, or belts are not tensioned correctly. | Set the correct tooth gap; replace or weld the belt to get proper tension. |
| 6 | Belts are not level on the distributor or ride on top of the belt rail. | Adjust the pulleys so the belts ride correctly in the rail. |

**10. Shark switch does not flip to load pins on the right pin side.** (p.6-16)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Shark solenoid (problem with it). | Change the solenoid or make sure it is plugged in. |
| 2 | Pin count switch does not close. | Check the wiring to the Nexgen Controller; adjust, replace or repair the switch or its wiring. |

**11. Score is wrong.** (p.6-16)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Pin detect switch. | The switch actuator or the switch is sticking (the action column states this condition rather than a step). |
| 2 | Pin detection height is wrong. | Adjust the stroke limiter. |
| 3 | Angle "1" or "2" is not adjusted. | Adjust angle "1" or "2". |
| 4 | Pin detector plate is broken. | Replace the pin detector plate. |

**12. Pins jam in the overflow chute.** (p.6-17)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Pins are dirty and/or dirt has built up in the pin overflow chute. | Clean the pins with pin cleaner and/or clean the chute with all-purpose cleaner. |

**13. Pin elevator keeps turning and does not stop.** (p.6-17)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Nexgen CPU PCB or H.V. PCB is faulty. | Replace the Nexgen CPU PCB or H.V. PCB. |

**14. Pinsetter runs for six seconds and then shuts off.** (p.6-17)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Elevator switch is defective. | Replace or adjust the switch. |
| 2 | Pins are jammed in the elevator. | Remove the pins. |
| 3 | Nexgen CPU PCB is faulty. | Replace the faulty electronic assembly. |

**15. Table motor keeps running and does not stop.** (p.6-17)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Switch A is faulty, or its cam is misadjusted. | Adjust or replace the actuator. |
| 2 | A screw is missing from the switch actuator. | Replace the screw or the switch actuator / cam as needed. |
| 3 | Nexgen CPU PCB or H.V. PCB is faulty. | Replace the faulty electronic assembly. |

**16. Table sets the pins but the sweep stays down.** (p.6-17)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Sweep is not fully forward. | Move the sweep by hand by turning the middle pulley. |
| 2 | Sweep attenuator stop screw is not adjusted correctly. | Adjust the stop screw. |
| 3 | Sweep pick-up chain is not set to the correct length. | Set the correct length with the screw on the end of the chain. |
| 4 | Sweep touches the gutter adapter blocks. | Adjust the sweep board. |
| 5 | Sweep release assembly is binding. | Free the bind in the sweep release assembly. |
| 6 | Table motor runs backwards. | Re-wire the motor so it turns the correct way. |
| 7 | Nexgen controller table delay setting is "N". | Set table delay to "Y". |

**17. Full table lowers but does not release all the pins.** (p.6-18)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Setting table is not adjusted to the correct height. | Adjust the setting table. |
| 2 | Pin holder solenoids or pin holder microswitches are faulty. | Repair or replace the faulty solenoid or microswitch. |
| 3 | Electrical connections are faulty. | Repair the connections. |

**18. Table does not set a full rack of pins.** (p.6-18)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Pin holder switches or the switch finger are faulty. | Replace the switch or switch finger. |
| 2 | Pin detectors cannot move freely. | Find the cause and adjust as needed. |
| 3 | Pin holder solenoid(s) or cable harnesses are faulty. | Replace the solenoid(s); check the harness cable and connectors. |
| 4 | Stroke limiter solenoid is faulty. | Check the stroke limiter solenoid and its wiring. |

**19. Table only makes the long stroke.** (p.6-18)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Stroke limiter is not adjusted correctly. | Adjust the stroke limiter. |
| 2 | Solenoid is faulty. | Replace or adjust the solenoid as needed. |
| 3 | Cable is faulty. | Repair or replace the cable. |

**20. Table only makes the short stroke.** (p.6-18)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Pin holder switch is faulty. | Replace or adjust the switch. |
| 2 | Stroke limiter solenoid is faulty. | Replace the solenoid as needed. |
| 3 | Pin holder shaft latch is not adjusted correctly. | Adjust the pin holder shaft latch. |
| 4 | Cable is faulty. | Repair or replace the cable. |

**21. After the second ball the table does not set pins, or the table is not full.** (p.6-19)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Pins jammed in the distributor. | Clear the jam. |
| 2 | Pin distributor guide tabs are bent. | Adjust as needed. |
| 3 | Pin holder solenoid is faulty. | Replace the solenoid as needed. |
| 4 | Table height is not set correctly. | Adjust the table. |
| 5 | A pin station on the distributor is broken. | Replace as needed. |
| 6 | Too few pins in the machine. | Make sure the machine holds 22 pins. |
| 7 | Pin holder electrical connections are broken. | Repair the connections. |
| 8 | Faulty electronics. | Change the Nexgen CPU PCB. |
| 9 | Pin holder switch or its switch actuator is faulty. | Repair the pin holder switch or switch actuator. |

**22. The table is full but does not lower.** (p.6-19)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Pinholder microswitches are faulty. | Adjust or replace the microswitches. |
| 2 | H.V. fuse is blown (Nexgen). | Replace the reversing fuses. |
| 3 | Nexgen CPU or H.V. PCB is faulty. | Replace the faulty box or PCB. |
| 4 | Pin holder switch actuator is sticking. | Repair. |
| 5 | Pin detector plate is stuck in the up position. | Check the clearance between the plate and the pin holders. |
| 6 | A pin holder is out of position so the detector plate hangs up. | Adjust the pin holder assembly. |

**23. Pins wobble or fall over while being set.** (p.6-19)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Pin holders are not plumb. | Make sure the pin holders are vertical. |
| 2 | Table height is not set correctly. | Adjust the table height. |
| 3 | Table is not fully level. | Level the table. |
| 4 | Table spring is faulty. | Replace the spring. |
| 5 | Pin bottoms are worn. | Scrap or repair the worn pins. |

**24. A pin holder loads twice (double loads).** (p.6-20)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Pin holder switch sticks. | Replace the switch. |
| 2 | Switch actuator sticks. | Lubricate and check the switch actuator. |
| 3 | Pin detector plate is stuck up. | Check the detector plate pins and where this pin holder sits relative to the other pin holders. |
| 4 | Pin is not seated in the pin holder. | Check pin holder position and table height. |
| 5 | Pin holder switch finger is cracked. | Replace the switch finger. |
| 6 | Broken wires or loose pin holder switch connectors. | Check the table harness and switch wires. |
| 7 | Bad Nexgen PCB or a loose connection. | Check connections; replace the Nexgen PCB if needed. |

**25. Spotting tongs do not close, so the table does not pick up standing pins.** (p.6-20)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Tong drive clutch is dirty or has lubricant on it. | Clean all lubricant and dirt off the clutch face. |
| 2 | Tong drive shaft clutch tension is not set correctly. | Adjust the tension. |
| 3 | Spotting tong solenoid is faulty. | Change the solenoid and check the cable. |
| 4 | Spotting tong switch or out-of-range switch is faulty. | Adjust or replace the switches as needed. |
| 5 | Something obstructs the spotting tongs. | Clear the obstruction. |
| 6 | Nexgen CPU is faulty. | Change the Nexgen CPU PCB. |
| 7 | Stroke limiter assembly is set too high (manual adds 'score strike'). | Adjust the stroke limiter. |

**26. Pins drop out of the tongs.** (p.6-20)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Tong insert is missing or worn. | Replace the tong insert. |
| 2 | A tong is broken. | Replace the broken tong. |
| 3 | A tong is out of time with the other tongs. | Check that the tongs move properly; realign the tong and the drive gear. |
| 4 | Spotting tong drive shaft clutch tension is not set correctly. | Adjust to the proper tension. |
| 5 | Table gears are obstructed. | Clear the obstruction. |
| 6 | Faulty cables. | Repair or replace the cables. |
| 7 | Switch B or switch D is faulty or out of adjustment. | Adjust the switch gap; replace the switch if faulty. |

**27. The ball accelerator belt does not stay centered.** (p.6-20)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Front pulley is not bolted correctly or the front yoke is loose (parts installed wrong). | Loosen the yoke bolts and run the accelerator; align both yoke halves until the belt tracks true, then tighten the bolts. |

**28. The pinsetter runs erratically.** (p.6-21)

| # | Cause | Corrective action |
|---|---|---|
| 1 | Switch A is faulty. | Replace the switch. |
| 2 | Cables and connections are loose or faulty. | Use the solenoid and cable checker. |
| 3 | Switches B, C or D (on the switch cluster) or the OOR switch (on the setting table guide tower) are out of adjustment. | Adjust the switches or the cam for B, C, D and OOR. |
| 4 | Setting table height is not set correctly. | Adjust the table height. |
| 5 | Belts are not tensioned correctly. | Check tension on all belts; replace or weld belts as needed. |
| 6 | Pinsetter parts are damaged. | Repair or replace the parts. |
| 7 | Pin holder latch is out of adjustment. | Adjust the latch. |
| 8 | Release levers are damaged or out of adjustment. | Replace the levers or adjust as needed. |
| 9 | Switch adjustment is wrong or the assembly is faulty. | Check switch mountings and adjustments. |
| 10 | Photocell adjustment is incorrect. | Adjust the ball detect. |
| 11 | Faulty motor rotation. | Find the proper rotation and set the proper phase. |
| 12 | Main power supply voltage is too low. | Use the proper line voltage. |
| 13 | Faulty switch cluster cable, trouble light, and ball door cable (the page does not say whether 'trouble light' means the light or its cable). | Put in a spare cable to check. |
| 14 | Ball lift cable or the foul and optical trigger cable is faulty. | Check the cables; repair or exchange them. |
| 15 | If everything above checks out, the electronics. | Change the Nexgen CPU or H.V. PCB. |

**Facts from this table worth simulating:**
- A GS machine holds **22 pins** (p.6-19, problem 21).
- Nexgen mode is 10-pin for stand-alone pinsetters and Frmwrx when attached to the Frameworx scorer (p.6-14, problem 4).
- The Nexgen "table delay" setting must be "Y" (p.6-17, problem 16).
- The stroke limiter gives a long and a short table stroke (p.6-18, problems 19 and 20).

## Track 1 (logic), 2026-12-10

### Supported codes
A code is supported only when its generate -> diagnose -> repair -> verify -> recover workflow passes automated tests (CLAUDE.md). The authoritative list is `supported_codes()` in `godot/scripts/core/fault_effects.gd`; this table mirrors it.

| Code | Proved by |
|---|---|
| J1 | `godot/tests/core/test_j1_end_to_end.gd` (every cause and variant, by seeded draw and by force) |

### Condition fields and their provenance (`data/error_codes/error_codes.json`)
| Field | Codes | Provenance |
|---|---|---|
| `sensor_conditions` | J1, J2 | p.6-12 (TS1 / TS2 made) |
| `sensor_conditions` | 90-95 | Table 6-2, p.6-6 |
| `generation_conditions` (TS1 open) | J1 | `gameplay_assumption`, inferred from p.6-12 (TS1 is made when the swing shaft cannot return to horizontal) |
| `verification_conditions` (TS1 open / TS2 open) | J1 / J2 | `gameplay_assumption`, inferred from p.6-12 |
| `verification_conditions` (A and SM both closed) | 90-95 | `gameplay_assumption`: the home state after the test cycle. Not a page-stated restart condition (see below) |

**TODO(UNVERIFIED):** codes 01-10, EL and EJ (timer codes) and 60-76 ("found" / "not found") have no `sensor_conditions`, `generation_conditions` or `verification_conditions`. Section 6 does not document the operating cycle or its timer sequence, which those fields need. They stay absent until the rest of the GS service manual is available (see "Documents still needed").

### J1 fault model (`godot/scripts/core/fault_effects.gd`, `sensor_model.gd`)
A fault changes only the root condition below. Switch TS1 is made by the sensor model, and the diagnostic engine derives J1 from that (ADR 0003).

| Cause (p.6-12 item) | Variants: root condition set by the fault engine | Why TS1 reads closed | Repair procedure |
|---|---|---|---|
| `foreign_object` (1) | `table.swing_shaft.obstruction` = `pin` / `broken_part` / `tool` ("a pin, broken part or tool") | The object stops the swing shafts rotating, so the rear swing shaft cannot return to horizontal | `j1_foreign_object`: clear the obstruction |
| `ts1_adjust` (2) | `table.ts1_mechanism.mechanical_condition` = `out_of_adjustment` | The switch is made during proper rotation | `j1_ts1_adjust`: adjust. The adjustment method is TODO(UNVERIFIED) |
| `ts1_short` (3) | `table.switch_ts1.electrical_condition` = `shorted`, **or** `wiring.switch_ts1.electrical_condition` = `shorted` | A short reads as made | `j1_ts1_short`: replace the switch **or** repair the wiring (alternative steps, ADR 0001; cable repair p.6-7) |

`gameplay_assumption`s in this model:
- Cause and variant are picked uniformly.
- Inspecting reveals position, obstruction, mechanical condition and connection. Measuring with the ohmmeter (p.6-7) reveals electrical condition.
- In-machine work needs a stop flag set and no diagnostic cycling. Section 6 gives only the two stop switches (p.6-3); the lockout steps in the Safety Guidelines are not in this PDF.
- The display latches until the next restart attempt after a controller reset.

### Text layer used for retrieval (`backend/retrieval/build_index.py`)
Raw PDF text is indexed for pages 6-1, 6-3, 6-4 and 6-7, and for 6-6 with its reversed lines dropped. Page 6-2 is blank. Page 6-5 is skipped because its table text is not paired. Pages 6-8 to 6-21 are skipped because their text layer is reversed and has lost its spaces. Facts from those pages reach the assistant only through the verified registry and this log.

### Restart guard vs the manual (decided: keep)
The Track 0 guards on `restart` and `restart_from_operator_stop` (`data/machine_states.json`) require A made **and** SM made, citing p.6-6. The manual does not state that:
- p.6-6 step 6: return the table (up) **or** the sweep (forward) to its home position.
- p.6-12 (90-95, item 1): moving the sweep fully forward will normally let the pinsetter restart itself. Item 2: the table motor needs SM made.
- Every Table 6-2 row has SM open, so with SM made no invalid state matches.

So the manual implies that SM made alone is normally enough, and the table rises once the machine runs. Under the current guard, clearing with ST closed, A open, G open and SM closed, then RUN, leaves the machine in `clearing` with a refusal. Track 1 treats the AND as `gameplay_assumption` / TODO(UNVERIFIED) and attributes it to the contract guard, not to p.6-6. Kyle's decision (2026-12-10): keep the AND guard as a gameplay assumption. See ADR 0003.

## Documents still needed (not in this PDF; contents not invented)
- **Safety Guidelines and the Servicing section:** lockout and isolation steps (SPEC §11), plus belt welding and other servicing procedures referenced on p.6-13.
- **The rest of the GS service manual:** the normal operating cycle and its timing, which `data/machine_states.json` needs for anything beyond the documented states. It should also have the adjustment procedures: Angle 1/2, table height, stroke limiter, tong clutch tension and timing, sweep release, ball cushion, transport band, OOR cam and the switch-cluster cam.
- **"Nexgen" section:** cable drawings (p.6-7), setup options (Enable 50 Err, table delay, modes), SW DIAG and Machine Cycling diagnostics, P-1/P-23 pinouts.
- **Parts catalog and assembly drawings:** component geometry, mounting locations (switch A, switch cluster, table motor, photocell, overflow chute) and part names for Blender.
- **Electrical schematics:** H.V. PCB, CPU PCB, reversing fuses, power supply (3-phase).
- **Lane and regulation dimensions:** approach, foul line, gutters, pin deck, pit, masking unit (SPEC §4). These are not Brunswick GS documents.

## Probability note
The brief's values add up to about 4.2% per event (0.0417) if every operational code were eligible at once. In practice only a few codes are eligible in any one state, so the real rate per event is much lower. Treat this as a balancing knob, not Brunswick data.
