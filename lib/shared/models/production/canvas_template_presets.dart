// 职责: 内置画布工作流骨架（三张）与题材话术（四套）。
// 这些内容随安装包发布，实例化时不联网、不读素材，纯代码建节点。
// 关联文件:
//   lib/shared/models/production/canvas_template.dart
//   lib/shared/services/production/canvas_template_service.dart
import 'canvas_template.dart';

/// 竖屏短剧·单集 20 镜：五列（开场 / 铺垫 / 冲突 / 反转 / 收尾），每列四镜纵排。
/// 景别与运镜按短剧节奏排好，用户只需换掉台词和画面描述。
const verticalDramaTemplate = CanvasTemplatePreset(
  id: 'builtin.vertical-drama-20',
  name: '竖屏短剧 · 单集 20 镜',
  description: '20 个生成镜头按「开场 → 铺垫 → 冲突 → 反转 → 收尾」五列排好，'
      '景别与运镜已配好节奏，填台词就能开工。',
  genre: CanvasTemplateGenre.general,
  nodes: [
    // 第一列：开场
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 01 · 建立场景',
      prompt: '{主角}在{场景}，{情绪}。远景交代环境与人物关系。',
      shotSize: 'wide',
      cameraMove: 'static',
      durationMs: 4000,
      ratio: '9:16',
      resolution: '720p',
      x: 0.0,
      y: 0.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 02 · 环境带出',
      prompt: '{场景}细节，{情绪}。全景横摇扫过环境。',
      shotSize: 'full',
      cameraMove: 'pan',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 0.0,
      y: 300.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 03 · 主角入画',
      prompt: '{主角}走进画面，{情绪}。中景，镜头缓缓推近。',
      shotSize: 'medium',
      cameraMove: 'dolly_in',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 0.0,
      y: 600.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 04 · 对手视线',
      prompt: '{配角}抬眼看向{主角}，{情绪}。近景固定。',
      shotSize: 'medium_close',
      cameraMove: 'static',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 0.0,
      y: 900.0,
    ),
    // 第二列：铺垫
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 05 · 对话起',
      prompt: '{主角}开口说话，{情绪}。特写，镜头推近。',
      shotSize: 'close',
      cameraMove: 'dolly_in',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 340.0,
      y: 0.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 06 · 反应',
      prompt: '{配角}的反应，{情绪}。大特写固定，看眼睛。',
      shotSize: 'extreme_close',
      cameraMove: 'static',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 340.0,
      y: 300.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 07 · 场景转移',
      prompt: '{场景}，{道具}入画，{情绪}。中景横移。',
      shotSize: 'medium',
      cameraMove: 'truck',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 340.0,
      y: 600.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 08 · 跟拍',
      prompt: '{主角}快步前行，{情绪}。全景跟拍。',
      shotSize: 'full',
      cameraMove: 'follow',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 340.0,
      y: 900.0,
    ),
    // 第三列：冲突
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 09 · 冲突爆发',
      prompt: '{主角}与{配角}对峙，{情绪}。近景手持，画面轻晃。',
      shotSize: 'medium_close',
      cameraMove: 'handheld',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 680.0,
      y: 0.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 10 · 冲突升级',
      prompt: '{主角}情绪失控，{情绪}。特写固定。',
      shotSize: 'close',
      cameraMove: 'static',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 680.0,
      y: 300.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 11 · 空间压迫',
      prompt: '{场景}全貌，人物被环境压住，{情绪}。远景升降。',
      shotSize: 'wide',
      cameraMove: 'crane',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 680.0,
      y: 600.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 12 · 退让',
      prompt: '{配角}后退一步，{情绪}。中景拉远。',
      shotSize: 'medium',
      cameraMove: 'dolly_out',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 680.0,
      y: 900.0,
    ),
    // 第四列：反转
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 13 · 反转前静场',
      prompt: '{主角}停住，沉默，{情绪}。近景固定。',
      shotSize: 'medium_close',
      cameraMove: 'static',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 1020.0,
      y: 0.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 14 · 关键动作',
      prompt: '{主角}做出关键动作，{道具}成为焦点，{情绪}。特写推近。',
      shotSize: 'close',
      cameraMove: 'dolly_in',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 1020.0,
      y: 300.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 15 · 真相揭示',
      prompt: '{配角}脸色变化，{情绪}。大特写固定。',
      shotSize: 'extreme_close',
      cameraMove: 'static',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 1020.0,
      y: 600.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 16 · 局面易位',
      prompt: '{场景}中两人位置互换，{情绪}。全景摇镜。',
      shotSize: 'full',
      cameraMove: 'pan',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 1020.0,
      y: 900.0,
    ),
    // 第五列：收尾
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 17 · 收束动作',
      prompt: '{主角}转身离开，{情绪}。中景横移。',
      shotSize: 'medium',
      cameraMove: 'truck',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 1360.0,
      y: 0.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 18 · 余韵',
      prompt: '{主角}的背影，{情绪}。全景跟拍。',
      shotSize: 'full',
      cameraMove: 'follow',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 1360.0,
      y: 300.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 19 · 钩子',
      prompt: '{场景}中留下一处异常细节，{情绪}。近景固定。',
      shotSize: 'medium_close',
      cameraMove: 'static',
      durationMs: 3000,
      ratio: '9:16',
      resolution: '720p',
      x: 1360.0,
      y: 600.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'video',
      title: '镜头 20 · 下集预告',
      prompt: '{场景}拉远，{情绪}。远景升降收尾。',
      shotSize: 'wide',
      cameraMove: 'crane',
      durationMs: 4000,
      ratio: '9:16',
      resolution: '720p',
      x: 1360.0,
      y: 900.0,
    ),
  ],
);

