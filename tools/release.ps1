param(
  [Parameter(Mandatory = $true)][string]$Version,
  [Parameter(Mandatory = $true)][string]$Notes,
  [switch]$NoBuild,
  [switch]$NoPush,
  [switch]$DryRun
)

# 一键发版入口。真正的逻辑在 tools/release.py，这里只负责参数透传，
# 保证在 PowerShell 里双击/粘贴就能跑。（注意不能用 $args，它是自动变量）
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot

$pyArgs = @('tools/release.py', '--version', $Version, '--notes', $Notes)
if ($NoBuild) { $pyArgs += '--no-build' }
if ($NoPush) { $pyArgs += '--no-push' }
if ($DryRun) { $pyArgs += '--dry-run' }

$env:PYTHONIOENCODING = 'utf-8'
Push-Location $repo
try {
  & python @pyArgs
  if ($LASTEXITCODE -ne 0) { throw "release.py 退出码 $LASTEXITCODE" }
} finally {
  Pop-Location
}
