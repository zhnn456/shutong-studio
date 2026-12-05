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

## 第 2 批：豆包语音 provider（`5549d45b`）

提交 `a85b57e9`，36 文件 +700/−95。新增 `doubao_audio` 渠道（固定 `https://openspeech.bytedance.com/api/v3`）、Seed-Audio TTS（`services/ai/audio/doubao_tts.dart`）与 standard ASR；`volcengine` 不再兼任语音，`volcengine_flash` 协议更名为 `volcengine_standard`。

5 个冲突文件的处理：

| 文件 | 处理 |
| --- | --- |
| `test/shared/models/ai_provider_test.dart` | qwen_token_plan 保留本地 `containsAll` 断言；volcengine 段取上游（不再含 audio/asr） |
| `test/shared/widgets/settings/provider_layout_test.dart` | 两处保留本地 `containsAll` 断言 |
| `test/shared/widgets/settings/provider_config_panel_test.dart` | 上游新增 ASR 用例依赖面板 asr 分支，补齐后通过 |
| `test/shared/services/ai/production_nodes_test.dart` | 上游新增用例依赖 `FfmpegRunner.audioOffsetSeconds`，本地无此能力且不在本提交内；整文件保留 HEAD 版本，不引入不可编译用例 |
| `test/shared/models/transcription/client_test.dart` | 本地历史上从未有过该文件（DU 冲突）；按上游新增保留，198 行用例全部通过 |

为让 ASR 清单真正可用，另补三处（属该功能的必要接线，非新造能力）：

- `fetchProviderModels` 增加 asr 分支，与 audio 同构走 `asrModelsForProvider` —— 无凭据也能列出豆包 ASR 型号，且不发请求
- OpenRouter 的 asr 走线上列表时带 `output_modalities=transcription`；无 Key 时不再发送空 `Bearer`
- 补 `import '../../models/transcription/catalog.dart'`

验证：`dart analyze lib` 0 error；本批 254 用例全绿；`test/shared/widgets/settings` 整目录 188 用例全绿（首次整目录运行时 backup 用例偶发失败一次，单独跑与二次整目录跑均通过，与本改动无关）。

**已知未跟随**：上游该提交在 `production_nodes_test` 里新增的「画布转写恢复视频偏移」用例，等 `FfmpegRunner` 支持音频偏移后再补。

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
## 第 3 批：事务卡顿 + 免 ffprobe 取图尺寸 + 聊天错误说明（2026-12-05）

三条一起摘，对应提交 `2e2c6831`（前两条）与 `03e9e275`（第三条），对外版本 `0.6.24+1`。

### 摘取内容

| 上游 SHA | 主题 | 规模 |
| --- | --- | --- |
| `dddca46d` | 生成任务与工具调用改为事务提交，长事务不再卡界面 | 生产任务 + 图片生成链路 |
| `919570b2` | 参考图尺寸改由 `readImageDimensions` 直读文件头，不再调用 ffprobe | `reference_storage_service.dart`、新增 `image_dimensions.dart`、`import_orchestrator.dart` |
| `69048969` | 聊天错误可读化：provider / 附件 / 会话三类失败分开说明 | 24 文件 +517/−157 |

### 冲突处理

- `test/shared/production/image_generation_test.dart`：ours 侧为空、theirs 侧新增 `onGenerationAttempt` 参数 → 取 theirs。
- `test/shared/services/ai/video/reference_storage_service_test.dart`：ours 侧含自研的「星辰AI 域名」用例，theirs 侧 3 个新用例 → 保留 ours 全部用例，另手工跟随 2 个（超限提前拒绝、`readImageDimensions` 返回 null）；取消场景已由本项目自有 API 形态覆盖，未跟随第 3 个。**踩坑**：新用例依赖 `group('image preparation without a media runtime')` 内的局部变量 `references`/`scope`/`png`，必须放进该 group 才能编译，初次追加到 group 外导致 5 个 `undefined_identifier`，且少一个 `});` 使花括号 51/50。
- `lib/shared/widgets/ai/chat/attachment_input.dart`：ours 为 `Completer` 版 `readChatAttachmentData`，theirs 为 `async` + `useLocalFilePath` 直读路径版 → **保留 ours**（本项目无调用方传 `useLocalFilePath`，跟随即引入死代码），仅跟随该提交的 `_report(..., fallbackKey)` 与 `ChatAttachmentFailure` 枚举化。
- `lib/shared/widgets/ai/chat/composer_controller.dart`：theirs 的 `insertFiles(..., allowPathReferences:)` 会改造 `selected` 为 record 列表，与后半段本地实现（`ChatDraftAttachment(f)`）不兼容 → **保留 ours**，只把 `ChatAttachmentException('unsupported')` 改为 `ChatAttachmentFailure.unsupported` 以适配新构造函数。

### 验证

- `dart analyze lib test` → **0 error**
- 本批 3 个测试文件：`reference_storage_service_test` 19 passed；`image_generation_test` + `video/` 目录 395 passed / 1 failed（失败用例为**既有问题**，见下）
- 聊天相关面：`test/shared/services/ai` + `test/shared/widgets/ai` + `chat_composer_test` + `agent_test` + `localization` → 2760 passed / 17 failed，17 条全部在基线 `4f012fa1` 上同样失败（Windows 无符号链接权限、缺 ffmpeg、既有生产工具断言），与本批无关

### 已知缺口（未跟随）

- `image_generation_test.dart` 的 `image task consumes media part and retains the actual image extension` 断言 `^ast_[A-Za-z0-9]{16}$`，但本项目 `import_orchestrator` 生成 12 位 id → 该用例在基线即红，**既有问题**，未在本次修改（避免掩盖真实差异）。
- `production_nodes_test` 的「画布转写恢复视频偏移」仍未跟随（本地缺 `FfmpegRunner.audioOffsetSeconds`）。
