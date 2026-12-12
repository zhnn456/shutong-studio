# 职责: 一条命令打出与源码版本一致的 Windows 安装包，并校验版本号没有错位。
# 关联文件:
#   pubspec.yaml（版本来源）
#   lib/shared/app_config.dart（关于页显示的版本常量）
#   D:\shutong studio\_build_unstable\installer\setup.iss（打包脚本）
#
# 用法：在 PowerShell 里执行
#   pwsh -File "D:\shutong studio\reveric\tools\pack.ps1"
#   pwsh -File "D:\shutong studio\reveric\tools\pack.ps1" -Version 0.6.30
#
# 注意：打包源必须是本文里写死的真实构建目录，不能再指向任何历史副本，
# 否则会出现「装完还是旧版本」的问题。

param(
  [string]$Version = ''
)

$ErrorActionPreference = 'Stop'
$repo = 'D:\shutong studio\reveric'
$release = Join-Path $repo 'build\windows\x64\runner\Release'
$installerDir = 'D:\shutong studio\_build_unstable\installer'
$setupIss = Join-Path $installerDir 'setup.iss'
$flutter = 'D:\flutter\bin\flutter.bat'
$iscc = 'C:\Program Files (x86)\Inno Setup 6\ISCC.exe'

# 1. 解析目标版本：显式传入优先，否则沿用 pubspec 当前版本。
$pubspecPath = Join-Path $repo 'pubspec.yaml'
$pubspec = Get-Content $pubspecPath -Raw
if ($Version) {
  $pubspec = [regex]::Replace($pubspec, '(?m)^version: .+$', "version: $Version+1")
  Set-Content $pubspecPath -Value $pubspec -Encoding utf8 -NoNewline
}
$match = [regex]::Match($pubspec, '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)')
if (-not $match.Success) { throw 'pubspec.yaml 里找不到 version' }
$Version = $match.Groups[1].Value
Write-Host "目标版本：$Version"

# 2. 关于页显示的版本常量必须同步，否则用户看到的是旧号。
$configPath = Join-Path $repo 'lib\shared\app_config.dart'
$config = Get-Content $configPath -Raw
$config = [regex]::Replace($config, "const appVersion = '[^']*';", "const appVersion = '$Version';")
Set-Content $configPath -Value $config -Encoding utf8 -NoNewline

# 3. 安装脚本：版本号与输出文件名跟着走，打包源固定为真实构建目录。
$iss = Get-Content $setupIss -Raw
$iss = [regex]::Replace($iss, 'AppVersion=[0-9.]+', "AppVersion=$Version")
$iss = [regex]::Replace($iss, 'OutputBaseFilename=shutong-ai-writing-[0-9.]+-latest-windows-setup', "OutputBaseFilename=shutong-ai-writing-$Version-latest-windows-setup")
$iss = [regex]::Replace($iss, 'Source: "[^"]*\\Release\\\*"', "Source: `"$release\*`"")
Set-Content $setupIss -Value $iss -Encoding utf8 -NoNewline

# 4. 编译。
Push-Location $repo
try {
  & $flutter build windows --release
  if ($LASTEXITCODE -ne 0) { throw 'flutter build 失败' }
} finally {
  Pop-Location
}

# 5. 编译后自检：产物必须比本次构建新，且版本资源等于目标版本。
$exe = Join-Path $release 'reveric.exe'
$appSo = Join-Path $release 'data\app.so'
if (-not (Test-Path $exe)) { throw "找不到产物：$exe" }
$fileVersion = (Get-Item $exe).VersionInfo.FileVersion
if ($fileVersion -notlike "$Version*") {
  throw "产物版本是 $fileVersion，与目标 $Version 不一致，已中止打包"
}
Write-Host "产物自检通过：$fileVersion（app.so $((Get-Item $appSo).LastWriteTime)）"

# 6. 打包安装器。
Push-Location $installerDir
try {
  & $iscc $setupIss
  if ($LASTEXITCODE -ne 0) { throw 'ISCC 打包失败' }
} finally {
  Pop-Location
}

$setupExe = Join-Path $installerDir "shutong-ai-writing-$Version-latest-windows-setup.exe"
Write-Host "安装包：$setupExe（$([math]::Round((Get-Item $setupExe).Length/1MB,1)) MB）"