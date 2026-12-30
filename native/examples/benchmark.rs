//! Run native/benchmark.sh for host resource usage, or cargo run --release
//! --example benchmark -- compare 300 for the in-process comparison alone.
//! This is an accelerated virtual signal trace. It never sleeps or accesses Godot.
use gs_controller::{
    BA, EJ, EL, Lane, Signals,
    state::{Action, Contacts, State},
    watchdogs::Inputs,
};
use std::{array, hint::black_box, sync::mpsc::sync_channel, thread, time::Instant};

const STEP_MS: u32 = 10;
const PERIOD: usize = 1_000;
const WARMUP: usize = 3 * PERIOD;
type Pair = [Lane; 2];

#[derive(Clone, Copy)]
struct Frame {
    inputs: [Inputs; 2],
    requests: [u8; 2],
    ec: [bool; 2],
    guard: Option<bool>,
    overload: bool,
    probe: bool,
}

// Pairs are staggered by 500 ms. Each lane makes ten short holder requests.
// The left count rod stays closed, the right elevator misses EC, the right
// guard jams, then both lanes see AS open. Each stop clears on the next input.
fn frame(phase: usize, probe: bool) -> Frame {
    let mut inputs = [Inputs::default(); 2];
    let mut requests = [0; 2];
    for side in 0..2 {
        let position = (phase + 50 * side) % PERIOD;
        let spot = position / 100;
        if position.is_multiple_of(100) {
            requests[side] = spot as u8 + 1;
        }
        inputs[side] = Inputs {
            running: true,
            distributor_commanded: true,
            count_closed: if side == 0 {
                phase < 500
            } else {
                phase % 100 == 20
            },
            loaded: if position % 100 < 10 {
                1023 ^ (1 << spot)
            } else {
                1023
            },
            missed: 0,
        };
    }
    let pulse = phase.is_multiple_of(100);
    Frame {
        inputs,
        requests,
        ec: [pulse, pulse && (phase == 0 || phase >= 600)],
        guard: phase.is_multiple_of(50).then_some(phase != 750),
        overload: phase == 850,
        probe,
    }
}

#[derive(Default)]
struct Output {
    codes: [u8; 2],
    stopped_at: [u64; 2],
    sampled: Option<Instant>,
}

fn step(pair: &mut Pair, input: Frame) -> Output {
    let mut output = Output::default();
    for (side, lane) in pair.iter_mut().enumerate() {
        if lane.state == State::Fault {
            lane.cycle = Default::default();
            let home = Contacts {
                a: true,
                sm: true,
                st: true,
                ..Default::default()
            };
            lane.transition(Action::Retry, home).unwrap();
        }
        if input.requests[side] != 0 {
            lane.timers.request(input.requests[side]);
        }
        lane.timers.sample(input.inputs[side]);
        if input.ec[side] {
            lane.timers.ec_pulse(true);
        }
        if side == 1
            && let Some(closed) = input.guard
        {
            lane.cycle.sample(5, true, closed);
        }
    }
    output.sampled = input.probe.then(Instant::now);
    let signals = Signals {
        overload: input.overload,
        ..Default::default()
    };
    for (side, lane) in pair.iter_mut().enumerate() {
        // Instantaneous contacts are evaluated at the start of the interval.
        // Every timer in this workload expires exactly on a step boundary.
        let mut code = lane.diagnose(signals);
        let immediate = code != 0;
        if !immediate && lane.advance(STEP_MS) {
            code = lane.diagnose(signals);
        }
        if code != 0 {
            lane.transition(Action::Fault, Contacts::default()).unwrap();
            lane.timers.sample(Inputs::default());
            let entry = lane.history.back().unwrap();
            output.codes[side] = entry.indication;
            output.stopped_at[side] = entry.clock_ms;
        }
        if immediate {
            lane.advance(STEP_MS);
        }
    }
    output
}

fn report(metric: &str, mut ns: Vec<u64>) {
    ns.sort_unstable();
    let n = ns.len();
    let percentile = |p: usize| ns[(p * n).div_ceil(100) - 1];
    let mean = ns.iter().sum::<u64>() as f64 / n as f64;
    println!(
        "  {metric:<28} {n:>8} {mean:>10.1} {:>10} {:>10} {:>10}",
        percentile(50),
        percentile(95),
        percentile(99)
    );
}