/// 角色定妆：一条设定说明 + 四张定妆图（全身 / 半身 / 侧面 / 表情）。
const characterSheetTemplate = CanvasTemplatePreset(
  id: 'builtin.character-sheet',
  name: '角色定妆 · 四视图',
  description: '角色设定说明 + 正面全身、正面半身、侧面、表情特写四张定妆图，'
      '出图后可直接当参考图串进镜头。',
  genre: CanvasTemplateGenre.general,
  nodes: [
    CanvasTemplateNodeSpec(
      type: 'text',
      title: '角色设定',
      content: '姓名：{主角}\n年龄与气质：\n外貌特征（发型 / 脸型 / 眉眼）：\n'
          '服装与配色：\n标志性细节（疤痕 / 配饰 / 习惯动作）：',
      x: 0.0,
      y: 0.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'image',
      title: '定妆 · 正面全身',
      prompt: '{主角}，正面全身站姿，纯色背景，服装完整可见，{情绪}，写实人像',
      ratio: '3:4',
      resolution: '2K',
      x: 0.0,
      y: 300.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'image',
      title: '定妆 · 正面半身',
      prompt: '{主角}，正面半身，面部清晰，光线均匀，{情绪}，写实人像',
      ratio: '3:4',
      resolution: '2K',
      x: 0.0,
      y: 600.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'image',
      title: '定妆 · 侧面',
      prompt: '{主角}，左侧面半身，轮廓清晰，纯色背景，{情绪}，写实人像',
      ratio: '3:4',
      resolution: '2K',
      x: 0.0,
      y: 900.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'image',
      title: '定妆 · 表情特写',
      prompt: '{主角}，面部特写，{情绪}，眼神有戏，写实人像',
      ratio: '1:1',
      resolution: '2K',
      x: 0.0,
      y: 1200.0,
    ),
  ],
);

