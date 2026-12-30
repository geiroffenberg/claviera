import 'dart:ui' as ui;

import 'package:claviera/editor/score_editor.dart';
import 'package:claviera/main.dart';
import 'package:claviera/models/blank_score.dart';
import 'package:claviera/models/score.dart';
import 'package:claviera/notation/print_layout.dart';
import 'package:claviera/notation/score_painter.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('composer prints on the right of the first page only', (
    tester,
  ) async {
    Score score(String composer) => Score(
      title: 'Title',
      composer: composer,
      beatsPerMeasure: 4,
      beatUnit: 4,
      measures: List.generate(40, (_) => const Measure()),
    );
    final without = await tester.runAsync(
      () => PrintLayout.render(score(''), 'Title'),
    );
    final withComposer = await tester.runAsync(
      () => PrintLayout.render(score('Composer Name'), 'Title'),
    );
    expect(withComposer!.length, greaterThan(1));
    Future<int> rightCreditPixels(Uint8List page) async {
      final codec = await tester.runAsync(() => ui.instantiateImageCodec(page));
      final frame = await tester.runAsync(() => codec!.getNextFrame());
      final image = frame!.image;
      final data = await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      );
      final bytes = data!.buffer.asUint8List();
      var dark = 0;
      for (var y = 180; y < 220; y++) {
        for (var x = 1300; x < 1398; x++) {
          final index = (y * image.width + x) * 4;
          if (bytes[index] < 180 &&
              bytes[index + 1] < 180 &&
              bytes[index + 2] < 180) {
            dark++;
          }
        }
      }
      image.dispose();
      codec!.dispose();
      return dark;
    }

    expect(await rightCreditPixels(without!.first), 0);
    expect(await rightCreditPixels(withComposer.first), greaterThan(0));
    expect(await rightCreditPixels(withComposer[1]), 0);
  });

  test('arpeggios survive PDF system slicing', () {
    final editor = ScoreEditor(
      Score(
        title: '',
        beatsPerMeasure: 4,
        beatUnit: 4,
        measures: List.generate(8, (_) => const Measure()),
      ),
    );
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 960,
      pitch: const Pitch(diatonicStep: 28, midiNote: 60),
      measure: 4,
    );
    editor.addPitch(id, const Pitch(diatonicStep: 30, midiNote: 64));
    editor.setArpeggio(editor.measureStart(4), ArpeggioDirection.up);
    final systems = PrintLayout.systems(editor.score);
    expect(
      systems
          .expand((system) => system.score.measures)
          .where((measure) => measure.arpeggios.isNotEmpty)
          .single
          .arpeggios,
      {0: ArpeggioDirection.up},
    );
  });

  testWidgets('systems use available page space without stretching too far', (
    tester,
  ) async {
    final score = Score(
      title: 'Spacing',
      beatsPerMeasure: 4,
      beatUnit: 4,
      measures: List.generate(12, (_) => const Measure()),
    );
    expect(PrintLayout.systems(score), hasLength(3));
    final pages = await tester.runAsync(
      () => PrintLayout.render(score, score.title),
    );
    final codec = await tester.runAsync(
      () => ui.instantiateImageCodec(pages!.single),
    );
    final frame = await tester.runAsync(() => codec!.getNextFrame());
    final image = frame!.image;
    final data = await tester.runAsync(
      () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
    );
    final bytes = data!.buffer.asUint8List();
    final systemTops = <int>[];
    var previous = -1000;
    for (var y = 0; y < image.height; y++) {
      var dark = 0;
      for (var x = 265; x < 440; x++) {
        final index = (y * image.width + x) * 4;
        if (bytes[index] < 180 &&
            bytes[index + 1] < 180 &&
            bytes[index + 2] < 180) {
          dark++;
        }
      }
      if (dark > 140) {
        if (y - previous > 125) systemTops.add(y);
        previous = y;
      }
    }
    image.dispose();
    codec!.dispose();
    expect(systemTops, hasLength(3));
    expect(systemTops[1] - systemTops[0], inInclusiveRange(388, 392));
    expect(systemTops[2] - systemTops[1], inInclusiveRange(388, 392));
  });

  testWidgets('prints an articulation once on a tied chord attack', (
    tester,
  ) async {
    final editor = ScoreEditor(blankScore);
    editor.append(voice: Voice.v1, staff: Staff.treble, duration: 2880);
    final id = editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 1920,
      pitch: const Pitch(diatonicStep: 28, midiNote: 60),
    );
    editor.addPitch(id, const Pitch(diatonicStep: 30, midiNote: 64));
    int paragraphs(Score score) {
      final canvas = TestRecordingCanvas();
      ScorePainter(score: score, selectedEvent: null, selectedPitch: 0).paint(
        canvas,
        Size(ScorePainter.widthFor(score, 10), ScorePainter.heightFor(10)),
      );
      return canvas.invocations
          .where((call) => call.invocation.memberName == #drawParagraph)
          .length;
    }

    final before = editor.score;
    editor.setArticulations(id, {Articulation.staccato});
    final score = editor.score;
    expect(paragraphs(score), paragraphs(before) + 1);
    final printed = PrintLayout.systems(score)
        .expand((system) => system.score.measures)
        .expand((measure) => measure.events)
        .where((event) => event.eventId == id)
        .toList();
    expect(printed.first.articulations, {Articulation.staccato});
    expect(printed.last.articulations, isEmpty);
  });

  testWidgets('PDF omits opening barlines but keeps staff lines and repeats', (
    tester,
  ) async {
    Score makeScore({int? repeatAt}) => Score(
      title: 'Barlines',
      beatsPerMeasure: 4,
      beatUnit: 4,
      measures: [
        for (var i = 0; i < 8; i++) Measure(repeatStart: i == repeatAt),
      ],
    );

    final plain = makeScore();
    final systems = PrintLayout.systems(plain);
    expect(systems, hasLength(2));
    final boundary = systems[1].firstMeasure;

    Future<List<bool>> lines(Score score) async {
      final pages = await tester.runAsync(
        () => PrintLayout.render(score, score.title),
      );
      final codec = await tester.runAsync(
        () => ui.instantiateImageCodec(pages!.single),
      );
      final frame = await tester.runAsync(() => codec!.getNextFrame());
      final image = frame!.image;
      final data = await tester.runAsync(
        () => image.toByteData(format: ui.ImageByteFormat.rawRgba),
      );
      final bytes = data!.buffer.asUint8List();
      bool darkAt(double x, double y) {
        final px = (x * PrintLayout.renderScale).round();
        final py = (y * PrintLayout.renderScale).round();
        final index = (py * image.width + px) * 4;
        return bytes[index] < 160;
      }

      const firstTop = PrintLayout.margin + 36 + 20;
      final secondTop = firstTop + systems.first.height + 28;
      const middle = 16 * PrintLayout.staffSpace;
      final firstBar =
          PrintLayout.margin +
          ScorePainter.barX(systems.first.score, 0, PrintLayout.staffSpace);
      final nextBar =
          PrintLayout.margin +
          ScorePainter.barX(systems.first.score, 1, PrintLayout.staffSpace);
      final left = PrintLayout.margin + 2 * PrintLayout.staffSpace;
      final result = [
        darkAt(left, firstTop + middle),
        darkAt(firstBar, firstTop + middle),
        darkAt(nextBar, firstTop + middle),
        darkAt(left, secondTop + middle),
        darkAt(firstBar, secondTop + middle),
      ];
      image.dispose();
      codec!.dispose();
      return result;
    }

    expect(await lines(plain), [true, false, true, true, false]);
    expect(await lines(makeScore(repeatAt: boundary)), [
      true,
      false,
      true,
      true,
      true,
    ]);

    final canvas = TestRecordingCanvas();
    ScorePainter(
      score: makeScore(repeatAt: 0),
      selectedEvent: null,
      selectedPitch: 0,
      showInitialBarline: false,
    ).paint(canvas, const Size(3000, 320));
    expect(
      canvas.invocations.where(
        (call) => call.invocation.memberName == #drawCircle,
      ),
      hasLength(4),
    );

    int initialLines({required bool show}) {
      final canvas = TestRecordingCanvas();
      ScorePainter(
        score: plain,
        selectedEvent: null,
        selectedPitch: 0,
        showInitialBarline: show,
      ).paint(canvas, const Size(3000, 320));
      final x = ScorePainter.barX(plain, 0, 10);
      return canvas.invocations.where((call) {
        if (call.invocation.memberName != #drawLine) return false;
        final arguments = call.invocation.positionalArguments;
        return arguments[0] == Offset(x, 80) && arguments[1] == Offset(x, 240);
      }).length;
    }

    expect(initialLines(show: true), 1);
    expect(initialLines(show: false), 0);
  });

  test('systems retain all bars and inherit key and time at each line', () {
    final score = Score(
      title: 'Print',
      beatsPerMeasure: 4,
      beatUnit: 4,
      measures: [
        const Measure(),
        const Measure(timeSignature: TimeSignature(3, 4), keySignature: 2),
        for (var i = 0; i < 10; i++) const Measure(),
      ],
    );
    final systems = PrintLayout.systems(score);
    expect(systems.length, greaterThan(1));
    expect(systems.expand((s) => s.score.measures), hasLength(12));
    for (final system in systems) {
      expect(system.score.keySignature, score.keyAt(system.firstMeasure));
      expect(
        TimeSignature(system.score.beatsPerMeasure, system.score.beatUnit),
        score.timeAt(system.firstMeasure),
      );
      expect(
        ScorePainter.widthFor(system.score, PrintLayout.staffSpace),
        lessThanOrEqualTo(PrintLayout.pageWidth - 2 * PrintLayout.margin),
      );
    }
  });

  testWidgets('print systems show time signatures only when needed', (
    tester,
  ) async {
    Score makeScore({int? changed, int? changedAgain}) => Score(
      title: 'Meter',
      beatsPerMeasure: 4,
      beatUnit: 4,
      measures: [
        for (var i = 0; i < 16; i++)
          Measure(
            timeSignature: i == changed
                ? const TimeSignature(3, 4)
                : i == changedAgain
                ? const TimeSignature(5, 4)
                : null,
          ),
      ],
    );

    final plain = PrintLayout.systems(makeScore());
    expect(plain.length, greaterThan(2));
    expect(plain.first.showTimeSignature, isTrue);
    expect(plain.skip(1).every((system) => !system.showTimeSignature), isTrue);
    final boundary = plain[1].firstMeasure;
    final changed = PrintLayout.systems(
      makeScore(changed: boundary, changedAgain: boundary + 1),
    );
    expect(changed[1].firstMeasure, boundary);
    expect(changed[1].showTimeSignature, isTrue);
    expect(changed[1].score.timeAt(0), const TimeSignature(3, 4));
    expect(
      changed[1].score.measures[1].timeSignature,
      const TimeSignature(5, 4),
    );
    expect(changed[2].showTimeSignature, isFalse);

    int paragraphs(PrintSystem system, {required bool show}) {
      final canvas = TestRecordingCanvas();
      ScorePainter(
        score: system.score,
        selectedEvent: null,
        selectedPitch: 0,
        staffSpace: PrintLayout.staffSpace,
        showInitialTimeSignature: show,
      ).paint(
        canvas,
        Size(
          ScorePainter.widthFor(system.score, PrintLayout.staffSpace),
          system.height,
        ),
      );
      return canvas.invocations
          .where((call) => call.invocation.memberName == #drawParagraph)
          .length;
    }

    expect(
      paragraphs(plain[1], show: true) - paragraphs(plain[1], show: false),
      4,
    );
    expect(
      paragraphs(changed[1], show: true) - paragraphs(plain[1], show: true),
      4,
    );
  });

  testWidgets('renders multiple full-size pages', (tester) async {
    final score = Score(
      title: 'Long',
      beatsPerMeasure: 4,
      beatUnit: 4,
      measures: List.generate(40, (_) => const Measure()),
    );
    final pages = await tester.runAsync(
      () => PrintLayout.render(score, score.title),
    );
    expect(pages, isNotNull);
    expect(pages!.length, greaterThan(1));
    for (final page in pages) {
      expect(page.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      final bytes = ByteData.sublistView(page);
      expect(bytes.getUint32(16), 1488);
      expect(bytes.getUint32(20), 2105);
    }
  });

  testWidgets('PDF menu sends printable pages to Android and reports errors', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1000, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    const channel = MethodChannel('claviera/pdf');
    final calls = <MethodCall>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await tester.pumpWidget(const ClavieraApp());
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
      find.text('Export PDF'),
      200,
      scrollable: find.descendant(
        of: find.byType(ListView).last,
        matching: find.byType(Scrollable),
      ),
    );
    await tester.tap(find.text('Export PDF'));
    await tester.runAsync(() async {
      for (var i = 0; i < 50 && calls.isEmpty; i++) {
        await tester.pump(const Duration(milliseconds: 100));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
    });
    await tester.pumpAndSettle();
    expect(calls, hasLength(1));
    expect(calls.single.arguments['name'], 'Untitled score.pdf');
    expect((calls.single.arguments['pages'] as List).single, isA<Uint8List>());
    expect(find.text('PDF saved.'), findsOneWidget);
  });

  test('systems retain tied segments on either side of a line break', () {
    final editor = ScoreEditor(blankScore);
    editor.insertBars(4, 1, initialTempo: 120);
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 2880,
      measure: 3,
    );
    editor.append(
      voice: Voice.v1,
      staff: Staff.treble,
      duration: 1920,
      pitch: const Pitch(diatonicStep: 28, midiNote: 60),
      measure: 3,
    );
    final systems = PrintLayout.systems(editor.score);
    expect(systems, hasLength(2));
    expect(
      systems.first.score.measures.last.events
          .where((e) => !e.isRest)
          .last
          .tieToNext,
      true,
    );
    expect(
      systems.last.score.measures.first.events
          .where((e) => !e.isRest)
          .first
          .tieFromPrevious,
      true,
    );
  });
}
