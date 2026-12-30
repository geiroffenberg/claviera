import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../models/score.dart';
import 'score_painter.dart';

class PrintSystem {
  const PrintSystem(
    this.score,
    this.firstMeasure,
    this.top,
    this.height, {
    required this.showTimeSignature,
    required this.staffSpace,
  });
  final Score score;
  final int firstMeasure;
  final double top;
  final double height;
  final bool showTimeSignature;
  final double staffSpace;
}

class PrintLayout {
  static const double pageWidth = 595;
  static const double pageHeight = 842;
  static const double margin = 36;
  static const double staffSpace = 4;
  static const double renderScale = 2.5;

  static Score _slice(Score score, int first, int end) {
    final time = score.timeAt(first);
    final firstBar = score.measures[first];
    return Score(
      title: score.title,
      composer: score.composer,
      beatsPerMeasure: time.beats,
      beatUnit: time.unit,
      keySignature: score.keyAt(first),
      hairpins: [
        for (final hairpin in score.hairpins)
          if (hairpin.start < score.measureStart(end) &&
              hairpin.end! > score.measureStart(first))
            Hairpin(
              start: hairpin.start - score.measureStart(first),
              end: hairpin.end! - score.measureStart(first),
              kind: hairpin.kind,
            ),
      ],
      pedals: [
        for (final pedal in score.pedals)
          if (pedal.start < score.measureStart(end) &&
              (pedal.end == null
                  ? pedal.start >= score.measureStart(first)
                  : pedal.end! >= score.measureStart(first)))
            PedalSpan(
              start: pedal.start - score.measureStart(first),
              end: pedal.end == null
                  ? null
                  : pedal.end! - score.measureStart(first),
            ),
      ],
      measures: [
        Measure(
          events: firstBar.events,
          tempo: firstBar.tempo,
          repeatStart: firstBar.repeatStart,
          repeatEnd: firstBar.repeatEnd,
          repeatCount: firstBar.repeatCount,
          sectionMarker: firstBar.sectionMarker,
          note: firstBar.note,
          dynamics: firstBar.dynamics,
          arpeggios: firstBar.arpeggios,
        ),
        ...score.measures.skip(first + 1).take(end - first - 1),
      ],
    );
  }

  static List<PrintSystem> systems(Score score) {
    if (score.hairpins.any((h) => h.end == null)) {
      throw StateError('Finish or remove the unfinished hairpin first.');
    }
    final systems = <PrintSystem>[];
    var first = 0;
    while (first < score.measures.length) {
      var end = first + 1;
      while (end < score.measures.length) {
        final candidate = _slice(score, first, end + 1);
        if (ScorePainter.widthFor(candidate, staffSpace) >
            pageWidth - 2 * margin) {
          break;
        }
        end++;
      }
      final system = _slice(score, first, end);
      final width = ScorePainter.widthFor(system, staffSpace);
      final systemStaffSpace = math.min(
        staffSpace,
        staffSpace * (pageWidth - 2 * margin) / width,
      );
      if (systemStaffSpace < 2) {
        throw StateError('A bar is too wide to print legibly on a PDF page.');
      }
      var top = 0.0;
      var bottom = ScorePainter.heightForScore(system, systemStaffSpace);
      for (final measure in system.measures) {
        for (final event in measure.events) {
          for (final pitch in [
            ...event.pitches,
            if (event.gracePitch != null) event.gracePitch!,
          ]) {
            final y = ScorePainter.pitchY(pitch, event.staff, systemStaffSpace);
            top = math.min(top, y - 7 * systemStaffSpace);
            bottom = math.max(bottom, y + 7 * systemStaffSpace);
          }
        }
      }
      final height = bottom - top;
      if (height > pageHeight - 2 * margin - 30) {
        throw StateError('A system is too tall to fit on a PDF page.');
      }
      systems.add(
        PrintSystem(
          system,
          first,
          top,
          height,
          showTimeSignature:
              first == 0 || score.timeAt(first) != score.timeAt(first - 1),
          staffSpace: systemStaffSpace,
        ),
      );
      first = end;
    }
    return systems;
  }

