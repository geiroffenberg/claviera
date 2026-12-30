import 'dart:convert';
import 'dart:ui' as ui;

import 'package:claviera/audio/midi_export.dart';
import 'package:claviera/audio/score_playback.dart';
import 'package:claviera/editor/score_editor.dart';
import 'package:claviera/models/blank_score.dart';
import 'package:claviera/models/score.dart';
import 'package:claviera/notation/musicxml_export.dart';
import 'package:claviera/notation/print_layout.dart';
import 'package:claviera/notation/score_painter.dart';
import 'package:claviera/notation/score_viewport.dart';
import 'package:claviera/storage/projects.dart';
import 'package:claviera/ui/workspace_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:xml/xml.dart';

import 'pro_access_test.dart' show FakeProPurchaseController;

void main() {
  test('pedals validate, persist and support undo without changing audio', () {
    final editor = ScoreEditor(blankScore);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: const Pitch(diatonicStep: 28, midiNote: 60),
    );
    final beforeNotes = PlaybackPlan(
      editor,
      120,
    ).notes.map((n) => n.toMap()).toList();
    final beforeMidi = MidiExport.encode(editor, 120);
    editor.startPedal(320);
    expect(() => editor.startPedal(640), throwsA(isA<EditException>()));
    expect(() => editor.endPedal(320), throwsA(isA<EditException>()));
    expect(
      PlaybackPlan(editor, 120).notes.map((n) => n.toMap()).toList(),
      beforeNotes,
    );
    expect(MidiExport.encode(editor, 120), beforeMidi);
    final encoded = ProjectCodec.encode(
      Project(name: 'Pedal', tempo: 120, editor: editor),
    );
    expect(jsonDecode(encoded)['version'], 15);
    final reopened = ProjectCodec.decode(encoded).editor;
    expect(reopened.pendingPedal!.start, 320);
    reopened.endPedal(1600);
    expect(MidiExport.encode(reopened, 120), beforeMidi);
    reopened.undo();
    expect(reopened.pendingPedal, isNotNull);
    reopened.redo();
    reopened.setSectionMarker(1, true);
    final combined = ProjectCodec.encode(
      Project(name: 'Combined', tempo: 120, editor: reopened),
    );
    final combinedEditor = ProjectCodec.decode(combined).editor;
    expect(combinedEditor.sectionMarkers, {1});
    expect(
      (combinedEditor.pedals.single.start, combinedEditor.pedals.single.end),
      (320, 1600),
    );
    reopened.startPedal(2000);
    expect(() => reopened.endPedal(2000), throwsA(isA<EditException>()));
    reopened.deletePedal(2000);
    expect(() => reopened.startPedal(500), throwsA(isA<EditException>()));
    reopened.startPedal(0);
    expect(() => reopened.endPedal(800), throwsA(isA<EditException>()));
    reopened.deletePedal(0);
    final invalid = jsonDecode(encoded) as Map<String, dynamic>;
    invalid['pedals'] = [
      {'start': 0, 'end': 1000},
      {'start': 999, 'end': 1200},
    ];
    expect(
      () => ProjectCodec.decode(jsonEncode(invalid)),
      throwsFormatException,
    );
    invalid['pedals'] = [
      {'start': 0},
      {'start': 1000},
    ];
    expect(
      () => ProjectCodec.decode(jsonEncode(invalid)),
      throwsFormatException,
    );
  });

  test('bar edits copy, shift, protect and remap pedal spans', () {
    final editor = ScoreEditor(blankScore);
    editor.startPedal(3840 + 320);
    editor.endPedal(3840 + 1280);
    final clip = editor.copyBars(1, 1, initialTempo: 120);
    editor.pasteBars(0, clip, initialTempo: 120);
    expect(editor.pedals.map((p) => p.start), unorderedEquals([320, 8000]));
    editor.undo();
    expect(editor.pedals.single.start, 4160);
    editor.insertBars(0, 1, initialTempo: 120);
    expect(editor.pedals.single.start, 8000);
    editor.undo();
    editor.setScoreSettings(beats: 3, unit: 4, key: 0);
    expect(
      (editor.pedals.single.start, editor.pedals.single.end),
      (3200, 4160),
    );
    editor.undo();
    editor.deletePedal(4160);
    editor.startPedal(2880);
    editor.endPedal(4000);
    expect(
      () => editor.insertBars(1, 1, initialTempo: 120),
      throwsA(isA<EditException>()),
    );
    expect(
      () => editor.setScoreSettings(beats: 3, unit: 4, key: 0),
      throwsA(isA<EditException>()),
    );
  });

  test('MusicXML and print retain pedal positions across systems', () {
    final editor = ScoreEditor(
      Score(
        title: 'Long',
        beatsPerMeasure: 4,
        beatUnit: 4,
        measures: List.generate(10, (_) => const Measure()),
      ),
    );
    editor.startPedal(320);
    editor.endPedal(5 * 3840);
    final xml = XmlDocument.parse(
      utf8.decode(MusicXmlExport.encode(editor, 120, 'Long')),
    );
    final measures = xml.findAllElements('measure').toList();
    final start = measures[0].findAllElements('pedal').single;
    final end = measures[5].findAllElements('pedal').single;
    expect(start.getAttribute('type'), 'start');
    expect(end.getAttribute('type'), 'stop');
    expect(start.getAttribute('line'), 'no');
    expect(end.getAttribute('line'), 'no');
    expect(start.parent!.parent!.getElement('offset')!.innerText, '320');
    expect(start.parent!.parent!.getElement('staff')!.innerText, '2');
    final systems = PrintLayout.systems(editor.score);
    expect(systems.length, greaterThan(1));
    expect(systems.first.score.pedals.single.start, 320);
    expect(systems[1].score.pedals.single.start, lessThan(0));
    expect(
      systems.first.height,
      greaterThan(ScorePainter.heightFor(PrintLayout.staffSpace)),
    );
    editor.startPedal(7 * 3840);
    final pendingXml = XmlDocument.parse(
      utf8.decode(MusicXmlExport.encode(editor, 120, 'Long')),
    );
    expect(
      pendingXml.findAllElements('pedal').map((p) => p.getAttribute('type')),
      ['start', 'stop', 'start'],
    );
    expect(PrintLayout.systems(editor.score), isNotEmpty);
  });

  testWidgets(
    'pedal symbols stay below the staff and have no connecting line',
    (tester) async {
      final font = FontLoader('Bravura')
        ..addFont(rootBundle.load('assets/fonts/Bravura.otf'));
      await font.load();
      final editor = ScoreEditor(blankScore);
      editor.append(
        voice: Voice.v3,
        staff: Staff.bass,
        duration: 960,
        pitch: const Pitch(diatonicStep: 0, midiNote: 12),
      );
      final withoutPedal = editor.score;
      editor.startPedal(0);
      editor.endPedal(960);
      final score = editor.score;
      const scale = 10.0;
      final height = ScorePainter.heightForScore(score, scale);
      Future<List<int>> pixels(Score rendered) async {
        final recorder = ui.PictureRecorder();
        ScorePainter(
          score: rendered,
          selectedEvent: null,
          selectedPitch: 0,
        ).paint(Canvas(recorder), Size(1400, height));
        final picture = recorder.endRecording();
        final image = await tester.runAsync(
          () => picture.toImage(1400, height.ceil()),
        );
        final data = await tester.runAsync(
          () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
        );
        final bytes = data!.buffer.asUint8List();
        image!.dispose();
        picture.dispose();
        return bytes;
      }

      final before = await pixels(withoutPedal);
      final after = await pixels(score);
      int changedPixels(int left, int right) {
        var changed = 0;
        for (var y = 245; y < 300; y++) {
          for (var x = left; x < right; x++) {
            final index = (y * 1400 + x) * 4;
            if (before[index + 3] != after[index + 3]) changed++;
          }
        }
        return changed;
      }

      expect(changedPixels(140, 190), greaterThan(0));
      expect(changedPixels(205, 245), greaterThan(0));
      expect(changedPixels(190, 205), 0);
      expect(ScorePainter.pedalBaseline(scale), 280);
    },
  );

  testWidgets('a late pedal start fits the right edge and prints', (
    tester,
  ) async {
    final font = FontLoader('Bravura')
      ..addFont(rootBundle.load('assets/fonts/Bravura.otf'));
    await font.load();
    final editor = ScoreEditor(blankScore);
    editor.startPedal(editor.measureStart(editor.measureCount) - 1);
    final score = editor.score;
    final width = ScorePainter.widthFor(score, 10).ceil();
    final height = ScorePainter.heightForScore(score, 10).ceil();
    final recorder = ui.PictureRecorder();
    ScorePainter(
      score: score,
      selectedEvent: null,
      selectedPitch: 0,
    ).paint(Canvas(recorder), Size(width.toDouble(), height.toDouble()));
    final picture = recorder.endRecording();
    final image = await tester.runAsync(
      () => picture.toImage(width + 80, height),
    );
    final data = await tester.runAsync(
      () => image!.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    final bytes = data!.buffer.asUint8List();
    var clippedPixels = 0;
    for (var y = 0; y < height; y++) {
      for (var x = width; x < width + 80; x++) {
        if (bytes[(y * (width + 80) + x) * 4 + 3] != 0) clippedPixels++;
      }
    }
    image!.dispose();
    picture.dispose();
    expect(clippedPixels, 0);
    final pages = await tester.runAsync(
      () => PrintLayout.render(score, 'Pedal'),
    );
    expect(pages!.single.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
  });

  testWidgets('Pro pedal controls report errors, finish and remove a span', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(568, 320));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final purchases = FakeProPurchaseController()..unlocked = true;
    addTearDown(purchases.dispose);
    await tester.pumpWidget(
      MaterialApp(home: WorkspaceScreen(proPurchaseController: purchases)),
    );
    final canvas = find.byKey(const ValueKey('score-canvas'));
    await tester.tapAt(tester.getTopLeft(canvas) + const Offset(160, 115));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Articulations'),
      200,
      scrollable: find.descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byTooltip('Articulations'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Pedal end'));
    await tester.tap(find.text('Pedal end'));
    await tester.pumpAndSettle();
    expect(find.text('Start a pedal marking first.'), findsOneWidget);
    await tester.ensureVisible(find.text('Pedal start'));
    await tester.tap(find.text('Pedal start'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ScoreViewport>(find.byType(ScoreViewport))
          .score
          .pedals
          .single
          .end,
      isNull,
    );
    await tester.ensureVisible(find.text('Remove pedal start'));
    await tester.tap(find.text('Remove pedal start'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ScoreViewport>(find.byType(ScoreViewport)).score.pedals,
      isEmpty,
    );
    await tester.ensureVisible(find.text('Pedal start'));
    await tester.tap(find.text('Pedal start'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getTopLeft(canvas) + const Offset(160, 115));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Articulations'));
    await tester.tap(find.byTooltip('Articulations'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Pedal end'));
    await tester.tap(find.text('Pedal end'));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<ScoreViewport>(find.byType(ScoreViewport))
          .score
          .pedals
          .single
          .end,
      960,
    );
    await tester.ensureVisible(find.text('Remove pedal end'));
    await tester.tap(find.text('Remove pedal end'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ScoreViewport>(find.byType(ScoreViewport)).score.pedals,
      isEmpty,
    );
  });

  testWidgets('a pedal can be removed by tapping its marking', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final purchases = FakeProPurchaseController()..unlocked = true;
    addTearDown(purchases.dispose);
    await tester.pumpWidget(
      MaterialApp(home: WorkspaceScreen(proPurchaseController: purchases)),
    );
    final canvas = find.byKey(const ValueKey('score-canvas'));
    await tester.tapAt(tester.getTopLeft(canvas) + const Offset(160, 115));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Articulations'),
      200,
      scrollable: find.descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byTooltip('Articulations'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Pedal start'));
    await tester.tap(find.text('Pedal start'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    final score = tester
        .widget<ScoreViewport>(find.byType(ScoreViewport))
        .score;
    final bounds = ScorePainter.pedalBounds(score, score.pedals.single, 10);
    await tester.tapAt(tester.getTopLeft(canvas) + bounds.center);
    await tester.pumpAndSettle();
    expect(find.text('Delete this pedal marking?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ScoreViewport>(find.byType(ScoreViewport)).score.pedals,
      isEmpty,
    );
    await tester.ensureVisible(find.byTooltip('Articulations'));
    await tester.tap(find.byTooltip('Articulations'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Pedal start'));
    await tester.tap(find.text('Pedal start'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getTopLeft(canvas) + const Offset(160, 115));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byTooltip('Articulations'));
    await tester.tap(find.byTooltip('Articulations'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Pedal end'));
    await tester.tap(find.text('Pedal end'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    final completed = tester
        .widget<ScoreViewport>(find.byType(ScoreViewport))
        .score;
    final endBounds = ScorePainter.pedalBounds(
      completed,
      completed.pedals.single,
      10,
      end: true,
    );
    await tester.tapAt(tester.getTopLeft(canvas) + endBounds.center);
    await tester.pumpAndSettle();
    expect(find.text('Delete this pedal marking?'), findsOneWidget);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ScoreViewport>(find.byType(ScoreViewport)).score.pedals,
      isEmpty,
    );
  });

  testWidgets('notes remain selectable when a pedal symbol overlaps them', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 1000));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final purchases = FakeProPurchaseController()..unlocked = true;
    addTearDown(purchases.dispose);
    await tester.pumpWidget(
      MaterialApp(home: WorkspaceScreen(proPurchaseController: purchases)),
    );
    final canvas = find.byKey(const ValueKey('score-canvas'));
    await tester.tapAt(tester.getTopLeft(canvas) + const Offset(160, 275));
    await tester.pumpAndSettle();
    expect(
      tester.widget<ScoreViewport>(find.byType(ScoreViewport)).selectedEvent,
      isNotNull,
    );
    await tester.scrollUntilVisible(
      find.byTooltip('Articulations'),
      200,
      scrollable: find.descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byTooltip('Articulations'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Pedal start'));
    await tester.tap(find.text('Pedal start'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();
    final note = tester
        .widget<ScoreViewport>(find.byType(ScoreViewport))
        .selectedEvent!;
    await tester.tap(find.byTooltip('Write mode'));
    await tester.pumpAndSettle();
    await tester.tapAt(tester.getTopLeft(canvas) + const Offset(160, 275));
    await tester.pumpAndSettle();
    expect(find.text('Delete this pedal marking?'), findsNothing);
    expect(
      tester
          .widget<ScoreViewport>(find.byType(ScoreViewport))
          .selectedEvent
          ?.eventId,
      note.eventId,
    );
  });

  testWidgets('pedal controls respect Pro access', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final purchases = FakeProPurchaseController();
    addTearDown(purchases.dispose);
    await tester.pumpWidget(
      MaterialApp(home: WorkspaceScreen(proPurchaseController: purchases)),
    );
    final canvas = find.byKey(const ValueKey('score-canvas'));
    await tester.tapAt(tester.getTopLeft(canvas) + const Offset(160, 115));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.byTooltip('Articulations'),
      200,
      scrollable: find.descendant(
        of: find.byType(ListView).first,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byTooltip('Articulations'));
    await tester.pumpAndSettle();
    final start = find.byWidgetPredicate(
      (widget) =>
          widget is ActionChip &&
          widget.label is Text &&
          (widget.label as Text).textSpan!.toPlainText().contains(
            'Pedal start',
          ),
    );
    await tester.ensureVisible(start);
    await tester.tap(start);
    await tester.pumpAndSettle();
    expect(find.text('Claviera Pro'), findsOneWidget);
    expect(
      tester.widget<ScoreViewport>(find.byType(ScoreViewport)).score.pedals,
      isEmpty,
    );
  });
}
