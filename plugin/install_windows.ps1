$ErrorActionPreference = 'Stop'
$here = $PSScriptRoot
$fusionRoot = Join-Path $env:APPDATA 'Blackmagic Design\DaVinci Resolve\Support\Fusion'
$toolRoot = Join-Path $fusionRoot 'DaVinciSubtitleTool'
$scriptsDir = Join-Path $fusionRoot 'Scripts\Utility'
$runtime = Join-Path $here 'runtime'
$python = Join-Path $runtime 'python.exe'
if (-not (Test-Path $python) -or -not (Test-Path (Join-Path $runtime 'pythonw.exe'))) {
    throw '安装包不完整。请先完整解压，再双击 Install.bat。'
}
# Verify the embedded interpreter and the imports before updating the installation.
& $python -B -c 'import ctypes, msvcrt, windows_helper, subtitle_import, pyexpat, zlib'
if ($LASTEXITCODE -ne 0) { throw '内置 Python 无法运行。请保留此窗口的错误信息。' }

$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
$oldStartup = Get-ItemProperty -Path $runKey -Name 'DaVinciSubtitleToolHelper' -ErrorAction SilentlyContinue
if ($oldStartup) { Remove-ItemProperty -Path $runKey -Name 'DaVinciSubtitleToolHelper' }
Get-CimInstance Win32_Process -Filter "Name = 'pythonw.exe'" | Where-Object {
    $_.CommandLine -and $_.CommandLine.Contains($toolRoot) -and
        ($_.CommandLine.Contains('subtitle_helper.py') -or $_.CommandLine.Contains('windows_helper.py'))
} | ForEach-Object {
    $existing = Get-Process -Id $_.ProcessId -ErrorAction SilentlyContinue
    if ($existing) {
        Stop-Process -InputObject $existing
        if (-not $existing.WaitForExit(5000)) { throw '旧字幕助手未退出，请关闭达芬奇后重试。' }
    }
}

New-Item -ItemType Directory -Force -Path $toolRoot, $scriptsDir | Out-Null
foreach ($name in @('requests', 'responses', 'archive', 'failures')) {
    New-Item -ItemType Directory -Force -Path (Join-Path $toolRoot $name) | Out-Null
}
Copy-Item -LiteralPath $runtime -Destination $toolRoot -Recurse -Force
foreach ($name in @('subtitle_import.py', 'subtitle_helper.py', 'windows_helper.py', 'start_helper.ps1')) {
    Copy-Item -LiteralPath (Join-Path $here $name) -Destination $toolRoot -Force
}
foreach ($name in @('DaVinci Subtitle Export.lua', 'DaVinci Subtitle Replace.lua')) {
    Copy-Item -LiteralPath (Join-Path $here $name) -Destination $scriptsDir -Force
}

$desktop = [Environment]::GetFolderPath('DesktopDirectory')
$shortcut = (New-Object -ComObject WScript.Shell).CreateShortcut((Join-Path $desktop '启动字幕工具.lnk'))
$shortcut.TargetPath = Join-Path $PSHOME 'powershell.exe'
$shortcut.Arguments = '-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File "{0}"' -f (Join-Path $toolRoot 'start_helper.ps1')
$shortcut.WorkingDirectory = $toolRoot
$shortcut.Save()
Write-Host '安装完成。启动或重启达芬奇后，双击桌面上的“启动字幕工具”。'