  static Future<List<Uint8List>> render(
    Score score,
    String title, {
    int initialTempo = 120,
  }) async {
    final pages = <Uint8List>[];
    ui.PictureRecorder? recorder;
    Canvas? canvas;
    var y = 0.0;

    void startPage() {
      recorder = ui.PictureRecorder();
      canvas = Canvas(recorder!)..scale(renderScale);
      canvas!.drawColor(Colors.white, BlendMode.src);
      y = margin;
      final text =
          TextPainter(
            text: TextSpan(
              text: pages.isEmpty ? title : '$title (continued)',
              style: TextStyle(
                fontFamily: 'serif',
                fontSize: pages.isEmpty ? 20 : 11,
                color: Colors.black,
                fontWeight: pages.isEmpty ? FontWeight.bold : FontWeight.normal,
              ),
            ),
            textDirection: TextDirection.ltr,
            maxLines: 1,
            ellipsis: '…',
            textAlign: TextAlign.center,
          )..layout(
            minWidth: pageWidth - 2 * margin,
            maxWidth: pageWidth - 2 * margin,
          );
      text.paint(canvas!, Offset(margin, y));
      y += pages.isEmpty ? 36 : 24;
      if (pages.isEmpty && score.composer.isNotEmpty) {
        final composer =
            TextPainter(
              text: TextSpan(
                text: score.composer,
                style: const TextStyle(
                  fontFamily: 'serif',
                  fontSize: 12,
                  color: Colors.black,
                ),
              ),
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.right,
            )..layout(
              minWidth: pageWidth - 2 * margin,
              maxWidth: pageWidth - 2 * margin,
            );
        composer.paint(canvas!, Offset(margin, y));
        y += composer.height + 6;
      }
      if (pages.isEmpty &&
          (score.measures.isEmpty || score.measures.first.tempo == null)) {
        final tempo = TextPainter(
          text: TextSpan(
            text: '♩ = $initialTempo',
            style: const TextStyle(fontSize: 11, color: Colors.black),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        tempo.paint(canvas!, Offset(margin, y));
        y += 20;
      }
    }

    Future<void> finishPage() async {
      final picture = recorder!.endRecording();
      final image = await picture.toImage(
        (pageWidth * renderScale).round(),
        (pageHeight * renderScale).round(),
      );
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      picture.dispose();
      if (bytes == null) throw StateError('Could not render a PDF page.');
      pages.add(bytes.buffer.asUint8List());
    }

    startPage();
    final repeatLabels = repeatCountLabels(score);
    final sectionLabels = sectionMarkerLabels(score);
    final pending = <PrintSystem>[];
    var pendingHeight = 0.0;
    void drawPending() {
      if (pending.isEmpty) return;
      final gaps = pending.length - 1;
      final extra = gaps == 0
          ? 0.0
          : math.min(12.0, (pageHeight - margin - y - pendingHeight) / gaps);
      for (final system in pending) {
        canvas!.save();
        canvas!.translate(margin, y - system.top);
        ScorePainter(
          score: system.score,
          selectedEvent: null,
          selectedPitch: 0,
          staffSpace: system.staffSpace,
          measureNumberOffset: system.firstMeasure,
          repeatLabels: repeatLabels,
          sectionLabels: sectionLabels,
          showInitialTimeSignature: system.showTimeSignature,
          showInitialBarline: false,
          showFinalBarline:
              system.firstMeasure + system.score.measures.length ==
              score.measures.length,
        ).paint(
          canvas!,
          Size(
            ScorePainter.widthFor(system.score, system.staffSpace),
            system.height,
          ),
        );
        canvas!.restore();
        y += system.height + 16 + extra;
      }
      pending.clear();
      pendingHeight = 0;
    }

    for (final system in systems(score)) {
      final height = pendingHeight + (pending.isEmpty ? 0 : 16) + system.height;
      if (y + height > pageHeight - margin) {
        drawPending();
        await finishPage();
        startPage();
      }
      pendingHeight += (pending.isEmpty ? 0 : 16) + system.height;
      pending.add(system);
    }
    drawPending();
    await finishPage();
    return pages;
  }
}