fn measure(blocks: usize, mut dispatch: impl FnMut([Frame; 2]) -> [Output; 2]) -> u64 {
    let mut ticks = Vec::with_capacity(blocks * PERIOD);
    let mut faults = Vec::new();
    let mut sensors = Vec::new();
    let mut max_delay = [0; 4];
    let mut max_error = 0;
    let mut hash = 0xcbf29ce484222325_u64;
    for tick in 0..WARMUP + blocks * PERIOD {
        let phase = tick % PERIOD;
        let phases = [phase, (phase + PERIOD - 50) % PERIOD];
        // Probe ticks are separate from whole-tick samples. This captures
        // dispatch plus arrival at the last of the four sensor samplers.
        let probe = phase % 32 == 1;
        let inputs = black_box(phases.map(|p| frame(p, probe)));
        let start = Instant::now();
        let outputs = black_box(dispatch(inputs));
        let elapsed = start.elapsed().as_nanos() as u64;
        let mut stopped = false;
        for (p, out) in phases.into_iter().zip(&outputs) {
            // Independent oracle. Check every lane every tick, including quiet intervals.
            let expected = match p {
                499 => [EL, 0],
                599 => [0, EJ],
                750 => [0, 75],
                850 => [BA, BA],
                _ => [0; 2],
            };
            assert_eq!(out.codes, expected, "tick {tick}, phase {p}");
            for (&code, &when) in out.codes.iter().zip(&out.stopped_at) {
                if code != 0 {
                    // Both timed faults start at pair phase zero, when the
                    // rod closes and the right elevator sends its last pulse.
                    let (index, onset, expected_ms) = match code {
                        EL => (0, tick - p, 5000),
                        EJ => (1, tick - p, 6000),
                        75 => (2, tick, 0),
                        BA => (3, tick, 0),
                        _ => unreachable!(),
                    };
                    let delay = when - onset as u64 * u64::from(STEP_MS);
                    max_delay[index] = max_delay[index].max(delay);
                    max_error = max_error.max(delay.abs_diff(expected_ms));
                    assert_eq!(delay, expected_ms, "detection at tick {tick}");
                    stopped = true;
                }
                // FNV-1a in lane order over the complete indication stream.
                hash = (hash ^ u64::from(code)).wrapping_mul(0x100000001b3);
            }
        }
        if tick < WARMUP {
            continue;
        }
        if probe {
            let sampled = outputs.iter().filter_map(|o| o.sampled).max().unwrap();
            sensors.push((sampled - start).as_nanos() as u64);
        } else {
            ticks.push(elapsed);
            if stopped {
                faults.push(elapsed);
            }
        }
    }
    assert_eq!(faults.len(), 8 * blocks);
    report("four-lane tick", ticks);
    report("input to last sample", sensors);
    report("fault tick to host", faults);
    let [el, ej, g, ba] = max_delay;
    println!(
        "  maximum simulated latency (ms)  EL {el}  EJ {ej}  G {g}  AS {ba}  deadline error {max_error}"
    );
    println!("  stream hash {hash:016x}");
    hash
}

fn serial(blocks: usize) -> (u64, [Pair; 2]) {
    println!("Serial");
    let mut pairs = [Pair::default(), Pair::default()];
    let hash = measure(blocks, |inputs| {
        array::from_fn(|i| step(&mut pairs[i], inputs[i]))
    });
    (hash, pairs)
}

fn workers(blocks: usize) -> (u64, [Pair; 2]) {
    println!("Two persistent workers");
    let workers = [0, 1].map(|_| {
        let (send, inputs) = sync_channel(1);
        let (outputs, receive) = sync_channel(1);
        let handle = thread::spawn(move || {
            let mut pair = Pair::default();
            for input in inputs {
                outputs.send(step(&mut pair, input)).unwrap();
            }
            pair
        });
        (send, receive, handle)
    });
    let hash = measure(blocks, |inputs| {
        for ((send, _, _), frame) in workers.iter().zip(inputs) {
            send.send(frame).unwrap();
        }
        // The host waits for both pairs in fixed order before issuing another tick.
        array::from_fn(|i| workers[i].1.recv().unwrap())
    });
    let pairs = workers.map(|(send, _, handle)| {
        drop(send);
        handle.join().unwrap()
    });
    (hash, pairs)
}

#[test]
fn both_schedules_produce_identical_results() {
    assert_eq!(serial(1), workers(1));
}

fn main() {
    let mut args = std::env::args().skip(1);
    let mode = args.next().unwrap_or_else(|| "compare".into());
    let blocks = args.next().map_or(300, |s| s.parse::<usize>().unwrap());
    let repeats = args.next().map_or(1, |s| s.parse::<usize>().unwrap());
    assert!(
        (1..=10_000).contains(&blocks) && (1..=100).contains(&repeats) && args.next().is_none()
    );
    println!(
        "{} measured ticks, {WARMUP} warmup ticks, {STEP_MS} simulated ms/tick",
        blocks * PERIOD
    );
    println!(
        "  {:<28} {:>8} {:>10} {:>10} {:>10} {:>10}",
        "wall latency (ns)", "n", "mean", "p50", "p95", "p99"
    );
    report(
        "empty clock bracket",
        (0..10_000)
            .map(|_| Instant::now().elapsed().as_nanos() as u64)
            .collect(),
    );
    match mode.as_str() {
        "serial" | "workers" => {
            let run = if mode == "serial" { serial } else { workers };
            for _ in 0..repeats {
                black_box(run(blocks));
            }
        }
        "compare" => {
            assert_eq!(repeats, 1);
            let (hash, lanes) = serial(blocks);
            let (worker_hash, worker_lanes) = workers(blocks);
            assert_eq!(hash, worker_hash);
            assert_eq!(lanes, worker_lanes);
            println!("Verified identical indication streams, final lane states and histories.");
        }
        _ => panic!("usage: benchmark [compare|serial|workers] [1..10000 blocks] [resource runs]"),
    }
}
