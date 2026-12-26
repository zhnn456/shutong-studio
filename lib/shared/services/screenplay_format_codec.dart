// 职责: 提供剧本与 Fountain、Final Draft (.fdx) 及纯文本/Markdown 之间的双向编解码。
// 关联文件:
//   lib/shared/models/screenplay_document.dart
//   lib/shared/models/screenplay_element.dart
//   lib/shared/services/screenplay_service.dart
// 遵循的 Rules:
//   .agents/rules/code-style.md

import 'package:xml/xml.dart';

import '../models/screenplay_document.dart';
import '../models/screenplay_element.dart';

enum ScreenplayExportFormat {
  fountain('fountain', 'Fountain (.fountain)'),
  fdx('fdx', 'Final Draft (.fdx)'),
  markdown('md', 'Markdown (.md)'),
  plainText('txt', 'Plain Text (.txt)');

  const ScreenplayExportFormat(this.extension, this.label);

  final String extension;
  final String label;
}

class ParsedFountainElement {
  const ParsedFountainElement({
    required this.type,
    this.text = '',
    this.characterName,
    this.extension = '',
  });

  final ScreenplayElementType type;
  final String text;
  final String? characterName;
  final String extension;
}

class ParsedFountainScene {
  const ParsedFountainScene({
    this.interiorExterior,
    this.locationName = '',
    this.timeLabel = '',
    this.title = '',
    this.elements = const [],
  });

  final String? interiorExterior;
  final String locationName;
  final String timeLabel;
  final String title;
  final List<ParsedFountainElement> elements;
}

class ScreenplayFormatCodec {
  const ScreenplayFormatCodec._();

  static String export(
    ScreenplayDocument document, {
    required ScreenplayExportFormat format,
    Map<String, String> characterNames = const {},
    Map<String, String> locationNames = const {},
    String? title,
    String? episodeTitle,
  }) {
    return switch (format) {
      ScreenplayExportFormat.fountain => exportToFountain(
        document,
        characterNames: characterNames,
        locationNames: locationNames,
        title: title,
        episodeTitle: episodeTitle,
      ),
      ScreenplayExportFormat.fdx => exportToFdx(
        document,
        characterNames: characterNames,
        locationNames: locationNames,
        title: title,
      ),
      ScreenplayExportFormat.markdown => exportToMarkdown(
        document,
        characterNames: characterNames,
        locationNames: locationNames,
        title: title,
        episodeTitle: episodeTitle,
      ),
      ScreenplayExportFormat.plainText => exportToPlainText(
        document,
        characterNames: characterNames,
        locationNames: locationNames,
        title: title,
        episodeTitle: episodeTitle,
      ),
    };
  }

  static String formatHeading(
    ScreenplayElement heading, {
    Map<String, String> locationNames = const {},
    bool englishPrefix = true,
  }) {
    final ie = switch (heading.interiorExterior) {
      'interior' => englishPrefix ? 'INT.' : '内景',
      'exterior' => englishPrefix ? 'EXT.' : '外景',
      'interior_exterior' => englishPrefix ? 'INT./EXT.' : '内外景',
      _ => '',
    };
    final location = heading.locationId == null
        ? ''
        : (locationNames[heading.locationId!] ?? '').trim();
    final time = (heading.timeLabel ?? '').trim();
    final parts = <String>[
      if (ie.isNotEmpty) ie,
      if (location.isNotEmpty) location,
    ];
    final prefix = parts.join(' ');
    if (prefix.isNotEmpty && time.isNotEmpty) {
      return '$prefix - $time';
    }
    if (prefix.isNotEmpty) {
      return prefix;
    }
    if (time.isNotEmpty) {
      return time;
    }
    return englishPrefix ? 'INT. SCENE' : '内景 场次';
  }

