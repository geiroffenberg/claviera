import 'package:claviera/editor/score_editor.dart';
import 'package:claviera/models/blank_score.dart';
import 'package:claviera/models/score.dart';
import 'package:flutter_test/flutter_test.dart';

const c = Pitch(diatonicStep: 28, midiNote: 60);
const g = Pitch(diatonicStep: 32, midiNote: 67);

void main() {
  ScoreEditor editor() {
    final e = ScoreEditor(blankScore)..insertBars(1, 1, initialTempo: 120);
    e.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: g,
      measure: 0,
    );
    e.append(
      voice: Voice.v2,
      staff: Staff.treble,
      duration: 1920,
      pitch: c,
      measure: 0,
    );
    e.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: g,
      measure: 1,
    );
    return e;
  }

  List<int> midi(ScoreEditor e, Voice voice, int measure) => [
    for (final event in e.score.measures[measure].events)
      if (event.voice == voice && !event.isRest)
        for (final pitch in event.pitches) pitch.midiNote,
  ];

  test('swapping voices moves only the chosen bar and can be undone', () {
    final e = editor();
    e.swapVoices(0, Voice.v1, Voice.v2);
    expect(midi(e, Voice.v1, 0), [60]);
    expect(midi(e, Voice.v2, 0), [67]);
    expect(midi(e, Voice.v1, 1), [67]);
    e.undo();
    expect(midi(e, Voice.v1, 0), [67]);
    expect(midi(e, Voice.v2, 0), [60]);
  });

  test('swapping with an empty voice moves the notes there', () {
    final e = editor();
    e.swapVoices(0, Voice.v2, Voice.v3);
    expect(midi(e, Voice.v2, 0), isEmpty);
    expect(midi(e, Voice.v3, 0), [60]);
    expect(
      () => e.swapVoices(0, Voice.v1, Voice.v1),
      throwsA(isA<EditException>()),
    );
  });

  test('notes tied across the bar line cannot be switched', () {
    final e = ScoreEditor(blankScore)..insertBars(1, 1, initialTempo: 120);
    e.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 3840,
      pitch: c,
      measure: 0,
    );
    e.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: c,
      measure: 1,
    );
    e.toggleTieToPrevious(e.storedEventsFor(Voice.v1).last.id);
    expect(
      () => e.swapVoices(0, Voice.v1, Voice.v2),
      throwsA(isA<EditException>()),
    );
  });

  group('voice transpose', () {
    test('moves one voice in one bar by staff steps and octaves', () {
      final e = editor();
      e.transposeVoice(0, Voice.v1, 1);
      expect(midi(e, Voice.v1, 0), [69]);
      expect(midi(e, Voice.v2, 0), [60]);
      expect(midi(e, Voice.v1, 1), [67]);
      e.transposeVoice(0, Voice.v1, -7);
      expect(midi(e, Voice.v1, 0), [57]);
      e.undo();
      expect(midi(e, Voice.v1, 0), [69]);
    });

    test('accidentals follow the note and the range is protected', () {
      final e = ScoreEditor(blankScore);
      e.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: const Pitch(
          diatonicStep: 31,
          midiNote: 66,
          accidental: Accidental.sharp,
        ),
        measure: 0,
      );
      e.transposeVoice(0, Voice.v1, 1);
      final pitch = e.score.measures[0].events.first.pitches.single;
      expect((pitch.diatonicStep, pitch.midiNote), (32, 68));
      expect(pitch.accidental, Accidental.sharp);
      expect(
        () => e.transposeVoice(0, Voice.v1, 40),
        throwsA(isA<EditException>()),
      );
      expect(e.score.measures[0].events.first.pitches.single.midiNote, 68);
    });
  });

  group('transpose score', () {
    Pitch only(ScoreEditor e, int measure) =>
        e.score.measures[measure].events.first.pitches.single;

    test('C major up one semitone becomes D flat major', () {
      final e = editor();
      e.transposeScore(1);
      expect(e.score.keySignature, -5);
      expect(midi(e, Voice.v1, 0), [68]);
      expect(midi(e, Voice.v2, 0), [61]);
      expect(midi(e, Voice.v1, 1), [68]);
      // G becomes A flat and C becomes D flat, both from the key signature.
      expect(only(e, 0).diatonicStep, 33);
      expect(only(e, 0).accidental, Accidental.none);
      e.undo();
      expect(e.score.keySignature, 0);
      expect(midi(e, Voice.v1, 0), [67]);
    });

    test('octaves keep the key and chromatic notes are respelled', () {
      final e = ScoreEditor(blankScore);
      e.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: const Pitch(
          diatonicStep: 31,
          midiNote: 66,
          accidental: Accidental.sharp,
        ),
        measure: 0,
      );
      e.transposeScore(12);
      expect(e.score.keySignature, 0);
      expect(only(e, 0).midiNote, 78);
      expect(only(e, 0).accidental, Accidental.sharp);
      e.transposeScore(-1);
      expect(e.score.keySignature, 5);
      expect(only(e, 0).midiNote, 77);
      // F sharp in C is the raised fourth, so B major spells it E sharp.
      expect(only(e, 0).diatonicStep % 7, 2);
      expect(only(e, 0).accidental, Accidental.sharp);
      expect(() => e.transposeScore(40), throwsA(isA<EditException>()));
      expect(only(e, 0).midiNote, 77);
    });
  });

  group('transpose bar', () {
    test('transposes every voice by semitones without changing other bars', () {
      final e = ScoreEditor(blankScore);
      e.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: g,
        measure: 0,
      );
      final chord = e.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: const Pitch(diatonicStep: 33, midiNote: 69),
        measure: 1,
      );
      e.addPitch(chord, c);
      e.addPitch(chord, const Pitch(diatonicStep: 30, midiNote: 64));
      e.setArticulations(chord, {Articulation.staccato});
      e.append(
        voice: Voice.v3,
        staff: Staff.bass,
        duration: 960,
        pitch: const Pitch(diatonicStep: 22, midiNote: 50),
        measure: 1,
      );
      e.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: c,
        measure: 2,
      );
      e.setSectionMarker(1, true);
      e.setDynamic(e.measureStart(1), DynamicMark.p);
      e.transposeBar(1, 3);
      final bar = e.score.measures[1];
      final pitches = bar.events
          .singleWhere((event) => event.voice == Voice.v1)
          .pitches;
      expect(pitches.map((p) => (p.diatonicStep, p.midiNote, p.accidental)), [
        (35, 72, Accidental.none),
        (30, 63, Accidental.flat),
        (32, 67, Accidental.none),
      ]);
      expect(midi(e, Voice.v3, 1), [53]);
      expect(midi(e, Voice.v1, 0), [67]);
      expect(midi(e, Voice.v1, 2), [60]);
      expect(bar.events.first.articulations, {Articulation.staccato});
      expect(bar.sectionMarker, isTrue);
      expect(bar.dynamics[0], DynamicMark.p);
      expect(e.score.keySignature, 0);
      expect(e.keyChanges, isEmpty);
      e.undo();
      expect(midi(e, Voice.v1, 1), [69, 60, 64]);
      e.redo();
      expect(midi(e, Voice.v1, 1), [72, 63, 67]);
      e.transposeBar(1, -3);
      expect(midi(e, Voice.v1, 1), [69, 60, 64]);
      expect(
        e.score.measures[1].events
            .singleWhere((event) => event.voice == Voice.v1)
            .pitches
            .map((pitch) => pitch.accidental),
        [Accidental.none, Accidental.none, Accidental.none],
      );
      e.transposeBar(1, 12);
      expect(midi(e, Voice.v1, 1), [81, 72, 76]);
    });

    test('uses the existing key and preserves carried accidentals', () {
      final e = ScoreEditor(blankScore);
      e.setMeasureSignatures(1, key: 1);
      e.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: const Pitch(diatonicStep: 30, midiNote: 64),
        measure: 1,
      );
      e.transposeBar(1, 1);
      final pitch = e.score.measures[1].events.first.pitches.single;
      expect(
        (pitch.diatonicStep, pitch.midiNote, pitch.accidental),
        (31, 65, Accidental.natural),
      );
      expect(e.keyAt(1), 1);

      final carry = ScoreEditor(blankScore);
      carry.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: const Pitch(
          diatonicStep: 28,
          midiNote: 61,
          accidental: Accidental.sharp,
        ),
      );
      carry.append(voice: Voice.v2, staff: Staff.treble, duration: 960);
      carry.append(
        voice: Voice.v2,
        staff: Staff.treble,
        duration: 960,
        pitch: c,
      );
      expect(midi(carry, Voice.v2, 0), [61]);
      carry.transposeBar(0, 3);
      expect(midi(carry, Voice.v1, 0), [64]);
      expect(midi(carry, Voice.v2, 0), [64]);
    });

    test('rejects boundary ties and out-of-range notes without changes', () {
      final tied = ScoreEditor(blankScore);
      tied.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 4800,
        pitch: c,
        measure: 0,
      );
      expect(() => tied.transposeBar(0, 1), throwsA(isA<EditException>()));
      expect(() => tied.transposeBar(1, 1), throwsA(isA<EditException>()));
      expect(midi(tied, Voice.v1, 0), [60]);
      expect(midi(tied, Voice.v1, 1), [60]);

      final separate = ScoreEditor(blankScore);
      separate.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 3840,
        pitch: c,
        measure: 0,
      );
      final next = separate.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: c,
        measure: 1,
      );
      separate.toggleTieToPrevious(next);
      expect(() => separate.transposeBar(1, 1), throwsA(isA<EditException>()));
      expect(separate.eventById(next)!.tieFromPrevious, isTrue);

      final high = ScoreEditor(blankScore);
      high.append(
        voice: Voice.v1,
        staff: Staff.treble,
        duration: 960,
        pitch: const Pitch(diatonicStep: 56, midiNote: 108),
      );
      expect(() => high.transposeBar(0, 1), throwsA(isA<EditException>()));
      expect(() => high.transposeBar(4, 1), throwsA(isA<EditException>()));
      expect(midi(high, Voice.v1, 0), [108]);
    });
  });
}
