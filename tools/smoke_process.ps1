# 职责: 进程级冒烟——反复启动已构建的 Windows 客户端，记录出窗耗时、内存走势、
#       关闭行为（本应用按设计收进托盘，不是真退出）、崩溃标记与日志错误数。
# 用法: pwsh -File tools/smoke_process.ps1 -Runs 3
# 说明: 应用把数据写在 %APPDATA%\ai.reveric\书童AI工作台（由系统已知文件夹解析，
#       改 APPDATA 环境变量不能隔离），因此本脚本直接观察真实数据目录，只读日志、不删数据。
param(
  [int]$Runs = 3,
  [string]$Exe = 'build\windows\x64\runner\Release\reveric.exe'
)

$ErrorActionPreference = 'Stop'
if (-not [IO.Path]::IsPathRooted($Exe)) {
  $Exe = Join-Path (Split-Path -Parent $PSScriptRoot) $Exe
}
if (-not (Test-Path $Exe)) { throw "找不到可执行文件：$Exe" }

$logsDir = Join-Path $env:APPDATA 'ai.reveric\书童AI工作台\logs'
$logPath = Join-Path $logsDir 'latest.log'
$crashDir = Join-Path $logsDir 'pending_crashes'

$results = @()
for ($i = 1; $i -le $Runs; $i++) {
  $crashesBefore = if (Test-Path $crashDir) { Get-ChildItem $crashDir -File | Select-Object -ExpandProperty Name } else { @() }
  $logBefore = if (Test-Path $logPath) { (Get-Item $logPath).Length } else { 0 }

  $watch = [Diagnostics.Stopwatch]::StartNew()
  $proc = Start-Process -FilePath $Exe -PassThru
  $windowMs = $null
  while ($watch.Elapsed.TotalSeconds -lt 45) {
    Start-Sleep -Milliseconds 250
    $proc.Refresh()
    if ($proc.MainWindowHandle -ne 0) { $windowMs = $watch.Elapsed.TotalMilliseconds; break }
    if ($proc.HasExited) { break }
  }

  $samples = @()
  if (-not $proc.HasExited) {
    foreach ($wait in 3, 6, 6) {
      Start-Sleep -Seconds $wait
      $proc.Refresh()
      if ($proc.HasExited) { break }
      $samples += [math]::Round($proc.WorkingSet64 / 1MB, 1)
    }
  }

  # 主窗口关闭按钮 = 收进托盘（应用设计如此），进程应存活。
  $hidToTray = $null
  if (-not $proc.HasExited) {
    $null = $proc.CloseMainWindow()
    Start-Sleep -Seconds 3
    $proc.Refresh()
    $hidToTray = -not $proc.HasExited
  }

  $alive = -not $proc.HasExited
  if ($alive) { $proc.Kill(); $proc.WaitForExit(8000) }

  $crashesAfter = if (Test-Path $crashDir) { Get-ChildItem $crashDir -File | Select-Object -ExpandProperty Name } else { @() }
  $newCrashes = @($crashesAfter | Where-Object { $crashesBefore -notcontains $_ })

  $logErrors = 0
  $logBytes = $logBefore
  if (Test-Path $logPath) {
    $logBytes = (Get-Item $logPath).Length
    if ($logBytes -gt $logBefore) {
      $stream = [IO.File]::Open($logPath, 'Open', 'Read', 'ReadWrite')
      try {
        $null = $stream.Seek($logBefore, 'Begin')
        $reader = New-Object IO.StreamReader($stream)
        $appended = $reader.ReadToEnd()
      } finally { $stream.Close() }
      $logErrors = ([regex]::Matches($appended, '\[ERROR\]')).Count
    }
  }

  $results += [pscustomobject]@{
    轮次        = $i
    出窗耗时ms  = if ($windowMs) { [math]::Round($windowMs) } else { $null }
    内存MB      = ($samples -join ' → ')
    关闭进托盘  = $hidToTray
    新增崩溃    = $newCrashes.Count
    日志字节    = $logBytes
    日志ERROR数 = $logErrors
  }
  Start-Sleep -Seconds 2
}

$results | Format-Table -AutoSize | Out-String -Width 200