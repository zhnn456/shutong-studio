// 职责: 内置都市逆袭短剧范本种子数据 — 含操作指南、爆款结构拆解、人物、景地、节拍与三集完整剧本。
// 关联文件:
//   lib/shared/services/initialization/demo_screenplay.dart
//   lib/shared/services/initialization/demo_screenplay_data.dart
//   lib/shared/models/screenplay_element.dart

import 'demo_screenplay_data.dart';

const shortDramaSampleTitle = '【短剧范本】离婚当天，千亿掌舵人摊牌了';
const shortDramaSampleSeasonTitle = '第一季（前3集爆款示范）';
const shortDramaSampleDescription =
    '都市逆袭短剧标准范本（含软件操作指南）。隐忍三年的千亿集团掌舵人陆沉，在结婚纪念日被妻子苏晴与富二代周凯甩出离婚协议百般羞辱；三分钟内他一通电话掐断周家资金链，当众亮明身份并抽身离去。可直接在「概览/大纲/场次/剧本」中体验体检、行内检查、角色聚焦与导出。';
const shortDramaSampleTags = <String>['范本', '短剧', '都市逆袭', '打脸'];
const shortDramaSampleCategory = '短剧';

const shortDramaSampleCharacters = <DemoScreenplayCharacterSeed>[
  DemoScreenplayCharacterSeed(
    key: 'lu',
    name: '陆沉',
    role: 'protagonist',
    gender: 'male',
    aliases: ['陆先生', '天枢掌舵人'],
    tags: ['隐忍大佬', '男主'],
    summary: '天枢财团实际掌舵人，三年前为查清母亲旧案隐姓埋名入赘苏家，甘愿当一名普通项目专员。',
    appearance: '二十九岁，穿洗得发白的旧衬衫，腕表却是最顶级的定制款；平时眼神平静，冷脸时压迫感极强。',
    description: '说话永远短句，从不跟人无谓争吵；习惯先记账，再一次性连本带利收回。',
    currentState: '已签字离婚，收回三千万救命订单，准备正式接手天枢核心棋局。',
    identity: '天枢财团幕后掌舵人 / 名义上的苏家赘婿。',
    age: '29',
    motivation: '守住底线，讨回三年被夺走的尊严与母亲旧案真相。',
    arc: '从隐忍退让到当众亮牌抽身，完成对苏周两家的彻底清算。',
    personality: '克制、果断、重诺，对敌人的仁慈绝不留到下一集。',
    behaviorTags: [
      DemoScreenplayBehaviorTagSeed(tag: '短句压迫', context: '台词尽量不超过15字，用数字和事实反击。'),
      DemoScreenplayBehaviorTagSeed(tag: '抽身即反制', context: '不靠咆哮赢，转身撤资才最痛。'),
    ],
  ),
  DemoScreenplayCharacterSeed(
    key: 'su',
    name: '苏晴',
    role: 'antagonist',
    gender: 'female',
    aliases: ['苏总'],
    tags: ['势利前妻', '女二'],
    summary: '苏氏建材负责人，急功近利，误以为公司起死回生全靠周凯的关系，殊不知订单全是陆沉暗中铺路。',
    appearance: '二十七岁，妆容精致，踩十厘米高跟鞋，说话习惯抱臂抬下巴。',
    description: '典型的慕强凌弱，面对陆沉时永远不耐烦，面对周凯和王董时瞬间换副嘴脸。',
    currentState: '签完离婚协议后才发现三千万订单作废，公司面临六千万违约金。',
    identity: '苏氏建材总经理，陆沉的前妻。',
    age: '27',
    motivation: '攀附周家与华盛集团，甩掉看似窝囊的陆沉。',
    arc: '从得意逼离到当众打脸、悔不当初。',
    personality: '虚荣、短视、情绪外露。',
    behaviorTags: [
      DemoScreenplayBehaviorTagSeed(tag: '踩低捧高', context: '对主角冷嘲热讽，对反派谄媚奉承。'),
    ],
  ),
  DemoScreenplayCharacterSeed(
    key: 'zhou',
    name: '周凯',
    role: 'antagonist',
    gender: 'male',
    aliases: ['周少'],
    tags: ['嚣张反派', '富二代'],
    summary: '周氏贸易少东家，靠父亲关系在圈里横行，觊觎苏晴与苏氏渠道，当众羞辱陆沉。',
    appearance: '三十岁，高定西装配大金链，习惯性晃酒杯或用手指点人胸口。',
    description: '色厉内荏，以为钱和关系能压死一切，一遇真大佬立刻跪地求饶。',
    currentState: '周氏股价崩盘、银行断贷，被父亲当众打耳光逼着下跪。',
    identity: '周氏贸易继承人。',
    age: '30',
    motivation: '抢走苏晴并吞并苏氏订单，踩陆沉立威。',
    arc: '从不可一世到三分钟内家破人亡。',
    personality: '浮夸、刻薄、蠢而不自知。',
    behaviorTags: [
      DemoScreenplayBehaviorTagSeed(tag: '嚣张立flag', context: '越狂妄，三分钟后的打脸越爽。'),
    ],
  ),
  DemoScreenplayCharacterSeed(
    key: 'wang',
    name: '王董',
    role: 'supporting',
    gender: 'male',
    aliases: ['王振海'],
    tags: ['见证人', '华盛董事长'],
    summary: '华盛集团董事长，手握三千万核心大单，在剧中承担“权威见证人”角色。',
    appearance: '五十岁，银灰西装，气场沉稳，见到陆沉时立刻弯腰鞠躬。',
    description: '在商业场合不怒自威，唯独对陆沉毕恭毕敬，一句称呼直接引爆全场反转。',
    currentState: '当众撕毁与苏氏的意向书，恭送陆沉离开。',
    identity: '华盛集团董事长。',
    age: '50',
    motivation: '向天枢掌舵人陆沉表忠心，避开苏周两家的浑水。',
    arc: '用第三方权威身份完成对反派的终极公开打脸。',
    personality: '老辣、审时度势。',
    behaviorTags: [
      DemoScreenplayBehaviorTagSeed(tag: '权威揭底', context: '用一句话和鞠躬动作瞬间击碎反派幻想。'),
    ],
  ),
];

