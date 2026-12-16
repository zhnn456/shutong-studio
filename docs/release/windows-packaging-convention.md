# Windows 打包路径与命名规范

> 适用产品：书童 AI 写作 / shutong AI studio。
> 状态：2026-12-17 盘点后确定的目标规范；旧目录只作为历史归档，不再作为发版输出目录。

## 1. 一句话结论

以后只认一条本地发布链路：

```text
Flutter 构建中间产物：
D:\shutong studio\reveric\build\windows\x64\runner\Release

最终发布产物：
D:\shutong studio\release\windows\<版本号>\

服务器下载目录：
/var/www/downloads/shutong/

官网下载地址：
https://debiaoai.com/shutong/download/<安装包文件名>
```

安装包、便携包、校验文件和更新清单全部放在同一个版本目录中，不再散落到 `_build_unstable`、`dist`、`release-*` 等多个位置。

## 2. 最终文件命名

版本号统一使用三段式 `x.y.z`，不带 `+build`；构建号只保留在 Flutter 内部版本资源中。

### 安装版

```text
shutong-ai-writing-<x.y.z>-windows-setup.exe
```

示例：

```text
shutong-ai-writing-0.6.38-windows-setup.exe
```

### 便携版

```text
shutong-ai-writing-<x.y.z>-windows-portable.zip
```

压缩包解压后的顶层目录固定为：

```text
shutong-ai-writing-<x.y.z>\
```

目录内主程序仍为：

```text
reveric.exe
```

### 校验与更新文件

每个版本目录同时生成：

```text
SHA256SUMS.txt
update.json
```

`SHA256SUMS.txt` 至少包含安装包和便携包的 SHA-256。`update.json` 只保存当前正式版本的更新信息，不复制多份安装包。

## 3. 目录职责

