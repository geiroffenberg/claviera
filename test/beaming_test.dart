import 'dart:ui' as ui;

import 'package:claviera/models/score.dart';
import 'package:claviera/notation/beaming.dart';
import 'package:claviera/notation/score_painter.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

NotationEvent event(
  int start,
  int duration, {
  Voice voice = Voice.v1,
  Staff staff = Staff.treble,
  bool rest = false,
  bool chord = false,
  bool tie = false,
}) => NotationEvent(
  startTick: start,
  durationTicks: duration,
  voice: voice,
  staff: staff,
  tieFromPrevious: tie,
  pitches: rest
      ? []
      : [
          const Pitch(diatonicStep: 30, midiNote: 64),
          if (chord) const Pitch(diatonicStep: 31, midiNote: 65),
        ],
);

void main() {
  testWidgets('rests are painted at separate positions for all four voices', (
    tester,
  ) async {
    double restOffset(Voice voice) {
      final score = Score(
        title: '',
        beatsPerMeasure: 4,
        beatUnit: 4,
        measures: [
          Measure(
            events: [
              event(0, 960, voice: voice, staff: Staff.treble, rest: true),
            ],
          ),
        ],
      );
      final canvas = TestRecordingCanvas();
      ScorePainter(score: score, selectedEvent: null, selectedPitch: 0).paint(
        canvas,
        Size(ScorePainter.widthFor(score, 10), ScorePainter.heightFor(10)),
      );
      final glyph = canvas.invocations.singleWhere((call) {
        final invocation = call.invocation;
        return invocation.memberName == #drawParagraph &&
            (invocation.positionalArguments[1] as Offset).dx == 160;
      });
      return (glyph.invocation.positionalArguments[1] as Offset).dy;
    }

    final offsets = Voice.values.map(restOffset).toList();
    expect(offsets[1] - offsets[0], closeTo(20, .001));
    expect(offsets[2] - offsets[0], closeTo(120, .001));
    expect(offsets[3] - offsets[2], closeTo(20, .001));
  });

  testWidgets('a chord ornament is painted once', (tester) async {
    int paragraphs(Set<Articulation> marks) {
      final score = Score(
        title: '',
        beatsPerMeasure: 4,
        beatUnit: 4,
        measures: [
          Measure(
            events: [
              NotationEvent(
                startTick: 0,
                durationTicks: 960,
                voice: Voice.v1,
                staff: Staff.treble,
                pitches: const [
                  Pitch(diatonicStep: 28, midiNote: 60),
                  Pitch(diatonicStep: 30, midiNote: 64),
                ],
                articulations: marks,
              ),
            ],
          ),
        ],
      );
      final canvas = TestRecordingCanvas();
      ScorePainter(score: score, selectedEvent: null, selectedPitch: 0).paint(
        canvas,
        Size(ScorePainter.widthFor(score, 10), ScorePainter.heightFor(10)),
      );
      return canvas.invocations
          .where((call) => call.invocation.memberName == #drawParagraph)
          .length;
    }

    final plain = paragraphs({});
    for (final mark in [
      Articulation.trill,
      Articulation.upperMordent,
      Articulation.lowerMordent,
      Articulation.turn,
      Articulation.invertedTurn,
    ]) {
      expect(paragraphs({mark}), plain + 1);
    }
  });

  testWidgets('arpeggio clears displaced noteheads and accidentals', (
    tester,
  ) async {
    const score = Score(
      title: '',
      beatsPerMeasure: 4,
      beatUnit: 4,
      measures: [
        Measure(
          arpeggios: {0: ArpeggioDirection.up},
          events: [
            NotationEvent(
              startTick: 0,
              durationTicks: 960,
              voice: Voice.v2,
              staff: Staff.treble,
              pitches: [
                Pitch(
                  diatonicStep: 30,
                  midiNote: 65,
                  accidental: Accidental.sharp,
                ),
                Pitch(diatonicStep: 31, midiNote: 66),
              ],
            ),
          ],
        ),
      ],
    );
    final canvas = TestRecordingCanvas();
    ScorePainter(score: score, selectedEvent: null, selectedPitch: 0).paint(
      canvas,
      Size(ScorePainter.widthFor(score, 10), ScorePainter.heightFor(10)),
    );
    final path =
        canvas.invocations
                .where((call) => call.invocation.memberName == #drawPath)
                .single
                .invocation
                .positionalArguments
                .first
            as Path;
    expect(
      path.getBounds().right,
      lessThan(ScorePainter.eventXFor(score, 0, 0, 10) - 26.5),
    );
  });

  testWidgets('a fermata is drawn on notes and rests', (tester) async {
    int paragraphs({required bool rest, required bool fermata}) {
      final score = Score(
        title: '',
        beatsPerMeasure: 4,
        beatUnit: 4,
        measures: [
          Measure(
            events: [
              NotationEvent(
                startTick: 0,
                durationTicks: 960,
                voice: Voice.v1,
                staff: Staff.treble,
                pitches: rest
                    ? []
                    : [const Pitch(diatonicStep: 30, midiNote: 64)],
                articulations: fermata ? {Articulation.fermata} : {},
              ),
            ],
          ),
        ],
      );
      final canvas = TestRecordingCanvas();
      ScorePainter(score: score, selectedEvent: null, selectedPitch: 0).paint(
        canvas,
        Size(ScorePainter.widthFor(score, 10), ScorePainter.heightFor(10)),
      );
      return canvas.invocations
          .where((call) => call.invocation.memberName == #drawParagraph)
          .length;
    }

    for (final rest in [false, true]) {
      expect(
        paragraphs(rest: rest, fermata: true),
        paragraphs(rest: rest, fermata: false) + 1,
      );
    }
  });

  testWidgets('fermatas are upright above the upper staff for every voice', (
    tester,
  ) async {
    final loader = FontLoader('Bravura')
      ..addFont(rootBundle.load('assets/fonts/Bravura.otf'));
    await loader.load();

    TextPainter fermataText(String glyph) => TextPainter(
      text: TextSpan(
        text: glyph,
        style: const TextStyle(
          fontFamily: 'Bravura',
          fontSize: 40,
          color: Color(0xff252c2a),
          height: 1,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();

    Future<List<int>> pixels(void Function(Canvas) draw) async {
      return (await tester.runAsync(() async {
        final recorder = ui.PictureRecorder();
        draw(Canvas(recorder));
        final image = await recorder.endRecording().toImage(80, 80);
        final bytes = await image.toByteData(
          format: ui.ImageByteFormat.rawRgba,
        );
        image.dispose();
        return bytes!.buffer.asUint8List();
      }))!;
    }

    final upright = fermataText('\uE4C0');
    final expectedPixels = await pixels(
      (canvas) => upright.paint(canvas, const Offset(20, 20)),
    );
    final inverted = fermataText('\uE4C1');
    expect(
      await pixels((canvas) => inverted.paint(canvas, const Offset(20, 20))),
      isNot(orderedEquals(expectedPixels)),
    );

    for (final voice in Voice.values) {
      for (final rest in [false, true]) {
        for (final staff in Staff.values) {
          final score = Score(
            title: '',
            beatsPerMeasure: 4,
            beatUnit: 4,
            measures: [
              const Measure(),
              Measure(
                events: [
                  NotationEvent(
                    startTick: 960,
                    durationTicks: 960,
                    voice: voice,
                    staff: staff,
                    pitches: rest
                        ? []
                        : const [
                            Pitch(diatonicStep: 30, midiNote: 64),
                            Pitch(diatonicStep: 45, midiNote: 89),
                          ],
                    articulations: {
                      Articulation.fermata,
                      if (!rest) Articulation.accent,
                    },
                  ),
                  event(1920, 960),
                ],
              ),
            ],
          );
          final canvas = TestRecordingCanvas();
          ScorePainter(
            score: score,
            selectedEvent: null,
            selectedPitch: 0,
          ).paint(
            canvas,
            Size(ScorePainter.widthFor(score, 10), ScorePainter.heightFor(10)),
          );
          final call = canvas.invocations.last.invocation;
          expect(call.memberName, #drawParagraph);
          final offset = call.positionalArguments[1] as Offset;
          expect(
            offset.dx,
            closeTo(
              ScorePainter.eventXFor(score, 1, 960, 10) + 6 - upright.width / 2,
              .001,
            ),
          );
          expect(
            offset.dy,
            closeTo(
              50 -
                  upright.computeDistanceToActualBaseline(
                    TextBaseline.alphabetic,
                  ),
              .001,
            ),
          );
          final paragraph = call.positionalArguments.first as ui.Paragraph;
          expect(
            await pixels(
              (canvas) => canvas.drawParagraph(paragraph, const Offset(20, 20)),
            ),
            orderedEquals(expectedPixels),
          );
        }
      }
    }
  });

  test('stem directions and dotted beam counts', () {
    expect(Voice.values.map(stemPointsUp), [true, false, true, false]);
    expect([960, 720, 480, 360, 240, 180, 120, 60].map(beamCount), [
      0,
      1,
      1,
      2,
      2,
      3,
      3,
      4,
    ]);
    const chord = [
      Pitch(diatonicStep: 30, midiNote: 64),
      Pitch(diatonicStep: 31, midiNote: 65),
    ];
    expect(secondOffsets(chord), [false, true]);
    expect(secondOffsets(chord, stemUp: false), [true, false]);
  });

  testWidgets('double dots are drawn for both notes and rests', (tester) async {
    int paragraphs(int duration, {required bool rest}) {
      final score = Score(
        title: '',
        beatsPerMeasure: 4,
        beatUnit: 4,
        measures: [
          Measure(events: [event(0, duration, rest: rest)]),
        ],
      );
      final canvas = TestRecordingCanvas();
      ScorePainter(score: score, selectedEvent: null, selectedPitch: 0).paint(
        canvas,
        Size(ScorePainter.widthFor(score, 10), ScorePainter.heightFor(10)),
      );
      return canvas.invocations
          .where((call) => call.invocation.memberName == #drawParagraph)
          .length;
    }

    for (final rest in [false, true]) {
      final plain = paragraphs(960, rest: rest);
      expect(paragraphs(1440, rest: rest), plain + 1);
      expect(paragraphs(1680, rest: rest), plain + 2);
    }
    expect(beamCount(840), 1);
    expect(beamCount(420), 2);
  });

  test('4/4 groups consecutive events within each beat and voice', () {
    final events = [
      event(0, 480),
      event(480, 480),
      event(960, 480),
      event(1440, 480),
      event(0, 480, voice: Voice.v2),
      event(480, 480, voice: Voice.v2),
    ];
    final groups = beamGroups(
      Measure(events: events),
      numerator: 4,
      denominator: 4,
    );
    expect(groups, [
      [events[0], events[1]],
      [events[2], events[3]],
      [events[4], events[5]],
    ]);
  });

  test('rests, gaps, staff changes and beat crossings break groups', () {
    final events = [
      event(0, 240),
      event(240, 240, rest: true),
      event(480, 240),
      event(720, 240, staff: Staff.bass),
      event(960, 240),
      event(1320, 240),
      event(1560, 480),
      event(2040, 240),
    ];
    expect(
      beamGroups(Measure(events: events), numerator: 4, denominator: 4),
      isEmpty,
    );
  });

  test(
    'compound 6/8 uses dotted quarter beats; ties can join within a beat',
    () {
      final events = List.generate(6, (i) => event(i * 480, 480, tie: i == 1));
      final groups = beamGroups(
        Measure(events: events),
        numerator: 6,
        denominator: 8,
      );
      expect(groups.map((g) => g.map((e) => e.startTick).toList()), [
        [0, 480, 960],
        [1440, 1920, 2400],
      ]);
      expect(beamBeatTicks(3, 8), 480);
      expect(beamBeatTicks(4, 4), 960);
    },
  );

  test('mixed durations create full secondary beams and directed beamlets', () {
    final group = [
      event(0, 240),
      event(240, 240),
      event(480, 120),
      event(600, 60),
      event(660, 60),
      event(720, 240),
    ];
    final spans = beamSpans(group);
    expect(
      spans
          .map((s) => (s.level, s.first, s.last, s.isHook, s.hookRight))
          .toList(),
      [
        (1, 0, 5, false, false),
        (2, 0, 5, false, false),
        (3, 2, 4, false, false),
        (4, 3, 4, false, false),
      ],
    );
    final hooks = beamSpans([event(0, 240), event(240, 480), event(720, 240)]);
    expect(hooks.map((s) => (s.level, s.first, s.last, s.hookRight)).toList(), [
      (1, 0, 2, false),
      (2, 0, 0, true),
      (2, 2, 2, false),
    ]);
  });

  testWidgets('painter joins stems to beams and paints isolated down stems', (
    tester,
  ) async {
    final notes = [
      event(0, 240, voice: Voice.v2, chord: true),
      event(240, 480, voice: Voice.v2),
      event(720, 240, voice: Voice.v2),
    ];
    final score = Score(
      title: 'paint',
      beatsPerMeasure: 4,
      beatUnit: 4,
      measures: [Measure(events: notes)],
    );
    final canvas = TestRecordingCanvas();
    ScorePainter(
      score: score,
      selectedEvent: null,
      selectedPitch: 0,
    ).paint(canvas, const Size(500, 320));
    final beams = canvas.invocations
        .where((i) => i.invocation.memberName == #drawRect)
        .map((i) => i.invocation.positionalArguments.first as Rect)
        .toList();
    expect(beams, hasLength(3));
    expect(beams.first.height, 5);
    expect(beams[1].height, 5);
    expect(beams[2].height, 5);
    expect(beams[1].top, lessThan(beams.first.top));
    final lines = canvas.invocations
        .where((i) => i.invocation.memberName == #drawLine)
        .map((i) => i.invocation.positionalArguments)
        .toList();
    for (final note in notes) {
      final x = ScorePainter.eventX(
        0,
        note.startTick,
        score.ticksPerMeasure,
        10,
      );
      expect(
        lines.any((args) {
          final a = args[0] as Offset;
          final b = args[1] as Offset;
          return a.dx == x &&
              b.dx == x &&
              b.dy == beams.first.center.dy &&
              b.dy > a.dy;
        }),
        isTrue,
      );
    }

    final isolated = TestRecordingCanvas();
    ScorePainter(
      score: Score(
        title: 'isolated',
        beatsPerMeasure: 4,
        beatUnit: 4,
        measures: [
          Measure(events: [event(0, 480, voice: Voice.v4)]),
        ],
      ),
      selectedEvent: null,
      selectedPitch: 0,
    ).paint(isolated, const Size(500, 320));
    final stem = isolated.invocations
        .where((i) => i.invocation.memberName == #drawLine)
        .map((i) => i.invocation.positionalArguments)
        .where(
          (args) =>
              (args[0] as Offset).dx == 160 && (args[1] as Offset).dx == 160,
        )
        .single;
    expect((stem[1] as Offset).dy, greaterThan((stem[0] as Offset).dy));
    expect(
      isolated.invocations.where((i) => i.invocation.memberName == #drawRect),
      isEmpty,
    );
  });

  testWidgets('up stems connect to every level and bars remain independent', (
    tester,
  ) async {
    final first = [event(2880, 480), event(3360, 480)];
    final second = [
      event(0, 120),
      event(120, 120),
      event(240, 120),
      event(360, 120),
    ];
    final score = Score(
      title: 'bars',
      beatsPerMeasure: 4,
      beatUnit: 4,
      measures: [
        Measure(events: first),
        Measure(events: second),
      ],
    );
    final canvas = TestRecordingCanvas();
    ScorePainter(
      score: score,
      selectedEvent: null,
      selectedPitch: 0,
    ).paint(canvas, const Size(800, 320));
    final rectangles = canvas.invocations
        .where((i) => i.invocation.memberName == #drawRect)
        .map((i) => i.invocation.positionalArguments.first as Rect)
        .toList();
    expect(rectangles, hasLength(4));
    expect(rectangles.first.right, lessThan(410));
    expect(rectangles.skip(1).every((r) => r.left > 410), isTrue);
    expect(rectangles[2].top, greaterThan(rectangles[1].top));
    expect(rectangles[3].top, greaterThan(rectangles[2].top));
    final lines = canvas.invocations
        .where((i) => i.invocation.memberName == #drawLine)
        .map((i) => i.invocation.positionalArguments);
    for (final note in second) {
      final x =
          ScorePainter.eventX(1, note.startTick, score.ticksPerMeasure, 10) +
          11.5;
      expect(
        lines.any((args) {
          final a = args[0] as Offset;
          final b = args[1] as Offset;
          return a.dx == x &&
              b.dx == x &&
              b.dy == rectangles[1].center.dy &&
              b.dy < a.dy;
        }),
        isTrue,
      );
    }
  });
}