const shortDramaSampleLocations = <DemoScreenplayLocationSeed>[
  DemoScreenplayLocationSeed(
    key: 'villa',
    name: '苏家别墅客厅',
    description: '欧式挑高客厅，大理石茶几，墙上有显眼的欧式挂钟（可用于倒计时特写）。',
    type: 'interior',
    parentKey: null,
    tags: '主场景,室内',
  ),
  DemoScreenplayLocationSeed(
    key: 'hall',
    name: '苏氏公司大厅',
    description: '玻璃旋转门，前台背景墙写着“苏氏建材”，围观员工众多，适合公开打脸。',
    type: 'interior',
    parentKey: null,
    tags: '公开场合,打脸',
  ),
  DemoScreenplayLocationSeed(
    key: 'gate',
    name: '别墅铁门外',
    description: '宽阔车道停着黑色迈巴赫，阳光刺眼，适合结尾抽身离去与下集引子。',
    type: 'exterior',
    parentKey: null,
    tags: '外景,结尾钩子',
  ),
];

const shortDramaSampleDocuments = <DemoScreenplayDocumentSeed>[
  DemoScreenplayDocumentSeed(
    type: 'lore',
    title: '操作指南：如何用本范本上手短剧创作',
    content: '''# 欢迎使用书童AI短剧范本

本范本严格按照**竖屏微短剧工业标准**（单集 1～2 分钟、前 5 秒强冲突、每 30 秒一反转、集末留卡点、台词 ≤15 字）制作，你可以按下面 5 步直接上手体验软件全部功能：

## 1. 看全局节奏（概览区）
切换到左侧 **「概览」**，可以看到：
- **全季节奏柱状图**：每集预估秒数、是否落在 45–150s 黄金区间。
- **STARC 统计条**：全剧内景/外景比、日戏/夜戏比，以及各角色台词字数占比。

## 2. 看分集与节拍（大纲 / 场次板）
- **「大纲」**：每一集都写了「0-5s 钩子 / 30s 反转 / 集末卡点」三段式纲要。
- **「场次」**：可以切换 **列表 / 场次板（时间轴画布）/ 出场矩阵**，直观查看哪位角色在哪几场出现。

## 3. 体验高效盲打（剧本正文区）
进入 **「剧本」** 后，试试这几个顺手技巧：
- **自动转角色+对白**：在动作行直接输入 `陆沉：`（带冒号）然后按 `Enter`，会自动变成「陆沉」角色行并把光标跳进对白！
- **`Tab` 键无弹窗切元素**：在对白块内按 `Tab` 可在 `动作 / 括号 / 对白 / 转场 / 字幕 / 注释` 间流转，不会突然弹窗打断思路。
- **选角色**：按 `Ctrl+3`（或 Mac `Cmd+3`）打开快速选人浮层。

## 4. 体验特色工具（右上角 `AI 润色`、`朗读`、`···` 更多工具）
- 点 **`···` ->「行内工艺检查」**：开启后，正文上方会出现**角色聚焦芯片**（学 Beat：点“陆沉”只高亮陆沉的台词）以及行内工艺提示（超 15 字台词、不可拍心理词会标黄提示）。
- 点 **`···` ->「体检」**：运行大纲 14 门 + 剧本 10 门 + 连续性与口吻巡检；如有未通过项，直接点右侧 **「AI 修复」**。
- 点 **`···` ->「快照」**：可随时保存当前集版本、查看 LCS 彩色差异对比，并支持一键恢复。
- 点 **`···` ->「全局改名」**：试着把“周凯”改成别的名字，全剧档案和动作正文会同步替换。
- 点 **`···` ->「导出」**：支持导出为 `.fountain`、Final Draft `.fdx`、Word `.docx` 与打印排版级 `.html`。
''',
    tags: '操作指南,教程',
    category: '指南',
    status: 'final',
  ),
  DemoScreenplayDocumentSeed(
    type: 'lore',
    title: '短剧写作心法：为什么第一集要这样写',
    content: '''# 本范本拆解：都市逆袭第一集的 4 个卡点

1. **0–5 秒直接拍桌**：不要写主角早上起床、刷牙、挤地铁。第 1 个镜头就是《离婚协议书》拍在脸上＋「六百块年终奖」量化羞辱。
2. **反派一定要嘴硬**：周凯的嘲讽越具体（让陆沉睡门口狗窝），后面电话响起时观众情绪回报越强。
3. **打脸要有三件套**：可核对的数字（600 元 vs 6000 万）、可出示的证据（破产来电 / 股权书）、第三方见证人（王董 / 12 名高管）。
4. **集末必须切在结果前**：第 1 集末尾停在高管齐跪喊「掌舵人」那一秒，不做总结，直接勾出第 2 集。
''',
    tags: '方法论,短剧',
    category: '设定',
    status: 'final',
  ),
];

