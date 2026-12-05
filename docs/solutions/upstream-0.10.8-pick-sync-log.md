# 上游 0.10.8 功能级摘取（0.6.22）

- 日期：2026-12-05
- 上游：`looplj/reveric` `origin/unstable` → `c665d47e`（v0.10.8，2026-12-01 23:34）
- 上次摘取：v0.10.7（2026-11-28）。本次上游仅新增 5 个提交，其中 4 个为遥测/赞助位/版本号
- 本地分支：`sync/f-upstream-0.10.8-pick`（自 `sync/f-upstream-0.10.7-pick` HEAD `81fc712a` 起）
- 方式：commit 级 cherry-pick（本项目历史自 0.6.0 起重写，与上游无共同祖先，不能 merge）

## 冲突实测方法

不用 `git apply --check` 作判定依据（它不接受 3-way，易误报）。改用临时工作树逐条真打：

```
git worktree add --detach $env:TEMP\reveric-probe HEAD
# 每条：checkout -f --detach HEAD → cherry-pick -n <sha> → 统计 --diff-filter=U → abort → reset --hard → clean -fdq
```

三档判定：`CLEAN`（0 冲突）、`CLEAN-EMPTY`（cherry-pick 成功但空 diff，说明内容已在库）、`MERGE`（有冲突）。

## 本次摘取（3 条，0 冲突）

| 上游提交 | 内容 | 规模 | 处理 |
| --- | --- | --- | --- |
| `5ea4719d` | feat(mcp): support image tool results in chat | 16 文件 +534/−87 | 全摘。`agent.dart`、`message.dart`、`mcp/call_result.dart`、`result_adapter.dart` 等被改文件本地均存在，无新增文件、无新依赖 |
| `8a7fbba0` | feat(narration): add dialogue-only reading and character voices for novels | 14 文件 +438/−81 | 全摘。依赖的 `chapter_entity_recognition.dart`、`novel_providers.dart`、`novel_content_database.dart` 本地已有；无新增文件，直接落在 0.10.4 那批「章节朗读」底座上 |
| `6fb5131c` | fix(ui): keep select menus within window bounds | 2 文件 +71/−12 | 全摘 |

合并提交 `6b84ede2`：32 文件 +1043/−180（与三条测算之和完全一致）。

## 本轮未摘（候选，已实测冲突规模）

| 上游提交 | 内容 | 冲突 | 结论 |
| --- | --- | --- | --- |
| `5549d45b` | feat(audio): 豆包语音 provider | 5 个，全为测试 | lib 层干净，仅需改 5 个测试断言。下一批优先 |
| `dddca46d` | fix(database): 生成/工具调用时事务卡顿 | 1 个测试 | 下一批；另 `.agents/rules/db-transactions.md` 本地已有，用 `-n` 跳过该文件 |
| `919570b2` | fix(image): 免 ffprobe 取参考图尺寸 | 1 个测试 | 下一批；新增 `image_dimensions.dart` 由提交自带 |
| `3886e348` | refactor(skills): 技能改本地包 | 2 张 golden png + 2 测试 | lib 干净但属结构重构（61 文件 +4727/−2988），单独立项，需 `--update-goldens` |
| `8a1d41bc` | feat(chat): 桌面 Bash/PowerShell 工具 | 2 翻译 json + `tools_run.dart` | 待产品决定是否开放本地命令执行 |
| `c27bd27f` | feat(library): TXT 拆书（v0.10.8 唯一功能增量） | setup SKILL + 技能传输 2 文件 + 1 测试 | 排第 4 批 |
| `14ebacef` | 跨作品读素材 | `tools*.dart` 3 个 + 1 测试 | 排后 |
| `69048969` | 聊天错误说明 | `attachment_input.dart`、`composer_controller.dart` | 排后；直接命中「失败无反馈」短板 |
| `a4da1707` | 技能/剪辑校验报错说明 | `tools_storyboard.dart`、`bundled_official_skills.dart` + 2 测试 | 排后 |
| `560bee01` | 章节对白/手动标注 | `chapter_editor.dart`、`novel_content.dart` + 2 翻译 | 不动：撞本项目改动最深的编辑器文件，+2773 行不可控 |
| `c509ebcd` | PureFox 媒体 + 图片尺寸 | provider 体系 7 处 | 不动：未确定接该渠道 |

## 已在库中（cherry-pick 为空 diff）

`8e11cad8`（输入法组字期间不缩进，`text_input_composing.dart` 已在）、`c58a9680`（顿号分章，`novel_import.dart:97/286` 正则与上游逐字一致）、`15b3cbed`（取消不被卡住请求拖死）、`4f3af859`（工具活动行显示完成校验）。

## 明确不摘

- `12e25554` 图片/视频生成结果上报、`700a65c0` 聊天用量 provider 类型上报 —— 走 `trace_reporter_service` + `AnonymousOutboxService`，**遥测，不要**
- `e995c50f` noonoo.ai 赞助位 + METASO 前移 —— 广告位
- `c665d47e` 版本号 bump

## 附带修复：打包脚本 PATH

`build-windows.ps1` 原先假定 `cmake`、`fastforge` 已在 PATH，本机连续失败三次（`cmake` 在 VS BuildTools 里未入 PATH，`fastforge` 在 pub 全局 bin 未入 PATH）。改为构建前自动探测：cmake 依次尝试 PATH → `vswhere` 定位 VS BuildTools 自带版本 → 常见安装目录；fastforge 缺失时激活后把 `%LOCALAPPDATA%\Pub\Cache\bin` 加入 PATH。提交 `439da6d6`。

## 验证

- `dart analyze lib` → **0 error**，1046 issues（与打补丁前基线完全一致，无新增）
- `flutter test` 本次改动的 8 个测试文件 → **81 passed / 1 skipped，全绿**
- 打包：`dist/0.6.22+1/reveric-0.6.22-windows-setup.exe`（102.9 MB）
- 便携版：`dist/0.6.22+1/reveric-0.6.22-windows-portable/reveric-0.6.22/`（999 文件，exe 版本号 `0.6.22+1`）

## 下次注意

- 上述「0 冲突」结论只对 HEAD `81fc712a` 成立。只要本地再动过 `agent.dart`、`chapter_editor.dart`、`tools_run.dart`，须重新实测。
- 上游 `HEAD...origin/unstable` 的 135 条不能当待摘清单：重写历史后已摘内容以新 SHA 存在，旧 SHA 仍在区间内。