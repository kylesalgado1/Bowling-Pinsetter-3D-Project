# Environment

Pinned toolchain and the commands that build and test the project (SPEC §3, §23).

| Tool | Version | Where |
|---|---|---|
| Godot | **4.7.2-stable** (official build `ed1daf0bf`) | `~/.cache/bowlingsim2027/godot-4.7.2/` (outside the repo) |
| GUT | **9.7.1** (the GUT release for Godot 4.7) | `~/.cache/bowlingsim2027/gut-9.7.1/`; the core test runner downloads it and checks its sha256 |
| Python | 3.15 (3.12+ works) | `.venv/` |
| Backend packages | pinned in `backend/requirements.txt` | `.venv/` |

Godot 4.8 came out on 2026-12-10. The project has not been tested with 4.8, and GUT 9.7.x targets 4.7. Upgrade both together.

## Install Godot 4.7.2 (macOS)
```bash
mkdir -p ~/.cache/bowlingsim2027/dl ~/.cache/bowlingsim2027/godot-4.7.2
```
```bash
curl -fL -o ~/.cache/bowlingsim2027/dl/Godot_v4.7.2-stable_macos.universal.zip https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_macos.universal.zip
```
```bash
shasum -a 512 ~/.cache/bowlingsim2027/dl/Godot_v4.7.2-stable_macos.universal.zip
```
The checksum must be `38aa16e5bba2083941fc5b3e54be0089bd4cc35e32415f5b9fd9a8a6a7b9818255d44532ea8ef94b5aef56c4b407c2d634fa4f657e4ebe681ebbf59b7bac69ca`, the value in the release's `SHA512-SUMS.txt`.
```bash
unzip -q -o ~/.cache/bowlingsim2027/dl/Godot_v4.7.2-stable_macos.universal.zip -d ~/.cache/bowlingsim2027/godot-4.7.2
```
For the macOS app (Track 3, `godot/tools/build_app.sh`), install the macOS export template from the same release:
```bash
curl -fL -o ~/.cache/bowlingsim2027/dl/Godot_v4.7.2-stable_export_templates.tpz https://github.com/godotengine/godot/releases/download/4.7.2-stable/Godot_v4.7.2-stable_export_templates.tpz
```
```bash
shasum -a 512 ~/.cache/bowlingsim2027/dl/Godot_v4.7.2-stable_export_templates.tpz
```
The checksum must be `ca4d71c4d7b81dfc15d1a98baa07534aa95b03fdda78a0075b06672e1648d2e5f40980c9adc28d23e1b92e732ee7bf3461997aa804af74ec2fcd7a93ccb84079` (the release's `SHA512-SUMS.txt`).
```bash
mkdir -p ~/Library/Application\ Support/Godot/export_templates/4.7.2.stable && unzip -q -o -j ~/.cache/bowlingsim2027/dl/Godot_v4.7.2-stable_export_templates.tpz templates/macos.zip templates/version.txt -d ~/Library/Application\ Support/Godot/export_templates/4.7.2.stable
```
On Linux, unpack `Godot_v4.7.2-stable_linux.x86_64.zip` to the same folder. Alternatively, point `GODOT=/path/to/godot` at any 4.7.2 binary.

## Python
```bash
python3 -m venv .venv && .venv/bin/pip install -r requirements-dev.txt -r backend/requirements.txt
```

## Tests
Contract (Track 0):
```bash
.venv/bin/python -m unittest discover -s tests/contract -t . -v
```
Logic core, GDScript, headless GUT (Track 1). This builds a throwaway project outside the repo, so Track 3's `godot/project.godot` is never touched:
```bash
godot/tests/core/run_tests.sh
```
Backend (Track 1). No network or API key needed:
```bash
.venv/bin/python -m unittest discover -s backend/tests -t . -v
```
Game, GDScript, headless GUT (Track 3). Runs in `godot/` itself (it calls `godot/tools/setup.sh` first) and starts the backend from the repo venv on a free localhost port with the offline provider, so the assistant is tested with the backend on and off. `BOWLINGSIM_NO_BACKEND=1` skips the backend-on tests (they are reported as pending, never passed):
```bash
godot/tests/run_tests.sh
```
The macOS app (universal, ad-hoc signed, written to `godot/build/BowlingSim2027.app`; needs the export template above):
```bash
godot/tools/build_app.sh
```
Rendered views of the main scene (opens a window; writes PNGs to the given folder, nothing is asserted):
```bash
"$(godot/tools/setup.sh | tail -n1)" --path godot --resolution 1280x720 res://tools/capture_views.tscn -- /tmp/bowlingsim-captures
```
The assistant-context fixture shared by both suites (`backend/tests/fixtures/godot_context_snapshots.json`) is regenerated as described in `godot/tests/core/test_context_fixture.gd` (ADR 0004).

## Backend
Build the retrieval index. It is written to `data/documentation/gs_chunks.sqlite` and gitignored, because it contains manual text:
```bash
.venv/bin/python -m backend.retrieval.build_index
```
Run the API on localhost:
```bash
.venv/bin/python -m uvicorn backend.api.app:app --port 8765
```
Secrets come from `.env` at the repo root (gitignored). See `backend/.env.example`. Without `GEMINI_API_KEY`, the deterministic offline provider answers.
