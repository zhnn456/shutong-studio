# 职责: 一条命令打出与源码版本一致的 Windows 安装包、便携包和校验文件。
# 关联文件:
#   pubspec.yaml（版本来源）
#   lib/shared/app_config.dart（关于页显示的版本常量）
#   windows/packaging/exe/shutong_setup.iss（安装包模板）
#   docs/release/windows-packaging-convention.md（唯一发布目录规范）
#
# 用法：在 PowerShell 里执行
#   pwsh -File "D:\shutong studio\reveric\tools\pack.ps1"
#   pwsh -File "D:\shutong studio\reveric\tools\pack.ps1" -Version 0.6.38
#
# 最终产物固定在：
#   D:\shutong studio\release\windows\<版本号>\
#
# 注意：打包源必须是 Flutter 的真实 Release 构建目录，不能指向历史副本。

param(
  [string]$Version = '',
  [switch]$SkipBuild,
  [switch]$SkipPortable
)

$ErrorActionPreference = 'Stop'

$repo = 'D:\shutong studio\reveric'
$release = Join-Path $repo 'build\windows\x64\runner\Release'
$releaseRoot = 'D:\shutong studio\release\windows'
$templateIss = Join-Path $repo 'windows\packaging\exe\shutong_setup.iss'
$iconFile = Join-Path $repo 'windows\runner\resources\app_icon.ico'
$flutter = 'D:\flutter\bin\flutter.bat'
$iscc = 'C:\Program Files (x86)\Inno Setup 6\ISCC.exe'

# 1. 解析目标版本：显式传入优先，否则沿用 pubspec 当前版本。
$pubspecPath = Join-Path $repo 'pubspec.yaml'
$utf8NoBom = [Text.UTF8Encoding]::new($false)
$pubspec = [IO.File]::ReadAllText($pubspecPath, $utf8NoBom)
if ($Version) {
  $pubspec = [regex]::Replace($pubspec, '(?m)^version: .+$', "version: $Version+1")
  [IO.File]::WriteAllText($pubspecPath, $pubspec, $utf8NoBom)
}
$match = [regex]::Match($pubspec, '(?m)^version:\s*([0-9]+\.[0-9]+\.[0-9]+)')
if (-not $match.Success) { throw 'pubspec.yaml 里找不到 version' }
$Version = $match.Groups[1].Value
Write-Host "目标版本：$Version"

$versionDir = Join-Path $releaseRoot $Version
New-Item -ItemType Directory -Path $versionDir -Force | Out-Null

$setupName = "shutong-ai-writing-$Version-windows-setup.exe"
$portableName = "shutong-ai-writing-$Version-windows-portable.zip"
$setupExe = Join-Path $versionDir $setupName
$portableZip = Join-Path $versionDir $portableName
$setupIss = Join-Path $versionDir "shutong-ai-writing-$Version.iss"

# 2. 关于页显示的版本常量必须同步，否则用户看到的是旧号。
$configPath = Join-Path $repo 'lib\shared\app_config.dart'
$config = [IO.File]::ReadAllText($configPath, $utf8NoBom)
$config = [regex]::Replace($config, "const appVersion = '[^']*';", "const appVersion = '$Version';")
[IO.File]::WriteAllText($configPath, $config, $utf8NoBom)

# 3. 从仓库内模板生成当前版本的 Inno 脚本，输出目录和文件名不再带 latest。
if (-not (Test-Path $templateIss)) { throw "找不到 Inno 模板：$templateIss" }
if (-not (Test-Path $iconFile)) { throw "找不到安装包图标：$iconFile" }
# 模板无 BOM，PS5 的 Get-Content 会按本地 GBK 误读中文，必须显式 UTF-8 读取。
$iss = [IO.File]::ReadAllText($templateIss, [Text.UTF8Encoding]::new($false))
$iss = $iss.Replace('{{APP_VERSION}}', $Version)
$iss = $iss.Replace('{{OUTPUT_DIR}}', $versionDir)
$iss = $iss.Replace('{{OUTPUT_BASE_FILENAME}}', "shutong-ai-writing-$Version-windows-setup")
$iss = $iss.Replace('{{SETUP_ICON_FILE}}', $iconFile)
$iss = $iss.Replace('{{SOURCE_DIR}}', $release)
Set-Content $setupIss -Value $iss -Encoding utf8 -NoNewline

# 4. 编译。
if (-not $SkipBuild) {
  Push-Location $repo
  try {
    & $flutter build windows --release
    if ($LASTEXITCODE -ne 0) { throw 'flutter build 失败' }
  } finally {
    Pop-Location
  }
}

# 5. 编译后自检：产物必须存在，且版本资源等于目标版本。
$exe = Join-Path $release 'reveric.exe'
$appSo = Join-Path $release 'data\app.so'
if (-not (Test-Path $exe)) { throw "找不到产物：$exe" }
$fileVersion = (Get-Item $exe).VersionInfo.FileVersion
if ($fileVersion -notlike "$Version*") {
  throw "产物版本是 $fileVersion，与目标 $Version 不一致，已中止打包"
}
Write-Host "产物自检通过：$fileVersion（app.so $((Get-Item $appSo).LastWriteTime)）"

# 6. 打包安装器。
if (Test-Path $setupExe) { Remove-Item $setupExe -Force }
Push-Location $versionDir
try {
  & $iscc $setupIss
  if ($LASTEXITCODE -ne 0) { throw 'ISCC 打包失败' }
} finally {
  Pop-Location
}
if (-not (Test-Path $setupExe)) { throw "ISCC 执行结束但找不到安装包：$setupExe" }
Write-Host "安装包：$setupExe（$([math]::Round((Get-Item $setupExe).Length/1MB,1)) MB）"

# 7. 生成便携版：压缩包解压后必须只有一个固定顶层目录。
if (-not $SkipPortable) {
  $portableRoot = Join-Path $versionDir "shutong-ai-writing-$Version"
  if (Test-Path $portableRoot) { Remove-Item $portableRoot -Recurse -Force }
  New-Item -ItemType Directory -Path $portableRoot -Force | Out-Null
  Copy-Item -Path (Join-Path $release '*') -Destination $portableRoot -Recurse -Force

  if (Test-Path $portableZip) { Remove-Item $portableZip -Force }
  Compress-Archive -Path $portableRoot -DestinationPath $portableZip -CompressionLevel Optimal
  Write-Host "便携包：$portableZip（$([math]::Round((Get-Item $portableZip).Length/1MB,1)) MB）"
}

# 8. 生成标准 SHA-256 校验文件。
$checksumLines = @()
foreach ($artifact in @($setupExe, $portableZip)) {
  if (Test-Path $artifact) {
    $hash = (Get-FileHash -Algorithm SHA256 -Path $artifact).Hash.ToLowerInvariant()
    $checksumLines += "$hash  $([System.IO.Path]::GetFileName($artifact))"
  }
}
$checksumFile = Join-Path $versionDir 'SHA256SUMS.txt'
Set-Content -Path $checksumFile -Value $checksumLines -Encoding ascii
Write-Host "校验文件：$checksumFile"
