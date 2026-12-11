# YASB × Wallpaper Engine Hybrid Switcher

A lightweight, windowless hybrid wallpaper switcher for Windows that connects **YASB (Yet Another Status Bar)** to **Wallpaper Engine (`wallpaper64.exe`)** — letting you browse and switch between **animated Wallpaper Engine projects** (Steam Workshop, default projects, and custom `myprojects`) and **standard static image wallpapers** from the same YASB gallery.

- No AutoHotkey required
- Never kills or restarts `wallpaper64.exe` on click
- Passes each project's real `project.json` to `wallpaper64.exe -control openWallpaper` (never falls back to static preview images)
- Cleanly unloads Wallpaper Engine via `-control closeWallpaper` when switching to a static image (0% WPE GPU usage)
- Automatically picks up future Workshop subscriptions, custom projects, and static images

---

## Repository Contents

```text
├── bridge/                                  # Option 1: Standalone Python bridge (stock YASB v2 & v3)
│   ├── sync_wpe.py                          # Crawls Steam libraries + WPE dirs, syncs previews & writes paths.json
│   └── yasb_wpe_bridge.py                   # Click-time router invoked by YASB's run_after / runAfter hook
└── yasb3-frame-wallpapers/                  # Option 2: YASB v3 (yasbelestia) Hyprquickpaper slanted drawer
    ├── FrameWallpapers/
    │   ├── FrameWallpapers.qml              # Bottom-rising slanted parallelogram strip + hybrid click router
    │   ├── WallpapersState.qml              # Shared QML singleton for bar-button toggle
    │   ├── qmldir
    │   └── wallpaper-engine.ps1             # Live JSON lister for WPE projects + static wallpapers
    └── FrameWallpaperButton/
        └── FrameWallpaperButton.qml         # Expressive bar icon button with spring hover animation
```

---

## Prerequisites

- **Windows 10 / 11**
- **Wallpaper Engine** installed via Steam (`wallpaper64.exe`)
- **YASB Reborn** (`v2.x` or `v3.0+`)
- **Python 3.10+** (`pythonw.exe`, standard library only — zero `pip` packages needed) for **Option 1**

---

## Option 1: Standalone Python Bridge (Stock YASB v2 & YASB v3)

Works with YASB's built-in `Wallpapers` widget on both YASB v2 and YASB v3.

### 1. Copy the scripts

Copy `bridge/sync_wpe.py` and `bridge/yasb_wpe_bridge.py` into:

```text
%USERPROFILE%\.config\yasb\wpe-bridge\
```

### 2. Run the initial sync

```powershell
python "$env:USERPROFILE\.config\yasb\wpe-bridge\sync_wpe.py"
```

This automatically:
1. Discovers `wallpaper64.exe` and all active Steam libraries from the Windows Registry and `libraryfolders.vdf`.
2. Crawls Steam Workshop (`431960`), `projects\defaultprojects`, and `projects\myprojects`.
3. Copies new/updated preview images into `%USERPROFILE%\Pictures\Wallpapers` with deterministic prefixes (`wpe_ws_<id>`, `wpe_def_<name>`, `wpe_my_<name>`).
4. Removes stale `wpe_*` thumbnails for unsubscribed/deleted projects while **never touching** your static (non-`wpe_*`) wallpapers.
5. Writes `%USERPROFILE%\.config\yasb\wpe-bridge\paths.json` so click-time routing runs in milliseconds without reparsing Steam VDF files.

> Drop any static `.jpg`, `.png`, `.webp`, `.gif`, or `.bmp` wallpapers directly into `%USERPROFILE%\Pictures\Wallpapers` at any time — YASB will show them alongside your Wallpaper Engine projects.

### 3. Find your `pythonw.exe` path

Run this in PowerShell to get the exact path to `pythonw.exe` (windowless Python runner):

```powershell
python -c "import sys, os; print(os.path.join(os.path.dirname(sys.executable), 'pythonw.exe'))"
```

Replace `<PYTHONW_PATH>` and `<USER>` below with your own paths.

### 4. Wire it into YASB

#### YASB v3 (`%USERPROFILE%\.config\yasb\widgets\Wallpapers\Wallpapers.qml`)

Generate your override file first (`yasbc addons install Wallpapers`), then set `folders` and `runAfter`:

```qml
import Yasb.Widgets

Wallpapers {
    settings {
        folders: [
            "C:/Users/<USER>/Pictures/Wallpapers"
        ]
        animation: "circle" // or "" for none
        runAfter: [
            '<PYTHONW_PATH> C:/Users/<USER>/.config/yasb/wpe-bridge/yasb_wpe_bridge.py "{image}"'
        ]
    }
}
```

