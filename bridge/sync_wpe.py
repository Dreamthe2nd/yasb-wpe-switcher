"""Sync Wallpaper Engine preview thumbnails into a unified YASB wallpaper folder.

Crawls Steam Workshop (431960), stock (defaultprojects), and custom (myprojects)
across all discovered Steam libraries, copies new/updated previews using
deterministic wpe_ws_ / wpe_def_ / wpe_my_ prefixes, garbage-collects stale
wpe_* thumbnails, and never touches non-wpe_* static wallpapers.
"""

from __future__ import annotations

import argparse
import json
import os
import re
import shutil
import sys
import time
import winreg
from datetime import datetime
from pathlib import Path

BRIDGE_DIR = Path.home() / ".config" / "yasb" / "wpe-bridge"
PATHS_FILE = BRIDGE_DIR / "paths.json"
LOG_FILE = BRIDGE_DIR / "bridge.log"
LOCK_FILE = BRIDGE_DIR / "sync.lock"
DEFAULT_UNIFIED_DIR = Path.home() / "Pictures" / "Wallpapers"

MAX_LOG_LINES = 400
WPE_PREFIXES = ("wpe_ws_", "wpe_def_", "wpe_my_")
SUPPORTED_EXTS = (".jpg", ".jpeg", ".png", ".gif", ".webp", ".bmp")
FALLBACK_PREVIEWS = (
    "preview.jpg",
    "preview.jpeg",
    "preview.png",
    "preview.gif",
    "preview.webp",
    "preview.bmp",
)


def log(message: str, level: str = "INFO") -> None:
    """Append a timestamped log line to bridge.log and cap total lines."""
    BRIDGE_DIR.mkdir(parents=True, exist_ok=True)
    ts = datetime.now().strftime("%Y-%m-%d %H:%M:%S")
    entry = f"[{ts}] [{level}] [sync] {message}\n"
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


def _read_registry_value(root: int, subkey: str, value_name: str) -> str | None:
    try:
        with winreg.OpenKey(root, subkey) as key:
            val, _ = winreg.QueryValueEx(key, value_name)
            if isinstance(val, str) and val.strip():
                return val.strip()
    except OSError:
        return None
    return None


