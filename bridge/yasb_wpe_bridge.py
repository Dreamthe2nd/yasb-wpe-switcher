"""Click-time router invoked by YASB's WallpapersWidget run_after hook.

Routes wpe_* thumbnails to Wallpaper Engine (wallpaper64.exe -control openWallpaper)
using the project's project.json, and routes static images by unloading Wallpaper
Engine cleanly (-control closeWallpaper) without killing wallpaper64.exe.
After switching, spawns a non-blocking incremental sync (30s cooldown) so future
Wallpaper Engine additions/removals stay up to date automatically.
"""

from __future__ import annotations

import ctypes
import json
import os
import subprocess
import sys
import time
from ctypes import wintypes
from datetime import datetime
from pathlib import Path

BRIDGE_DIR = Path(__file__).resolve().parent
PATHS_FILE = BRIDGE_DIR / "paths.json"
LOG_FILE = BRIDGE_DIR / "bridge.log"
SYNC_SCRIPT = BRIDGE_DIR / "sync_wpe.py"

MAX_LOG_LINES = 400
CREATE_NO_WINDOW = 0x08000000
DETACHED_PROCESS = 0x00000008
POST_CLICK_SYNC_COOLDOWN = "30"

PREFIX_MAP = (
    ("wpe_ws_", "workshop_dirs"),
    ("wpe_def_", "defaultprojects_dirs"),
    ("wpe_my_", "myprojects_dirs"),
)


def log(message: str, level: str = "INFO") -> None:
    """Append a timestamped log line to bridge.log and cap total lines."""
    BRIDGE_DIR.mkdir(parents=True, exist_ok=True)
    ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    entry = f"[{ts}] [{level}] [bridge] {message}\n"
    try:
        lines: list[str] = []
        if LOG_FILE.exists():
            lines = LOG_FILE.read_text(encoding="utf-8", errors="replace").splitlines(keepends=True)
        lines.append(entry)
        if len(lines) > MAX_LOG_LINES:
            lines = lines[-MAX_LOG_LINES:]
        LOG_FILE.write_text("".join(lines), encoding="utf-8")
    except OSError:
        pass


# --- Fast Win32 process check (no subprocess/console flash) ---

TH32CS_SNAPPROCESS = 0x00000002
INVALID_HANDLE_VALUE = ctypes.c_void_p(-1).value


class PROCESSENTRY32W(ctypes.Structure):
    _fields_ = [
        ("dwSize", wintypes.DWORD),
        ("cntUsage", wintypes.DWORD),
        ("th32ProcessID", wintypes.DWORD),
        ("th32DefaultHeapID", ctypes.c_size_t),
        ("th32ModuleID", wintypes.DWORD),
        ("cntThreads", wintypes.DWORD),
        ("th32ParentProcessID", wintypes.DWORD),
        ("pcPriClassBase", ctypes.c_long),
        ("dwFlags", wintypes.DWORD),
        ("szExeFile", wintypes.WCHAR * 260),
    ]


def is_process_running(exe_names: tuple[str, ...]) -> bool:
    """Return True if any process matching exe_names (case-insensitive) is active."""
    targets = {n.lower() for n in exe_names}
    kernel32 = ctypes.windll.kernel32
    snap = kernel32.CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS, 0)
    if snap == INVALID_HANDLE_VALUE:
        return False
    try:
        entry = PROCESSENTRY32W()
        entry.dwSize = ctypes.sizeof(PROCESSENTRY32W)
        if not kernel32.Process32FirstW(snap, ctypes.byref(entry)):
            return False
        while True:
            if entry.szExeFile.lower() in targets:
                return True
            if not kernel32.Process32NextW(snap, ctypes.byref(entry)):
                break
        return False
    finally:
        kernel32.CloseHandle(snap)


