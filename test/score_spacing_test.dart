import 'package:claviera/main.dart';
import 'package:claviera/models/score.dart';
import 'package:claviera/notation/print_layout.dart';
import 'package:claviera/notation/score_painter.dart';
import 'package:claviera/notation/score_viewport.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

NotationEvent note(
  int tick, {
  int duration = 120,
  Voice voice = Voice.v1,
  Staff staff = Staff.treble,
  Accidental accidental = Accidental.none,
}) => NotationEvent(
  startTick: tick,
  durationTicks: duration,
  voice: voice,
  staff: staff,
  pitches: [Pitch(diatonicStep: 28, midiNote: 60, accidental: accidental)],
);

Score scoreWith(List<Measure> measures) => Score(
  title: 'Spacing',
  beatsPerMeasure: 4,
  beatUnit: 4,
  measures: measures,
);

void main() {
  test('32nd notes widen the bar and leave room for accidentals', () {
    final plain = scoreWith([
      Measure(events: [for (var i = 0; i < 32; i++) note(i * 120)]),
      const Measure(),
    ]);
    final sharp = scoreWith([
      Measure(
        events: [
          for (var i = 0; i < 32; i++)
            note(i * 120, accidental: Accidental.sharp),
        ],
      ),
      const Measure(),
    ]);
    for (var i = 1; i < 32; i++) {
      expect(
        ScorePainter.eventXFor(plain, 0, i * 120, 10) -
            ScorePainter.eventXFor(plain, 0, (i - 1) * 120, 10),
        greaterThanOrEqualTo(18 - 0.0001),
      );
      expect(
        ScorePainter.eventXFor(sharp, 0, i * 120, 10) -
            ScorePainter.eventXFor(sharp, 0, (i - 1) * 120, 10),
        greaterThanOrEqualTo(33 - 0.0001),
      );
    }
    expect(ScorePainter.measureWidth(plain, 0, 10), greaterThan(280));
    expect(
      ScorePainter.barX(sharp, 1, 10),
      greaterThan(ScorePainter.barX(plain, 1, 10)),
    );
    expect(ScorePainter.measureWidth(sharp, 1, 10), closeTo(280, 0.0001));
    expect(
      ScorePainter.eventXFor(sharp, 0, 3840, 10),
      lessThan(ScorePainter.barX(sharp, 1, 10)),
    );
  });

  test('voices share one timeline and positions between notes interpolate', () {
    final score = scoreWith([
      Measure(
        events: [
          note(0, duration: 960, voice: Voice.v3, staff: Staff.bass),
          for (var i = 0; i < 8; i++) note(i * 120),
          note(960, duration: 960, voice: Voice.v3, staff: Staff.bass),
        ],
      ),
    ]);
    final first = ScorePainter.eventXFor(score, 0, 120, 10);
    final last = ScorePainter.eventXFor(score, 0, 240, 10);
    expect(
      ScorePainter.eventXFor(score, 0, 180, 10),
      closeTo((first + last) / 2, 0.0001),
    );
    expect(ScorePainter.eventXFor(score, 0, 960, 10), greaterThan(last));
    expect(ScorePainter.eventXFor(score, 0, 0, 10), 160);
  });

  test('chords, dots, arpeggios and repeat endings reserve space', () {
    final score = scoreWith([
      Measure(
        repeatEnd: true,
        arpeggios: const {0: ArpeggioDirection.up},
        events: [
          const NotationEvent(
            startTick: 0,
            durationTicks: 180,
            voice: Voice.v2,
            staff: Staff.treble,
            pitches: [
              Pitch(
                diatonicStep: 28,
                midiNote: 60,
                accidental: Accidental.flat,
              ),
              Pitch(
                diatonicStep: 29,
                midiNote: 62,
                accidental: Accidental.flat,
              ),
            ],
          ),
          note(180, accidental: Accidental.sharp),
          note(3720, accidental: Accidental.sharp),
        ],
      ),
    ]);
    final first = ScorePainter.eventXFor(score, 0, 0, 10);
    final second = ScorePainter.eventXFor(score, 0, 180, 10);
    final last = ScorePainter.eventXFor(score, 0, 3720, 10);
    expect(first - ScorePainter.barX(score, 0, 10), greaterThanOrEqualTo(38));
    expect(second - first, greaterThanOrEqualTo(44 - 0.0001));
    expect(
      ScorePainter.barX(score, 1, 10) - last,
      greaterThanOrEqualTo(31 - 0.0001),
    );
  });

  testWidgets('wide bars fit on PDF without compressing individual gaps', (
    tester,
  ) async {
    final score = scoreWith([
      Measure(
        events: [
          for (var i = 0; i < 64; i++)
            note(i * 60, duration: 60, accidental: Accidental.sharp),
        ],
      ),
      const Measure(),
    ]);
    final systems = PrintLayout.systems(score);
    expect(systems, hasLength(2));
    expect(systems.first.staffSpace, lessThan(PrintLayout.staffSpace));
    expect(systems.first.staffSpace, greaterThanOrEqualTo(2));
    expect(systems.last.staffSpace, PrintLayout.staffSpace);
    expect(
      ScorePainter.widthFor(systems.first.score, systems.first.staffSpace),
      lessThanOrEqualTo(PrintLayout.pageWidth - 2 * PrintLayout.margin + 0.001),
    );
    final pages = await tester.runAsync(
      () => PrintLayout.render(score, score.title),
    );
    expect(pages, isNotEmpty);
  });

  test('PDF reports bars that cannot fit at a legible size', () {
    final score = Score(
      title: 'Too wide',
      beatsPerMeasure: 32,
      beatUnit: 1,
      measures: [
        Measure(events: [for (var i = 0; i < 1024; i++) note(i * 120)]),
      ],
    );
    expect(() => PrintLayout.systems(score), throwsStateError);
  });

  testWidgets('densely spaced notes can be selected individually', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(const ClavieraApp());
    await tester.tap(find.byTooltip('thirtySecond note'));
    final canvas = find.byKey(const ValueKey('score-canvas'));
    ScoreViewport viewport() =>
        tester.widget<ScoreViewport>(find.byType(ScoreViewport));
    for (var i = 0; i < 8; i++) {
      await tester.tapAt(tester.getTopLeft(canvas) + const Offset(160, 115));
      await tester.pump();
    }
    await tester.tap(find.byTooltip('Write mode'));
    await tester.pump();
    final score = viewport().score;
    final events = score.measures.first.events
        .where((event) => !event.isRest)
        .toList();
    expect(events, hasLength(8));
    for (final event in events) {
      await tester.tapAt(
        tester.getTopLeft(canvas) +
            Offset(
              ScorePainter.eventXFor(score, 0, event.startTick, 10) + 6,
              ScorePainter.pitchY(event.pitches.first, event.staff, 10),
            ),
      );
      await tester.pump();
      expect(viewport().selectedEvent?.eventId, event.eventId);
    }
  });
}