const shortDramaSampleEpisodes = <DemoScreenplayEpisodeSeed>[
  DemoScreenplayEpisodeSeed(
    number: 1,
    title: '六百块年终奖与离婚协议',
    outline: '''**核心冲突**：结婚纪念日，陆沉被妻子苏晴与富二代周凯用离婚协议羞辱；陆沉一通电话让周家三分钟内破产。

- **0–5s 钩子**：离婚协议拍在茶几上，苏晴嘲讽陆沉只拿六百块年终奖。
- **30s 升级**：周凯搂住苏晴，指着门口狗窝让陆沉滚；陆沉拨通加密电话下令断贷。
- **集末卡点**：周凯父亲崩溃来电哭喊破产，门外十二名黑衣高管冲进客厅单膝跪地。''',
  ),
  DemoScreenplayEpisodeSeed(
    number: 2,
    title: '三千万订单与当众打脸',
    outline: '''**核心冲突**：苏晴以为只是巧合，在公司大厅当众撇清与陆沉的关系；华盛王董亲临现场，只认陆沉一人。

- **0–5s 钩子**：苏晴当着全公司员工的面撕毁结婚照，宣布周凯才是靠山。
- **30s 反转**：王董带团队走进大厅，无视周凯的伸手，径直向陆沉九十度鞠躬。
- **集末卡点**：王董当众宣布三千万订单只签陆沉一人，苏晴与周凯双双傻眼。''',
  ),
  DemoScreenplayEpisodeSeed(
    number: 3,
    title: '签字生效，游戏开始',
    outline: '''**核心冲突**：陆沉签字离婚并收回所有暗中扶持，苏周两家因六千万违约金彻底崩盘；陆沉坐上豪车揭开更大伏笔。

- **0–5s 钩子**：周父当众扇周凯耳光，苏晴拉住陆沉裤脚求复婚。
- **30s 爽点**：陆沉签下名字把协议拍回苏晴怀里，算清三年替苏家垫付的每一笔账，转身抽身离开。
- **集末卡点**：别墅外黑色迈巴赫车门打开，神秘来电响起：“少主，三年前害死夫人的幕后黑手有线索了。”''',
  ),
];

