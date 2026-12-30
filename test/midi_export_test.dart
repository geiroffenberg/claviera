import 'package:claviera/audio/midi_export.dart';
import 'package:claviera/audio/score_playback.dart';
import 'package:claviera/editor/score_editor.dart';
import 'package:claviera/main.dart';
import 'package:claviera/models/blank_score.dart';
import 'package:claviera/models/score.dart';
import 'package:claviera/storage/projects.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

typedef MidiMessage = ({int tick, int status, List<int> data});

List<MidiMessage> parseMidi(Uint8List bytes) {
  expect(bytes.sublist(0, 4), 'MThd'.codeUnits);
  final header = ByteData.sublistView(bytes);
  expect(header.getUint32(4), 6);
  expect(header.getUint16(8), 0);
  expect(header.getUint16(10), 1);
  expect(header.getUint16(12), 960);
  expect(bytes.sublist(14, 18), 'MTrk'.codeUnits);
  expect(header.getUint32(18), bytes.length - 22);
  var index = 22;
  var tick = 0;
  int variable() {
    var value = 0;
    for (var count = 0; count < 4; count++) {
      final byte = bytes[index++];
      value = (value << 7) | (byte & 127);
      if (byte & 128 == 0) return value;
    }
    throw const FormatException('Invalid variable-length quantity');
  }

  final result = <MidiMessage>[];
  while (index < bytes.length) {
    tick += variable();
    final status = bytes[index++];
    if (status == 0xff) {
      final type = bytes[index++];
      final length = variable();
      final data = bytes.sublist(index, index + length);
      index += length;
      result.add((tick: tick, status: 0xff00 | type, data: data));
    } else {
      final length = status & 0xf0 == 0xc0 ? 1 : 2;
      final data = bytes.sublist(index, index + length);
      index += length;
      result.add((tick: tick, status: status, data: data));
    }
  }
  expect(result.last.status, 0xff2f);
  return result;
}

