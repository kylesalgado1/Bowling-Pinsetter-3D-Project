"""Exit-code handling for scripts that may run inside Blender.

``blender --background --python x.py`` exits 0 even when the script raises, unless the exit is
forced. ``run`` calls ``main`` and always ends the process with a meaningful code.
"""

from __future__ import annotations

import os
import sys
import traceback
from collections.abc import Callable


def in_blender() -> bool:
    try:
        import bpy  # noqa: F401
    except ImportError:
        return False
    return True


def run(main: Callable[[], int | None]) -> None:
    code = 0
    try:
        result = main()
        code = int(result or 0)
    except SystemExit as exc:
        if isinstance(exc.code, int):
            code = exc.code
        elif exc.code:
            print(exc.code, file=sys.stderr)
            code = 1
    except BaseException:  # noqa: BLE001 - report anything and fail
        traceback.print_exc()
        code = 1
    sys.stdout.flush()
    sys.stderr.flush()
    if in_blender():
        os._exit(code)
    sys.exit(code)