const shortDramaSampleBeats = <DemoScreenplayBeatSeed>[
  DemoScreenplayBeatSeed(
    key: 'b1',
    episodeNumber: 1,
    actNumber: 1,
    title: '拍桌逼离与量化羞辱',
    description: '0-5秒直接用离婚协议和600元年终奖立住不公。',
  ),
  DemoScreenplayBeatSeed(
    key: 'b2',
    episodeNumber: 1,
    actNumber: 2,
    title: '加密来电与高管齐跪',
    description: '三分钟倒计时结束，周家破产、黑衣高管到场，集末卡在最爽一秒。',
  ),
  DemoScreenplayBeatSeed(
    key: 'b3',
    episodeNumber: 2,
    actNumber: 1,
    title: '大厅立威与王董亲临',
    description: '苏晴在大厅撇清关系，王董进门直接对陆沉鞠躬。',
  ),
  DemoScreenplayBeatSeed(
    key: 'b4',
    episodeNumber: 2,
    actNumber: 2,
    title: '三千万订单当众撤回',
    description: '权威见证人亮出真相，苏周两家瞬间跌落谷底。',
  ),
  DemoScreenplayBeatSeed(
    key: 'b5',
    episodeNumber: 3,
    actNumber: 1,
    title: '算账签字，抽身离场',
    description: '拒绝苦苦哀求，用六千万违约金反制。',
  ),
  DemoScreenplayBeatSeed(
    key: 'b6',
    episodeNumber: 3,
    actNumber: 2,
    title: '豪车接驾与主线暗线开启',
    description: '引出三年前母亲旧案，把观众留到下一集。',
  ),
];