def discover_steam_roots() -> list[Path]:
    """Locate Steam install roots via Windows Registry and common fallback paths."""
    candidates: list[str] = []
    reg_queries = [
        (winreg.HKEY_CURRENT_USER, r"Software\Valve\Steam", "SteamPath"),
        (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\WOW6432Node\Valve\Steam", "InstallPath"),
        (winreg.HKEY_LOCAL_MACHINE, r"SOFTWARE\Valve\Steam", "InstallPath"),
    ]
    for root, subkey, name in reg_queries:
        val = _read_registry_value(root, subkey, name)
        if val:
            candidates.append(val)

    candidates.extend([
        r"C:\Program Files (x86)\Steam",
        r"C:\Program Files\Steam",
    ])

    seen: set[str] = set()
    roots: list[Path] = []
    for raw in candidates:
        p = Path(os.path.normpath(raw))
        key = str(p).lower()
        if key not in seen and p.is_dir():
            seen.add(key)
            roots.append(p)
    return roots


def parse_library_folders(steam_roots: list[Path]) -> list[Path]:
    """Parse libraryfolders.vdf from each Steam root to find all active Steam libraries."""
    seen: set[str] = set()
    libraries: list[Path] = []

    def add_lib(path: Path) -> None:
        norm = Path(os.path.normpath(str(path)))
        key = str(norm).lower()
        if key not in seen and norm.is_dir():
            seen.add(key)
            libraries.append(norm)

    path_pattern = re.compile(r'"path"\s+"([^"]+)"', re.IGNORECASE)
    for root in steam_roots:
        add_lib(root)
        vdf = root / "steamapps" / "libraryfolders.vdf"
        if not vdf.is_file():
            continue
        try:
            text = vdf.read_text(encoding="utf-8", errors="replace")
        except OSError:
            continue
        for match in path_pattern.finditer(text):
            raw_path = match.group(1).replace("\\\\", "\\")
            add_lib(Path(raw_path))

    return libraries


def discover_wpe_paths() -> dict:
    """Resolve wallpaper64.exe and all Wallpaper Engine project/workshop directories."""
    steam_roots = discover_steam_roots()
    libraries = parse_library_folders(steam_roots)

    wallpaper64_exe: str | None = None
    wallpaper32_fallback: str | None = None
    workshop_dirs: list[str] = []
    defaultprojects_dirs: list[str] = []
    myprojects_dirs: list[str] = []

    for lib in libraries:
        ws = lib / "steamapps" / "workshop" / "content" / "431960"
        if ws.is_dir():
            workshop_dirs.append(str(ws))

        wpe_dir = lib / "steamapps" / "common" / "wallpaper_engine"
        if wpe_dir.is_dir():
            exe64 = wpe_dir / "wallpaper64.exe"
            exe32 = wpe_dir / "wallpaper32.exe"
            if exe64.is_file() and not wallpaper64_exe:
                wallpaper64_exe = str(exe64)
            if exe32.is_file() and not wallpaper32_fallback:
                wallpaper32_fallback = str(exe32)

            dp = wpe_dir / "projects" / "defaultprojects"
            if dp.is_dir():
                defaultprojects_dirs.append(str(dp))

            mp = wpe_dir / "projects" / "myprojects"
            if mp.is_dir():
                myprojects_dirs.append(str(mp))

    return {
        "wallpaper64_exe": wallpaper64_exe or wallpaper32_fallback or "",
        "unified_dir": str(DEFAULT_UNIFIED_DIR),
        "steam_libraries": [str(p) for p in libraries],
        "workshop_dirs": workshop_dirs,
        "defaultprojects_dirs": defaultprojects_dirs,
        "myprojects_dirs": myprojects_dirs,
    }


def find_preview_file(project_dir: Path) -> Path | None:
    """Resolve the preview image path from project.json or standard fallback filenames."""
    project_json = project_dir / "project.json"
    if not project_json.is_file():
        return None

    preview_name: str | None = None
    try:
        data = json.loads(project_json.read_text(encoding="utf-8-sig", errors="replace"))
        if isinstance(data, dict):
            raw_preview = data.get("preview")
            if isinstance(raw_preview, str) and raw_preview.strip():
                preview_name = raw_preview.strip()
    except (OSError, ValueError):
        pass

    if preview_name:
        candidate = (project_dir / preview_name).resolve()
        try:
            # Ensure preview stays inside the project directory
            candidate.relative_to(project_dir.resolve())
            if candidate.is_file() and candidate.suffix.lower() in SUPPORTED_EXTS:
                return candidate
        except ValueError:
            pass

    # Fallback scan (case-insensitive)
    try:
        entries = {entry.name.lower(): entry for entry in project_dir.iterdir() if entry.is_file()}
    except OSError:
        return None

    for name in FALLBACK_PREVIEWS:
        if name in entries:
            return entries[name]

    return None


def needs_copy(src: Path, dst: Path, force: bool = False) -> bool:
    if force or not dst.is_file():
        return True
    try:
        s_stat = src.stat()
        d_stat = dst.stat()
        return (s_stat.st_size != d_stat.st_size) or (int(s_stat.st_mtime) != int(d_stat.st_mtime))
    except OSError:
        return True


def acquire_lock() -> bool:
    BRIDGE_DIR.mkdir(parents=True, exist_ok=True)
    if LOCK_FILE.exists():
        try:
            age = time.time() - LOCK_FILE.stat().st_mtime
            if age > 120:
                LOCK_FILE.unlink(missing_ok=True)
            else:
                return False
        except OSError:
            return False
    try:
        fd = os.open(str(LOCK_FILE), os.O_CREAT | os.O_EXCL | os.O_WRONLY)
        os.write(fd, str(os.getpid()).encode("ascii"))
        os.close(fd)
        return True
    except OSError:
        return False


def release_lock() -> None:
    try:
        LOCK_FILE.unlink(missing_ok=True)
    except OSError:
        pass


def cooldown_active(cooldown_seconds: float) -> bool:
    if cooldown_seconds <= 0 or not PATHS_FILE.is_file():
        return False
    try:
        data = json.loads(PATHS_FILE.read_text(encoding="utf-8"))
        last_epoch = float(data.get("last_sync_epoch", 0))
        return (time.time() - last_epoch) < cooldown_seconds
    except (OSError, ValueError, TypeError):
        return False


def sync(force: bool = False, quiet: bool = False, cooldown: float = 0.0) -> dict:
    """Run a full incremental sync of WPE previews and update paths.json."""
    if cooldown_active(cooldown):
        return {"skipped": "cooldown"}

    if not acquire_lock():
        return {"skipped": "locked"}

    started = time.perf_counter()
    try:
        config = discover_wpe_paths()
        unified_dir = Path(config["unified_dir"])
        unified_dir.mkdir(parents=True, exist_ok=True)

        sources: list[tuple[str, str, list[str]]] = [
            ("ws", "wpe_ws_", config["workshop_dirs"]),
            ("def", "wpe_def_", config["defaultprojects_dirs"]),
            ("my", "wpe_my_", config["myprojects_dirs"]),
        ]

        expected_lower: set[str] = set()
        counts = {"ws": 0, "def": 0, "my": 0}
        copied = 0
        unchanged = 0
        skipped_no_preview = 0
        errors = 0

        for key, prefix, roots in sources:
            for root_str in roots:
                root_path = Path(root_str)
                if not root_path.is_dir():
                    continue
                try:
                    subdirs = [d for d in root_path.iterdir() if d.is_dir()]
                except OSError:
                    continue

                for sub in subdirs:
                    if not (sub / "project.json").is_file():
                        continue
                    preview = find_preview_file(sub)
                    if not preview:
                        skipped_no_preview += 1
                        continue

                    ext = preview.suffix.lower()
                    dest_name = f"{prefix}{sub.name}{ext}"
                    dest_path = unified_dir / dest_name
                    expected_lower.add(dest_name.lower())
                    counts[key] += 1

                    try:
                        if needs_copy(preview, dest_path, force=force):
                            shutil.copy2(preview, dest_path)
                            copied += 1
                        else:
                            unchanged += 1
                    except OSError as exc:
                        errors += 1
                        log(f"Copy failed for {preview} -> {dest_path}: {exc}", level="ERROR")

        # Garbage-collect stale wpe_* thumbnails only; preserve all static images untouched
        removed = 0
        static_count = 0
        try:
            for entry in unified_dir.iterdir():
                if not entry.is_file():
                    continue
                low = entry.name.lower()
                if low.startswith(WPE_PREFIXES):
                    if low not in expected_lower:
                        try:
                            entry.unlink()
                            removed += 1
                        except OSError as exc:
                            errors += 1
                            log(f"Failed removing stale thumbnail {entry.name}: {exc}", level="ERROR")
                else:
                    static_count += 1
        except OSError as exc:
            errors += 1
            log(f"Failed scanning unified dir {unified_dir}: {exc}", level="ERROR")

        now = time.time()
        total_wpe = counts["ws"] + counts["def"] + counts["my"]
        config["last_sync_epoch"] = round(now, 3)
        config["last_sync_iso"] = datetime.fromtimestamp(now).isoformat(timespec="seconds")
        config["counts"] = {
            "ws": counts["ws"],
            "def": counts["def"],
            "my": counts["my"],
            "total_wpe": total_wpe,
            "static": static_count,
        }

        # Atomic write for paths.json
        tmp_paths = PATHS_FILE.with_suffix(".json.tmp")
        tmp_paths.write_text(json.dumps(config, indent=2), encoding="utf-8")
        os.replace(tmp_paths, PATHS_FILE)

        elapsed_ms = int((time.perf_counter() - started) * 1000)
        summary = (
            f"Synced {total_wpe} WPE thumbnails "
            f"(ws={counts['ws']}, def={counts['def']}, my={counts['my']}), "
            f"static={static_count}, copied={copied}, unchanged={unchanged}, "
            f"removed={removed}, missing_preview={skipped_no_preview}, "
            f"errors={errors} in {elapsed_ms}ms"
        )
        if copied > 0 or removed > 0 or errors > 0 or not quiet:
            log(summary)
        if not quiet:
            print(summary)

        return {
            "counts": config["counts"],
            "copied": copied,
            "unchanged": unchanged,
            "removed": removed,
            "missing_preview": skipped_no_preview,
            "errors": errors,
            "elapsed_ms": elapsed_ms,
            "paths_file": str(PATHS_FILE),
            "unified_dir": str(unified_dir),
            "wallpaper64_exe": config["wallpaper64_exe"],
        }
    finally:
        release_lock()


def main() -> int:
    parser = argparse.ArgumentParser(description="Sync Wallpaper Engine thumbnails for YASB.")
    parser.add_argument("--force", action="store_true", help="Force re-copy all thumbnails.")
    parser.add_argument("--quiet", action="store_true", help="Suppress stdout and routine unchanged logs.")
    parser.add_argument(
        "--cooldown",
        type=float,
        default=0.0,
        help="Skip sync if last sync occurred within this many seconds.",
    )
    args = parser.parse_args()
    result = sync(force=args.force, quiet=args.quiet, cooldown=args.cooldown)
    return 1 if result.get("errors", 0) > 0 else 0


if __name__ == "__main__":
    sys.exit(main())
