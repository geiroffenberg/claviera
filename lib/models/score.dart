/// Timing is measured in ticks relative to the beginning of a measure.
const int ticksPerQuarter = 960;

enum Voice { v1, v2, v3, v4 }

typedef PlaybackSegment = ({int measure, int startTick, int eventId});

enum Staff { treble, bass }

Staff restStaffForVoice(Voice voice) => switch (voice) {
  Voice.v1 || Voice.v2 => Staff.treble,
  Voice.v3 || Voice.v4 => Staff.bass,
};

enum Accidental { none, sharp, flat, natural }

enum Articulation {
  staccato,
  staccatissimo,
  tenuto,
  accent,
  marcato,
  fermata,
  trill,
  upperMordent,
  lowerMordent,
  turn,
  invertedTurn;

  bool get isOrnament => switch (this) {
    trill || upperMordent || lowerMordent || turn || invertedTurn => true,
    _ => false,
  };
}

bool validArticulations(Set<Articulation> marks, {bool isRest = false}) =>
    (!isRest || marks.every((mark) => mark == Articulation.fermata)) &&
    !(marks.contains(Articulation.staccatissimo) &&
        (marks.contains(Articulation.staccato) ||
            marks.contains(Articulation.tenuto))) &&
    !(marks.contains(Articulation.accent) &&
        marks.contains(Articulation.marcato)) &&
    marks.where((mark) => mark.isOrnament).length <= 1;

enum DynamicMark {
  ppp(32),
  pp(42),
  p(52),
  mp(64),
  mf(80),
  f(96),
  ff(110),
  fff(124);

  const DynamicMark(this.velocity);
  final int velocity;
}

enum HairpinKind { crescendo, diminuendo }

enum ArpeggioDirection { up, down }

class Hairpin {
  const Hairpin({required this.start, required this.kind, this.end});

  final int start;
  final int? end;
  final HairpinKind kind;
}

class PedalSpan {
  const PedalSpan({required this.start, this.end});

  final int start;
  final int? end;
}

class TimeSignature {
  const TimeSignature(this.beats, this.unit)
    : assert(beats > 0),
      assert(unit == 1 || unit == 2 || unit == 4 || unit == 8 || unit == 16);

  final int beats;
  final int unit;

  int get ticks => beats * ticksPerQuarter * 4 ~/ unit;

  @override
  bool operator ==(Object other) =>
      other is TimeSignature && other.beats == beats && other.unit == unit;
  @override
  int get hashCode => Object.hash(beats, unit);
}

/// Number of sharps (positive) or flats (negative), in standard order.
int keyAlteration(int keySignature, int diatonicStep) {
  const sharps = [3, 0, 4, 1, 5, 2, 6];
  const flats = [6, 2, 5, 1, 4, 0, 3];
  final order = keySignature >= 0 ? sharps : flats;
  return order.take(keySignature.abs()).contains(diatonicStep % 7)
      ? keySignature.sign
      : 0;
}

int soundingMidi(int step, Accidental accidental, int keySignature) {
  const semitones = [0, 2, 4, 5, 7, 9, 11];
  final alteration = switch (accidental) {
    Accidental.none => keyAlteration(keySignature, step),
    Accidental.sharp => 1,
    Accidental.flat => -1,
    Accidental.natural => 0,
  };
  return 12 + step ~/ 7 * 12 + semitones[step % 7] + alteration;
}

enum NoteValue {
  whole(4 * ticksPerQuarter),
  half(2 * ticksPerQuarter),
  quarter(ticksPerQuarter),
  eighth(ticksPerQuarter ~/ 2),
  sixteenth(ticksPerQuarter ~/ 4),
  thirtySecond(ticksPerQuarter ~/ 8),
  sixtyFourth(ticksPerQuarter ~/ 16);

  const NoteValue(this.ticks);
  final int ticks;

  int get maxDots => switch (this) {
    NoteValue.sixtyFourth => 0,
    NoteValue.thirtySecond => 1,
    _ => 2,
  };

  int duration({int dots = 0}) {
    if (dots < 0 || dots > maxDots) {
      throw ArgumentError.value(dots, 'dots', 'Unsupported dot count.');
    }
    return ticks *
        switch (dots) {
          0 => 4,
          1 => 6,
          _ => 7,
        } ~/
        4;
  }
}

/// `actual` notes are played in the time of `normal` (3:2 triplet, 5:4
/// quintuplet). Events of one tuplet share a [groupId], unique per score.
class Tuplet {
  const Tuplet({required this.actual, required this.normal, this.groupId = 0})
    : assert(actual > 1),
      assert(normal >= 1),
      assert(actual != normal);

  const Tuplet.triplet({int groupId = 0})
    : this(actual: 3, normal: 2, groupId: groupId);
  const Tuplet.quintuplet({int groupId = 0})
    : this(actual: 5, normal: 4, groupId: groupId);

  final int actual;
  final int normal;
  final int groupId;

  /// Sounding ticks of a note whose written length is [writtenTicks], or null
  /// if the result is not a whole number of ticks.
  int? scale(int writtenTicks) {
    final scaled = writtenTicks * normal;
    return scaled % actual == 0 ? scaled ~/ actual : null;
  }

  /// Written length for a sounding length, or null if it does not divide.
  int? unscale(int soundingTicks) {
    final written = soundingTicks * actual;
    return written % normal == 0 ? written ~/ normal : null;
  }

  @override
  bool operator ==(Object other) =>
      other is Tuplet &&
      other.actual == actual &&
      other.normal == normal &&
      other.groupId == groupId;
  @override
  int get hashCode => Object.hash(actual, normal, groupId);
}

