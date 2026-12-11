# Lists Wallpaper Engine wallpapers AND static images from -StaticDir for FrameWallpapers as JSON:
# { items: [{ title, preview, project, folder, type }], selected: { Monitor0: folder, ... } }.
param(
    [string]$Engine = 'C:\Program Files (x86)\Steam\steamapps\common\wallpaper_engine',
    [string]$Playlist = '',
    [string]$StaticDir = "$env:USERPROFILE\Pictures\Wallpapers"
)

[Console]::OutputEncoding = [Text.Encoding]::UTF8
$workshop = Join-Path (Split-Path (Split-Path $Engine)) 'workshop\content\431960'
$roots = @($workshop, (Join-Path $Engine 'projects\myprojects'), (Join-Path $Engine 'projects\defaultprojects'))

$config = $null
try { $config = Get-Content -LiteralPath (Join-Path $Engine 'config.json') -Raw -Encoding UTF8 | ConvertFrom-Json } catch {}

# The playlist's wallpaper folders, if it exists
$only = $null
if ($Playlist -and $config) {
    foreach ($user in $config.PSObject.Properties) {
        $list = @($user.Value.general.playlists) | Where-Object { $_.name -eq $Playlist } | Select-Object -First 1
        if ($list) { $only = @($list.items | ForEach-Object { (Split-Path $_) -replace '\\', '/' }) }
    }
}

$wpeItems = foreach ($root in $roots) {
    if (-not (Test-Path -LiteralPath $root)) { continue }
    foreach ($dir in Get-ChildItem -LiteralPath $root -Directory) {
        if ($only -and ($only -notcontains ($dir.FullName -replace '\\', '/'))) { continue }
        $projectFile = Join-Path $dir.FullName 'project.json'
        if (-not (Test-Path -LiteralPath $projectFile)) { continue }
        try { $project = Get-Content -LiteralPath $projectFile -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
        if (-not $project.preview) { continue }
        $preview = Join-Path $dir.FullName $project.preview
        if (-not (Test-Path -LiteralPath $preview)) { continue }
        [pscustomobject]@{
            title   = if ($project.title) { [string]$project.title } else { $dir.Name }
            preview = $preview -replace '\\', '/'
            project = $projectFile -replace '\\', '/'
            folder  = $dir.FullName -replace '\\', '/'
            type    = 'wpe'
        }
    }
}

# Static image wallpapers (skip any leftover wpe_* thumbnail cache files)
$staticExts = @('.png', '.jpg', '.jpeg', '.gif', '.bmp', '.tif', '.tiff', '.webp')
$staticItems = @()
if ($StaticDir -and (Test-Path -LiteralPath $StaticDir)) {
    $staticItems = foreach ($file in Get-ChildItem -LiteralPath $StaticDir -File -Recurse) {
        if ($file.Name -match '^wpe_(ws|def|my)_') { continue }
        if ($staticExts -notcontains $file.Extension.ToLowerInvariant()) { continue }
        $full = $file.FullName -replace '\\', '/'
        [pscustomobject]@{
            title   = $file.BaseName
            preview = $full
            project = ''
            folder  = $full
            type    = 'static'
        }
    }
}

$allItems = @($wpeItems) + @($staticItems)

# What each monitor shows, from Wallpaper Engine's settings
$selected = @{}
if ($config) {
    foreach ($user in $config.PSObject.Properties) {
        $chosen = $user.Value.general.wallpaperconfig.selectedwallpapers
        if (-not $chosen) { continue }
        foreach ($monitor in $chosen.PSObject.Properties) {
            if ($monitor.Value.file) { $selected[$monitor.Name] = (Split-Path $monitor.Value.file) -replace '\\', '/' }
        }
    }
}

@{ items = @($allItems | Sort-Object title); selected = $selected } | ConvertTo-Json -Depth 4 -Compress