  static String exportToFountain(
    ScreenplayDocument document, {
    Map<String, String> characterNames = const {},
    Map<String, String> locationNames = const {},
    String? title,
    String? episodeTitle,
  }) {
    final buffer = StringBuffer();
    if (title != null && title.trim().isNotEmpty) {
      buffer.writeln('Title: ${title.trim()}');
      if (episodeTitle != null && episodeTitle.trim().isNotEmpty) {
        buffer.writeln('Notes: ${episodeTitle.trim()}');
      }
      buffer.writeln();
    }

    ScreenplayElementType? previousType;
    for (final raw in document.elements) {
      final element = raw.normalized();
      switch (element.type) {
        case ScreenplayElementType.scene_heading:
          if (buffer.isNotEmpty && previousType != null) {
            buffer.writeln();
          }
          final headingText = formatHeading(
            element,
            locationNames: locationNames,
          );
          final needsDot = !_startsWithFountainHeadingPrefix(headingText);
          buffer.writeln(needsDot ? '.$headingText' : headingText);
          buffer.writeln();
        case ScreenplayElementType.action:
          if (previousType == ScreenplayElementType.dialogue ||
              previousType == ScreenplayElementType.parenthetical) {
            buffer.writeln();
          }
          buffer.writeln(element.text);
          buffer.writeln();
        case ScreenplayElementType.character:
          if (previousType == ScreenplayElementType.dialogue ||
              previousType == ScreenplayElementType.parenthetical) {
            buffer.writeln();
          }
          final name = _resolveCharacterName(element.characterId, characterNames);
          final ext = element.extension.isEmpty ? '' : ' (${element.extension})';
          final line = '$name$ext';
          // 使用 @ 前缀保证中文/混合大小写角色名在 Fountain 中被无损识别为角色行。
          buffer.writeln('@$line');
        case ScreenplayElementType.parenthetical:
          final text = element.text.trim();
          final wrapped = text.startsWith('(') && text.endsWith(')')
              ? text
              : '($text)';
          buffer.writeln(wrapped);
        case ScreenplayElementType.dialogue:
          buffer.writeln(element.text);
        case ScreenplayElementType.transition:
          if (previousType == ScreenplayElementType.dialogue ||
              previousType == ScreenplayElementType.parenthetical) {
            buffer.writeln();
          }
          buffer.writeln('> ${element.text.trim()}');
          buffer.writeln();
        case ScreenplayElementType.subtitle:
          if (previousType == ScreenplayElementType.dialogue ||
              previousType == ScreenplayElementType.parenthetical) {
            buffer.writeln();
          }
          buffer.writeln('> ${element.text.trim()} <');
          buffer.writeln();
        case ScreenplayElementType.note:
          buffer.writeln('[[${element.text.trim()}]]');
          buffer.writeln();
      }
      previousType = element.type;
    }
    return '${buffer.toString().trimRight()}\n';
  }

  static String exportToFdx(
    ScreenplayDocument document, {
    Map<String, String> characterNames = const {},
    Map<String, String> locationNames = const {},
    String? title,
  }) {
    final builder = XmlBuilder();
    builder.processing('xml', 'version="1.0" encoding="UTF-8" standalone="no"');
    builder.element(
      'FinalDraft',
      attributes: const {
        'DocumentType': 'Script',
        'Template': 'No',
        'Version': '5',
      },
      nest: () {
        builder.element(
          'Content',
          nest: () {
            for (final raw in document.elements) {
              final element = raw.normalized();
              final fdxType = switch (element.type) {
                ScreenplayElementType.scene_heading => 'Scene Heading',
                ScreenplayElementType.action => 'Action',
                ScreenplayElementType.character => 'Character',
                ScreenplayElementType.parenthetical => 'Parenthetical',
                ScreenplayElementType.dialogue => 'Dialogue',
                ScreenplayElementType.transition => 'Transition',
                ScreenplayElementType.subtitle => 'General',
                ScreenplayElementType.note => 'General',
              };
              final text = switch (element.type) {
                ScreenplayElementType.scene_heading => formatHeading(
                  element,
                  locationNames: locationNames,
                ),
                ScreenplayElementType.character => () {
                  final name = _resolveCharacterName(
                    element.characterId,
                    characterNames,
                  );
                  return element.extension.isEmpty
                      ? name
                      : '$name (${element.extension})';
                }(),
                ScreenplayElementType.parenthetical => () {
                  final t = element.text.trim();
                  return t.startsWith('(') && t.endsWith(')') ? t : '($t)';
                }(),
                ScreenplayElementType.note => '[[${element.text.trim()}]]',
                _ => element.text,
              };
              builder.element(
                'Paragraph',
                attributes: {'Type': fdxType},
                nest: () {
                  builder.element('Text', nest: text);
                },
              );
            }
          },
        );
        if (title != null && title.trim().isNotEmpty) {
          builder.element(
            'TitlePage',
            nest: () {
              builder.element(
                'Content',
                nest: () {
                  builder.element(
                    'Paragraph',
                    attributes: const {'Type': 'Title'},
                    nest: () => builder.element('Text', nest: title.trim()),
                  );
                },
              );
            },
          );
        }
      },
    );
    return builder.buildDocument().toXmlString(pretty: true, indent: '  ');
  }