| 路径 | 职责 | 是否可删除 |
|---|---|---|
| `D:\shutong studio\reveric\build\windows\x64\runner\Release` | Flutter 编译中间产物，Inno Setup 的打包源 | 可重新构建生成 |
| `D:\shutong studio\release\windows\<x.y.z>\` | 最终安装包、便携包、校验文件、更新清单 | 发布归档，不建议删除 |
| `D:\shutong studio\reveric\dist\` | 旧 fastforge 产物，历史版本目录 | 确认不再回滚后可归档或清理 |
| `D:\shutong studio\_build_unstable\installer\` | 旧 Inno 输出目录；脚本已标记废弃 | 保留历史包，不再作为新发布目录 |
| `D:\shutong studio\_build_unstable\release-<x.y.z>\` | 一次性临时发布目录 | 迁移完成后可归档 |
| `/var/www/downloads/shutong/` | 服务器实际下载目录 | 由发布脚本上传 |

旧目录不做物理删除，先整体保留；确认新链路连续发布两个版本且升级正常后，再统一迁移到：

```text
D:\shutong studio\release\archive\legacy-dist\
D:\shutong studio\release\archive\legacy-build-unstable\
```

## 4. 为什么现在有多个路径

盘点到的历史来源：

1. **Flutter 标准构建目录**

   ```text
   D:\shutong studio\reveric\build\windows\x64\runner\Release
   ```

   这是 `flutter build windows --release` 的固定输出位置，不是最终发布目录。

2. **旧 fastforge 链路**

   ```text
   D:\shutong studio\reveric\dist\<版本+构建号>\
   ```

   产物名类似：

   ```text
   reveric-0.6.24-windows-setup.exe
   reveric-0.6.24-windows-portable.zip
   ```

3. **当前 Inno Setup 手工/脚本链路**

   ```text
   D:\shutong studio\_build_unstable\installer\
   ```

   产物名类似：

   ```text
   shutong-ai-writing-0.6.37-latest-windows-setup.exe
   ```

   上传服务器时再去掉 `-latest`，改成：

   ```text
   shutong-ai-writing-0.6.37-windows-setup.exe
   ```

4. **一次性临时目录**

   ```text
   D:\shutong studio\_build_unstable\release-0.6.32\
   ```

   其中曾出现旧命名：

   ```text
   reveric-0.6.32-windows-setup.exe
   ```

因此“压缩包路径不一样”不是 Flutter 随机生成，而是历史上存在三套打包方式：fastforge、当前 Inno 脚本、一次性手工发布目录。

## 5. 为什么 EXE 内部仍然叫 reveric.exe

`reveric.exe` 是 Flutter Windows 工程的内部可执行文件名，来源是：

- `pubspec.yaml` 的 `name: reveric`
- `windows/runner/Runner.rc` 的 `OriginalFilename`
- Inno Setup 中的快捷方式、卸载信息、关闭进程配置
- Windows 单实例、自动更新、原生插件和部分历史路径

当前对外安装包文件名、开始菜单显示名和桌面快捷方式已经是“书童 AI 写作”，但内部主程序名仍保留 `reveric.exe`。这是为了避免一次性改动 AppId、更新通道、安装目录、原生依赖、数据库路径和升级替换逻辑。

因此命名分两层：

- **用户可见发布名**：`shutong-ai-writing-*`、`书童AI写作`
- **内部兼容名**：`reveric.exe`、`ai.reveric`、`reveric/update`

这不是文件名漏改，而是有意保留的兼容边界。

## 6. 安装目录现状与迁移原则

当前 Inno 脚本的安装目录是：

```text
C:\Program Files\Reveric
```

开始菜单和桌面快捷方式显示为“书童AI写作”。

不建议在未做升级迁移前直接把 `DefaultDirName` 改成新目录，否则旧用户升级时可能出现：

- 新旧安装目录并存；
- 旧快捷方式仍指向 `C:\Program Files\Reveric\reveric.exe`；
- 自动更新替换的是旧目录中的 EXE；
- 卸载信息和注册表项分裂。

如果未来要把安装目录统一为 `C:\Program Files\ShutongAIStudio`，必须单独做一次“旧目录迁移 + 快捷方式迁移 + 自动更新验证”的大版本发布，不能和普通版本打包混在一起。

## 7. 脚本迁移状态

已完成本地发布链路迁移：

1. `tools/pack.ps1` 现在输出到：

   ```text
   D:\shutong studio\release\windows\<版本号>
   ```

2. 本地安装包直接使用最终服务器文件名，不再生成 `-latest` 中间名：

   ```text
   shutong-ai-writing-<版本号>-windows-setup.exe
   ```

3. `pack.ps1` 从仓库内模板 `windows/packaging/exe/shutong_setup.iss` 生成当前版本的 Inno 脚本，并生成便携包与 `SHA256SUMS.txt`。

4. 便携版由 Flutter `Release` 目录复制后压缩，压缩包顶层目录固定为：

   ```text
   shutong-ai-writing-<版本号>\
   ```

5. `tools/release.py` 已改为按版本目录查找安装包，上传前重新生成 `SHA256SUMS.txt`，并在版本目录写入本地 `update.json`。

6. 官网下载卡片、服务器文件、官网 `update.json` 使用同一个文件名。

7. 旧的 `D:\shutong studio\_build_unstable\installer\setup.iss` 已标记为废弃，仅保留历史排查；新打包不再使用它。

8. `build-windows.ps1` 和 `distribute_options.yaml` 属于 GitHub Actions 同款 fastforge 旧链路，仅用于 CI 或本地复现；脚本已提示正式发版改用 `tools/pack.ps1`。CI 会在上传前把 Windows EXE 重命名为 `shutong-ai-writing-<x.y.z>-windows-setup.exe`。

## 8. 自动更新链路

当前客户端主更新源是官网静态清单：

```text
https://debiaoai.com/shutong/update.json
```

`tools/release.py` 生成的 Windows 下载地址为：

```text
https://debiaoai.com/shutong/download/shutong-ai-writing-<版本>-windows-setup.exe
```

GitHub Releases 是兜底更新源。`GitHubReleasesSource` 按 Windows 安装包后缀和 `setup` 关键字识别资产，因此 GitHub Release 中的 `shutong-ai-writing-*` 与历史 `reveric-*` 都能被识别。

`scripts/build-update-manifest.py` 用于旧 R2 清单。它现在优先查找：

```text
shutong-ai-writing-<版本>-windows-setup.exe
```

如果当前 GitHub Release 仍只有历史命名，则自动回退到：

```text
reveric-<版本>-windows-setup.exe
```

`R2UpdateSource` 目前不是主更新源；其 Windows 校验只要求文件名以 `-windows-setup.exe` 结尾，因此不需要修改后缀规则。未来若重新启用 R2 主链路，应先确认 R2 中实际对象名与清单一致。

## 9. 发布前验收

每次发布至少检查：

1. 本地只有一个当前版本目录：`release\windows\<x.y.z>\`。
2. 安装包文件名与官网、`update.json`、服务器文件名完全一致。
3. 安装包版本资源、`pubspec.yaml`、`app_config.dart`、Inno `AppVersion` 一致。
4. 全新安装后桌面和开始菜单显示“书童AI写作”。
5. 从 `0.6.37` 覆盖升级后，旧安装目录、快捷方式、授权和本地数据不丢失。
6. 便携版解压后顶层目录名正确，`reveric.exe` 可启动。
7. `SHA256SUMS.txt` 与实际上传文件一致。
8. 官网下载链接返回的文件大小和 SHA-256 与本地一致。
