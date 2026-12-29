// 职责: 提供剧本与 Fountain、Final Draft (.fdx) 及纯文本/Markdown 之间的双向编解码。
// 关联文件:
//   lib/shared/models/screenplay_document.dart
//   lib/shared/models/screenplay_element.dart
//   lib/shared/services/screenplay_service.dart
// 遵循的 Rules:
//   .agents/rules/code-style.md

import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../models/screenplay_document.dart';
import '../models/screenplay_element.dart';

enum ScreenplayExportFormat {
  fountain('fountain', 'Fountain (.fountain)'),
  fdx('fdx', 'Final Draft (.fdx)'),
  docx('docx', 'Word (.docx)'),
  printableHtml('html', 'Print / PDF (.html)'),
  productionJson('json', 'Production Pack (.json)'),
  productionCsv('csv', 'Shot / Cue Sheet (.csv)'),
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
      ScreenplayExportFormat.printableHtml => exportToPrintableHtml(
        document,
        characterNames: characterNames,
        locationNames: locationNames,
        title: title,
        episodeTitle: episodeTitle,
      ),
      ScreenplayExportFormat.productionJson => exportToProductionJson(
        document,
        characterNames: characterNames,
        locationNames: locationNames,
        title: title,
        episodeTitle: episodeTitle,
      ),
      ScreenplayExportFormat.productionCsv => exportToProductionCsv(
        document,
        characterNames: characterNames,
        locationNames: locationNames,
      ),
      ScreenplayExportFormat.docx => exportToPlainText(
        document,
        characterNames: characterNames,
        locationNames: locationNames,
        title: title,
        episodeTitle: episodeTitle,
      ),
    };
  }

  /// 导出面向下游制片/分镜/剪辑工具（如 BeefTV / Toonflow / ComfyUI / 剪映脚本）的结构化 JSON 制片包。
  static String exportToProductionJson(
    ScreenplayDocument document, {
    Map<String, String> characterNames = const {},
    Map<String, String> locationNames = const {},
    String? title,
    String? episodeTitle,
  }) {
    final sceneIds = document.sceneOrder;
    final usedCharacters = <String>{};
    final usedLocations = <String>{};
    final scenesPayload = <Map<String, Object?>>[];
    var totalSeconds = 0.0;

    for (var i = 0; i < sceneIds.length; i++) {
      final sceneId = sceneIds[i];
      final elements = document.sceneElements(sceneId);
      final heading = elements.where((e) => e.isHeading).firstOrNull;
      final locationName = heading?.locationId != null
          ? (locationNames[heading!.locationId] ?? heading.locationId!)
          : '';
      if (locationName.isNotEmpty) {
        usedLocations.add(locationName);
      }
      final sceneChars = <String>{};
      final elementList = <Map<String, Object?>>[];
      var activeSpeaker = '';
      var sceneSeconds = 0.0;

      for (final el in elements) {
        if (el.isHeading) {
          activeSpeaker = '';
          continue;
        }
        String? speaker;
        if (el.type == ScreenplayElementType.character) {
          activeSpeaker = el.characterId != null
              ? (characterNames[el.characterId] ?? el.characterId!)
              : el.text.trim();
          if (activeSpeaker.isNotEmpty) {
            sceneChars.add(activeSpeaker);
            usedCharacters.add(activeSpeaker);
          }
          speaker = activeSpeaker;
        } else if (el.type == ScreenplayElementType.dialogue ||
            el.type == ScreenplayElementType.parenthetical) {
          speaker = activeSpeaker;
        }
        final dur = _estimateElementSeconds(el);
        sceneSeconds += dur;
        elementList.add({
          'id': el.id,
          'type': el.type.name,
          if (speaker != null && speaker.isNotEmpty) 'speaker': speaker,
          'text': el.text,
          'estimatedSeconds': double.parse(dur.toStringAsFixed(1)),
        });
      }

      totalSeconds += sceneSeconds;
      scenesPayload.add({
        'sceneNumber': i + 1,
        'sceneId': sceneId,
        'interiorExterior': heading?.interiorExterior ?? 'interior',
        'location': locationName,
        'timeLabel': heading?.timeLabel ?? '',
        'title': heading?.text ?? '',
        'estimatedSeconds': double.parse(sceneSeconds.toStringAsFixed(1)),
        'characters': sceneChars.toList(),
        'elements': elementList,
      });
    }

    final payload = <String, Object?>{
      'schemaVersion': 1,
      'generator': 'shutong-studio',
      'title': title ?? '',
      'episodeTitle': episodeTitle ?? '',
      'screenplayId': document.screenplayId,
      'episodeId': document.episodeId,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'estimatedTotalSeconds': double.parse(totalSeconds.toStringAsFixed(1)),
      'characters': usedCharacters.toList(),
      'locations': usedLocations.toList(),
      'scenes': scenesPayload,
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// 导出 UTF-8 BOM CSV 镜头/台词清单（Excel / WPS / 飞书多维表直接打开无乱码）。
  static String exportToProductionCsv(
    ScreenplayDocument document, {
    Map<String, String> characterNames = const {},
    Map<String, String> locationNames = const {},
  }) {
    final buffer = StringBuffer('\uFEFF');
    buffer.writeln('场号,内/外,地点,时段,类型,角色,内容,预估秒数');
    final sceneIds = document.sceneOrder;
    for (var i = 0; i < sceneIds.length; i++) {
      final sceneId = sceneIds[i];
      final elements = document.sceneElements(sceneId);
      final heading = elements.where((e) => e.isHeading).firstOrNull;
      final ioLabel = heading?.interiorExterior == 'exterior' ? '外' : '内';
      final locationName = heading?.locationId != null
          ? (locationNames[heading!.locationId] ?? '')
          : '';
      final timeLabel = heading?.timeLabel ?? '';
      var activeSpeaker = '';
      for (final el in elements) {
        if (el.isHeading) {
          activeSpeaker = '';
          continue;
        }
        if (el.type == ScreenplayElementType.character) {
          activeSpeaker = el.characterId != null
              ? (characterNames[el.characterId] ?? el.characterId!)
              : el.text.trim();
          continue;
        }
        final typeLabel = switch (el.type) {
          ScreenplayElementType.action => '动作',
          ScreenplayElementType.dialogue => '对白',
          ScreenplayElementType.parenthetical => '括号',
          ScreenplayElementType.transition => '转场',
          ScreenplayElementType.subtitle => '字幕',
          ScreenplayElementType.note => '备注',
          _ => el.type.name,
        };
        final speaker =
            el.type == ScreenplayElementType.dialogue ||
                el.type == ScreenplayElementType.parenthetical
            ? activeSpeaker
            : '';
        final dur = _estimateElementSeconds(el).toStringAsFixed(1);
        buffer.writeln(
          [
            '${i + 1}',
            ioLabel,
            locationName,
            timeLabel,
            typeLabel,
            speaker,
            el.text,
            dur,
          ].map(_csvCell).join(','),
        );
      }
    }
    return buffer.toString();
  }

  static double _estimateElementSeconds(ScreenplayElement el) {
    final len = el.text.replaceAll(RegExp(r'\s+'), '').length;
    return switch (el.type) {
      ScreenplayElementType.dialogue => (len / 4.2).clamp(1.2, 18.0),
      ScreenplayElementType.action => len == 0 ? 1.0 : (len / 12.0 + 1.5).clamp(1.5, 10.0),
      ScreenplayElementType.subtitle => 2.5,
      ScreenplayElementType.transition => 1.0,
      _ => 0.0,
    };
  }

  static String _csvCell(String raw) {
    if (raw.contains(',') || raw.contains('"') || raw.contains('\n') || raw.contains('\r')) {
      return '"${raw.replaceAll('"', '""')}"';
    }
    return raw;
  }

  static String exportToPrintableHtml(
    ScreenplayDocument document, {
    Map<String, String> characterNames = const {},
    Map<String, String> locationNames = const {},
    String? title,
    String? episodeTitle,
  }) {
    final body = StringBuffer();
    if (title != null && title.trim().isNotEmpty) {
      body.writeln('<h1 class="doc-title">${_htmlEscape(title.trim())}</h1>');
      if (episodeTitle != null && episodeTitle.trim().isNotEmpty) {
        body.writeln(
          '<div class="doc-sub">${_htmlEscape(episodeTitle.trim())}</div>',
        );
      }
    }
    var sceneNum = 0;
    for (final raw in document.elements) {
      final el = raw.normalized();
      switch (el.type) {
        case ScreenplayElementType.scene_heading:
          sceneNum += 1;
          final heading = formatHeading(
            el,
            locationNames: locationNames,
            englishPrefix: false,
          );
          body.writeln(
            '<div class="scene-heading">第 $sceneNum 场  ${_htmlEscape(heading)}</div>',
          );
        case ScreenplayElementType.action:
          body.writeln('<div class="action">${_htmlEscape(el.text)}</div>');
        case ScreenplayElementType.character:
          final name = _resolveCharacterName(el.characterId, characterNames);
          final ext = el.extension.isEmpty ? '' : ' (${el.extension})';
          body.writeln(
            '<div class="character">${_htmlEscape('$name$ext')}</div>',
          );
        case ScreenplayElementType.parenthetical:
          body.writeln(
            '<div class="paren">（${_htmlEscape(el.text.trim())}）</div>',
          );
        case ScreenplayElementType.dialogue:
          body.writeln('<div class="dialogue">${_htmlEscape(el.text)}</div>');
        case ScreenplayElementType.transition:
          body.writeln(
            '<div class="transition">${_htmlEscape(el.text.trim())}</div>',
          );
        case ScreenplayElementType.subtitle:
          body.writeln(
            '<div class="subtitle">${_htmlEscape(el.text.trim())}</div>',
          );
        case ScreenplayElementType.note:
          body.writeln(
            '<div class="note">[注] ${_htmlEscape(el.text.trim())}</div>',
          );
      }
    }

    return '''<!DOCTYPE html>
<html lang="zh-CN">
<head>
<meta charset="UTF-8" />
<title>${_htmlEscape(title ?? '剧本')}</title>
<style>
  @page { size: A4; margin: 22mm 24mm; }
  body { font-family: "Songti SC", "SimSun", Georgia, serif; color: #1a1a1a; margin: 0; background: #f5f5f5; }
  .toolbar { position: sticky; top: 0; background: #fff; border-bottom: 1px solid #ddd; padding: 10px 20px; display: flex; justify-content: flex-end; }
  .print-btn { background: #b85d2b; color: #fff; border: none; border-radius: 999px; padding: 7px 16px; cursor: pointer; font-size: 13px; }
  .page { max-width: 720px; margin: 24px auto; background: #fff; padding: 48px 56px; box-shadow: 0 2px 12px rgba(0,0,0,0.08); line-height: 1.7; font-size: 14.5px; }
  .doc-title { text-align: center; font-size: 22px; margin: 0 0 6px; }
  .doc-sub { text-align: center; color: #666; margin-bottom: 28px; font-size: 14px; }
  .scene-heading { font-weight: 700; margin: 22px 0 10px; border-bottom: 1px solid #ccc; padding-bottom: 4px; page-break-after: avoid; }
  .action { margin: 8px 0; }
  .character { font-weight: 700; margin: 12px 0 2px 120px; page-break-after: avoid; }
  .paren { margin: 0 0 2px 100px; color: #555; font-size: 13px; }
  .dialogue { margin: 0 56px 8px 56px; }
  .transition { text-align: right; font-weight: 700; margin: 12px 0; }
  .subtitle { text-align: center; margin: 10px 0; font-style: italic; }
  .note { color: #777; font-size: 12.5px; margin: 6px 0; }
  @media print {
    body { background: #fff; }
    .toolbar { display: none; }
    .page { box-shadow: none; margin: 0; padding: 0; max-width: none; }
  }
</style>
</head>
<body>
<div class="toolbar"><button class="print-btn" onclick="window.print()">打印 / 另存为 PDF</button></div>
<div class="page">
$body
</div>
</body>
</html>''';
  }

  /// 生成标准 Word OOXML (.docx) 字节流。
  static Uint8List exportToDocxBytes(
    ScreenplayDocument document, {
    Map<String, String> characterNames = const {},
    Map<String, String> locationNames = const {},
    String? title,
    String? episodeTitle,
  }) {
    const wNs = 'http://schemas.openxmlformats.org/wordprocessingml/2006/main';
    final docBuilder = XmlBuilder();
    docBuilder.processing('xml', 'version="1.0" encoding="UTF-8" standalone="yes"');
    docBuilder.element(
      'w:document',
      attributes: {'xmlns:w': wNs},
      nest: () {
        docBuilder.element(
          'w:body',
          nest: () {
            void addParagraph(
              String text, {
              bool bold = false,
              int leftIndentTwips = 0,
              String? align,
            }) {
              docBuilder.element(
                'w:p',
                nest: () {
                  if (leftIndentTwips > 0 || align != null) {
                    docBuilder.element(
                      'w:pPr',
                      nest: () {
                        if (leftIndentTwips > 0) {
                          docBuilder.element(
                            'w:ind',
                            attributes: {'w:left': '$leftIndentTwips'},
                          );
                        }
                        if (align != null) {
                          docBuilder.element('w:jc', attributes: {'w:val': align});
                        }
                      },
                    );
                  }
                  docBuilder.element(
                    'w:r',
                    nest: () {
                      if (bold) {
                        docBuilder.element(
                          'w:rPr',
                          nest: () => docBuilder.element('w:b'),
                        );
                      }
                      docBuilder.element(
                        'w:t',
                        attributes: {'xml:space': 'preserve'},
                        nest: text,
                      );
                    },
                  );
                },
              );
            }

            if (title != null && title.trim().isNotEmpty) {
              addParagraph(title.trim(), bold: true, align: 'center');
              if (episodeTitle != null && episodeTitle.trim().isNotEmpty) {
                addParagraph(episodeTitle.trim(), align: 'center');
              }
            }

            var sceneNum = 0;
            for (final raw in document.elements) {
              final el = raw.normalized();
              switch (el.type) {
                case ScreenplayElementType.scene_heading:
                  sceneNum += 1;
                  final heading = formatHeading(
                    el,
                    locationNames: locationNames,
                    englishPrefix: false,
                  );
                  addParagraph('第 $sceneNum 场  $heading', bold: true);
                case ScreenplayElementType.action:
                  addParagraph(el.text);
                case ScreenplayElementType.character:
                  final name = _resolveCharacterName(
                    el.characterId,
                    characterNames,
                  );
                  final ext = el.extension.isEmpty ? '' : ' (${el.extension})';
                  addParagraph('$name$ext', bold: true, leftIndentTwips: 1800);
                case ScreenplayElementType.parenthetical:
                  addParagraph(
                    '（${el.text.trim()}）',
                    leftIndentTwips: 1400,
                  );
                case ScreenplayElementType.dialogue:
                  addParagraph(el.text, leftIndentTwips: 900);
                case ScreenplayElementType.transition:
                  addParagraph(el.text.trim(), bold: true, align: 'right');
                case ScreenplayElementType.subtitle:
                  addParagraph(el.text.trim(), align: 'center');
                case ScreenplayElementType.note:
                  addParagraph('[注] ${el.text.trim()}');
              }
            }
          },
        );
      },
    );

    const contentTypesXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
        '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
        '<Default Extension="xml" ContentType="application/xml"/>'
        '<Override PartName="/word/document.xml" ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/>'
        '</Types>';

    const relsXml =
        '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
        '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
        '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="word/document.xml"/>'
        '</Relationships>';

    final documentXml = docBuilder.buildDocument().toXmlString();
    final archive = Archive()
      ..addFile(_utf8ArchiveFile('[Content_Types].xml', contentTypesXml))
      ..addFile(_utf8ArchiveFile('_rels/.rels', relsXml))
      ..addFile(_utf8ArchiveFile('word/document.xml', documentXml));

    final encoded = ZipEncoder().encode(archive);
    return Uint8List.fromList(encoded);
  }

  static ArchiveFile _utf8ArchiveFile(String name, String content) {
    final bytes = utf8.encode(content);
    return ArchiveFile(name, bytes.length, bytes);
  }

  static String _htmlEscape(String text) {
    return text
        .replaceAll('&', '&amp;')
        .replaceAll('<', '&lt;')
        .replaceAll('>', '&gt;')
        .replaceAll('"', '&quot;');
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