const shortDramaSampleScenes = <DemoScreenplaySceneSeed>[
  // --- 第 1 集 ---
  DemoScreenplaySceneSeed(
    episodeNumber: 1,
    title: '离婚协议拍桌',
    synopsis: '结婚纪念日，苏晴与周凯联手羞辱陆沉并逼签离婚协议；陆沉冷笑定下三分钟之约。',
    stage: 'final',
    beatKey: 'b1',
    emotion: ['屈辱', '冷峻', '针锋相对'],
    events: [
      {'title': '甩出协议', 'summary': '苏晴拍出离婚协议与600元年终奖条', 'state_change': '夫妻彻底决裂'},
    ],
    elements: [
      DemoScreenplayElementSeed(
        type: 'scene_heading',
        text: '',
        characterKey: null,
        extension: '',
        interiorExterior: 'interior',
        locationKey: 'villa',
        timeLabel: '夜',
      ),
      DemoScreenplayElementSeed(
        type: 'note',
        text: '短剧技巧：0-5秒不要铺垫起床走路，第一镜直接特写协议拍桌！',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'action',
        text: '一份《离婚协议书》“啪”地拍在大理石茶几上，旁边压着一张六百元的年终奖回执。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'character',
        text: '',
        characterKey: 'su',
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'parenthetical',
        text: '冷笑抱臂',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'dialogue',
        text: '陆沉，六百块年终奖，签字滚吧。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'character',
        text: '',
        characterKey: 'zhou',
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'parenthetical',
        text: '搂住苏晴',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'dialogue',
        text: '门口狗窝空着，今晚赏你睡。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'character',
        text: '',
        characterKey: 'lu',
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'parenthetical',
        text: '抬眼冷视',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'dialogue',
        text: '三分钟后，希望你们笑得出来。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
    ],
  ),
  DemoScreenplaySceneSeed(
    episodeNumber: 1,
    title: '三分钟破产卡点',
    synopsis: '陆沉拨通加密电话断掉周家资金链；周父哭喊破产，黑衣高管破门齐跪。',
    stage: 'final',
    beatKey: 'b2',
    emotion: ['反转', '震撼', '爽感爆发'],
    events: [
      {'title': '断贷反转', 'summary': '周父电话传来破产噩耗，高管齐跪亮身份', 'state_change': '反派彻底慌神'},
    ],
    elements: [
      DemoScreenplayElementSeed(
        type: 'scene_heading',
        text: '',
        characterKey: null,
        extension: '',
        interiorExterior: 'interior',
        locationKey: 'villa',
        timeLabel: '夜（续）',
      ),
      DemoScreenplayElementSeed(
        type: 'action',
        text: '陆沉掏出黑色加密手机按下免提，墙上挂钟秒针走过三格。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'character',
        text: '',
        characterKey: 'lu',
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'dialogue',
        text: '天枢听令，三分钟掐断周家贷款。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'character',
        text: '',
        characterKey: 'zhou',
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'dialogue',
        text: '装什么大款？我爸电话来了——',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'action',
        text: '周凯得意接通免提，话筒里却炸出撕心裂肺的嘶吼，他脸色瞬间惨白，手机掉地。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'action',
        text: '别墅大门被推开，王董带着一排黑衣高管快步冲入，在陆沉面前齐刷刷鞠躬。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'character',
        text: '',
        characterKey: 'wang',
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'dialogue',
        text: '属下护驾来迟，请掌舵人责罚！',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'subtitle',
        text: '【第 1 集完 · 切在苏晴双腿发软瞬间】',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
    ],
  ),
  // --- 第 2 集 ---
  DemoScreenplaySceneSeed(
    episodeNumber: 2,
    title: '大厅当众撇清',
    synopsis: '次日清晨，苏晴误以为昨夜只是演戏，在公司大厅当众撇清关系。',
    stage: 'final',
    beatKey: 'b3',
    emotion: ['嚣张', '蓄势'],
    events: [
      {'title': '公开羞辱', 'summary': '苏晴当着员工面撕掉合照', 'state_change': '矛盾公开化'},
    ],
    elements: [
      DemoScreenplayElementSeed(
        type: 'scene_heading',
        text: '',
        characterKey: null,
        extension: '',
        interiorExterior: 'interior',
        locationKey: 'hall',
        timeLabel: '日',
      ),
      DemoScreenplayElementSeed(
        type: 'action',
        text: '公司员工围在走廊两旁。苏晴把结婚照撕成两半，纸片雪花般落向陆沉脚边。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'character',
        text: '',
        characterKey: 'su',
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'dialogue',
        text: '各位听好，我与陆沉再无瓜葛！',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'character',
        text: '',
        characterKey: 'zhou',
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'dialogue',
        text: '华盛王董马上就到，废物滚远点。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
    ],
  ),
  DemoScreenplaySceneSeed(
    episodeNumber: 2,
    title: '王董亮明三千万真相',
    synopsis: '王董步入大厅，无视周凯，直接向陆沉鞠躬并撤回苏氏订单。',
    stage: 'final',
    beatKey: 'b4',
    emotion: ['打脸', '解气'],
    events: [
      {'title': '撤回订单', 'summary': '王董当众宣布三千万单子只认陆沉', 'state_change': '苏氏失去唯一救命稻草'},
    ],
    elements: [
      DemoScreenplayElementSeed(
        type: 'scene_heading',
        text: '',
        characterKey: null,
        extension: '',
        interiorExterior: 'interior',
        locationKey: 'hall',
        timeLabel: '日（续）',
      ),
      DemoScreenplayElementSeed(
        type: 'action',
        text: '玻璃门滑开，王董大步走入。周凯满脸堆笑迎上去伸手，王董却侧身绕过，停在陆沉身前鞠躬。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'character',
        text: '',
        characterKey: 'wang',
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'dialogue',
        text: '陆先生，这三千万只签您的名字。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'character',
        text: '',
        characterKey: 'su',
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'parenthetical',
        text: '声音发颤',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'dialogue',
        text: '王董，您是不是认错人了？',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'character',
        text: '',
        characterKey: 'lu',
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'dialogue',
        text: '王董，单子作废，我现在有空签离婚。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
    ],
  ),
  // --- 第 3 集 ---
  DemoScreenplaySceneSeed(
    episodeNumber: 3,
    title: '算清三年账目',
    synopsis: '陆沉签字离婚并留下违约账单，彻底断绝苏晴哀求。',
    stage: 'final',
    beatKey: 'b5',
    emotion: ['决绝', '痛快'],
    events: [
      {'title': '签字抽身', 'summary': '陆沉签字离婚，拒绝复婚', 'state_change': '主线一段落完结'},
    ],
    elements: [
      DemoScreenplayElementSeed(
        type: 'scene_heading',
        text: '',
        characterKey: null,
        extension: '',
        interiorExterior: 'interior',
        locationKey: 'hall',
        timeLabel: '日（续）',
      ),
      DemoScreenplayElementSeed(
        type: 'action',
        text: '陆沉接过钢笔刷刷签下名字，把协议按回苏晴怀里。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'character',
        text: '',
        characterKey: 'su',
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'parenthetical',
        text: '跪地拉袖口',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'dialogue',
        text: '陆沉我错了，求你别撤资！',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'character',
        text: '',
        characterKey: 'lu',
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'dialogue',
        text: '三年垫付六千万，法院见。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'transition',
        text: '切至：室外车道',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
    ],
  ),
  DemoScreenplaySceneSeed(
    episodeNumber: 3,
    title: '迈巴赫与母亲旧案线索',
    synopsis: '陆沉走出大门坐上迈巴赫，接到关于母亲旧案的新线索，开启全季大主线。',
    stage: 'final',
    beatKey: 'b6',
    emotion: ['悬念', '格局打开'],
    events: [
      {'title': '新线索来电', 'summary': '幕后黑手浮出水面', 'state_change': '开启主线复仇篇'},
    ],
    elements: [
      DemoScreenplayElementSeed(
        type: 'scene_heading',
        text: '',
        characterKey: null,
        extension: '',
        interiorExterior: 'exterior',
        locationKey: 'gate',
        timeLabel: '日',
      ),
      DemoScreenplayElementSeed(
        type: 'action',
        text: '阳光刺眼。黑色迈巴赫停在铁门外，王董拉开车门。陆沉坐进后座，手机亮起加密提示。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'character',
        text: '',
        characterKey: 'lu',
        extension: 'V.O.',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
      DemoScreenplayElementSeed(
        type: 'dialogue',
        text: '三年蛰伏结束，该查当年旧账了。',
        characterKey: null,
        extension: '',
        interiorExterior: null,
        locationKey: null,
        timeLabel: null,
      ),
    ],
  ),
];
