import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:reveric/shared/models/screenplay_document.dart';
import 'package:reveric/shared/models/screenplay_element.dart';
import 'package:reveric/shared/services/screenplay_format_codec.dart';
import 'package:xml/xml.dart';

void main() {
  final doc = ScreenplayDocument(
    episodeId: 'ep1',
    screenplayId: 'sp1',
    scenes: {
      'sc1': ScreenplayDocumentScene(id: 'sc1', title: '开场冲突'),
    },
    elements: const [
      ScreenplayElement(
        id: 'el1',
        episodeId: 'ep1',
        sceneId: 'sc1',
        type: ScreenplayElementType.scene_heading,
        interiorExterior: 'interior',
        locationId: 'loc1',
        timeLabel: '夜',
      ),
      ScreenplayElement(
        id: 'el2',
        episodeId: 'ep1',
        sceneId: 'sc1',
        type: ScreenplayElementType.action,
        text: '林默把合同拍在桌上。',
      ),
      ScreenplayElement(
        id: 'el3',
        episodeId: 'ep1',
        sceneId: 'sc1',
        type: ScreenplayElementType.character,
        characterId: 'ch1',
        extension: 'V.O.',
      ),
      ScreenplayElement(
        id: 'el4',
        episodeId: 'ep1',
        sceneId: 'sc1',
        type: ScreenplayElementType.parenthetical,
        text: '冷笑',
      ),
      ScreenplayElement(
        id: 'el5',
        episodeId: 'ep1',
        sceneId: 'sc1',
        type: ScreenplayElementType.dialogue,
        text: '这笔账，今天算清楚。',
      ),
      ScreenplayElement(
        id: 'el6',
        episodeId: 'ep1',
        sceneId: 'sc1',
        type: ScreenplayElementType.transition,
        text: '切至',
      ),
      ScreenplayElement(
        id: 'el7',
        episodeId: 'ep1',
        sceneId: 'sc1',
        type: ScreenplayElementType.note,
        text: '这里要给特写',
      ),
    ],
  );

  const charNames = {'ch1': '林默'};
  const locNames = {'loc1': '总裁办公室'};

  test('exports and round-trips Fountain with CJK characters and notes', () {
    final fountain = ScreenplayFormatCodec.exportToFountain(
      doc,
      characterNames: charNames,
      locationNames: locNames,
      title: '逆袭',
      episodeTitle: '第一集',
    );
    expect(fountain, contains('Title: 逆袭'));
    expect(fountain, contains('INT. 总裁办公室 - 夜'));
    expect(fountain, contains('@林默 (V.O.)'));
    expect(fountain, contains('(冷笑)'));
    expect(fountain, contains('这笔账，今天算清楚。'));
    expect(fountain, contains('> 切至'));
    expect(fountain, contains('[[这里要给特写]]'));

    final parsed = ScreenplayFormatCodec.parseFountainToScenes(fountain);
    expect(parsed, hasLength(1));
    final scene = parsed.first;
    expect(scene.interiorExterior, 'interior');
    expect(scene.locationName, '总裁办公室');
    expect(scene.timeLabel, '夜');
    expect(scene.elements.map((e) => e.type).toList(), [
      ScreenplayElementType.action,
      ScreenplayElementType.character,
      ScreenplayElementType.parenthetical,
      ScreenplayElementType.dialogue,
      ScreenplayElementType.transition,
      ScreenplayElementType.note,
    ]);
    expect(scene.elements[1].characterName, '林默');
    expect(scene.elements[1].extension, 'V.O.');
  });

  test('exports valid Final Draft .fdx XML', () {
    final fdx = ScreenplayFormatCodec.exportToFdx(
      doc,
      characterNames: charNames,
      locationNames: locNames,
      title: '逆袭',
    );
    final xmlDoc = XmlDocument.parse(fdx);
    final paragraphs = xmlDoc.findAllElements('Paragraph').toList();
    expect(paragraphs.first.getAttribute('Type'), 'Scene Heading');
    expect(paragraphs[1].getAttribute('Type'), 'Action');
    expect(paragraphs[2].getAttribute('Type'), 'Character');
    expect(paragraphs[2].innerText.trim(), '林默 (V.O.)');
  });

  test('exports valid Word .docx archive and printable HTML', () {
    final docxBytes = ScreenplayFormatCodec.exportToDocxBytes(
      doc,
      characterNames: charNames,
      locationNames: locNames,
      title: '逆袭',
    );
    final archive = ZipDecoder().decodeBytes(docxBytes);
    final docXmlEntry = archive.findFile('word/document.xml');
    expect(docXmlEntry, isNotNull);
    final docXml = XmlDocument.parse(
      utf8.decode(docXmlEntry!.content as List<int>),
    );
    expect(docXml.rootElement.innerText, contains('林默 (V.O.)'));
    expect(docXml.rootElement.innerText, contains('这笔账，今天算清楚。'));

    final html = ScreenplayFormatCodec.exportToPrintableHtml(
      doc,
      characterNames: charNames,
      locationNames: locNames,
      title: '逆袭',
    );
    expect(html, contains('@media print'));
    expect(html, contains('第 1 场'));
    expect(html, contains('林默 (V.O.)'));
  });
}
