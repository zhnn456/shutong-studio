# 第三方组件与许可声明

本文件记录「书童AI写作」分发的第三方代码归属。安装包的 `licenses` 目录随包附带下列全文。

## 本项目自身的许可

本项目基于 `looplj/reveric`（AGPL-3.0，基线 v0.10.8 / `c665d47e`，2026-12-06 起不再跟进上游）二次开发，
整体以 **AGPL-3.0** 分发，全文见仓库根 `LICENSE`。上游关系与冻结说明见 `UPSTREAM.md`。

---

## 1. shuohao-skills

- 项目：`shuohao-skills`
- 版权：Copyright 2026 烁皓
- 许可：**Apache License 2.0**（全文：`licenses/LICENSE-Apache-2.0.txt`，归属：`licenses/NOTICE-shuohao-skills.txt`）
- 用途：剧本大纲质量门的规则与判定口径

按 Apache-2.0 第 4 条，以下文件是上述项目的**翻译改写**（JavaScript → Dart），
已注明改动，并保留门 id 与中文标签以便与上游报告逐条对账：

| 本项目文件 | 上游来源 | 改动说明 |
| --- | --- | --- |
| `lib/shared/services/review/outline_gates.dart` | `skills/novel-outline/scripts/novel-outline.mjs` 的 `gateReport()` | 判定逻辑改写为 Dart；输入改为本项目剧本数据结构（剧集/场次/爽点/角色/地点/道具）；新增「跳过」状态用于数据未建的字段 |
| `lib/shared/services/review/outline_gate_loader.dart` | 同上（其输入来自 `outline.json`） | 新增：从本项目数据库装载门输入快照，本项目没有的字段一律传 `null` |
| `test/shared/services/review/outline_gates_test.dart` | 同上（其 `selftest.mjs`） | 新增：按本项目数据形状重写的规则测试 |
| `lib/shared/services/review/script_gates.dart` | `skills/novel-script/scripts/novel-script.mjs` 的 `gateReport()` | 判定逻辑改写为 Dart；台词秒数按「非空白字符 ÷ 4.5」确定性折算；新增「跳过」状态 |
| `lib/shared/services/review/script_gate_loader.dart` | 同上（其输入来自 `script.json`） | 新增：从本项目数据库装载剧本门输入（含说话人回溯、场号排队） |
| `test/shared/services/review/script_gates_test.dart` | 同上（其 `selftest.mjs`） | 新增：按本项目数据形状重写的规则测试 |
| `lib/shared/services/review/storyboard_gates.dart` | `skills/novel-storyboard/scripts/novel-storyboard.mjs` 的 `gateReport()` | 判定逻辑改写为 Dart；输入改为生产库镜头行（一条视频镜头＝一个分镜）；依赖 H3 提示词结构、段结构、对话对齐与配方卡库的 8 门（segment-cap、dialogue-fit、h3-structure、h3-dialogue、h3-lang、prompt-no-names、composition、shot-recipe）暂无数据源，统一返回「跳过」并说明原因；其余 10 门按本项目 production_clips 的景别、运镜、同框人数、节拍认领等字段真实判定 |
| `lib/shared/services/review/storyboard_gate_loader.dart` | 同上（其输入来自 `storyboard.json`） | 新增：从 `production_clips` + `screenplay_episodes` + `screenplay_beats` 装配门输入（含每集节拍数、同框人数 JSON 解析） |
| `test/shared/services/review/storyboard_gates_test.dart` | 同上（其 `selftest.mjs`） | 新增：按本项目数据形状重写的规则测试 |

未搬入的部分（有意为之）：上游的 Node 运行时、`metadata.shuohao.*` 打包方式、H3/Seedance/Agnes 供应商词表。
上游样例故事 `渡口.txt` 未随本项目分发。

`novel-art`（美术 8 门）未移植：其输入是 `art.json`（场景/道具设定图提示词），
本项目暂无对应数据结构，强行搬入只会长期显示「跳过」，故留待美术设定模块建成后再评估。

---

## 2. ddcat-ai/open-ai-canvas

