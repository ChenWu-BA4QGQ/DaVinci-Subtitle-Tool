$ErrorActionPreference = 'Stop'
$here = Split-Path -Parent $MyInvocation.MyCommand.Path
$fusionRoot = Join-Path $env:APPDATA 'Blackmagic Design\DaVinci Resolve\Support\Fusion'
$toolRoot = Join-Path $fusionRoot 'DaVinciSubtitleTool'
$scriptsDir = Join-Path $fusionRoot 'Scripts\Utility'

$python = Get-Command pythonw.exe -ErrorAction SilentlyContinue
if (-not $python) {
    throw '未找到 Python 3。请先安装 Python 3（安装时勾选 Add Python to PATH），然后重新运行安装程序。'
}
$pythonExe = Join-Path (Split-Path -Parent $python.Source) 'python.exe'
$version = & $pythonExe -c 'import sys; print(sys.version_info.major)'
if ($version -ne '3') { throw '需要 Python 3。' }

New-Item -ItemType Directory -Force -Path (Join-Path $toolRoot 'inbox'), (Join-Path $toolRoot 'archive'), (Join-Path $toolRoot 'failures'), $scriptsDir | Out-Null
Copy-Item (Join-Path $here 'subtitle_import.py') (Join-Path $toolRoot 'subtitle_import.py') -Force
Copy-Item (Join-Path $here 'DaVinci Subtitle Replace.lua') (Join-Path $scriptsDir 'DaVinci Subtitle Replace.lua') -Force
Copy-Item (Join-Path $here 'subtitle_helper.py') (Join-Path $toolRoot 'subtitle_helper.py') -Force
Copy-Item (Join-Path $here 'DaVinci Subtitle Export.lua') (Join-Path $scriptsDir 'DaVinci Subtitle Export.lua') -Force
Remove-Item (Join-Path $scriptsDir '设置字幕导出文件夹.lua') -Force -ErrorAction SilentlyContinue

$helper = Join-Path $toolRoot 'subtitle_helper.py'
$arguments = '"{0}" --root "{1}"' -f $helper, $toolRoot
$runValue = '"{0}" {1}' -f $python.Source, $arguments
$runKey = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
New-Item -Path $runKey -Force | Out-Null
Set-ItemProperty -Path $runKey -Name 'DaVinciSubtitleToolHelper' -Value $runValue
Start-Process -FilePath $python.Source -ArgumentList $arguments -WindowStyle Hidden

Write-Host '安装完成。请在达芬奇使用 工作区 → 脚本 → DaVinci Subtitle Export。'
Write-Host '每次导出都会弹出文件夹选择窗口。'