/// 场景与道具：场景设定 + 两张场景图 + 道具清单 + 两张道具特写。
const scenePropsTemplate = CanvasTemplatePreset(
  id: 'builtin.scene-props',
  name: '场景与道具',
  description: '场景设定说明 + 场景全景/中景图 + 道具清单 + 道具特写，'
      '让同一场戏里的空间和物件前后不打架。',
  genre: CanvasTemplateGenre.general,
  nodes: [
    CanvasTemplateNodeSpec(
      type: 'text',
      title: '场景设定',
      content: '地点：{场景}\n时间 / 天气 / 光线：\n空间结构与主色调：\n'
          '关键陈设位置：\n与人物动作的关系：',
      x: 0.0,
      y: 0.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'image',
      title: '场景 · 全景',
      prompt: '{场景}全景，交代空间结构与环境光线，无人物，{情绪}，写实摄影',
      ratio: '16:9',
      resolution: '2K',
      x: 0.0,
      y: 300.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'image',
      title: '场景 · 中景',
      prompt: '{场景}中景，看清主陈设与材质细节，无人物，{情绪}，写实摄影',
      ratio: '16:9',
      resolution: '2K',
      x: 0.0,
      y: 600.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'text',
      title: '道具清单',
      content: '核心道具：{道具}\n外观与材质：\n尺寸参照：\n'
          '在剧情里的作用：\n出现镜头：',
      x: 0.0,
      y: 900.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'image',
      title: '道具 · 特写',
      prompt: '{道具}特写，桌面平光，材质细节清晰，无人物，写实摄影',
      ratio: '1:1',
      resolution: '2K',
      x: 0.0,
      y: 1200.0,
    ),
    CanvasTemplateNodeSpec(
      type: 'image',
      title: '道具 · 手持',
      prompt: '{主角}手持{道具}，中景，{场景}背景虚化，{情绪}，写实摄影',
      ratio: '3:4',
      resolution: '2K',
      x: 0.0,
      y: 1500.0,
    ),
  ],
);

/// 全部内置骨架。
const canvasTemplatePresets = <CanvasTemplatePreset>[
  verticalDramaTemplate,
  characterSheetTemplate,
  scenePropsTemplate,
];

/// 四套题材话术。实例化时追加到每条镜头提示词尾部，并单独落一张设定说明条。
const canvasTemplateStyleGuides = <CanvasTemplateStyleGuide>[
  CanvasTemplateStyleGuide(
    genre: CanvasTemplateGenre.wuxia,
    title: '武侠 · 画面基调',
    instruction: '服化道走宋代以前的简约形制，色彩偏低饱和的墨青与土黄；'
        '动作戏讲究寸劲与借力，不用特效爆炸；镜头多用中景与近景，'
        '打斗靠走位与定格造成压迫感。',
    promptSuffix: '，古装武侠质感，低饱和墨青土黄色调，自然光与烛光混合，'
        '衣料有真实褶皱与尘土，不用夸张特效',
  ),
  CanvasTemplateStyleGuide(
    genre: CanvasTemplateGenre.xuanhuan,
    title: '玄幻 · 画面基调',
    instruction: '世界观架空，服化道有金属与符文元素；能量表现克制，'
        '靠环境变化（气流、光影、悬浮碎屑）暗示，而不是满屏光效。',
    promptSuffix: '，东方玄幻质感，冷色主调加金色高光，'
        '能量以气流与悬浮碎屑表现，环境写实不卡通',
  ),
  CanvasTemplateStyleGuide(
    genre: CanvasTemplateGenre.urban,
    title: '都市 · 画面基调',
    instruction: '当代都市，实景为主；办公与居家空间要有生活痕迹；'
        '人物妆造贴近真实职业，不用棚拍滤镜。',
    promptSuffix: '，当代都市写实质感，自然光与室内照明混合，'
        '服装为日常职业装，画面有生活痕迹',
  ),
  CanvasTemplateStyleGuide(
    genre: CanvasTemplateGenre.suspense,
    title: '悬疑 · 画面基调',
    instruction: '低照度环境，信息藏在暗部；用门缝、镜面、遮挡构图制造窥视感；'
        '关键道具始终在画面可辨识位置，不玩视线误导。',
    promptSuffix: '，悬疑氛围，低照度冷调光线，暗部保留信息，'
        '构图有遮挡与窥视感，写实不做恐怖夸张',
  ),
];

/// 按题材取话术；通用题材返回 null。
CanvasTemplateStyleGuide? styleGuideFor(CanvasTemplateGenre genre) {
  for (final guide in canvasTemplateStyleGuides) {
    if (guide.genre == genre) {
      return guide;
    }
  }
  return null;
}

/// 内置模板转成列表条目。
List<CanvasTemplateEntry> builtInTemplateEntries() => [
  for (final preset in canvasTemplatePresets)
    CanvasTemplateEntry(
      id: preset.id,
      name: preset.name,
      description: preset.description,
      genre: preset.genre,
      nodeCount: preset.nodeCount,
      builtIn: true,
      preset: preset,
    ),
];