void main() {
  test(
    'MIDI exports grace notes before the beat and adds an initial lead-in',
    () {
      final editor = ScoreEditor(blankScore);
      const c = Pitch(diatonicStep: 28, midiNote: 60);
      const d = Pitch(diatonicStep: 29, midiNote: 62);
      final first = editor.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: c,
      );
      editor.setGracePitch(first, d);
      final second = editor.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: c,
      );
      editor.setGracePitch(second, d);
      final messages = parseMidi(MidiExport.encode(editor, 120));
      expect(
        messages
            .where((m) => m.status & 0xf0 == 0x90)
            .map((m) => (m.tick, m.data[0])),
        [(0, 62), (115, 60), (960, 62), (1075, 60)],
      );
      expect(
        messages
            .where((m) => m.status & 0xf0 == 0x80 && m.data[0] == 62)
            .map((m) => m.tick),
        [115, 1075],
      );
      expect(messages.last.tick, 2035);
    },
  );

  test('MIDI grace duration uses the tempo before a tempo-change boundary', () {
    final editor = ScoreEditor(blankScore);
    const c = Pitch(diatonicStep: 28, midiNote: 60);
    const d = Pitch(diatonicStep: 29, midiNote: 62);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 3840,
      pitch: c,
    );
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
    );
    editor.setGracePitch(id, d);
    editor.setMeasureTempo(1, 60);
    final messages = parseMidi(MidiExport.encode(editor, 120));
    expect(
      messages
          .where((m) => m.status & 0xf0 == 0x90)
          .map((m) => (m.tick, m.data[0])),
      [(0, 60), (3725, 62), (3840, 60)],
    );
    expect(messages.where((m) => m.status == 0xff51).map((m) => m.tick), [
      0,
      3840,
    ]);
  });

  test('MIDI grace timing crosses a tempo change and repeats', () {
    final editor = ScoreEditor(blankScore);
    const c = Pitch(diatonicStep: 28, midiNote: 60);
    const d = Pitch(diatonicStep: 29, midiNote: 62);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 3840,
      pitch: c,
    );
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 120,
      pitch: c,
    );
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
    );
    editor.setGracePitch(id, d);
    editor.setMeasureTempo(1, 240);
    editor.setMeasureRepeats(1, start: false, end: true);
    final messages = parseMidi(MidiExport.encode(editor, 120));
    final starts = messages.where((m) => m.status & 0xf0 == 0x90).toList();
    expect(starts.where((m) => m.data[0] == 62).map((m) => m.tick), [
      3785,
      11465,
    ]);
    expect(
      messages
          .where((m) => m.status & 0xf0 == 0x80 && m.data[0] == 62)
          .map((m) => m.tick),
      [3960, 11640],
    );
  });

  test(
    'MIDI keeps overlapping grace and preceding notes of the same pitch',
    () {
      final editor = ScoreEditor(blankScore);
      const c = Pitch(diatonicStep: 28, midiNote: 60);
      editor.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: c,
      );
      final id = editor.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: c,
      );
      editor.setGracePitch(id, c);
      final messages = parseMidi(MidiExport.encode(editor, 120));
      final attacks = messages.where((m) => m.status & 0xf0 == 0x90).toList();
      expect(attacks.map((m) => m.tick), [0, 845, 960]);
      expect(attacks[0].status, isNot(attacks[1].status));
      final atBeat = messages
          .where(
            (m) =>
                m.tick == 960 &&
                (m.status & 0xf0 == 0x80 || m.status & 0xf0 == 0x90),
          )
          .toList();
      expect(atBeat.map((m) => m.status & 0xf0), [0x80, 0x80, 0x90]);
    },
  );

  test('MIDI adds a partial lead-in for an early grace note', () {
    final editor = ScoreEditor(blankScore);
    const c = Pitch(diatonicStep: 28, midiNote: 60);
    const d = Pitch(diatonicStep: 29, midiNote: 62);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 120,
      pitch: c,
    );
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
    );
    editor.setGracePitch(id, d);
    final messages = parseMidi(MidiExport.encode(editor, 240));
    final attacks = messages.where((m) => m.status & 0xf0 == 0x90).toList();
    expect(attacks.map((m) => (m.tick, m.data[0])), [
      (0, 62),
      (110, 60),
      (230, 60),
    ]);
  });

  test('MIDI preserves the lead-in when a grace note repeats', () {
    final editor = ScoreEditor(blankScore);
    const c = Pitch(diatonicStep: 28, midiNote: 60);
    const d = Pitch(diatonicStep: 29, midiNote: 62);
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 3840,
      pitch: c,
    );
    editor.setGracePitch(id, d);
    editor.setMeasureRepeats(0, start: false, end: true);
    final messages = parseMidi(MidiExport.encode(editor, 120));
    expect(
      messages
          .where((m) => m.status & 0xf0 == 0x90)
          .map((m) => (m.tick, m.data[0])),
      [(0, 62), (115, 60), (3840, 62), (3955, 60)],
    );
    expect(messages.where((m) => m.status == 0xff51).map((m) => m.tick), [
      0,
      3955,
    ]);
  });

  test('playback and MIDI follow carried accidentals, including ornaments', () {
    final editor = ScoreEditor(blankScore);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: const Pitch(
        diatonicStep: 29,
        midiNote: 63,
        accidental: Accidental.sharp,
      ),
    );
    final trill = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: const Pitch(diatonicStep: 28, midiNote: 60),
    );
    editor.setArticulations(trill, {Articulation.trill});
    final following = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: const Pitch(diatonicStep: 29, midiNote: 62),
    );
    expect(editor.eventById(following)!.pitches.single.midiNote, 63);
    final playback = PlaybackPlan(editor, 120).notes;
    expect(
      playback
          .where((n) => n.startMs >= 500 && n.startMs < 1000)
          .map((n) => n.midi)
          .toSet(),
      {60, 63},
    );
    final notes = parseMidi(
      MidiExport.encode(editor, 120),
    ).where((m) => m.status & 0xf0 == 0x90).toList();
    expect(
      notes
          .where((m) => m.tick >= 960 && m.tick < 1920)
          .map((m) => m.data[0])
          .toSet(),
      {60, 63},
    );
    expect(notes.last.data[0], 63);
  });

  test('MIDI ornaments every pitch of an arpeggiated chord', () {
    final editor = ScoreEditor(blankScore);
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: const Pitch(diatonicStep: 28, midiNote: 60),
    );
    editor.addPitch(id, const Pitch(diatonicStep: 30, midiNote: 64));
    editor.setArticulations(id, {Articulation.lowerMordent});
    editor.setArpeggio(0, ArpeggioDirection.up);
    final messages = parseMidi(MidiExport.encode(editor, 120));
    expect(
      messages
          .where((message) => message.status & 0xf0 == 0x90)
          .map((message) => (message.tick, message.data[0])),
      [(0, 60), (60, 64), (120, 59), (180, 62), (240, 60), (300, 64)],
    );
  });

  test('MIDI encodes turn pitches and preserves the following attack', () {
    final editor = ScoreEditor(blankScore);
    const c = Pitch(diatonicStep: 28, midiNote: 60);
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
    );
    editor.setArticulations(id, {Articulation.turn});
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
    );
    final messages = parseMidi(MidiExport.encode(editor, 120));
    expect(
      messages
          .where((message) => message.status & 0xf0 == 0x90)
          .map((message) => (message.tick, message.data[0])),
      [(0, 62), (120, 60), (240, 59), (360, 60), (960, 60)],
    );
    expect(
      messages
          .where((message) => message.status & 0xf0 == 0x80)
          .map((message) => message.tick),
      [120, 240, 360, 960, 1920],
    );
  });

  test('MIDI arpeggiates simultaneous pitches across voices in order', () {
    final editor = ScoreEditor(blankScore);
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: const Pitch(diatonicStep: 28, midiNote: 60),
    );
    editor.addPitch(id, const Pitch(diatonicStep: 30, midiNote: 64));
    editor.append(
      voice: Voice.v2,
      staff: Staff.bass,
      duration: 960,
      pitch: const Pitch(diatonicStep: 21, midiNote: 48),
    );
    editor.setArpeggio(0, ArpeggioDirection.down);
    final messages = parseMidi(MidiExport.encode(editor, 120));
    expect(
      messages
          .where((m) => m.status & 0xf0 == 0x90)
          .map((m) => (m.tick, m.data[0])),
      [(0, 64), (60, 60), (120, 48)],
    );
    expect(messages.where((m) => m.status & 0xf0 == 0x80).map((m) => m.tick), [
      960,
      960,
      960,
    ]);
  });

  test('MIDI repeats fermata holds and moves later tempo changes', () {
    final editor = ScoreEditor(blankScore);
    const c = Pitch(diatonicStep: 28, midiNote: 60);
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 3840,
      pitch: c,
    );
    editor.setArticulations(id, {Articulation.fermata});
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
    );
    editor.setMeasureRepeats(0, start: false, end: true);
    editor.setMeasureTempo(1, 60);
    final messages = parseMidi(MidiExport.encode(editor, 120));
    expect(messages.where((m) => m.status & 0xf0 == 0x90).map((m) => m.tick), [
      0,
      5760,
      11520,
    ]);
    expect(messages.where((m) => m.status & 0xf0 == 0x80).map((m) => m.tick), [
      5760,
      11520,
      12480,
    ]);
    expect(messages.where((m) => m.status == 0xff51).map((m) => m.tick), [
      0,
      5760,
      11520,
    ]);
  });

  test('MIDI retains double-dotted note durations', () {
    final editor = ScoreEditor(blankScore);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: NoteValue.eighth.duration(dots: 2),
      pitch: const Pitch(diatonicStep: 28, midiNote: 60),
    );
    final messages = parseMidi(MidiExport.encode(editor, 120));
    expect(
      messages.where((message) => message.status & 0xf0 == 0x80).single.tick,
      840,
    );
  });

  test(
    'MIDI applies articulations to every pitch without shifting later notes',
    () {
      final editor = ScoreEditor(blankScore);
      const c = Pitch(diatonicStep: 28, midiNote: 60);
      final id = editor.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: c,
      );
      editor.addPitch(id, const Pitch(diatonicStep: 30, midiNote: 64));
      editor.setArticulations(id, {Articulation.staccato, Articulation.accent});
      editor.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: c,
      );
      final messages = parseMidi(MidiExport.encode(editor, 120));
      final ons = messages.where((m) => m.status & 0xf0 == 0x90).toList();
      final offs = messages.where((m) => m.status & 0xf0 == 0x80).toList();
      expect(ons.map((m) => (m.tick, m.data[1])), [
        (0, 96),
        (0, 96),
        (960, 80),
      ]);
      expect(offs.map((m) => m.tick), [480, 480, 1920]);
    },
  );

  test('tied adjacent notes export as one sustained MIDI note', () {
    final editor = ScoreEditor(blankScore);
    const c = Pitch(diatonicStep: 28, midiNote: 60);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
    );
    final next = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
    );
    editor.toggleTieToPrevious(next);

    final messages = parseMidi(MidiExport.encode(editor, 120));
    final ons = messages.where((m) => m.status & 0xf0 == 0x90).toList();
    final offs = messages.where((m) => m.status & 0xf0 == 0x80).toList();
    expect(ons.map((m) => (m.tick, m.data[0])), [(0, 60)]);
    expect(offs.map((m) => (m.tick, m.data[0])), [(1920, 60)]);
  });

  test('encodes voices, chords, gaps, ties and overlapping same pitches', () {
    final editor = ScoreEditor(
      Score(
        title: 'MIDI',
        beatsPerMeasure: 4,
        beatUnit: 4,
        measures: [
          Measure(
            events: [
              const NotationEvent(
                startTick: 0,
                durationTicks: 4800,
                voice: Voice.v1,
                staff: Staff.treble,
                pitches: [
                  Pitch(diatonicStep: 28, midiNote: 60),
                  Pitch(diatonicStep: 30, midiNote: 64),
                ],
              ),
              const NotationEvent(
                startTick: 960,
                durationTicks: 960,
                voice: Voice.v2,
                staff: Staff.bass,
                pitches: [
                  Pitch(diatonicStep: 28, midiNote: 60),
                  Pitch(diatonicStep: 28, midiNote: 60),
                ],
              ),
              const NotationEvent(
                startTick: 1920,
                durationTicks: 960,
                voice: Voice.v3,
                staff: Staff.treble,
                pitches: [Pitch(diatonicStep: 0, midiNote: 0)],
              ),
              const NotationEvent(
                startTick: 2880,
                durationTicks: 960,
                voice: Voice.v4,
                staff: Staff.bass,
                pitches: [Pitch(diatonicStep: 67, midiNote: 127)],
              ),
            ],
          ),
          const Measure(),
        ],
      ),
    );
    final messages = parseMidi(MidiExport.encode(editor, 120));
    final ons = messages.where((m) => m.status & 0xf0 == 0x90).toList();
    expect(ons.map((m) => (m.tick, m.data[0])), [
      (0, 60),
      (0, 64),
      (960, 60),
      (960, 60),
      (1920, 0),
      (2880, 127),
    ]);
    final overlapping = ons.where((m) => m.data[0] == 60).toList();
    expect(overlapping.map((m) => m.status & 15).toSet(), hasLength(3));
    expect(
      messages
          .where((m) => m.status & 0xf0 == 0x80 && m.data[0] == 64)
          .single
          .tick,
      4800,
    );
    expect(messages.last.tick, 4800);
    expect(() => PlaybackPlan(editor, 120), throwsStateError);
  });

  test('expands repeats and restores tempo, meter and key at jumps', () {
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
    editor.setMeasureSignatures(1, time: const TimeSignature(3, 4), key: -2);
    editor.setMeasureSignatures(2, time: const TimeSignature(4, 4), key: 3);
    editor.setMeasureTempo(1, 100);
    editor.setMeasureTempo(2, 60);
    editor.setMeasureRepeats(1, start: true, end: false);
    editor.setMeasureRepeats(2, start: false, end: true);
    final events = parseMidi(MidiExport.encode(editor, 120));
    final notes = events.where((e) => e.status & 0xf0 == 0x90);
    expect(notes.map((e) => (e.tick, e.data[0])), [
      (0, 60),
      (3840, 62),
      (6720, 64),
      (10560, 62),
      (13440, 64),
      (17280, 66),
    ]);
    expect(
      events.where((e) => e.tick == 10560 && e.status == 0xff51).single.data,
      [0x09, 0x27, 0xc0],
    );
    expect(
      events.where((e) => e.tick == 10560 && e.status == 0xff58).single.data,
      [3, 2, 24, 8],
    );
    expect(
      events.where((e) => e.tick == 10560 && e.status == 0xff59).single.data,
      [254, 0],
    );
    expect(events.last.tick, 18240);
  });

  test('note-offs precede same-tick note-ons; repeat tail remains silent', () {
    final editor = ScoreEditor(blankScore);
    for (var i = 0; i < 2; i++) {
      editor.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: const Pitch(diatonicStep: 28, midiNote: 60),
        measure: 0,
      );
    }
    editor.setMeasureRepeats(0, start: false, end: true);
    final messages = parseMidi(MidiExport.encode(editor, 120));
    final atBoundary = messages
        .where((m) => m.tick == 960 && m.status < 0xff)
        .toList();
    expect(atBoundary.map((m) => m.status & 0xf0), [0x80, 0x90]);
    expect(messages.last.tick, 7680);
  });

  test('unsupported repeat boundary ties fail explicitly', () {
    final editor = ScoreEditor(blankScore);
    editor.append(voice: Voice.v1, staff: Staff.treble, duration: 2880);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 1920,
      pitch: const Pitch(diatonicStep: 28, midiNote: 60),
    );
    editor.setMeasureRepeats(0, start: false, end: true);
    expect(() => MidiExport.encode(editor, 120), throwsStateError);
  });

  test('empty score is valid and export does not modify a project', () {
    final editor = ScoreEditor(blankScore);
    final project = Project(name: 'Test', tempo: 120, editor: editor);
    final before = ProjectCodec.encode(project);
    final messages = parseMidi(MidiExport.encode(editor, 120));
    expect(messages.last.tick, 0);
    expect(messages.where((e) => e.status == 0xff51).single.data, [
      0x07,
      0xa1,
      0x20,
    ]);
    expect(ProjectCodec.encode(project), before);
  });

  test('end repeat without a start returns to the beginning', () {
    final editor = ScoreEditor(blankScore);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: const Pitch(diatonicStep: 28, midiNote: 60),
      measure: 0,
    );
    editor.setMeasureRepeats(1, start: false, end: true);
    final messages = parseMidi(MidiExport.encode(editor, 120));
    expect(messages.where((m) => m.status & 0xf0 == 0x90).map((m) => m.tick), [
      0,
      7680,
    ]);
    expect(messages.last.tick, 15360);
  });

  test('nested repeats fail explicitly', () {
    final editor = ScoreEditor(blankScore);
    editor.setMeasureRepeats(0, start: true, end: false);
    editor.setMeasureRepeats(1, start: true, end: true);
    expect(() => MidiExport.encode(editor, 120), throwsStateError);
  });

  testWidgets('MIDI menu saves, cancels and reports save errors', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const channel = MethodChannel('claviera/midi');
    final calls = <MethodCall>[];
    var outcome = 0;
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (outcome == 2) {
        throw PlatformException(code: 'save_failed', message: 'Disk full');
      }
      return outcome == 0;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const ClavieraApp());
    Future<void> export() async {
      await tester.scrollUntilVisible(
        find.byTooltip('Menu'),
        250,
        scrollable: find.descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.byTooltip('Menu'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Export MIDI'),
        200,
        scrollable: find.descendant(
          of: find.byType(ListView).last,
          matching: find.byType(Scrollable),
        ),
      );
      await tester.tap(find.text('Export MIDI'));
      await tester.pumpAndSettle();
    }

    await export();
    expect(calls.single.arguments['name'], 'Untitled score.mid');
    parseMidi(calls.single.arguments['bytes'] as Uint8List);
    expect(find.text('MIDI saved.'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
    outcome = 1;
    await export();
    expect(find.text('MIDI saved.'), findsNothing);
    outcome = 2;
    await export();
    expect(find.textContaining('Disk full'), findsOneWidget);
  });
}