  static String exportToMarkdown(
    ScreenplayDocument document, {
    Map<String, String> characterNames = const {},
    Map<String, String> locationNames = const {},
    String? title,
    String? episodeTitle,
  }) {
    final buffer = StringBuffer();
    if (title != null && title.trim().isNotEmpty) {
      buffer.writeln('# ${title.trim()}');
      if (episodeTitle != null && episodeTitle.trim().isNotEmpty) {
        buffer.writeln('## ${episodeTitle.trim()}');
      }
      buffer.writeln();
    }
    var sceneNum = 0;
    for (final raw in document.elements) {
      final element = raw.normalized();
      switch (element.type) {
        case ScreenplayElementType.scene_heading:
          sceneNum += 1;
          final heading = formatHeading(
            element,
            locationNames: locationNames,
            englishPrefix: false,
          );
          final sceneTitle = element.sceneId == null
              ? ''
              : (document.scenes[element.sceneId!]?.title ?? '').trim();
          final suffix = sceneTitle.isEmpty ? '' : ' · $sceneTitle';
          buffer.writeln('### 第 $sceneNum 场 $heading$suffix');
          buffer.writeln();
        case ScreenplayElementType.action:
          buffer.writeln(element.text);
          buffer.writeln();
        case ScreenplayElementType.character:
          final name = _resolveCharacterName(element.characterId, characterNames);
          final ext = element.extension.isEmpty ? '' : ' (${element.extension})';
          buffer.writeln('**$name$ext**');
        case ScreenplayElementType.parenthetical:
          buffer.writeln('（${element.text.trim()}）');
        case ScreenplayElementType.dialogue:
          buffer.writeln(element.text);
          buffer.writeln();
        case ScreenplayElementType.transition:
          buffer.writeln('> 转场：${element.text.trim()}');
          buffer.writeln();
        case ScreenplayElementType.subtitle:
          buffer.writeln('> 字幕：${element.text.trim()}');
          buffer.writeln();
        case ScreenplayElementType.note:
          buffer.writeln('> *注：${element.text.trim()}*');
          buffer.writeln();
      }
    }
    return '${buffer.toString().trimRight()}\n';
  }

  static String exportToPlainText(
    ScreenplayDocument document, {
    Map<String, String> characterNames = const {},
    Map<String, String> locationNames = const {},
    String? title,
    String? episodeTitle,
  }) {
    final buffer = StringBuffer();
    if (title != null && title.trim().isNotEmpty) {
      buffer.writeln(title.trim());
      if (episodeTitle != null && episodeTitle.trim().isNotEmpty) {
        buffer.writeln(episodeTitle.trim());
      }
      buffer.writeln('=' * 32);
      buffer.writeln();
    }
    var sceneNum = 0;
    for (final raw in document.elements) {
      final element = raw.normalized();
      switch (element.type) {
        case ScreenplayElementType.scene_heading:
          sceneNum += 1;
          final heading = formatHeading(
            element,
            locationNames: locationNames,
            englishPrefix: false,
          );
          buffer.writeln('第 $sceneNum 场  $heading');
          buffer.writeln();
        case ScreenplayElementType.action:
          buffer.writeln(element.text);
          buffer.writeln();
        case ScreenplayElementType.character:
          final name = _resolveCharacterName(element.characterId, characterNames);
          final ext = element.extension.isEmpty ? '' : ' (${element.extension})';
          buffer.writeln('$name$ext：');
        case ScreenplayElementType.parenthetical:
          buffer.writeln('  （${element.text.trim()}）');
        case ScreenplayElementType.dialogue:
          buffer.writeln('  ${element.text}');
          buffer.writeln();
        case ScreenplayElementType.transition:
          buffer.writeln('[转场] ${element.text.trim()}');
          buffer.writeln();
        case ScreenplayElementType.subtitle:
          buffer.writeln('[字幕] ${element.text.trim()}');
          buffer.writeln();
        case ScreenplayElementType.note:
          buffer.writeln('[注] ${element.text.trim()}');
          buffer.writeln();
      }
    }
    return '${buffer.toString().trimRight()}\n';
  }

