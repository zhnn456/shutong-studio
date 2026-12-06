# 上游基线与合并记录

本项目基于 `looplj/reveric`（AGPL-3.0）二次开发，**已于 2026-12-06 冻结在 v0.10.8 基线**（上游 v0.11.0 起改用非开源许可证）。本文件只记录「我们基于上游哪个版本」以及为什么不再跟进，不记录业务改动。

## 当前状态

| 项 | 值 |
| --- | --- |
| 上游仓库 | https://github.com/looplj/reveric |
| 历史基线 | v0.9.0（上游 commit `fcd73db`，本地 tag `upstream-0.9.0`）；更早为 v0.6.0（`dbdad3fc`，tag `base-upstream-0.6.0`） |
| 上游最新（2026-12-06 核对） | **v0.11.0**（`87e2b67a`，2026-12-05）。**已停止采用，仅作情报** |
| 我们采用的最后版本 | **v0.10.8**（`c665d47e`，2026-12-01） |
| 上游许可证 | v0.10.8 及之前：AGPLv3；**v0.11.0 起：Reveric Source Available License** |
| 同步状态 | **已冻结（2026-12-06）**，不再摘取任何上游提交 |
| 当前同步分支 | `sync/f-upstream-0.10.8-pick`（冻结在 `6e1ff565`） |
| 本项目版本序列 | 自有序列，与上游版本号解耦；当前对外版本 `0.6.24+1`（最后一个含上游代码的版本） |

> **同步方式沿革**：v0.9.0 曾用整版 merge；此后因本地 0.6.x 系列大规模改写，改为 **commit 级 cherry-pick + 手工适配**（记录见 `docs/solutions/upstream-*-sync-log.md`）。2026-12-06 起两种方式全部停止。
>
> 与上游**存在共同祖先** `fcd73dbd`（v0.9.0）。合并不可用的原因不是无祖先，而是分叉规模：从该祖先至今，上游改过 1359 个 lib 文件、我们改过 540 个，其中 **491 个双方都改**，同一功能已有两套实现。

## 许可证变更与冻结决定（2026-12-06）

### 事实

- 上游提交 `05a56fa9`（`docs(license): adopt the Reveric Source Available License`）把 LICENSE、CLA、NOTICES 全部替换，**该提交已包含在 v0.11.0 内**。
- 新许可证自述：*"This is a source-available license, not an Open Source Initiative (OSI) approved open-source license."*
- 关键条款（原文要点）：
  - **1.2 不追溯**：v0.10.8（`c665d47e`）及之前的版本与提交**永久保留在 AGPLv3**，新证不撤销已授予的权限。
  - **3.2 只允许开源修改**：任何修改必须以同一许可证公开源码；**闭源修改（含仅内部使用的闭源版本）需另行取得书面商业授权**。
  - **4.1 禁止商业化分发**：不得转售、重新打包、改名、白标、**嵌入其他产品**、**置于付费墙或付费下载之后**、与付费会员捆绑。
  - **4.2 禁止商业集成**：不得把 Covered Software **集成进商业软件产品**，不得向第三方收费部署交付。
  - **4.3 禁止托管服务**：不得作为 SaaS / 托管工作区 / 云桌面 / API 代理对外提供。
  - **3.3 产出归用户**：用 Reveric 创作的小说等内容，版权与商用权归创作者，作者不抽成。

### 我们的处境

书童 = 闭源分发 + 授权码付费墙 + 二次开发，**同时命中 4.1 与 4.2**。

需要明确记录一点：**这不是"新证变严"，而是这条路一直需要商业授权。** AGPLv3 第 5、13 条同样要求向接收者提供完整对应源码，闭源 exe 分发本身就不满足。新证只是把这件事写明，并给出了商业授权入口。

**结论：v0.10.8 之后的上游代码，一行都不再进入本仓库。**

### 冻结决定

1. 基线锁定 `c665d47e`（v0.10.8）。`0.6.24+1` 是最后一个包含上游代码的版本。
2. `origin` 保持只读，仅用于 `git fetch` 观察上游动向，**不再 cherry-pick、不再 merge**。
3. 后续所有功能在自有代码上开发，不参考 v0.11.0 及之后的实现（思路可以看公开讨论，代码不看、不抄）。
4. 如需恢复同步，前置条件只有一个：取得 looplj 的书面商业授权。