({NoteValue value, int dots})? notationForDuration(
  int duration, {
  Tuplet? tuplet,
}) {
  if (tuplet != null) {
    final written = tuplet.unscale(duration);
    if (written == null) return null;
    duration = written;
  }
  for (final value in NoteValue.values) {
    for (var dots = 0; dots <= value.maxDots; dots++) {
      if (value.duration(dots: dots) == duration) {
        return (value: value, dots: dots);
      }
    }
  }
  return null;
}

/// C0 = 0, D0 = 1, ... C4 = 28. Accidentals do not change this position.
class Pitch {
  const Pitch({
    required this.diatonicStep,
    required this.midiNote,
    this.accidental = Accidental.none,
  }) : assert(midiNote >= 0 && midiNote <= 127);

  final int diatonicStep;
  final int midiNote;
  final Accidental accidental;
}

/// An event is either a chord (one or more pitches) or an explicit rest.
class NotationEvent {
  const NotationEvent({
    required this.startTick,
    required this.durationTicks,
    required this.voice,
    required this.staff,
    this.pitches = const [],
    this.eventId,
    this.tieFromPrevious = false,
    this.tieToNext = false,
    this.articulations = const {},
    this.tuplet,
    this.gracePitch,
  }) : assert(startTick >= 0),
       assert(durationTicks > 0);

  final int startTick;
  final int durationTicks;
  final Voice voice;
  final Staff staff;
  final List<Pitch> pitches;
  final int? eventId;
  final bool tieFromPrevious;
  final bool tieToNext;
  final Set<Articulation> articulations;

  /// [durationTicks] is already the sounding length; this only affects notation.
  final Tuplet? tuplet;
  final Pitch? gracePitch;

  bool get isRest => pitches.isEmpty;
}

class Measure {
  const Measure({
    this.events = const [],
    this.tempo,
    this.timeSignature,
    this.keySignature,
    this.repeatStart = false,
    this.repeatEnd = false,
    this.repeatCount = 2,
    this.sectionMarker = false,
    this.dynamics = const {},
    this.arpeggios = const {},
    this.note = '',
  });

  final List<NotationEvent> events;
  final int? tempo;
  final TimeSignature? timeSignature;
  final int? keySignature;
  final bool repeatStart;
  final bool repeatEnd;
  final int repeatCount;
  final bool sectionMarker;
  final Map<int, DynamicMark> dynamics;
  final Map<int, ArpeggioDirection> arpeggios;
  final String note;
}

Map<int, String> sectionMarkerLabels(Score score) {
  final labels = <int, String>{};
  for (var i = 0; i < score.measures.length; i++) {
    if (!score.measures[i].sectionMarker) continue;
    if (labels.length == 26) {
      throw StateError('A score cannot have more than 26 section markers.');
    }
    labels[i] = String.fromCharCode(65 + labels.length);
  }
  return labels;
}

Map<int, List<int>> repeatCountLabels(Score score) {
  final labels = <int, List<int>>{};
  int? start;
  for (var i = 0; i < score.measures.length; i++) {
    final measure = score.measures[i];
    if (measure.repeatStart) start ??= i;
    if (measure.repeatEnd) {
      if (measure.repeatCount > 2) {
        labels.putIfAbsent(start ?? 0, () => []).add(measure.repeatCount);
      }
      start = null;
    }
  }
  return labels;
}

class Score {
  const Score({
    required this.title,
    required this.beatsPerMeasure,
    required this.beatUnit,
    required this.measures,
    this.composer = '',
    this.keySignature = 0,
    this.hairpins = const [],
    this.pedals = const [],
  }) : assert(beatsPerMeasure > 0),
       assert(keySignature >= -7 && keySignature <= 7),
       assert(
         beatUnit == 1 ||
             beatUnit == 2 ||
             beatUnit == 4 ||
             beatUnit == 8 ||
             beatUnit == 16,
       );

  final String title;
  final String composer;
  final int beatsPerMeasure;
  final int beatUnit;
  final int keySignature;
  final List<Measure> measures;
  final List<Hairpin> hairpins;
  final List<PedalSpan> pedals;

  int get ticksPerMeasure => beatsPerMeasure * ticksPerQuarter * 4 ~/ beatUnit;

  TimeSignature timeAt(int measure) {
    var time = TimeSignature(beatsPerMeasure, beatUnit);
    for (var i = 0; i <= measure && i < measures.length; i++) {
      time = measures[i].timeSignature ?? time;
    }
    return time;
  }

  int keyAt(int measure) {
    var key = keySignature;
    for (var i = 0; i <= measure && i < measures.length; i++) {
      key = measures[i].keySignature ?? key;
    }
    return key;
  }

  int measureStart(int measure) {
    var start = 0;
    var time = TimeSignature(beatsPerMeasure, beatUnit);
    for (var i = 0; i < measure; i++) {
      if (i < measures.length) time = measures[i].timeSignature ?? time;
      start += time.ticks;
    }
    return start;
  }

  int measureAtTick(int tick) {
    if (tick < 0) throw RangeError.value(tick, 'tick');
    var start = 0;
    var time = TimeSignature(beatsPerMeasure, beatUnit);
    for (var i = 0; i < measures.length; i++) {
      time = measures[i].timeSignature ?? time;
      if (tick < start + time.ticks) return i;
      start += time.ticks;
    }
    return measures.length + (tick - start) ~/ time.ticks;
  }
}