> **Note:** YASB v3 substitutes `{image}` without adding quotes, so keep `"{image}"` quoted in v3.

#### YASB v2 (`%USERPROFILE%\.config\yasb\config.yaml`)

```yaml
widgets:
  wallpapers:
    type: "yasb.wallpapers.WallpapersWidget"
    options:
      image_path:
        - "C:/Users/<USER>/Pictures/Wallpapers"
      engine:
        enabled: true # set false if you prefer no Qt transition before WPE loads
        animation: "circle"
      run_after:
        - '<PYTHONW_PATH> C:\Users\<USER>\.config\yasb\wpe-bridge\yasb_wpe_bridge.py {image}'
      callbacks:
        on_left: "toggle_gallery"
        on_middle: 'exec <PYTHONW_PATH> C:\Users\<USER>\.config\yasb\wpe-bridge\sync_wpe.py'
        on_right: "change_wallpaper"
```

> **Important for YASB v2:** YASB v2 automatically wraps `{image}` in double quotes — pass bare `{image}` (not `"{image}"`) and use backslashes for the executable path so `cmd.exe` executes it cleanly.

### 5. Optional: Auto-sync future wallpapers at logon & every 15 minutes

`yasb_wpe_bridge.py` already triggers a non-blocking incremental sync (30s cooldown) after every wallpaper switch. To also sync at Windows logon and every 15 minutes with zero persistent background process, run this once in PowerShell:

```powershell
$pythonw = python -c "import sys, os; print(os.path.join(os.path.dirname(sys.executable), 'pythonw.exe'))"
$script  = "$env:USERPROFILE\.config\yasb\wpe-bridge\sync_wpe.py"

$action = New-ScheduledTaskAction -Execute $pythonw -Argument "`"$script`" --quiet"
$tLogon = New-ScheduledTaskTrigger -AtLogOn -User "$env:USERDOMAIN\$env:USERNAME"
$tLogon.Delay = "PT15S"
$tRepeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 15)
$settings = New-ScheduledTaskSettingsSet -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries -StartWhenAvailable -MultipleInstances IgnoreNew
$principal = New-ScheduledTaskPrincipal -UserId "$env:USERDOMAIN\$env:USERNAME" -LogonType Interactive -RunLevel Limited

Register-ScheduledTask -TaskName "YASB-WPE-Sync" -Action $action -Trigger @($tLogon, $tRepeat) -Settings $settings -Principal $principal -Force
```

---

## Option 2: YASB v3 (`yasbelestia`) Hyprquickpaper Slanted Drawer + Bar Icon

If you're using **YASB v3** with the `yasbelestia` frame config, this drop-in widget replaces `FrameWallpapers` with a **bottom-rising Hyprquickpaper-style slanted parallelogram strip** that lists **both** Wallpaper Engine projects (Workshop + Default + MyProjects) and static images in `%USERPROFILE%\Pictures\Wallpapers` live on every open — plus triggers `matugen` theme recolouring.

### 1. Copy the widget folders

Copy both folders from `yasb3-frame-wallpapers/` into `%USERPROFILE%\.config\yasb\widgets\`:

```text
%USERPROFILE%\.config\yasb\widgets\
├── FrameWallpapers\
│   ├── FrameWallpapers.qml
│   ├── WallpapersState.qml
│   ├── qmldir
│   └── wallpaper-engine.ps1
└── FrameWallpaperButton\
    └── FrameWallpaperButton.qml
```

### 2. Add them to `%USERPROFILE%\.config\yasb\config.yaml`

Place `FrameWallpapers` on `frame-bottom` (so the slanted drawer rises smoothly from the bottom edge) and `FrameWallpaperButton` on `frame-left` (for a clickable bar icon alongside the `Alt+B` hotkey):

```yaml
bars:
  frame-left:
    widgets:
      bottom:
        - FrameSystray
        - FrameStatus
        - FrameWallpaperButton
        - FramePowerMenu
        - FrameClock

  frame-bottom:
    widgets:
      center:
        - FrameWallpapers
```

### 3. Reload YASB

Because `WallpapersState.qml` is a QML singleton (`qmldir`), do a full reload once:

```powershell
yasbc reload
```

After that, click the stacked-cards icon on the left bar or press **`Alt+B`** to open the slanted strip. Scroll with your mouse wheel, trackpad, scrollbar, or `Left`/`Right` arrow keys, and press `Enter` or click a card to apply.

---

## Diagnostics

- **Option 1 logs:** `%USERPROFILE%\.config\yasb\wpe-bridge\bridge.log` (automatically trimmed to 400 lines)
- **YASB logs:** `%USERPROFILE%\.config\yasb\yasb.log`