### 代码来源取证（2026-12-06 实测）

本仓库摘取过的上游提交共 7 条，逐条用 `git merge-base --is-ancestor <sha> c665d47e` 校验，**全部为 v0.10.8 的祖先**，落在许可 1.2 条的 AGPLv3 范围内：

| 上游 SHA | 主题 | ≤ v0.10.8 | 落库提交 |
| --- | --- | --- | --- |
| `5ea4719d` | MCP 图片工具结果 | 是 | `6b84ede2` |
| `8a7fbba0` | 小说对白朗读 + 角色音色 | 是 | `6b84ede2` |
| `6fb5131c` | 下拉菜单不越界 | 是 | `6b84ede2` |
| `5549d45b` | 豆包语音 provider | 是 | `a85b57e9` |
| `dddca46d` | 生成/工具调用事务卡顿 | 是 | `2e2c6831` |
| `919570b2` | 免 ffprobe 取参考图尺寸 | 是 | `2e2c6831` |
| `69048969` | 聊天错误说明 | 是 | `03e9e275` |

同时抽查 v0.11.0 独有文件在工作树中均不存在：`lib/shared/services/mcp_server/`、`lib/shared/services/ai/tools_shell.dart`、`lib/shared/services/agent_skill_file_store.dart`、`lib/shared/widgets/community_group_dialog.dart`。

### 操作红线

1. 不执行 `git cherry-pick` 任何 `c665d47e` 之后的上游提交。
2. 不从 v0.11.0 的源码里整段拷贝代码（包括改改变量名）。
3. 不把 `LICENSE`、`NOTICES`、`CLA.md` 从上游同步过来——我们的仓库沿用 AGPLv3 声明，不得出现 "Source Available" 字样。
4. 对外不提"获得授权""官方合作"等任何未签署的关系。
5. 若要评估上游某项能力，只看公开的提交标题与 Release 说明，不读实现。

### 遗留问题（未解决，需决策）

AGPLv3 要求分发时向接收者提供完整对应源码。当前闭源 exe 分发与这一条不兼容。可选路径：

- **A 谈商业授权**：`bababaa261@gmail.com`。项目有 CLA（贡献者已授权维护者以商业/闭源方式再许可），因此授权覆盖面大概率包含历史版本；CLA 明确不追溯公布前提交的贡献，个别早期贡献可能需要补充同意。
- **B 开源本仓库**：改为 AGPLv3 公开源码，与授权码模式冲突，不采用。
- **C 现状维持**：已知风险自担，不新增风险面（冻结即为此）。

**当前执行 B0 中的"询价"动作，未签约前按 C 管理。**

## 版本号约定

**两套号，永不混用：**

- **对外版本号**（用户看得到、安装包文件名、关于页顶部版本行）：用我们自己的序列。当前 `0.6.24+1`，之后 0.6.x 递增。
- **上游基线号**：记录在本文件、git tag（`base-upstream-0.6.0`、`upstream-0.9.0`），以及**关于页「来源与维护声明」区块的「所基于的上游版本」一行**（自 2026-12-06 起显示 `Reveric v0.10.8`）。它只用于声明来源，不参与任何版本比较、更新检查或下载判定。

## 已完成：一次合并 v0.9.0（2026-11-16）

从 v0.6.0 直接合到 v0.9.0，一次跨完 9 个上游版本（124 个提交），没有分段。

- 分支：`merge-up-0.9.0`（从 `unstable` 拉出，`unstable` 全程未动，可随时 `git checkout unstable` 回退）。
- 冲突：20 个文件 / 约 47 个冲突块，全部手工解决；`flutter pub get` 重跑；`flutter analyze` 的 error 与 warning 清零（`third/` 第三方包的 info 不计）。
- 测试：托盘退出、Hero 写作入口、`test/smoke` 三组共 52 个用例全部通过。
- 打包：`dist/0.6.12/reveric-0.6.12-windows-setup.exe`。

### 这次合并踩到的坑（下次直接照着处理）