def load_paths() -> dict:
    """Load cached paths.json, running an initial sync if missing."""
    if PATHS_FILE.is_file():
        try:
            return json.loads(PATHS_FILE.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            pass

    # Fallback: populate paths.json on the fly
    sys.path.insert(0, str(BRIDGE_DIR))
    import sync_wpe  # noqa: E402

    sync_wpe.sync(quiet=True)
    return json.loads(PATHS_FILE.read_text(encoding="utf-8"))


def find_project_json(roots: list[str], folder_name: str) -> Path | None:
    for root in roots:
        candidate = Path(root) / folder_name / "project.json"
        if candidate.is_file():
            return candidate
    return None


def ensure_wpe_running(wpe_exe: str) -> bool:
    """Start wallpaper64.exe if it isn't running and wait briefly for IPC readiness."""
    exe_name = Path(wpe_exe).name.lower()
    if is_process_running((exe_name, "wallpaper64.exe", "wallpaper32.exe")):
        return True

    log(f"Wallpaper Engine not running; starting {wpe_exe}")
    try:
        subprocess.Popen(
            [wpe_exe],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            creationflags=CREATE_NO_WINDOW | DETACHED_PROCESS,
            close_fds=True,
        )
    except OSError as exc:
        log(f"Failed to start {wpe_exe}: {exc}", level="ERROR")
        return False

    deadline = time.monotonic() + 8.0
    while time.monotonic() < deadline:
        if is_process_running((exe_name, "wallpaper64.exe", "wallpaper32.exe")):
            time.sleep(2.5)  # Allow Wallpaper Engine IPC listener to initialize
            return True
        time.sleep(0.2)

    log("Timed out waiting for Wallpaper Engine process to appear", level="WARN")
    return False


def run_wpe_control(wpe_exe: str, args: list[str]) -> int:
    """Execute a Wallpaper Engine -control command silently."""
    cmd = [wpe_exe, *args]
    res = subprocess.run(
        cmd,
        stdin=subprocess.DEVNULL,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        creationflags=CREATE_NO_WINDOW,
        timeout=15,
    )
    return res.returncode


def spawn_background_sync() -> None:
    """Fire-and-forget incremental sync (with cooldown) so switching stays instant."""
    if not SYNC_SCRIPT.is_file():
        return
    py_exe = Path(sys.executable)
    pythonw = py_exe.with_name("pythonw.exe")
    runner = str(pythonw if pythonw.is_file() else py_exe)
    try:
        subprocess.Popen(
            [runner, str(SYNC_SCRIPT), "--quiet", "--cooldown", POST_CLICK_SYNC_COOLDOWN],
            stdin=subprocess.DEVNULL,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            creationflags=CREATE_NO_WINDOW | DETACHED_PROCESS,
            close_fds=True,
        )
    except OSError:
        pass


def parse_image_arg(argv: list[str]) -> Path | None:
    if not argv:
        return None
    raw = " ".join(argv).strip()
    # Strip any stray outer quotes (guards against double-quoting or manual calls)
    while len(raw) >= 2 and ((raw[0] == '"' and raw[-1] == '"') or (raw[0] == "'" and raw[-1] == "'")):
        raw = raw[1:-1].strip()
    if not raw:
        return None
    return Path(raw)


def main() -> int:
    started = time.perf_counter()
    image_path = parse_image_arg(sys.argv[1:])
    if image_path is None:
        log("Invoked without an image path argument", level="ERROR")
        return 2

    try:
        paths = load_paths()
    except Exception as exc:
        log(f"Failed loading paths.json: {exc}", level="ERROR")
        return 1

    wpe_exe = paths.get("wallpaper64_exe", "")
    if not wpe_exe or not Path(wpe_exe).is_file():
        log(f"wallpaper64.exe not found at '{wpe_exe}'", level="ERROR")
        return 1

    filename = image_path.name
    stem = image_path.stem
    low_name = filename.lower()

    matched_prefix = None
    roots_key = None
    for prefix, key in PREFIX_MAP:
        if low_name.startswith(prefix):
            matched_prefix = prefix
            roots_key = key
            break

    exit_code = 0

    if matched_prefix and roots_key:
        # Route A: Wallpaper Engine project
        folder_name = stem[len(matched_prefix):]
        project_json = find_project_json(paths.get(roots_key, []), folder_name)

        if project_json is None:
            # Refresh paths once in case a Steam library moved or was added
            sys.path.insert(0, str(BRIDGE_DIR))
            import sync_wpe  # noqa: E402

            sync_wpe.sync(quiet=True)
            paths = load_paths()
            project_json = find_project_json(paths.get(roots_key, []), folder_name)

        if project_json is None:
            log(f"ROUTE_WPE missing project.json for '{filename}' (folder='{folder_name}')", level="ERROR")
            return 3

        if not ensure_wpe_running(wpe_exe):
            return 4

        try:
            exit_code = run_wpe_control(
                wpe_exe,
                ["-control", "openWallpaper", "-file", str(project_json)],
            )
            elapsed_ms = int((time.perf_counter() - started) * 1000)
            log(
                f"ROUTE_WPE file='{filename}' -> '{project_json}' exit={exit_code} ({elapsed_ms}ms)",
                level="INFO" if exit_code == 0 else "ERROR",
            )
        except Exception as exc:
            log(f"ROUTE_WPE error executing openWallpaper: {exc}", level="ERROR")
            return 5
    else:
        # Route B: Standard static image (already applied natively by YASB)
        if is_process_running((Path(wpe_exe).name.lower(), "wallpaper64.exe", "wallpaper32.exe")):
            try:
                exit_code = run_wpe_control(wpe_exe, ["-control", "closeWallpaper"])
                elapsed_ms = int((time.perf_counter() - started) * 1000)
                log(
                    f"ROUTE_STATIC file='{filename}' -> closeWallpaper exit={exit_code} ({elapsed_ms}ms)",
                    level="INFO" if exit_code == 0 else "ERROR",
                )
            except Exception as exc:
                log(f"ROUTE_STATIC error executing closeWallpaper: {exc}", level="ERROR")
                return 6
        else:
            elapsed_ms = int((time.perf_counter() - started) * 1000)
            log(f"ROUTE_STATIC file='{filename}' -> WPE not running, native active ({elapsed_ms}ms)")

    # Keep future wallpapers synced automatically without adding latency to switching
    spawn_background_sync()
    return exit_code


if __name__ == "__main__":
    sys.exit(main())
