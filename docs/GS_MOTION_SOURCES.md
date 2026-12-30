# GS-X Nexgen motion and fault evidence

This reference covers virtual motion only. It describes the target behavior used to assess the simulation. See the [per-code matrix](GS_TRACEABILITY.csv) for controller and test links.

All pages are printed labels. **Service** refers to Brunswick’s [GS-Series Operations & Service Manual 47-902735-000](https://brunswickbowling.com/uploads/document-library/Service-Manuals/Pinsetters/GS/Service-Manuals_GS-Service-Manual-Full-47-902735-000-Rev-1-10-18.pdf), January 2018, §1 revised January 2018 and §§2–6 revised December 2017. **CE** refers to [GS-X Advanced Guarding Operation Manual 47-902005-GBR](https://brunswickbowling.com/uploads/document-library/Operation-Manuals-User-Guides/Pinsetters/GS/47-902005-GBR-GS-Operators-Guide-Complete-8-13-19.pdf), August 2019. The simulator assumes the 4.95.21 option set (Service 3-23–3-24). No firmware was examined.

## Documented motion

| Phase | Expected feedback | Service pages |
|---|---|---|
| Ready and drop | A, SM and ST closed, G open. Ball detection or SET/RESET releases the guard. The attenuator closes G at full drop before table descent. | 1-27, 2-6, 2-20, 4-7 |
| Detect | The shaft cam rotates counterclockwise through A → B → C → D → A. A marks home. B and D flank maximum crank extension C. The table can rest on the stroke limiter while the cam continues. | 1-34–1-35, 2-4 Fig. 2-2, 4-11–4-12 Fig. 4-7 |
| Read standing pins | OOR senses actual table descent. With OOR reached before B, the controller compares holder states at B with those at departure. On a standing-pin cycle the tongs close between B and D, opening ST. | 2-9–2-11, 4-11 |
| Sweep | A permits the sweep drive. SM opens away from the front and closes again at full forward travel, stopping the motor. Its brake limits coast. SM must close for table drive. | 1-29, 2-12, 2-25, 6-12 |
| Prepare | Clockwise A → D → C → B → A. The short respot stroke reopens the tongs between D and B. The long new-rack stroke bypasses the limiter and releases pins at C. The clockwise return lifts the guard. | 1-30, 1-34, 4-6, 4-9–4-12 |

Two exceptions matter for interpreting a missing edge. The first-ball short cycle reverses at C and returns through B to A without sweeping (Service 4-13–4-14). With OOR enabled, an off-spot pin can stop table descent while **the cam still reaches B, C, D and A**. Missing OOR at B suppresses the holder reading. P0 (PO in CE) stops at A with G down. First-ball recovery preserves standing pins and skips the sweep. Second-ball double detection has a separate branch (Service 4-15–4-16 and 4-23–4-24).

## Diagnostic limits

- **Motor, brake or contact failure.** A table or sweep drive stalled at home can keep A closed (60) or SM closed (64). A missed home return can produce 70 or 74 respectively. B, C, D use 61–63 for unexpected closure and 71–73 for missing closure. G uses 65/75, ST uses 66/76, and unexpected OOR uses 67. The command and observed contact determine the code. The display alone cannot distinguish a drive fault from a wiring or switch fault (Service 6-9–6-11, CE 49–51).
- **Jam and recovery.** TS1 senses a failed return of the rear holder shaft after setting. TS2 senses excess lift resistance on the tower. Both specify table reversal until C closes or **1.5 s** elapses, followed by a J1 or J2 stop. The delay limits the reverse motion. A persistent short can report the same contact again. Recovery requires a corrected cause, restored virtual guards and power, PF acknowledgement if needed, then a restart check. An incomplete clear may match 90–95 (Service 2-13–2-14, 6-6, 6-12, CE 35–36, 47, 52).
- **Timing assumptions.** Service 2-6 gives only a few seconds for G. The 3–4 s interval on 4-7 concerns the ball door. The cited sources give no exact missing-edge deadline for A–D or SM. The 3 mm magnetic gap on 5-51, 10–15 mm frame clearance above the lane at full extension on 5-28 and 3–5 mm detector plate clearance on 5-36 describe mechanical setup. Numerical cam windows, travel percentages, debounce times, speed curves and stalled-drive timeouts in the model are inferred.

Two printed discrepancies affect implementation. The label beneath the cam sketch on Service 4-4 conflicts with the detection graph on that page. Fig. 2-2, the written cycle on 4-11 and Fig. 4-7 agree on B first for detection. For 75 the description on Service 6-5 names A, while 2-6, 6-11 and CE 46 and 51 identify G.
