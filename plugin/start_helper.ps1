$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.Windows.Forms
$root = $PSScriptRoot
$ready = Join-Path $root ('helper-ready-' + [guid]::NewGuid().ToString('N'))
try {
    $session = (Get-Process -Id $PID).SessionId
    $resolve = Get-Process -Name Resolve -ErrorAction SilentlyContinue |
        Where-Object { $_.SessionId -eq $session } | Select-Object -First 1
    if (-not $resolve) { throw '请先打开达芬奇，再启动字幕工具。' }

    $arguments = '-B "{0}" --root "{1}" --resolve-pid {2} --ready-file "{3}"' -f (Join-Path $root 'windows_helper.py'), $root, $resolve.Id, $ready
    $worker = Start-Process -FilePath (Join-Path $root 'runtime\pythonw.exe') -WorkingDirectory $root -ArgumentList $arguments -PassThru
    $deadline = [Diagnostics.Stopwatch]::StartNew()
    while (-not (Test-Path -LiteralPath $ready)) {
        if ($worker.HasExited -or $deadline.Elapsed.TotalSeconds -ge 10) {
            if (-not $worker.HasExited) { Stop-Process -InputObject $worker -ErrorAction SilentlyContinue }
            throw "字幕助手未能启动。日志位置：$root\helper.log"
        }
        Start-Sleep -Milliseconds 100
    }
    [System.Windows.Forms.MessageBox]::Show('字幕助手已就绪。关闭达芬奇后，助手会自动退出。', '字幕工具') | Out-Null
} catch {
    [System.Windows.Forms.MessageBox]::Show($_.Exception.Message, '字幕工具启动失败') | Out-Null
    exit 1
} finally {
    Remove-Item -LiteralPath $ready -Force -ErrorAction SilentlyContinue
}
