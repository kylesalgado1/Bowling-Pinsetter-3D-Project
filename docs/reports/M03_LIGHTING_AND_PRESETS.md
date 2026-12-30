# Milestone 3: lighting and rendering presets

Date: 2026-12-23. Machine: Apple M5 Pro (18 CPU and 20 GPU cores), 48 GB, macOS, Godot 4.7.2, Forward+ on Metal, 1920 x 1080.

![The four presets](images/m03_presets.jpg)

## How the hall is lit

| Brief item | Result |
|---|---|
| Industrial overhead fluorescents, falloff | Ten rows of twin-tube battens. Each row is one area light as long as the row, so falloff and highlights come from the size of the fitting. Warm tubes for the bowlers, cool ones for the mechanics |
| Dynamic machine shadows | Rows over the machines cast moving shadows: none in Low, one in Medium, two in High, three in Ultra |
| Contact shadows, ambient occlusion | Screen-space ambient occlusion from Medium up |
| Global illumination | Three reflection probes, one per room. Each photographs its room and lights it with that picture, which gives one bounce. Ultra adds light bounced between nearby parts |
| Reflections | The probes everywhere. Screen-space reflections in High and Ultra, so the lanes mirror pins and players |
| Emergency lighting | Five twin-head fittings take over when the overhead lights are switched off |
| Indicator lights | Each machine's trouble light throws its own red onto the frame while it is lit |
| Flashlight | Now with the pattern of a real reflector: a hot centre, a faint ring, a soft edge |

![Hall lights off](images/m03_dark.jpg)

**What was tried and left out.** Godot's SDFGI does not pick up area lights in this version, so the picture only got darker. Occlusion culling behind the masking wall hid a tenth of the parts and cost more than it saved. Drawing on a separate processor core raised the frame rate, but the [engine's documentation](https://docs.godotengine.org/en/4.7/tutorials/performance/thread_safe_apis.html) lists known bugs in that mode, so it stays an option described in the README.

## Performance

Before is the untouched project from the start of milestone 1. Each figure is the middle of three matched rounds from nine viewpoints, with the lowest and highest round in brackets. Other programs used 0.5 to 4 of the 18 processor cores meanwhile, so read the frame rates as lower bounds.

### Machines at rest

| Preset | Frames per second | Slowest 1% | GPU load | Memory | Draw calls | Triangles |
|---|---|---|---|---|---|---|
| Before | 89 (85 to 94) | 48 | 55% | 903 MB | 10,715 | 14.3 M |
| Low | 146 (143 to 152) | 71 | 52% | 964 MB | 2,929 | 5.4 M |
| Medium | 101 (98 to 103) | 50 | 64% | 973 MB | 4,368 | 8.5 M |
| High | 79 (73 to 83) | 40 | 62% | 990 MB | 6,663 | 13.4 M |
| Ultra | 71 (69 to 73) | 41 | 71% | 995 MB | 8,148 | 14.2 M |

Draw calls do not depend on what else the Mac is doing, so they are the firmest comparison. All four presets need fewer than the old hall did, because small parts no longer cast shadows that nobody can see.

### Machines cycling

Here every sample covers one whole machine cycle, from the lounge and from the rear walkway. Shorter samples caught different parts of a cycle and could not be compared. "Before" is the old look with the new waiting rack, so the only difference is the picture.

| Preset | One machine | Slowest 1% | All four at once | Slowest 1% |
|---|---|---|---|---|
| Before | 64 (59 to 71) | 30 | 46 (43 to 49) | 10 |
| Low | 120 (117 to 124) | 53 | 84 (79 to 89) | 15 |
| Medium | 92 (89 to 94) | 45 | 61 (59 to 64) | 12 |
| High | 73 (71 to 76) | 35 | 50 (46 to 52) | 11 |

High is slower than the old hall at rest and faster while machines run. The slowest 1% with four machines comes from the preserved physics step, which fills most of the main thread, and it is about the same in every version of this table.

The physics clock held 120 steps per second in every run.

## Completion report

1. **Implemented.** The lighting above, four presets, the choice of a first preset from the graphics card's name, and the flashlight's beam.
2. **Files.** New in `godot/`: `scripts/game/center_lighting.gd`, `graphics_settings.gd`, `render_budget.gd`, `tests/game/test_graphics_presets.gd`. Changed: `scripts/player/flashlight.gd`, `scripts/game/bowling_center.gd`, `tools/run_benchmark.py`, `tools/benchmark_graphics.gd`, `README.md`.
3. **Why this way.** Area lights cost more than plain lamps, but they are the reason that the lanes and the steel look lit by tubes. Most of the cost was paid back by leaving out shadows and parts smaller than a few pixels.
4. **Performance.** The tables above. **The 60 frames per second target:** Medium meets it, with 61 as its lowest average while all four machines cycle, and the game now starts with it on this kind of Mac. High meets it at rest and with one machine cycling, not with all four at once.
5. **Tests.** The 7 preset tests pass. The full game suite ran on the same copy as milestone 2: 1,112 tests, none worse than before.
6. **Physics preserved.** The same bit-identical comparison as [milestone 2](M02_INDUSTRIAL_REDESIGN.md) covers both, because it ran with this lighting in place. Physics work changed by 0.14%.
7. **Limits.** Nothing was measured on Windows or on integrated graphics, so Low is a prediction there. Metal gives no timing per effect, only the load of the whole graphics processor. One attempt at the benchmark stopped because its first run wrote no result, for a reason I could not find. The runner now repeats such a run and keeps its log. It has not happened again in 27 runs.
8. **Unrelated issues.** The slow single frames while four machines cycle come from the physics step, which may not change for a visual milestone. _Corrected with milestone 4: this report first said that they were there before. The table compares versions that all have the waiting rack. The untouched project, without it, reached 24 frames per second in the slowest 1% with four machines, not 10. See [milestone 4](M04_INDUSTRIAL_INTERFACE.md)._
9. **Next.** Milestone 4, the industrial interface.

The raw results are not part of the repository.
