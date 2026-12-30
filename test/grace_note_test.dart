import 'dart:convert';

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
import 'package:material_ui/material_ui.dart';
import 'package:xml/xml.dart';

import 'pro_access_test.dart' show FakeProPurchaseController;

const c4 = Pitch(diatonicStep: 28, midiNote: 60);
const cSharp4 = Pitch(
  diatonicStep: 28,
  midiNote: 61,
  accidental: Accidental.sharp,
);

void main() {
  test('grace persists, undoes and does not change app audio', () {
    final editor = ScoreEditor(blankScore);
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c4,
    );
    final before = MidiExport.encode(editor, 120);
    final notes = PlaybackPlan(
      editor,
      120,
    ).notes.map((n) => n.toMap()).toList();
    editor.setGracePitch(id, cSharp4);
    expect(MidiExport.encode(editor, 120), before);
    expect(PlaybackPlan(editor, 120).notes.map((n) => n.toMap()), notes);
    final encoded = ProjectCodec.encode(
      Project(name: 'Grace', tempo: 120, editor: editor),
    );
    expect(jsonDecode(encoded)['version'], 17);
    final reopened = ProjectCodec.decode(encoded).editor;
    expect(reopened.storedEventsFor(Voice.v1).first.gracePitch!.midiNote, 61);
    expect(ProjectCodec.encode(ProjectCodec.decode(encoded)), encoded);
    editor.undo();
    expect(editor.eventById(id)!.gracePitch, isNull);
    editor.redo();
    expect(editor.eventById(id)!.gracePitch!.midiNote, 61);
    editor.setGracePitch(id, null);
    expect(editor.eventById(id)!.pitches.single.midiNote, 60);
  });

  test('grace projects retain composer and pedal metadata', () {
    final editor = ScoreEditor(blankScore);
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c4,
    );
    editor.setScoreSettings(beats: 4, unit: 4, key: 0, composer: 'Composer');
    editor.startPedal(0);
    editor.endPedal(960);
    editor.setGracePitch(id, cSharp4);
    final project = Project(name: 'Combined', tempo: 120, editor: editor);
    final encoded = ProjectCodec.encode(project);
    final restored = ProjectCodec.decode(encoded).editor;
    expect(restored.composer, 'Composer');
    expect(restored.pedals.single.end, 960);
    expect(restored.storedEventsFor(Voice.v1).first.gracePitch!.midiNote, 61);
    expect(ProjectCodec.encode(ProjectCodec.decode(encoded)), encoded);
  });

  test('grace accidental is cancelled on the main note and MusicXML', () {
    final editor = ScoreEditor(blankScore);
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c4,
    );
    editor.setGracePitch(id, cSharp4);
    final event = editor.score.measures.first.events.single;
    expect(event.gracePitch!.accidental, Accidental.sharp);
    expect(event.pitches.single.accidental, Accidental.natural);
    final xml = XmlDocument.parse(
      utf8.decode(MusicXmlExport.encode(editor, 120, 'Grace')),
    );
    final notes = xml.findAllElements('note').toList();
    expect(notes[0].getElement('grace')!.getAttribute('slash'), 'yes');
    expect(notes[0].getElement('duration'), isNull);
    expect(notes[0].getElement('accidental')!.innerText, 'sharp');
    expect(notes[1].getElement('accidental')!.innerText, 'natural');
    expect(notes[1].getElement('duration')!.innerText, '960');
  });

  test('grace engraving does not change unrelated bars', () {
    final editor = ScoreEditor(blankScore);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: cSharp4,
      measure: 0,
    );
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c4,
      measure: 0,
    );
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c4,
      measure: 1,
    );
    final before = editor.score.measures.first.events
        .map((event) => event.pitches.map((pitch) => pitch.accidental).toList())
        .toList();
    editor.setGracePitch(id, cSharp4);
    final after = editor.score.measures.first.events
        .map((event) => event.pitches.map((pitch) => pitch.accidental).toList())
        .toList();
    expect(after, before);
  });

  test('grace accidentals do not silently change later notes', () {
    final editor = ScoreEditor(blankScore);
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: const Pitch(diatonicStep: 29, midiNote: 62),
    );
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c4,
    );
    editor.setGracePitch(id, cSharp4);
    final notes = editor.score.measures.first.events
        .where((e) => !e.isRest)
        .toList();
    expect(notes[1].pitches.single.midiNote, 60);
    expect(notes[1].pitches.single.accidental, Accidental.natural);
    expect(
      editor.eventsFor(Voice.v1).last.pitches.single.accidental,
      Accidental.none,
    );
  });

  test('simultaneous voices reserve separate grace-note positions', () {
    final editor = ScoreEditor(blankScore);
    for (final voice in [Voice.v1, Voice.v2]) {
      final id = editor.append(
        voice: voice,
        staff: Staff.treble,
        duration: 960,
        pitch: c4,
      );
      editor.setGracePitch(id, cSharp4);
    }
    final score = editor.score;
    final events = score.measures.first.events
        .where((event) => event.gracePitch != null)
        .toList();
    expect(events, hasLength(2));
    final a = ScorePainter.graceXFor(score, 0, events[0], 10);
    final b = ScorePainter.graceXFor(score, 0, events[1], 10);
    expect((a - b).abs(), greaterThanOrEqualTo(30));
    expect(a, greaterThan(ScorePainter.barX(score, 0, 10)));
    expect(b, greaterThan(ScorePainter.barX(score, 0, 10)));
  });

  test('invalid grace notes are rejected without changing the score', () {
    final editor = ScoreEditor(blankScore);
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c4,
    );
    expect(
      () => editor.setGracePitch(
        id,
        const Pitch(
          diatonicStep: 28,
          midiNote: 70,
          accidental: Accidental.sharp,
        ),
      ),
      throwsA(isA<EditException>()),
    );
    expect(editor.eventById(id)!.gracePitch, isNull);
    editor.setGracePitch(id, cSharp4);
    final encoded = ProjectCodec.encode(
      Project(name: 'Grace', tempo: 120, editor: editor),
    );
    final invalid = jsonDecode(encoded) as Map<String, dynamic>;
    (invalid['events'] as List).first['grace']['midi'] = 70;
    expect(
      () => ProjectCodec.decode(jsonEncode(invalid)),
      throwsFormatException,
    );
  });

  test('grace follows copy, transposition and the first segment of a tie', () {
    final editor = ScoreEditor(blankScore);
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c4,
    );
    editor.setGracePitch(id, cSharp4);
    final clip = editor.copyBars(0, 1, initialTempo: 120);
    editor.pasteBars(1, clip, initialTempo: 120);
    expect(
      editor.storedEventsFor(Voice.v1).where((e) => e.gracePitch != null),
      hasLength(2),
    );
    editor.transposeBar(1, 2);
    expect(
      editor
          .storedEventsFor(Voice.v1)
          .where((e) => e.start == 3840)
          .single
          .gracePitch!
          .midiNote,
      63,
    );
    editor.transposeScore(2);
    expect(editor.eventById(id)!.gracePitch!.midiNote, 63);

    final tied = ScoreEditor(blankScore);
    final tiedId = tied.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 4800,
      pitch: c4,
    );
    tied.setGracePitch(tiedId, c4);
    expect(
      tied.score.measures
          .expand((m) => m.events)
          .where((e) => e.gracePitch != null),
      hasLength(1),
    );
    final systems = PrintLayout.systems(tied.score);
    expect(
      systems
          .expand((s) => s.score.measures)
          .expand((m) => m.events)
          .where((e) => e.gracePitch != null),
      hasLength(1),
    );
  });

  testWidgets('a grace note has a slash and renders in PDF', (tester) async {
    final editor = ScoreEditor(blankScore);
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c4,
    );
    editor.setGracePitch(id, cSharp4);
    final score = editor.score;
    final canvas = TestRecordingCanvas();
    ScorePainter(score: score, selectedEvent: null, selectedPitch: 0).paint(
      canvas,
      Size(
        ScorePainter.widthFor(score, 10),
        ScorePainter.heightForScore(score, 10),
      ),
    );
    final lines = canvas.invocations
        .where((call) => call.invocation.memberName == #drawLine)
        .map((call) => call.invocation.positionalArguments)
        .toList();
    expect(
      lines.any((args) {
        final start = args[0] as Offset;
        final end = args[1] as Offset;
        return (end.dx - start.dx - 11.5).abs() < .001 &&
            (end.dy - start.dy + 9).abs() < .001;
      }),
      isTrue,
    );
    final pages = await tester.runAsync(
      () => PrintLayout.render(score, 'Grace'),
    );
    expect(pages!.single.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
  });

  testWidgets('adding a grace note requires Pro', (tester) async {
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
    final graceAction = find.byWidgetPredicate(
      (widget) =>
          widget is ActionChip &&
          widget.label is Text &&
          (widget.label as Text).textSpan!.toPlainText().contains(
            'Add grace note',
          ),
    );
    await tester.ensureVisible(graceAction);
    await tester.tap(graceAction);
    await tester.pumpAndSettle();
    expect(find.text('Claviera Pro'), findsOneWidget);
    final viewport = tester.widget<ScoreViewport>(find.byType(ScoreViewport));
    expect(viewport.selectedEvent!.gracePitch, isNull);
  });

  testWidgets('a tied continuation cannot add a grace to an earlier bar', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final purchases = FakeProPurchaseController()..unlocked = true;
    addTearDown(purchases.dispose);
    await tester.pumpWidget(
      MaterialApp(home: WorkspaceScreen(proPurchaseController: purchases)),
    );
    await tester.tap(find.byTooltip('whole note'));
    await tester.tap(find.byTooltip('Dot'));
    final canvas = find.byKey(const ValueKey('score-canvas'));
    await tester.tapAt(tester.getTopLeft(canvas) + const Offset(160, 115));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Write mode'));
    await tester.pumpAndSettle();
    final score = tester
        .widget<ScoreViewport>(find.byType(ScoreViewport))
        .score;
    final continuation = score.measures[1].events.firstWhere(
      (event) => !event.isRest && event.tieFromPrevious,
    );
    final x = ScorePainter.eventXFor(score, 1, continuation.startTick, 10);
    final y = ScorePainter.pitchY(
      continuation.pitches.single,
      continuation.staff,
      10,
    );
    await tester.tapAt(tester.getTopLeft(canvas) + Offset(x + 6, y));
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
    expect(find.text('Add grace note'), findsNothing);
  });

  testWidgets('grace note can be selected, changed and deleted', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final purchases = FakeProPurchaseController()..unlocked = true;
    addTearDown(purchases.dispose);
    await tester.pumpWidget(
      MaterialApp(home: WorkspaceScreen(proPurchaseController: purchases)),
    );
    final canvas = find.byKey(const ValueKey('score-canvas'));
    ScoreViewport viewport() =>
        tester.widget<ScoreViewport>(find.byType(ScoreViewport));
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
    await tester.ensureVisible(find.text('Add grace note'));
    await tester.tap(find.text('Add grace note'));
    await tester.pumpAndSettle();
    expect(viewport().selectedGrace, isTrue);
    var event = viewport().score.measures.first.events.firstWhere(
      (e) => !e.isRest,
    );
    final mainPitch = event.pitches.single.midiNote;
    await tester.tap(find.byTooltip('♯ accidental'));
    await tester.pumpAndSettle();
    event = viewport().score.measures.first.events.firstWhere((e) => !e.isRest);
    expect(event.gracePitch!.accidental, Accidental.sharp);
    expect(event.pitches.single.midiNote, mainPitch);
    await tester.tap(find.byTooltip('♭ accidental'));
    await tester.pumpAndSettle();
    event = viewport().score.measures.first.events.firstWhere((e) => !e.isRest);
    expect(event.gracePitch!.accidental, Accidental.flat);
    expect(event.pitches.single.midiNote, mainPitch);
    final initialStep = event.gracePitch!.diatonicStep;
    final x = ScorePainter.graceXFor(viewport().score, 0, event, 10);
    final y = ScorePainter.pitchY(event.gracePitch!, event.staff, 10);
    await tester.dragFrom(
      tester.getTopLeft(canvas) + Offset(x + 4, y),
      const Offset(0, -10),
    );
    await tester.pumpAndSettle();
    event = viewport().score.measures.first.events.firstWhere((e) => !e.isRest);
    expect(event.gracePitch!.diatonicStep, initialStep + 2);
    final mainX = ScorePainter.eventXFor(
      viewport().score,
      0,
      event.startTick,
      10,
    );
    final mainY = ScorePainter.pitchY(event.pitches.single, event.staff, 10);
    await tester.tapAt(tester.getTopLeft(canvas) + Offset(mainX + 6, mainY));
    await tester.pumpAndSettle();
    expect(viewport().selectedGrace, isFalse);
    event = viewport().score.measures.first.events.firstWhere((e) => !e.isRest);
    final graceX = ScorePainter.graceXFor(viewport().score, 0, event, 10);
    final graceY = ScorePainter.pitchY(event.gracePitch!, event.staff, 10);
    await tester.tapAt(tester.getTopLeft(canvas) + Offset(graceX + 4, graceY));
    await tester.pumpAndSettle();
    expect(viewport().selectedGrace, isTrue);
    await tester.scrollUntilVisible(
      find.byTooltip('Delete'),
      200,
      scrollable: find.descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(
      viewport().score.measures.first.events
          .firstWhere((e) => !e.isRest)
          .gracePitch,
      isNull,
    );
    expect(
      viewport().score.measures.first.events
          .firstWhere((e) => !e.isRest)
          .pitches
          .single
          .midiNote,
      mainPitch,
    );
  });
}