- 项目：`https://github.com/ddcat-ai/open-ai-canvas`
- 版权：Copyright (c) 2026 ddcat and Open AI Canvas contributors
- 许可：**MIT License**（全文：`licenses/LICENSE-OpenAI-Canvas.txt`）
- 说明：本批仅借鉴并重写纯逻辑、提示词结构与数据结构，未搬入 3D 世界引擎、模型权重、姿势数据、图片素材或 logo；涉及 3D 世界引擎的版权行（上海造梦星辰数字科技有限公司，MIT）在本批未使用，不在此列入。

MIT 许可全文：

```
MIT License

Copyright (c) 2026 ddcat and Open AI Canvas contributors

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE.
```

以下文件是上述项目的**改写/移植**（TypeScript → Dart），已注明改动：

| 本项目文件 | 上游来源 | 改动说明 |
| --- | --- | --- |
| `lib/shared/models/production/image_edit.dart` | `web/src/lib/canvas/canvas-color-grade.ts` | 调色预设与参数范围改写为 Dart 枚举/数据结构；文案改为本地化 key |
| `lib/shared/models/production/media_versions.dart` | `web/src/lib/canvas/canvas-media-versions.ts` | 版本栈模型与 30 条上限改写；字段按本项目节点元数据 JSON 结构重排 |
| `lib/shared/models/production/image_layers.dart`、`lib/shared/services/production/layer_orchestrator.dart` | `web/src/lib/canvas/canvas-image-layer-plan.ts`、`canvas-image-layers.ts` | 图层规划 JSON 结构与校验规则改写为 Dart；提取改为本项目本地像素管线（生成类图层降级为区域提取并记录） |
| `lib/shared/models/production/prompt_assistant.dart`、`lib/shared/services/ai/prompt_assistant_service.dart` | `web/src/lib/plugins/builtin/prompt-optimizer.ts` | 五模式提示词与模型族 profile（Seedream / Seedance / OpenAI / Gemini / Kling / Wan / 通用）移植并改写为 Dart；输出结构、解析与流式调用接入本项目 AI 服务 |
| `lib/desktop/features/production/image_edit/image_edit_dialog.dart`、`layer_group_panel.dart`、`lib/desktop/features/production/media_versions_panel.dart`、`prompt_assistant_panel.dart` | 上游画布编辑/版本/图层/提示词面板的交互结构 | 改写为 Flutter + Riverpod + Hooks 组件，接入本项目节点栏、撤销与 i18n；非逐行翻译 |
| `lib/shared/models/production/batch_table.dart`、`lib/shared/services/production/batch_table_service.dart`、`lib/desktop/features/production/batch_table_node.dart` | 影策批量创作表/网格节点结构与字段约定（仅机制参考，未逐字复制上游代码） | 按本项目节点、任务与媒体库模型重写为 Dart/Flutter |
| `lib/shared/services/production/storyboard_canvas_sync.dart`、`lib/desktop/features/production/storyboard_sync_button.dart` | 影策短剧-画布双向同步、过期检测与采用版本栈机制（仅机制参考，未逐字复制上游代码） | 按本项目分镜片段、画布投影与输入模型重写 |
| `lib/shared/models/production/art_critique.dart`、`lib/shared/services/ai/art_critique_service.dart`、`lib/desktop/features/production/art_critique_dialog.dart` | 影策审片/艺术评审输出结构与交互流程（仅机制参考，未逐字复制上游代码） | 按本项目 BYOK 多模态通道与节点模型重写 |

未搬入的部分（有意为之）：上游 Node/Next 运行时、Supabase/云存储、3D 世界引擎及其素材、第三方图标与 logo。

---

## 3. devswha/patina

| 本项目位置 | 借鉴内容 | 处理方式 |
| --- | --- | --- |
| `lib/shared/services/novel_style_lexicon.dart`、`lib/shared/services/novel_style_analyzer.dart` | AI 腔调/套话规则库的组织方式：把「填充词、情绪套话、模板句式、结尾升华、总结连接词」分成类别，每条规则用独立词面 + 正则承载，再按命中次数汇总成风格信号 | 仅概念借鉴，规则条目与实现均为本项目自行撰写，未复制上游源码 |

上游：<https://github.com/devswha/patina> — MIT License, Copyright (c) devswha.

---

## 4. 待登记

其余第三方依赖（Dart/Flutter 包）由 `pubspec.yaml` 管理，其许可证见各自仓库。