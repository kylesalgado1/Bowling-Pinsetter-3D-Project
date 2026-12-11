"""BowlingSim2027 AI mechanic assistant backend (SPEC sections 12-19).

The backend explains and requests visualisations. It never decides machine
state, never validates repairs and never sees hidden fault data beyond the
context snapshot that Godot sends (docs/adr/0002-ai-boundary.md).
"""

from __future__ import annotations
