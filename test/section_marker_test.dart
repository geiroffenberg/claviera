import 'dart:convert';

import 'package:claviera/editor/score_editor.dart';
import 'package:claviera/main.dart';
import 'package:claviera/models/blank_score.dart';
import 'package:claviera/models/score.dart';
import 'package:claviera/notation/musicxml_export.dart';
import 'package:claviera/notation/print_layout.dart';
import 'package:claviera/notation/score_painter.dart';
import 'package:claviera/notation/score_viewport.dart';
import 'package:claviera/storage/projects.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xml/xml.dart';

void main() {
  test('markers follow score order and renumber with undo and redo', () {
    final editor = ScoreEditor(blankScore);
    editor.setSectionMarker(3, true);
    editor.setSectionMarker(0, true);
    editor.setSectionMarker(2, true);
    expect(sectionMarkerLabels(editor.score), {0: 'A', 2: 'B', 3: 'C'});
    editor.setSectionMarker(0, false);
    expect(sectionMarkerLabels(editor.score), {2: 'A', 3: 'B'});
    editor.undo();
    expect(sectionMarkerLabels(editor.score), {0: 'A', 2: 'B', 3: 'C'});
    editor.redo();
    expect(sectionMarkerLabels(editor.score), {2: 'A', 3: 'B'});
    expect(
      () => editor.setSectionMarker(4, true),
      throwsA(isA<EditException>()),
    );
  });

  test('bar edits move, copy and delete markers with their bars', () {
    final editor = ScoreEditor(blankScore)
      ..setSectionMarker(1, true)
      ..setSectionMarker(3, true);
    editor.insertBars(0, 1, initialTempo: 120);
    expect(editor.sectionMarkers, {2, 4});
    final clip = editor.copyBars(2, 1, initialTempo: 120);
    editor.pasteBars(0, clip, initialTempo: 120);
    expect(sectionMarkerLabels(editor.score), {0: 'A', 3: 'B', 5: 'C'});
    editor.deleteBars(3, 1, initialTempo: 120);
    expect(sectionMarkerLabels(editor.score), {0: 'A', 4: 'B'});
    editor.undo();
    expect(editor.sectionMarkers, {0, 3, 5});
  });

  test('the 26-marker limit also rejects paste without changing the score', () {
    final editor = ScoreEditor(
      Score(
        title: '',
        beatsPerMeasure: 4,
        beatUnit: 4,
        measures: List.generate(27, (_) => const Measure()),
      ),
    );
    for (var i = 0; i < 26; i++) {
      editor.setSectionMarker(i, true);
    }
    expect(sectionMarkerLabels(editor.score)[25], 'Z');
    expect(
      () => editor.setSectionMarker(26, true),
      throwsA(isA<EditException>()),
    );
    final clip = editor.copyBars(0, 1, initialTempo: 120);
    expect(
      () => editor.pasteBars(27, clip, initialTempo: 120),
      throwsA(isA<EditException>()),
    );
    expect(editor.measureCount, 27);
    expect(editor.sectionMarkers, hasLength(26));
    final data =
        jsonDecode(
              ProjectCodec.encode(
                Project(name: 'Limit', tempo: 120, editor: editor),
              ),
            )
            as Map<String, dynamic>;
    data['sectionMarkers'] = List.generate(27, (i) => i);
    expect(() => ProjectCodec.decode(jsonEncode(data)), throwsFormatException);
    editor.setSectionMarker(0, false);
    editor.setSectionMarker(26, true);
    expect(sectionMarkerLabels(editor.score)[26], 'Z');
  });

  test('projects preserve markers and reject invalid marker lists', () {
    final editor = ScoreEditor(blankScore)
      ..setSectionMarker(3, true)
      ..setSectionMarker(0, true)
      ..setMeasureRepeats(1, start: false, end: true, count: 4);
    final encoded = ProjectCodec.encode(
      Project(name: 'Sections', tempo: 120, editor: editor),
    );
    final data = jsonDecode(encoded) as Map<String, dynamic>;
    expect(data['version'], 14);
    expect(data['sectionMarkers'], [0, 3]);
    final restored = ProjectCodec.decode(encoded).editor;
    expect(restored.sectionMarkers, {0, 3});
    expect(restored.repeatCounts, {1: 4});
    expect(ProjectCodec.encode(ProjectCodec.decode(encoded)), encoded);
    for (final invalid in [
      <int>[],
      [0, 0],
      [-1],
      [4],
      ['A'],
    ]) {
      data['sectionMarkers'] = invalid;
      expect(
        () => ProjectCodec.decode(jsonEncode(data)),
        throwsFormatException,
      );
    }

    editor.setMeasureRepeats(1, start: false, end: false);
    final withoutCounts = ProjectCodec.encode(
      Project(name: 'Sections', tempo: 120, editor: editor),
    );
    expect(ProjectCodec.decode(withoutCounts).editor.sectionMarkers, {0, 3});
    final legacy = ProjectCodec.encode(
      Project(name: 'Legacy', tempo: 120, editor: ScoreEditor(blankScore)),
    );
    expect(ProjectCodec.decode(legacy).editor.sectionMarkers, isEmpty);
  });

  testWidgets('boxed labels clear bar numbers and repeat and tempo labels', (
    tester,
  ) async {
    const score = Score(
      title: '',
      beatsPerMeasure: 4,
      beatUnit: 4,
      measures: [
        Measure(sectionMarker: true, repeatStart: true, tempo: 120),
        Measure(repeatEnd: true, repeatCount: 4),
      ],
    );
    const s = 10.0;
    final canvas = TestRecordingCanvas();
    ScorePainter(score: score, selectedEvent: null, selectedPitch: 0).paint(
      canvas,
      Size(ScorePainter.widthFor(score, s), ScorePainter.heightFor(s)),
    );
    final boxes = canvas.invocations
        .where(
          (call) =>
              call.invocation.memberName == #drawRect &&
              (call.invocation.positionalArguments[1] as Paint).style ==
                  PaintingStyle.stroke,
        )
        .toList();
    expect(boxes, hasLength(1));
    final box = boxes.single.invocation.positionalArguments.first as Rect;
    final x = ScorePainter.barX(score, 0, s);
    expect(box.left, lessThan(x));
    expect(box.right, lessThan(x + s));
    expect(box.top, greaterThan(0));
    expect(box.bottom, lessThan(55));
    final textOffsets = canvas.invocations
        .where((call) => call.invocation.memberName == #drawParagraph)
        .map((call) => call.invocation.positionalArguments[1] as Offset)
        .toList();
    expect(textOffsets, contains(Offset(x + 2.5 * s, 55)));
    expect(textOffsets, contains(Offset(x + s, 35)));
  });

  testWidgets('PDF systems and MusicXML keep letters across system breaks', (
    tester,
  ) async {
    final editor = ScoreEditor(
      Score(
        title: '',
        beatsPerMeasure: 4,
        beatUnit: 4,
        measures: List.generate(12, (_) => const Measure()),
      ),
    )..setSectionMarker(0, true);
    final firstSystemEnd = PrintLayout.systems(editor.score)[1].firstMeasure;
    editor.setSectionMarker(firstSystemEnd, true);
    final score = editor.score;
    final labels = sectionMarkerLabels(score);
    final second = PrintLayout.systems(score)[1];
    expect(second.score.measures.first.sectionMarker, isTrue);
    expect(labels[second.firstMeasure], 'B');
    final canvas = TestRecordingCanvas();
    ScorePainter(
      score: second.score,
      selectedEvent: null,
      selectedPitch: 0,
      measureNumberOffset: second.firstMeasure,
      sectionLabels: labels,
    ).paint(
      canvas,
      Size(ScorePainter.widthFor(second.score, 10), ScorePainter.heightFor(10)),
    );
    expect(
      canvas.invocations.where(
        (call) =>
            call.invocation.memberName == #drawRect &&
            (call.invocation.positionalArguments[1] as Paint).style ==
                PaintingStyle.stroke,
      ),
      hasLength(1),
    );
    final pages = await tester.runAsync(
      () => PrintLayout.render(score, 'Sections'),
    );
    expect(pages, isNotEmpty);
    expect(pages!.first.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
    final xml = XmlDocument.parse(
      utf8.decode(MusicXmlExport.encode(editor, 120, 'Sections')),
    );
    final measures = xml.findAllElements('measure').toList();
    expect(measures.first.findAllElements('rehearsal').single.innerText, 'A');
    final rehearsal = measures[firstSystemEnd]
        .findAllElements('rehearsal')
        .single;
    expect(rehearsal.innerText, 'B');
    expect(rehearsal.getAttribute('enclosure'), 'rectangle');
  });

  testWidgets('bar settings add and delete a section marker', (tester) async {
    await tester.binding.setSurfaceSize(const Size(900, 320));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ClavieraApp());
    final canvas = find.byKey(const ValueKey('score-canvas'));
    Future<void> openBar() async {
      await tester.tapAt(tester.getTopLeft(canvas) + const Offset(410, 60));
      await tester.pumpAndSettle();
    }

    await openBar();
    await tester.ensureVisible(find.text('Add section marker'));
    await tester.tap(find.text('Add section marker'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ScoreViewport>(find.byType(ScoreViewport))
          .score
          .measures[1]
          .sectionMarker,
      isTrue,
    );
    await openBar();
    await tester.ensureVisible(find.text('Delete section marker'));
    await tester.tap(find.text('Delete section marker'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ScoreViewport>(find.byType(ScoreViewport))
          .score
          .measures[1]
          .sectionMarker,
      isFalse,
    );
  });
}
