# BowlingSim2027 — AI-Powered Industrial Digital Twin and Maintenance Simulator

Four Brunswick GS-Series pinsetters in a bowling centre that you can bowl in, walk through and repair. Every pin, belt and switch is simulated: a machine stops because something is stuck in it, and it runs again when you have taken that out. An assistant reads the official manuals, the live state of the machines and their history. It answers with its sources and shows you the part in the hall. It can never touch a machine.

![The affected sensor, marked on the machine](docs/reports/images/m11_affected_sensor.jpg)

## What is inside

| | |
|---|---|
| **The machines** | Four pinsetters in two lane pairs, about 1,000 moving bodies at 120 physics ticks a second. Mechanics in C++20 with Jolt, lane controllers in Rust, scenes and player in Godot 4.7 |
| **Faults and repairs** | 47 error codes of the real controller, each caused by a physical fault. In training you pick the cause or let the game draw one. Diagnose with a meter, clear jams, change parts, prove the repair with a restart. A reset repairs nothing. On the easier levels a panel can also service a worn motor or a blown fuse |
| **The workstation** | Ten instruments on the number keys: live drives, switches, faults, cycles and history of all lanes, in the look of a score sheet |
| **The assistant** | Questions in your own words, answers in checked statements with the page of the manual, ten safe actions that mark, open or draw something |
| **The history** | PostgreSQL with pgvector keeps every stop, cycle and repair, and 1,088 passages of four official manuals |

![Four of the instruments](docs/reports/images/m11_instruments.jpg)

## Start

The game needs Godot 4.7.2 and, for its native parts, Rust 1.94 or later, CMake 3.20 or later, a C++20 compiler and Python 3. [ENVIRONMENT.md](docs/ENVIRONMENT.md#install-godot-472-macos) says where the script looks for Godot.

```bash
godot/tools/setup.sh
```

The script ends with the path of Godot. Start the game with that path and `--path godot`, for example:

```bash
~/.cache/bowlingsim2027/godot-4.7.2/Godot.app/Contents/MacOS/Godot --path godot
```

For the full assistant, start the database and the backend beside it. Docker does the rest:

```bash
python3 -m backend.db.setup_env && docker compose --profile backend up -d
```

[Setting it up and running it](docs/DEPLOYMENT.md) has every step, including the manuals, a key for Claude or Gemini, and what to do when something does not work.

## Read more

| Document | About |
|---|---|
| [Architecture](docs/ARCHITECTURE.md) | The parts, the way of a question, what keeps the assistant harmless, what happens when a part is away |
| [Deployment](docs/DEPLOYMENT.md) | Installation, containers, migrations, settings, tests |
| [API](docs/API.md) | Every route of the backend |
| [AI evaluation](docs/reports/AI_EVALUATION.md) | How well the assistant finds, counts and answers, on questions it had never seen |
| [Performance](docs/reports/PERFORMANCE.md) | Frame rates, physics work, response times, before and after |
| [Reports of the twelve milestones](docs/reports/) | What was built, why, and what is not good yet |
| [The game](godot/README.md), [the backend](backend/README.md) | Keys and instruments, routes and settings |
| [GS-Series reference](docs/GS_SERIES_REFERENCE.md), [error codes](docs/GS_NEXGEN_DIAGNOSTICS.md) | What the simulation takes from the manuals |
| [Decisions](docs/adr/) | Why things are as they are |

## Tests

```bash
tests/run_all.py
```

plays two recorded scenarios again and compares them bit for bit with the stored recordings, and runs the contract, backend, native and logic tests. The [game suite and the failure tests](docs/DEPLOYMENT.md#tests) take longer and are run by name. All of it needs the setup above, the `.venv` from [step 2 of the deployment](docs/DEPLOYMENT.md#2-the-database-and-the-manuals) and a `python3` of 3.12 or later. The recordings repeat bit for bit only on Apple silicon with Godot 4.7.2; on another computer that part reports differences.

## What it is not

This is a training and entertainment simulator, not a replacement for training approved by the manufacturer. It is not made or endorsed by Brunswick, not connected to a real machine and not calibrated against one. Facts about the machines carry the page of an official manual. What is not in a manual is marked as an assumption of the game, and 47 of the 312 parts are marked as not verified yet (`TODO(UNVERIFIED)`). The manuals themselves are not part of the repository.
