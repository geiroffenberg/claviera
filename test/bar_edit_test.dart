import 'package:claviera/audio/score_playback.dart';
import 'package:claviera/editor/score_editor.dart';
import 'package:claviera/models/blank_score.dart';
import 'package:claviera/models/score.dart';
import 'package:claviera/storage/projects.dart';
import 'package:flutter_test/flutter_test.dart';

const c = Pitch(diatonicStep: 28, midiNote: 60);
const d = Pitch(diatonicStep: 29, midiNote: 62);

void main() {
  test('bars are added manually and can be undone', () {
    final editor = ScoreEditor(blankScore);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 3840,
      pitch: c,
      measure: 3,
    );
    expect(editor.measureCount, 4);
    expect(
      () => editor.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: d,
        measure: 3,
      ),
      throwsA(isA<EditException>()),
    );
    editor.insertBars(4, 2, initialTempo: 120);
    expect(editor.measureCount, 6);
    editor.undo();
    expect(editor.measureCount, 4);
    editor.redo();
    expect(editor.measureCount, 6);
  });

  test('copy and insert preserve bar contents and surrounding settings', () {
    final editor = ScoreEditor(blankScore);
    editor.setMeasureSignatures(1, time: const TimeSignature(3, 4), key: -1);
    editor.setMeasureSignatures(2, time: const TimeSignature(4, 4), key: 1);
    editor.setMeasureTempo(1, 90);
    editor.setMeasureRepeats(1, start: true, end: true);
    final first = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
      measure: 1,
    );
    editor.addPitch(first, d);
    editor.setArpeggio(editor.measureStart(1), ArpeggioDirection.up);
    editor.setDynamic(editor.measureStart(1), DynamicMark.p);
    editor.startHairpin(editor.measureStart(1), HairpinKind.crescendo);
    editor.endHairpin(editor.measureStart(1) + 960);
    final original = editor.append(
      voice: Voice.v2,
      staff: Staff.bass,
      duration: 960,
      pitch: c,
      measure: 2,
    );
    final clip = editor.copyBars(1, 1, initialTempo: 120);
    editor.pasteBars(0, clip, initialTempo: 120);
    expect(editor.measureCount, 5);
    expect(editor.timeAt(0), const TimeSignature(3, 4));
    expect(editor.keyAt(0), -1);
    expect(editor.timeAt(1), const TimeSignature(4, 4));
    expect(editor.keyAt(1), 0);
    expect(editor.timeAt(3), const TimeSignature(4, 4));
    expect(editor.keyAt(3), 1);
    expect(editor.repeatStarts, containsAll([0, 2]));
    expect(editor.repeatEnds, containsAll([0, 2]));
    expect(
      editor.dynamicChanges.keys,
      containsAll([0, editor.measureStart(2)]),
    );
    expect(
      editor.hairpins.map((h) => h.start),
      unorderedEquals([0, editor.measureStart(2)]),
    );
    expect(editor.arpeggios.keys, containsAll([0, editor.measureStart(2)]));
    expect(editor.eventById(original)!.start, editor.measureStart(3));
    final encoded = ProjectCodec.encode(
      Project(name: 'Bars', tempo: 120, editor: editor),
    );
    expect(ProjectCodec.encode(ProjectCodec.decode(encoded)), encoded);
    expect(PlaybackPlan(editor, 120).notes, isNotEmpty);
    editor.undo();
    expect(editor.measureCount, 4);
    expect(editor.eventById(original)!.start, editor.measureStart(2));
    editor.redo();
    expect(editor.measureCount, 5);
  });

  test('delete and paste keep copied bars independent and undoable', () {
    final editor = ScoreEditor(blankScore);
    final first = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
      measure: 1,
    );
    editor.append(
      voice: Voice.v2,
      staff: Staff.bass,
      duration: 960,
      pitch: d,
      measure: 2,
    );
    final clip = editor.copyBars(1, 2, initialTempo: 120);
    editor.deleteBars(1, 2, initialTempo: 120);
    expect(editor.measureCount, 2);
    expect(editor.eventById(first), isNull);
    editor.pasteBars(1, clip, initialTempo: 120);
    expect(editor.measureCount, 4);
    expect(editor.score.measures[1].events.single.pitches.single.midiNote, 60);
    expect(editor.score.measures[2].events.single.pitches.single.midiNote, 62);
    editor.undo();
    expect(editor.measureCount, 2);
    editor.undo();
    expect(editor.eventById(first), isNotNull);
    expect(
      () => editor.deleteBars(0, 4, initialTempo: 120),
      throwsA(isA<EditException>()),
    );
  });

  test(
    'deleting the first bar preserves the following key, meter and tempo',
    () {
      final editor = ScoreEditor(blankScore);
      editor.setMeasureSignatures(1, time: const TimeSignature(3, 4), key: -2);
      editor.setMeasureTempo(1, 80);
      editor.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: c,
        measure: 1,
      );
      editor.deleteBars(0, 1, initialTempo: 120);
      expect(editor.score.beatsPerMeasure, 3);
      expect(editor.score.keySignature, -2);
      expect(editor.tempoChanges[0], 80);
      final encoded = ProjectCodec.encode(
        Project(name: 'First bar', tempo: 120, editor: editor),
      );
      expect(ProjectCodec.encode(ProjectCodec.decode(encoded)), encoded);
      editor.undo();
      expect(editor.score.beatsPerMeasure, 4);
      expect(editor.score.keySignature, 0);
      expect(editor.tempoChanges[1], 80);
    },
  );

  test('operations reject boundaries crossing ties or hairpins', () {
    final editor = ScoreEditor(blankScore);
    editor.append(voice: Voice.v1, staff: Staff.treble, duration: 2880);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 1920,
      pitch: c,
    );
    expect(
      () => editor.copyBars(0, 1, initialTempo: 120),
      throwsA(isA<EditException>()),
    );
    expect(
      () => editor.insertBars(1, 1, initialTempo: 120),
      throwsA(isA<EditException>()),
    );
    expect(editor.measureCount, 4);
    final hairpin = ScoreEditor(blankScore);
    hairpin.startHairpin(960, HairpinKind.crescendo);
    hairpin.endHairpin(3840);
    expect(
      () => hairpin.deleteBars(1, 1, initialTempo: 120),
      throwsA(isA<EditException>()),
    );
    final pending = ScoreEditor(blankScore);
    pending.startHairpin(960, HairpinKind.crescendo);
    pending.insertBars(4, 1, initialTempo: 120);
    pending.endHairpin(pending.measureStart(4));
    expect(pending.hairpins.single.end, pending.measureStart(4));
  });

  test('pasting voices replaces only those voices across existing bars', () {
    final editor = ScoreEditor(blankScore);
    final source = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
      measure: 0,
    );
    editor.setArticulations(source, {Articulation.staccato});
    editor.append(
      voice: Voice.v1,
      staff: Staff.bass,
      duration: 960,
      pitch: d,
      measure: 1,
    );
    for (final measure in [2, 3]) {
      for (final voice in [Voice.v1, Voice.v2, Voice.v3]) {
        editor.append(
          voice: voice,
          staff: Staff.treble,
          duration: 960,
          pitch: d,
          measure: measure,
        );
      }
    }
    editor.setBarNote(2, 'Keep');
    editor.setSectionMarker(2, true);
    editor.setMeasureTempo(2, 90);
    final clip = editor.copyBars(0, 2, initialTempo: 120);
    final before = ProjectCodec.encode(
      Project(name: 'Voices', tempo: 120, editor: editor),
    );
    editor.pasteVoices(2, clip, {Voice.v1, Voice.v3});
    expect(editor.measureCount, 4);
    for (final measure in [2, 3]) {
      final events = editor.score.measures[measure].events;
      final first = events.singleWhere((event) => event.voice == Voice.v1);
      expect(first.pitches.single.midiNote, measure == 2 ? 60 : 62);
      expect(first.staff, measure == 2 ? Staff.treble : Staff.bass);
      expect(
        first.articulations,
        measure == 2 ? {Articulation.staccato} : <Articulation>{},
      );
      expect(
        events
            .singleWhere((event) => event.voice == Voice.v2)
            .pitches
            .single
            .midiNote,
        62,
      );
      expect(events.where((event) => event.voice == Voice.v3), isEmpty);
    }
    expect(editor.barNotes[2], 'Keep');
    expect(editor.sectionMarkers, {2});
    expect(editor.tempoChanges[2], 90);
    final after = ProjectCodec.encode(
      Project(name: 'Voices', tempo: 120, editor: editor),
    );
    expect(ProjectCodec.encode(ProjectCodec.decode(after)), after);
    editor.undo();
    expect(
      ProjectCodec.encode(Project(name: 'Voices', tempo: 120, editor: editor)),
      before,
    );
    editor.redo();
    expect(
      ProjectCodec.encode(Project(name: 'Voices', tempo: 120, editor: editor)),
      after,
    );
  });

  test('voice paste rejects invalid ranges, bar lengths and boundary ties', () {
    final editor = ScoreEditor(blankScore);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 3840,
      pitch: c,
      measure: 0,
    );
    final next = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
      measure: 1,
    );
    editor.toggleTieToPrevious(next);
    final dangling = editor.copyBars(0, 1, initialTempo: 120);
    final tied = editor.copyBars(0, 2, initialTempo: 120);
    final before = ProjectCodec.encode(
      Project(name: 'Ties', tempo: 120, editor: editor),
    );
    expect(
      () => editor.pasteVoices(2, tied, {}),
      throwsA(isA<EditException>()),
    );
    expect(
      () => editor.pasteVoices(3, tied, {Voice.v1}),
      throwsA(isA<EditException>()),
    );
    expect(
      () => editor.pasteVoices(2, dangling, {Voice.v1}),
      throwsA(isA<EditException>()),
    );
    expect(
      () => editor.pasteVoices(1, dangling, {Voice.v1}),
      throwsA(isA<EditException>()),
    );
    final empty = editor.copyBars(3, 1, initialTempo: 120);
    expect(
      () => editor.pasteVoices(1, empty, {Voice.v1}),
      throwsA(isA<EditException>()),
    );
    expect(
      ProjectCodec.encode(Project(name: 'Ties', tempo: 120, editor: editor)),
      before,
    );
    editor.pasteVoices(2, tied, {Voice.v1});
    final pasted = editor
        .storedEventsFor(Voice.v1)
        .where((event) => event.start >= editor.measureStart(2))
        .toList();
    expect(pasted.first.tieToNext, isTrue);
    expect(pasted.last.tieFromPrevious, isTrue);

    final otherVoice = ScoreEditor(blankScore);
    final crossing = otherVoice.append(
      voice: Voice.v2,
      staff: Staff.bass,
      duration: 4800,
      pitch: c,
      measure: 0,
    );
    final clear = otherVoice.copyBars(2, 1, initialTempo: 120);
    otherVoice.pasteVoices(1, clear, {Voice.v1});
    expect(otherVoice.eventById(crossing)!.duration, 4800);

    final mismatch = ScoreEditor(blankScore);
    final clip = mismatch.copyBars(0, 1, initialTempo: 120);
    mismatch.setMeasureSignatures(1, time: const TimeSignature(3, 4));
    expect(
      () => mismatch.pasteVoices(1, clip, {Voice.v1}),
      throwsA(isA<EditException>()),
    );
  });

  test('voice paste keeps sounding pitches across keys and other voices', () {
    final editor = ScoreEditor(blankScore);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: const Pitch(
        diatonicStep: 28,
        midiNote: 61,
        accidental: Accidental.sharp,
      ),
      measure: 0,
    );
    editor.append(
      voice: Voice.v2,
      staff: Staff.treble,
      duration: 960,
      measure: 0,
    );
    editor.append(
      voice: Voice.v2,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
      measure: 0,
    );
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
      measure: 1,
    );
    editor.append(
      voice: Voice.v2,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
      measure: 1,
    );
    final clip = editor.copyBars(0, 1, initialTempo: 120);
    editor.pasteVoices(1, clip, {Voice.v2});
    final notes = editor.score.measures[1].events.where(
      (event) => !event.isRest,
    );
    expect(
      notes
          .singleWhere((event) => event.voice == Voice.v1)
          .pitches
          .single
          .midiNote,
      60,
    );
    expect(
      notes
          .singleWhere((event) => event.voice == Voice.v2)
          .pitches
          .single
          .midiNote,
      61,
    );

    final otherKey = ScoreEditor(blankScore);
    otherKey.setMeasureSignatures(1, key: 1);
    otherKey.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: const Pitch(diatonicStep: 31, midiNote: 65),
      measure: 0,
    );
    final natural = otherKey.copyBars(0, 1, initialTempo: 120);
    otherKey.pasteVoices(1, natural, {Voice.v1});
    final pitch = otherKey.score.measures[1].events.single.pitches.single;
    expect(pitch.midiNote, 65);
    expect(pitch.accidental, Accidental.natural);

    final carry = ScoreEditor(blankScore);
    carry.append(
      voice: Voice.v2,
      staff: Staff.treble,
      duration: 960,
      pitch: const Pitch(
        diatonicStep: 28,
        midiNote: 61,
        accidental: Accidental.sharp,
      ),
      measure: 0,
    );
    carry.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      measure: 1,
    );
    final unchanged = carry.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
      measure: 1,
    );
    final sharp = carry.copyBars(0, 1, initialTempo: 120);
    carry.pasteVoices(1, sharp, {Voice.v2});
    expect(carry.eventById(unchanged)!.pitches.single.midiNote, 60);
    expect(
      carry.eventById(unchanged)!.pitches.single.accidental,
      Accidental.natural,
    );
  });

  test('voice paste keeps tuplets independent and protects arpeggios', () {
    final editor = ScoreEditor(blankScore);
    final slot = editor.insertTuplet(
      voice: Voice.v1,
      staff: Staff.treble,
      tuplet: const Tuplet.triplet(),
      value: NoteValue.eighth,
      measure: 0,
    );
    editor.replaceRest(slot, 320, c, Staff.treble);
    final clip = editor.copyBars(0, 1, initialTempo: 120);
    editor.pasteVoices(1, clip, {Voice.v1});
    final original = editor.score.measures[0].events.first.tuplet!.groupId;
    final pasted = editor.score.measures[1].events.first.tuplet!.groupId;
    expect(pasted, isNot(original));
    final saved = ProjectCodec.encode(
      Project(name: 'Tuplets', tempo: 120, editor: editor),
    );
    expect(ProjectCodec.encode(ProjectCodec.decode(saved)), saved);
    editor.delete(editor.score.measures[1].events.first.eventId!);
    final pasteRest = editor.score.measures[1].events.firstWhere(
      (event) => event.isRest,
    );
    editor.delete(pasteRest.eventId!);
    expect(
      editor.score.measures[0].events.where((event) => event.tuplet != null),
      hasLength(3),
    );

    final arpeggio = ScoreEditor(blankScore);
    for (final voice in [Voice.v1, Voice.v2]) {
      arpeggio.append(
        voice: voice,
        staff: Staff.treble,
        duration: 960,
        pitch: c,
        measure: 1,
      );
    }
    arpeggio.setArpeggio(arpeggio.measureStart(1), ArpeggioDirection.up);
    final empty = arpeggio.copyBars(0, 1, initialTempo: 120);
    expect(
      () => arpeggio.pasteVoices(1, empty, {Voice.v1}),
      throwsA(isA<EditException>()),
    );
    expect(arpeggio.arpeggios, {
      arpeggio.measureStart(1): ArpeggioDirection.up,
    });
    expect(
      arpeggio.score.measures[1].events.where((event) => !event.isRest),
      hasLength(2),
    );
  });

  test('deleting selected voices affects only one bar and is undoable', () {
    final editor = ScoreEditor(blankScore);
    for (final measure in [0, 1, 2]) {
      for (final voice in [Voice.v1, Voice.v2]) {
        editor.append(
          voice: voice,
          staff: Staff.treble,
          duration: 960,
          pitch: c,
          measure: measure,
        );
      }
    }
    final tuplet = editor.insertTuplet(
      voice: Voice.v3,
      staff: Staff.treble,
      tuplet: const Tuplet.triplet(),
      value: NoteValue.eighth,
      measure: 1,
    );
    editor.replaceRest(tuplet, 320, d, Staff.treble);
    editor.setBarNote(1, 'Keep');
    editor.setSectionMarker(1, true);
    editor.setDynamic(editor.measureStart(1), DynamicMark.p);
    String saved() => ProjectCodec.encode(
      Project(name: 'Delete', tempo: 120, editor: editor),
    );
    final before = saved();
    editor.deleteVoices(1, {Voice.v1, Voice.v3});
    expect(editor.measureCount, 4);
    for (final measure in [0, 2]) {
      expect(
        editor.score.measures[measure].events.where((event) => !event.isRest),
        hasLength(2),
      );
    }
    final bar = editor.score.measures[1];
    expect(bar.events.where((event) => !event.isRest).map((e) => e.voice), [
      Voice.v2,
    ]);
    expect(bar.events.where((event) => event.tuplet != null), isEmpty);
    expect(bar.note, 'Keep');
    expect(bar.sectionMarker, isTrue);
    expect(bar.dynamics[0], DynamicMark.p);
    final after = saved();
    editor.undo();
    expect(saved(), before);
    editor.redo();
    expect(saved(), after);
    editor.deleteVoices(1, {Voice.v3});
    editor.undo();
    expect(saved(), before);
  });

  test('deleting voices protects ties, arpeggios and other sounding notes', () {
    final tied = ScoreEditor(blankScore);
    tied.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 4800,
      pitch: c,
      measure: 0,
    );
    expect(() => tied.deleteVoices(1, {}), throwsA(isA<EditException>()));
    expect(
      () => tied.deleteVoices(4, {Voice.v1}),
      throwsA(isA<EditException>()),
    );
    expect(
      () => tied.deleteVoices(1, {Voice.v1}),
      throwsA(isA<EditException>()),
    );
    expect(tied.storedEventsFor(Voice.v1).first.duration, 4800);

    final explicitTie = ScoreEditor(blankScore);
    explicitTie.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 3840,
      pitch: c,
      measure: 0,
    );
    final continuation = explicitTie.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
      measure: 1,
    );
    explicitTie.toggleTieToPrevious(continuation);
    explicitTie.append(
      voice: Voice.v2,
      staff: Staff.bass,
      duration: 960,
      pitch: d,
      measure: 1,
    );
    expect(
      () => explicitTie.deleteVoices(1, {Voice.v1}),
      throwsA(isA<EditException>()),
    );
    explicitTie.deleteVoices(1, {Voice.v2});
    expect(explicitTie.eventById(continuation)!.tieFromPrevious, isTrue);

    final editor = ScoreEditor(blankScore);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: const Pitch(
        diatonicStep: 28,
        midiNote: 61,
        accidental: Accidental.sharp,
      ),
      measure: 0,
    );
    editor.append(voice: Voice.v2, staff: Staff.treble, duration: 960);
    final preserved = editor.append(
      voice: Voice.v2,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
    );
    expect(editor.eventById(preserved)!.pitches.single.midiNote, 61);
    editor.deleteVoices(0, {Voice.v1});
    expect(editor.eventById(preserved)!.pitches.single.midiNote, 61);
    expect(
      editor.eventById(preserved)!.pitches.single.accidental,
      Accidental.sharp,
    );

    final arpeggio = ScoreEditor(blankScore);
    for (final voice in [Voice.v1, Voice.v2]) {
      arpeggio.append(
        voice: voice,
        staff: Staff.treble,
        duration: 960,
        pitch: c,
        measure: 0,
      );
    }
    arpeggio.setArpeggio(0, ArpeggioDirection.up);
    expect(
      () => arpeggio.deleteVoices(0, {Voice.v1}),
      throwsA(isA<EditException>()),
    );
    expect(arpeggio.arpeggios, {0: ArpeggioDirection.up});
    expect(
      arpeggio.score.measures[0].events.where((e) => !e.isRest),
      hasLength(2),
    );
  });
}