  /// 将 Fountain 文本解析为结构化场次列表（支持中英文场景头与 `@角色名`）。
  static List<ParsedFountainScene> parseFountainToScenes(String source) {
    final lines = source.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
    final scenes = <ParsedFountainScene>[];

    var index = _skipTitlePageMetadata(lines);
    String? currentIe;
    String currentLocation = '';
    String currentTime = '';
    var currentElements = <ParsedFountainElement>[];
    var hasCurrentScene = false;
    var inDialogueBlock = false;

    void flushScene() {
      if (!hasCurrentScene && currentElements.isEmpty) {
        return;
      }
      scenes.add(
        ParsedFountainScene(
          interiorExterior: currentIe,
          locationName: currentLocation,
          timeLabel: currentTime,
          elements: List.unmodifiable(currentElements),
        ),
      );
      currentIe = null;
      currentLocation = '';
      currentTime = '';
      currentElements = <ParsedFountainElement>[];
      hasCurrentScene = false;
    }

    while (index < lines.length) {
      final rawLine = lines[index];
      final trimmed = rawLine.trim();
      index += 1;

      if (trimmed.isEmpty) {
        inDialogueBlock = false;
        continue;
      }

      // 注释 [[...]]
      if (trimmed.startsWith('[[') && trimmed.endsWith(']]') && trimmed.length >= 4) {
        hasCurrentScene = true;
        currentElements.add(
          ParsedFountainElement(
            type: ScreenplayElementType.note,
            text: trimmed.substring(2, trimmed.length - 2).trim(),
          ),
        );
        inDialogueBlock = false;
        continue;
      }

      // 场景头
      final heading = _tryParseSceneHeading(trimmed);
      if (heading != null) {
        flushScene();
        hasCurrentScene = true;
        currentIe = heading.interiorExterior;
        currentLocation = heading.locationName;
        currentTime = heading.timeLabel;
        inDialogueBlock = false;
        continue;
      }

      hasCurrentScene = true;

      // 居中字幕 > ... <
      if (trimmed.startsWith('>') && trimmed.endsWith('<') && trimmed.length >= 2) {
        currentElements.add(
          ParsedFountainElement(
            type: ScreenplayElementType.subtitle,
            text: trimmed.substring(1, trimmed.length - 1).trim(),
          ),
        );
        inDialogueBlock = false;
        continue;
      }

      // 转场 > ...
      if (trimmed.startsWith('>') && !trimmed.endsWith('<')) {
        currentElements.add(
          ParsedFountainElement(
            type: ScreenplayElementType.transition,
            text: trimmed.substring(1).trim(),
          ),
        );
        inDialogueBlock = false;
        continue;
      }

      // 对话块内的括号与对白
      if (inDialogueBlock) {
        if ((trimmed.startsWith('(') && trimmed.endsWith(')')) ||
            (trimmed.startsWith('（') && trimmed.endsWith('）'))) {
          currentElements.add(
            ParsedFountainElement(
              type: ScreenplayElementType.parenthetical,
              text: trimmed.substring(1, trimmed.length - 1).trim(),
            ),
          );
          continue;
        }
        currentElements.add(
          ParsedFountainElement(
            type: ScreenplayElementType.dialogue,
            text: trimmed,
          ),
        );
        continue;
      }

      // 角色行：@角色名 或 纯大写英文角色名（且下一行非空）
      final nextNonEmpty = index < lines.length && lines[index].trim().isNotEmpty;
      final character = _tryParseCharacter(trimmed, nextLineHasContent: nextNonEmpty);
      if (character != null) {
        currentElements.add(
          ParsedFountainElement(
            type: ScreenplayElementType.character,
            characterName: character.name,
            extension: character.extension,
          ),
        );
        inDialogueBlock = true;
        continue;
      }

      // 默认动作
      currentElements.add(
        ParsedFountainElement(
          type: ScreenplayElementType.action,
          text: trimmed,
        ),
      );
    }

    flushScene();
    return scenes;
  }

