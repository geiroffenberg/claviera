import 'dart:convert';

import 'package:claviera/audio/score_playback.dart';
import 'package:claviera/editor/score_editor.dart';
import 'package:claviera/main.dart';
import 'package:claviera/models/blank_score.dart';
import 'package:claviera/models/score.dart';
import 'package:claviera/notation/score_painter.dart';
import 'package:claviera/notation/print_layout.dart';
import 'package:claviera/notation/score_viewport.dart';
import 'package:claviera/notation/musicxml_export.dart';
import 'package:claviera/storage/projects.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xml/xml.dart';

ScoreEditor fixture() {
  final editor = ScoreEditor(blankScore);
  for (var i = 0; i < 4; i++) {
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: Pitch(diatonicStep: 28 + i, midiNote: 60 + i),
      measure: i,
    );
  }
  return editor;
}

void main() {
  test(
    'custom counts play the passage the specified total number of times',
    () {
      final editor = fixture();
      editor.setMeasureRepeats(1, start: true, end: false);
      editor.setMeasureRepeats(2, start: false, end: true, count: 4);
      expect(PlaybackPlan(editor, 120).notes.map((n) => n.midi), [
        60,
        61,
        62,
        61,
        62,
        61,
        62,
        61,
        62,
        63,
      ]);
      expect(
        PlaybackPlan(editor, 120, startMeasure: 2).notes.map((n) => n.midi),
        [62, 61, 62, 61, 62, 61, 62, 63],
      );
      editor.setMeasureRepeats(2, start: false, end: true, count: 12);
      expect(
        PlaybackPlan(editor, 120).notes.where((n) => n.midi == 61),
        hasLength(12),
      );
      expect(
        () => editor.setMeasureRepeats(2, start: false, end: true, count: 13),
        throwsA(isA<EditException>()),
      );
    },
  );

  test('counts persist, undo, move with bars and clear with end signs', () {
    final editor = fixture();
    editor.setMeasureRepeats(2, start: false, end: true, count: 6);
    editor.undo();
    expect(editor.repeatCounts, isEmpty);
    editor.redo();
    final encoded = ProjectCodec.encode(
      Project(name: 'Repeat', tempo: 120, editor: editor),
    );
    expect((jsonDecode(encoded) as Map)['version'], 13);
    final restored = ProjectCodec.decode(encoded).editor;
    expect(restored.repeatCounts, {2: 6});
    expect(
      PlaybackPlan(restored, 120).notes.where((n) => n.midi == 60),
      hasLength(6),
    );
    final invalid = jsonDecode(encoded) as Map<String, dynamic>;
    invalid['repeatCounts'] = [
      {'measure': 1, 'count': 6},
    ];
    expect(
      () => ProjectCodec.decode(jsonEncode(invalid)),
      throwsFormatException,
    );
    invalid['repeatCounts'] = [
      {'measure': 2, 'count': 13},
    ];
    expect(
      () => ProjectCodec.decode(jsonEncode(invalid)),
      throwsFormatException,
    );
    final clip = restored.copyBars(2, 1, initialTempo: 120);
    restored.pasteBars(0, clip, initialTempo: 120);
    expect(restored.repeatCounts, {0: 6, 3: 6});
    restored.setMeasureRepeats(0, start: false, end: false);
    expect(restored.repeatCounts, {3: 6});
  });

  testWidgets('labels and MusicXML keep counts when repeats cross systems', (
    tester,
  ) async {
    final editor = ScoreEditor(
      Score(
        title: 'Repeat',
        beatsPerMeasure: 4,
        beatUnit: 4,
        measures: List.generate(12, (_) => const Measure()),
      ),
    );
    editor.setMeasureRepeats(5, start: true, end: false);
    editor.setMeasureRepeats(10, start: false, end: true, count: 4);
    final score = editor.score;
    expect(repeatCountLabels(score), {
      5: [4],
    });
    final systems = PrintLayout.systems(score);
    expect(systems.length, greaterThan(1));
    final first = systems.lastWhere((system) => system.firstMeasure <= 5);
    expect(first.firstMeasure, greaterThan(0));
    expect(
      first.firstMeasure + first.score.measures.length,
      lessThanOrEqualTo(10),
    );
    final canvas = TestRecordingCanvas();
    ScorePainter(
      score: first.score,
      selectedEvent: null,
      selectedPitch: 0,
      repeatLabels: repeatCountLabels(score),
      measureNumberOffset: first.firstMeasure,
    ).paint(
      canvas,
      Size(ScorePainter.widthFor(first.score, 10), ScorePainter.heightFor(10)),
    );
    final without = TestRecordingCanvas();
    ScorePainter(
      score: first.score,
      selectedEvent: null,
      selectedPitch: 0,
      repeatLabels: const {},
    ).paint(
      without,
      Size(ScorePainter.widthFor(first.score, 10), ScorePainter.heightFor(10)),
    );
    int paragraphs(TestRecordingCanvas c) => c.invocations
        .where((call) => call.invocation.memberName == #drawParagraph)
        .length;
    expect(paragraphs(canvas), paragraphs(without) + 1);
    final xml = XmlDocument.parse(
      utf8.decode(MusicXmlExport.encode(editor, 120, 'Repeat')),
    );
    final measures = xml.findAllElements('measure').toList();
    expect(measures[5].findAllElements('words').single.innerText, '4×');
    expect(
      measures[10].findAllElements('repeat').single.getAttribute('times'),
      '4',
    );
  });

  test('repeat plays selected bars twice then continues', () {
    final editor = fixture();
    editor.setMeasureRepeats(1, start: true, end: false);
    editor.setMeasureRepeats(2, start: false, end: true);
    final plan = PlaybackPlan(editor, 120);
    expect(plan.notes.map((n) => (n.midi, n.startMs)), [
      (60, 0),
      (61, 2000),
      (62, 4000),
      (61, 6000),
      (62, 8000),
      (63, 10000),
    ]);
    expect(plan.durationMs, 10500);
  });

  test('starting within a repeat follows its written destination', () {
    final editor = fixture();
    editor.setMeasureRepeats(0, start: true, end: false);
    editor.setMeasureRepeats(2, start: false, end: true);
    final plan = PlaybackPlan(editor, 120, startMeasure: 1);
    expect(plan.notes.map((n) => (n.midi, n.startMs)), [
      (61, 0),
      (62, 2000),
      (60, 4000),
      (61, 6000),
      (62, 8000),
      (63, 10000),
    ]);
    expect(plan.frameAt(0)!.measure, 1);
    expect(plan.frameAt(4000)!.measure, 0);
    expect(plan.frameAt(4000)!.segments, hasLength(1));
  });

  test('a tied-in note stays silent until a repeat reaches its attack', () {
    final editor = ScoreEditor(blankScore);
    editor.append(voice: Voice.v1, staff: Staff.treble, duration: 2880);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 1920,
      pitch: const Pitch(diatonicStep: 28, midiNote: 60),
    );
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: const Pitch(diatonicStep: 29, midiNote: 62),
      measure: 2,
    );
    editor.setMeasureRepeats(0, start: true, end: false);
    editor.setMeasureRepeats(2, start: false, end: true);
    final plan = PlaybackPlan(editor, 120, startMeasure: 1);
    expect(plan.notes.map((n) => (n.midi, n.startMs, n.endMs)), [
      (62, 2000, 2500),
      (60, 5500, 6500),
      (62, 8000, 8500),
    ]);
    expect(plan.frameAt(0)!.segments, isEmpty);
    expect(plan.frameAt(5500)!.segments, hasLength(1));
    expect(plan.frameAt(6000)!.measure, 1);
    expect(plan.frameAt(6000)!.segments, hasLength(1));
  });

  test(
    'end repeat without start goes to beginning including empty bar tails',
    () {
      final editor = fixture();
      editor.setMeasureRepeats(1, start: false, end: true);
      final plan = PlaybackPlan(editor, 120);
      expect(plan.notes.map((n) => (n.midi, n.startMs)), [
        (60, 0),
        (61, 2000),
        (60, 4000),
        (61, 6000),
        (62, 8000),
        (63, 10000),
      ]);
    },
  );

  test('same-bar and consecutive repeats each repeat once', () {
    final editor = fixture();
    editor.setMeasureRepeats(0, start: true, end: true);
    editor.setMeasureRepeats(1, start: true, end: true);
    final plan = PlaybackPlan(editor, 120);
    expect(plan.notes.map((n) => n.midi), [60, 60, 61, 61, 62, 63]);
    expect(plan.durationMs, 10500);
  });

  test('meter and tempo changes are timed correctly on both passes', () {
    final editor = fixture();
    editor.setMeasureSignatures(1, time: const TimeSignature(3, 4));
    editor.setMeasureTempo(2, 60);
    editor.setMeasureRepeats(1, start: true, end: false);
    editor.setMeasureRepeats(2, start: false, end: true);
    final plan = PlaybackPlan(editor, 120);
    expect(plan.notes.map((n) => (n.midi, n.startMs, n.endMs)), [
      (60, 0, 500),
      (61, 2000, 2500),
      (62, 3500, 4500),
      (61, 6500, 7000),
      (62, 8000, 9000),
      (63, 11000, 12000),
    ]);
    for (final (time, measure) in [
      (0, 0),
      (2000, 1),
      (3500, 2),
      (6500, 1),
      (8000, 2),
      (11000, 3),
    ]) {
      final frame = plan.frameAt(time)!;
      expect(frame.measure, measure);
      expect(frame.segments.single.measure, measure);
    }
    expect(plan.frameAt(4500)!.segments, isEmpty);
  });

  test('repeat boundary ties and nested starts show explicit errors', () {
    final editor = ScoreEditor(blankScore);
    editor.append(voice: Voice.v1, staff: Staff.treble, duration: 2880);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 1920,
      pitch: const Pitch(diatonicStep: 28, midiNote: 60),
    );
    editor.setMeasureRepeats(0, start: false, end: true);
    expect(
      () => PlaybackPlan(editor, 120),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('tied note'),
        ),
      ),
    );
    final nested = fixture();
    nested.setMeasureRepeats(0, start: true, end: false);
    nested.setMeasureRepeats(1, start: true, end: true);
    expect(
      () => PlaybackPlan(nested, 120),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('Nested'),
        ),
      ),
    );
  });

  test('repeat marks undo, redo, and survive project round-trip', () {
    final editor = fixture();
    editor.setMeasureSignatures(1, time: const TimeSignature(3, 4), key: 1);
    editor.setMeasureTempo(1, 80);
    editor.setMeasureRepeats(0, start: true, end: false);
    editor.setMeasureRepeats(2, start: false, end: true);
    editor.undo();
    expect(editor.repeatEnds, isEmpty);
    editor.redo();
    final encoded = ProjectCodec.encode(
      Project(name: 'Repeat', tempo: 120, editor: editor),
    );
    expect((jsonDecode(encoded) as Map)['version'], 4);
    final restored = ProjectCodec.decode(encoded);
    expect(ProjectCodec.encode(restored), encoded);
    expect(restored.editor.repeatStarts, {0});
    expect(restored.editor.repeatEnds, {2});
    expect(restored.editor.timeChanges[1], const TimeSignature(3, 4));
    expect(restored.editor.tempoChanges[1], 80);
    final invalid = jsonDecode(encoded) as Map<String, dynamic>;
    invalid['repeatEnds'] = [4];
    expect(
      () => ProjectCodec.decode(jsonEncode(invalid)),
      throwsFormatException,
    );
  });

  testWidgets(
    'repeat marks draw on both staves and leave room for signatures',
    (tester) async {
      final editor = ScoreEditor(blankScore);
      editor.setMeasureSignatures(1, time: const TimeSignature(3, 4), key: 1);
      final without = editor.score;
      editor.setMeasureRepeats(1, start: true, end: true);
      final score = editor.score;
      expect(
        ScorePainter.signatureSpace(score, 1),
        ScorePainter.signatureSpace(without, 1) + 2,
      );
      final canvas = TestRecordingCanvas();
      ScorePainter(score: score, selectedEvent: null, selectedPitch: 0).paint(
        canvas,
        Size(ScorePainter.widthFor(score, 10), ScorePainter.heightFor(10)),
      );
      expect(
        canvas.invocations.where(
          (call) => call.invocation.memberName == #drawCircle,
        ),
        hasLength(8),
      );
    },
  );

  testWidgets('bar settings can add and remove repeat signs on a phone', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 320));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ClavieraApp());
    final canvas = find.byKey(const ValueKey('score-canvas'));
    Future<void> open() async {
      await tester.tapAt(tester.getTopLeft(canvas) + const Offset(410, 60));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Repeats'));
      await tester.pumpAndSettle();
    }

    await open();
    await tester.tap(find.text('Start repeat'));
    await tester.tap(find.text('End repeat'));
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    var bar = tester
        .widget<ScoreViewport>(find.byType(ScoreViewport))
        .score
        .measures[1];
    expect(bar.repeatStart, true);
    expect(bar.repeatEnd, true);
    await open();
    await tester.tap(find.text('Start repeat'));
    await tester.tap(find.text('End repeat'));
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    bar = tester
        .widget<ScoreViewport>(find.byType(ScoreViewport))
        .score
        .measures[1];
    expect(bar.repeatStart, false);
    expect(bar.repeatEnd, false);
  });

  testWidgets('bar repeat dialog sets and reopens the total plays', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ClavieraApp());
    final canvas = find.byKey(const ValueKey('score-canvas'));
    Future<void> open() async {
      await tester.tapAt(tester.getTopLeft(canvas) + const Offset(410, 60));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Repeats'));
      await tester.pumpAndSettle();
    }

    await open();
    await tester.tap(find.text('End repeat'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('2 times'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('4 times').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ScoreViewport>(find.byType(ScoreViewport))
          .score
          .measures[1]
          .repeatCount,
      4,
    );
    await open();
    expect(find.text('4 times'), findsOneWidget);
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ScoreViewport>(find.byType(ScoreViewport))
          .score
          .measures[1]
          .repeatCount,
      4,
    );
  });

  testWidgets('all bar settings choices are tappable on a short screen', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(900, 320));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ClavieraApp());
    final canvas = find.byKey(const ValueKey('score-canvas'));
    Future<void> open() async {
      await tester.tapAt(tester.getTopLeft(canvas) + const Offset(410, 60));
      await tester.pumpAndSettle();
    }

    await open();
    await tester.tap(find.text('Tempo'));
    await tester.pumpAndSettle();
    expect(find.text('Bar 2 tempo'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await open();
    await tester.tap(find.text('Key and time signature'));
    await tester.pumpAndSettle();
    expect(find.text('Bar 2 key and time'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await open();
    await tester.tap(find.text('Repeats'));
    await tester.pumpAndSettle();
    expect(find.text('Bar 2 repeats'), findsOneWidget);
  });
}
