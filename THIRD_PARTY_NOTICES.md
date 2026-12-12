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

## 2. 待登记

其余第三方依赖（Dart/Flutter 包）由 `pubspec.yaml` 管理，其许可证见各自仓库。