  static int _skipTitlePageMetadata(List<String> lines) {
    var i = 0;
    var hasKey = false;
    while (i < lines.length) {
      final line = lines[i].trim();
      if (line.isEmpty) {
        return hasKey ? i + 1 : 0;
      }
      if (RegExp(r'^[A-Za-z][A-Za-z0-9 _-]*:\s*.*$').hasMatch(line)) {
        hasKey = true;
        i += 1;
        continue;
      }
      if (hasKey && (lines[i].startsWith('   ') || lines[i].startsWith('\t'))) {
        i += 1;
        continue;
      }
      return 0;
    }
    return 0;
  }

  static bool _startsWithFountainHeadingPrefix(String text) {
    final upper = text.trimLeft().toUpperCase();
    return upper.startsWith('INT.') ||
        upper.startsWith('EXT.') ||
        upper.startsWith('INT./EXT.') ||
        upper.startsWith('I/E.') ||
        upper.startsWith('EST.');
  }

  static ({String? interiorExterior, String locationName, String timeLabel})?
  _tryParseSceneHeading(String line) {
    var working = line.trim();
    var forced = false;
    if (working.startsWith('.') && !working.startsWith('..')) {
      forced = true;
      working = working.substring(1).trim();
    }

    String? ie;
    final iePatterns = <(RegExp, String)>[
      (RegExp(r'^(?:INT\.?/EXT\.?|I/E\.?|内外景)\s*', caseSensitive: false), 'interior_exterior'),
      (RegExp(r'^(?:INT\.?|内景)\s*', caseSensitive: false), 'interior'),
      (RegExp(r'^(?:EXT\.?|外景)\s*', caseSensitive: false), 'exterior'),
    ];
    for (final (pattern, value) in iePatterns) {
      final match = pattern.firstMatch(working);
      if (match != null) {
        ie = value;
        working = working.substring(match.end).trim();
        break;
      }
    }

    if (!forced && ie == null) {
      return null;
    }

    var location = working;
    var time = '';
    final dashIdx = working.lastIndexOf(' - ');
    if (dashIdx >= 0) {
      location = working.substring(0, dashIdx).trim();
      time = working.substring(dashIdx + 3).trim();
    } else {
      final cnDashIdx = working.lastIndexOf(' — ');
      if (cnDashIdx >= 0) {
        location = working.substring(0, cnDashIdx).trim();
        time = working.substring(cnDashIdx + 3).trim();
      }
    }
    return (
      interiorExterior: ie,
      locationName: location,
      timeLabel: time,
    );
  }

  static ({String name, String extension})? _tryParseCharacter(
    String line, {
    required bool nextLineHasContent,
  }) {
    if (!nextLineHasContent) {
      return null;
    }
    var working = line.trim();
    final forced = working.startsWith('@');
    if (forced) {
      working = working.substring(1).trim();
    } else {
      // 标准 Fountain 大写角色名（至少含一个字母，不含小写字母）
      final withoutExt = working.replaceAll(RegExp(r'\([^)]*\)$'), '').trim();
      final hasUpper = RegExp(r'[A-Z]').hasMatch(withoutExt);
      final hasLower = RegExp(r'[a-z]').hasMatch(withoutExt);
      if (!hasUpper || hasLower || withoutExt.isEmpty) {
        return null;
      }
    }
    if (working.isEmpty) {
      return null;
    }
    var extension = '';
    final extMatch = RegExp(r'\(([^)]+)\)\s*$').firstMatch(working);
    if (extMatch != null) {
      extension = extMatch.group(1)!.trim();
      working = working.substring(0, extMatch.start).trim();
    }
    if (working.isEmpty) {
      return null;
    }
    return (name: working, extension: extension);
  }

  static String _resolveCharacterName(
    String? characterId,
    Map<String, String> characterNames,
  ) {
    if (characterId == null || characterId.trim().isEmpty) {
      return 'CHARACTER';
    }
    final name = characterNames[characterId]?.trim();
    return (name == null || name.isEmpty) ? characterId : name;
  }
}