1. **托盘 API 换代**：上游 v0.9.0 的 `tray_manager` 换成 nativeapi 版（`TrayIcon.create()` / `MenuItem.createWithLabelAndType` + listener），旧的 `onTrayMenuItemClick` / 全局 `trayManager.destroy()` 全部不存在。退出流程改为「隐藏图标 + `_disposeTray()`，不 await 原生回包」，`_disposeTray` 内每个 dispose 单独 try，避免清理异常把退出流程打断。
2. **上游改了 `ContinueWritingHero` 签名**（新增 `required hasAnyFoundation`），但上游自己的测试没跟着改。补参数时取 `true`，才能保持「无章节 → 开始第 1 章」的原语义。
3. **原生资产构建**：`native_toolchain_rust 1.0.7` 在 Windows 上会崩（`Illegal character in path: xxx.lib`），升到 `1.1.1` 后正常；`sqlite3` 的 hook 需要下载预编译 DLL，构建脚本已内置「临时禁用 sqlite3 hooks + 清 hook cache」的处理。
4. **上游 CI 新增 R2 上传步骤**，需要 `CLOUDFLARE_R2_API_TOKEN` / `CLOUDFLARE_ACCOUNT_ID`，我们没配 → 该步骤丢弃，保留自己的 `dist/**/*.exe` 上传。
5. **上游重构了「新建作品」入口**（`lib/desktop/widgets/novel_create_submitter.dart`），首页旧的 `createNovel` 已删；免费版额度提示（`NovelFreeLimitException`）要挂到 submitter 里，否则超限用户只看到通用「创建失败」。
6. **上游新增「插件」入口和「回收站」设置分区**，与本地的「客服反馈」「授权」入口并存，两者都保留。

## 下次合并流程（已废止，仅作历史记录）

> **本节自 2026-12-06 起无效。** 上游 v0.11.0 更换许可证后不再同步，任何合并/摘取动作都属违规。保留下文只为追溯当年 v0.9.0 合并的操作方式。

```
git fetch origin --tags
git checkout -b merge-up-<ver> unstable
git merge v<ver>            # 解决冲突
flutter pub get
flutter analyze | Select-String "error -|warning -"
flutter test test/shared/services/system_tray_service_test.dart test/desktop/widgets/workspace/continue_writing_hero_test.dart test/smoke
.\build-windows.ps1 -SkipInstallTools
git checkout unstable && git branch -f unstable merge-up-<ver>
```

合并完成后更新本文件的「当前状态」表并打 `upstream-<ver>` tag。

## 冲突热区（合并时优先看这些）

我们改过、上游大概率也改过的文件：

- `lib/desktop/pages/home.dart`、`lib/main.dart`
- `lib/shared/services/novel_actions.dart`、`demo_novel.dart`、`backup_service.dart`、`device_id_service.dart`
- `lib/desktop/widgets/sidebar/*`、`workspace/*`
- `assets/translations/{zh-CN,en}/*.json`、`lib/shared/localization/locale_keys.dart`
- `windows/runner/*`、`windows/CMakeLists.txt`、`windows/packaging/exe/inno_setup.iss`、`.github/workflows/build.yaml`
- `pubspec.yaml` / `pubspec.lock`

几乎不会冲突的（我们纯新增）：

- `lib/shared/services/keygate/*`、`lib/shared/services/license_service.dart`、`lib/shared/models/license.dart`、`lib/shared/services/novel_quota_gate.dart`、`lib/desktop/pages/license_page.dart`、`test/smoke/*`

## 降低未来冲突成本的三条措施

1. **品牌替换脚本化**：README、translations、InfoPlist、Runner.rc、inno_setup.iss 里的品牌与文案改动，抽成一个可重复执行的脚本，每次合并后一键重跑，不手工重做。
2. **改上游文件时保持最小侵入**：只在必要处挂一个调用，不整段重写，避免上游改了同一区域时冲突扩大。
3. **新功能优先新增文件**：授权、额度、客服反馈都已经是独立文件，这个习惯保持。

## 安全护栏

- `origin` 的 push 地址已被改写为占位远端（`__PUSH-TO-UPSTREAM-BLOCKED__`），**不可能误推到上游**。fetch 仍指向上游，可正常拉更新。
- 自有仓库：`shutong-studio` → `https://github.com/zhnn456/shutong-studio.git`。
