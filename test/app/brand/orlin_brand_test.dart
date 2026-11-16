import 'dart:io';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:orlin_tasks/app/brand/orlin_brand.dart';
import 'package:orlin_tasks/app/brand/orlin_wordmark_path.dart';

/// The brand is painted from the numbers in the SVG sources. These tests read
/// the SVGs and fail if the Dart constants (or the embedded glyph path) drift.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String svg(String name) => File('assets/branding/$name').readAsStringSync();

  double attr(String element, String name) {
    final match = RegExp('$name="([-0-9.]+)"').firstMatch(element);
    expect(match, isNotNull, reason: '$name missing in $element');
    return double.parse(match!.group(1)!);
  }

  List<String> circles(String source) =>
      RegExp(r'<circle[^>]*>')
          .allMatches(source)
          .map((match) => match.group(0)!)
          .toList();

  test('mark constants match orlin-mark.svg', () {
    final source = svg('orlin-mark.svg');
    expect(attr(source, 'width'), 1024);
    final rings = circles(source);
    expect(rings, hasLength(2));
    expect(attr(rings[0], 'r'), OrlinBrand.outerRingRadius);
    expect(attr(rings[0], 'stroke-width'), OrlinBrand.outerRingStroke);
    expect(attr(rings[1], 'r'), OrlinBrand.innerRingRadius);
    expect(attr(rings[1], 'stroke-width'), OrlinBrand.innerRingStroke);
    expect(attr(rings[0], 'cx'), OrlinBrand.markViewBox / 2);
    expect(attr(rings[0], 'cy'), OrlinBrand.markViewBox / 2);
  });

  test('icon tile radius matches orlin-icon.svg', () {
    final source = svg('orlin-icon.svg');
    final tile = RegExp(r'<rect[^>]*>').firstMatch(source)!.group(0)!;
    expect(attr(tile, 'rx'), OrlinBrand.tileRadius);
    expect(attr(tile, 'width'), OrlinBrand.markViewBox);
    // The icon's rings are the mark's rings.
    final rings = circles(source);
    expect(attr(rings[0], 'r'), OrlinBrand.outerRingRadius);
    expect(attr(rings[1], 'r'), OrlinBrand.innerRingRadius);
  });

  test('wordmark ring and glyph path match orlin-wordmark.svg', () {
    final source = svg('orlin-wordmark.svg');
    expect(attr(source, 'width'), OrlinBrand.wordmarkWidth);
    expect(attr(source, 'height'), OrlinBrand.wordmarkHeight);

    final group = RegExp(
      r'<g transform="translate\(([-0-9.]+),\s*([-0-9.]+)\)"',
    ).firstMatch(source)!;
    expect(double.parse(group.group(1)!), OrlinBrand.wordmarkRingOrigin.dx);
    expect(double.parse(group.group(2)!), OrlinBrand.wordmarkRingOrigin.dy);

    final rings = circles(source);
    expect(rings, hasLength(2));
    expect(attr(rings[0], 'cx'), OrlinBrand.wordmarkRingCentre);
    expect(attr(rings[0], 'r'), OrlinBrand.wordmarkOuterRingRadius);
    expect(attr(rings[0], 'stroke-width'), OrlinBrand.wordmarkOuterRingStroke);
    expect(attr(rings[1], 'r'), OrlinBrand.wordmarkInnerRingRadius);
    expect(attr(rings[1], 'stroke-width'), OrlinBrand.wordmarkInnerRingStroke);

    final d = RegExp(r'<path[^>]*\sd="([^"]+)"').firstMatch(source)!.group(1)!;
    expect(
      orlinWordmarkPathData,
      d,
      reason:
          'lib/app/brand/orlin_wordmark_path.dart is generated from '
          'orlin-wordmark.svg — regenerate it',
    );
  });

  test('path parser reads the outlined wordmark within its viewBox', () {
    final path = parseOrlinPathData(orlinWordmarkPathData);
    final bounds = path.getBounds();
    expect(bounds.left, greaterThan(OrlinBrand.wordmarkRingOrigin.dx + 120));
    expect(bounds.right, lessThan(OrlinBrand.wordmarkWidth));
    expect(bounds.top, greaterThanOrEqualTo(0));
    expect(bounds.bottom, lessThanOrEqualTo(OrlinBrand.wordmarkHeight));
  });

  test('path parser rejects commands it does not support', () {
    expect(() => parseOrlinPathData('M0 0C1 1 2 2 3 3'), throwsFormatException);
    final square = parseOrlinPathData('M0 0L10 0L10 10L0 10Z');
    expect(square.getBounds(), const Rect.fromLTWH(0, 0, 10, 10));
  });

  testWidgets('mark and wordmark paint at any size without a bitmap', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(
          colorScheme: const ColorScheme.dark(),
          useMaterial3: true,
        ),
        home: const Column(
          children: [
            OrlinMark(size: 44),
            OrlinMark(size: 48, showTile: false),
            OrlinWordmark(width: 230),
          ],
        ),
      ),
    );
    expect(tester.takeException(), isNull);
    expect(find.byType(Image), findsNothing);
    expect(tester.getSize(find.byType(OrlinMark).first), const Size(44, 44));
    expect(
      tester.getSize(
        find
            .descendant(
              of: find.byType(OrlinWordmark),
              matching: find.byType(CustomPaint),
            )
            .first,
      ),
      const Size(230, 230 * 160 / 600),
    );
  });

  test(
    'centerContent centres the visible lockup, not the 600-wide box',
    () async {
      Future<(int, int)> margins({required bool centered}) async {
        const width = 600;
        const height = 160;
        final recorder = ui.PictureRecorder();
        OrlinWordmarkPainter(
          outerRingColor: const Color(0xFFFFFFFF),
          innerRingColor: const Color(0xFFFFFFFF),
          textColor: const Color(0xFFFFFFFF),
          centerContent: centered,
        ).paint(Canvas(recorder), const Size(width * 1.0, height * 1.0));
        final image = await recorder.endRecording().toImage(width, height);
        final data = (await image.toByteData())!;
        var left = width;
        var right = -1;
        for (var y = 0; y < height; y += 1) {
          for (var x = 0; x < width; x += 1) {
            if (data.getUint8((y * width + x) * 4 + 3) > 0) {
              if (x < left) left = x;
              if (x > right) right = x;
            }
          }
        }
        return (left, width - 1 - right);
      }

      final (leftBox, rightBox) = await margins(centered: false);
      // The box has far more empty space on the right than the left...
      expect(rightBox, greaterThan(leftBox + 100));
      // ...and centring the content evens the two margins out.
      final (left, right) = await margins(centered: true);
      expect((left - right).abs(), lessThanOrEqualTo(2));
    },
  );

  test('tile corner radius scales with the mark, not a fixed 12', () async {
    // Draw the tile at 44px: the corner at (0, 0) must be transparent out to
    // roughly 238/1024 of the size (10.2px), not 12px.
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    const painter = OrlinMarkPainter(
      tileColor: Color(0xFFFFFFFF),
      outerRingColor: Color(0x00000000),
      innerRingColor: Color(0x00000000),
    );
    painter.paint(canvas, const Size.square(440));
    final image = await recorder.endRecording().toImage(440, 440);
    final data = (await image.toByteData())!;
    int alphaAt(int x, int y) => data.getUint8((y * 440 + x) * 4 + 3);
    // 238/1024 * 440 ≈ 102.3px radius: (10, 10) is outside the arc, (60, 60)
    // is inside it.
    expect(alphaAt(10, 10), 0);
    expect(alphaAt(60, 60), 255);
    expect(alphaAt(120, 2), 255);
  });
}
