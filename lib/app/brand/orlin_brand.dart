import 'package:material_ui/material_ui.dart';

import 'orlin_wordmark_path.dart';

/// The orlin brand geometry, measured from `assets/branding/*.svg`.
///
/// The mark is two concentric rings in a 1024-unit square; the wordmark is the
/// same ring plus the outlined "orlin" in a 600 x 160 box. Everything here is
/// painted with Flutter's canvas from those numbers — no bitmap, no font, no
/// decode — so it is crisp at any size and takes its colours from the theme.
/// `test/app/brand/orlin_brand_test.dart` parses the SVGs and fails if these
/// constants drift from them.
abstract final class OrlinBrand {
  /// Edge of the mark's square viewBox.
  static const double markViewBox = 1024;

  static const double outerRingRadius = 328;
  static const double outerRingStroke = 18;
  static const double innerRingRadius = 224;
  static const double innerRingStroke = 102;

  /// Corner radius of the app-icon tile, in viewBox units (`rx` of
  /// `orlin-icon.svg`).
  static const double tileRadius = 238;

  /// The wordmark's viewBox.
  static const double wordmarkWidth = 600;
  static const double wordmarkHeight = 160;

  /// The wordmark's ring: a 120-unit box at (20, 20); centre (60, 60).
  static const Offset wordmarkRingOrigin = Offset(20, 20);
  static const double wordmarkRingCentre = 60;
  static const double wordmarkOuterRingRadius = 38.5;
  static const double wordmarkOuterRingStroke = 2;
  static const double wordmarkInnerRingRadius = 26.5;
  static const double wordmarkInnerRingStroke = 12;
}

/// Parses the M / L / Q / Z subset of SVG path data used by the outlined
/// wordmark. Anything else throws, so a re-export that changes the command set
/// cannot silently render wrong.
Path parseOrlinPathData(String data) {
  final tokens = RegExp(r'([A-Za-z])|(-?\d*\.?\d+(?:[eE][-+]?\d+)?)')
      .allMatches(data)
      .map((match) => match.group(0)!)
      .toList(growable: false);
  final path = Path();
  var index = 0;
  var command = '';

  double next() => double.parse(tokens[index++]);

  while (index < tokens.length) {
    final token = tokens[index];
    if (RegExp(r'^[A-Za-z]$').hasMatch(token)) {
      command = token;
      index += 1;
      if (command == 'Z' || command == 'z') {
        path.close();
        continue;
      }
    }
    switch (command) {
      case 'M':
        path.moveTo(next(), next());
        // Further coordinate pairs after an M are implicit lineTos.
        command = 'L';
      case 'L':
        path.lineTo(next(), next());
      case 'Q':
        path.quadraticBezierTo(next(), next(), next(), next());
      default:
        throw FormatException('Unsupported path command "$command"', data);
    }
  }
  return path;
}

/// The orlin mark: an outer hairline ring and a heavy inner ring, optionally on
/// the rounded app-icon tile.
class OrlinMarkPainter extends CustomPainter {
  const OrlinMarkPainter({
    required this.outerRingColor,
    required this.innerRingColor,
    this.tileColor,
  });

  final Color outerRingColor;
  final Color innerRingColor;

  /// The tile behind the rings, or null for the bare mark.
  final Color? tileColor;

  @override
  void paint(Canvas canvas, Size size) {
    final side = size.shortestSide;
    final unit = side / OrlinBrand.markViewBox;
    final rect = Offset.zero & Size.square(side);

    if (tileColor != null) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          rect,
          Radius.circular(OrlinBrand.tileRadius * unit),
        ),
        Paint()
          ..color = tileColor!
          ..isAntiAlias = true,
      );
    }
    final centre = rect.center;
    canvas.drawCircle(
      centre,
      OrlinBrand.outerRingRadius * unit,
      Paint()
        ..color = outerRingColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = OrlinBrand.outerRingStroke * unit
        ..isAntiAlias = true,
    );
    canvas.drawCircle(
      centre,
      OrlinBrand.innerRingRadius * unit,
      Paint()
        ..color = innerRingColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = OrlinBrand.innerRingStroke * unit
        ..isAntiAlias = true,
    );
  }

  @override
  bool shouldRepaint(covariant OrlinMarkPainter oldDelegate) {
    return outerRingColor != oldDelegate.outerRingColor ||
        innerRingColor != oldDelegate.innerRingColor ||
        tileColor != oldDelegate.tileColor;
  }
}

/// The wordmark: the ring and the outlined "orlin", scaled to the width it is
/// given (the box is always 600 : 160). Two-tone ring preserved in every theme.
class OrlinWordmarkPainter extends CustomPainter {
  const OrlinWordmarkPainter({
    required this.outerRingColor,
    required this.innerRingColor,
    required this.textColor,
    this.centerContent = false,
    this.alignContentStart = false,
  }) : assert(
         !(centerContent && alignContentStart),
         'Centre or start-align the drawing, not both.',
       );

  static final Path _glyphs = parseOrlinPathData(orlinWordmarkPathData);

  /// Horizontal extent of what is actually drawn, in the 600 x 160 viewBox: the
  /// ring's outer edge to the last letter. The box has empty space to the right
  /// of the letters, so centring the *box* leaves the lockup off-centre.
  static double get contentLeft =>
      OrlinBrand.wordmarkRingOrigin.dx +
      OrlinBrand.wordmarkRingCentre -
      OrlinBrand.wordmarkOuterRingRadius -
      OrlinBrand.wordmarkOuterRingStroke / 2;
  static double get contentRight => _glyphs.getBounds().right;

  final Color outerRingColor;
  final Color innerRingColor;
  final Color textColor;

  /// Shift the drawing so its visible bounds, not the 600-wide box, are centred
  /// in the given size (splash screens). Left-aligned layouts leave this off.
  final bool centerContent;

  /// Shift the drawing left so the ring's outer edge, not the box's empty
  /// left margin, sits on the layout's leading edge. Use it where the wordmark
  /// shares a left edge with text (onboarding).
  final bool alignContentStart;

  @override
  void paint(Canvas canvas, Size size) {
    final scale = size.width / OrlinBrand.wordmarkWidth;
    canvas
      ..save()
      ..scale(scale);
    if (centerContent) {
      canvas.translate(
        (OrlinBrand.wordmarkWidth - (contentLeft + contentRight)) / 2,
        0,
      );
    } else if (alignContentStart) {
      canvas.translate(-contentLeft, 0);
    }

    final centre =
        OrlinBrand.wordmarkRingOrigin +
        const Offset(
          OrlinBrand.wordmarkRingCentre,
          OrlinBrand.wordmarkRingCentre,
        );
    canvas.drawCircle(
      centre,
      OrlinBrand.wordmarkOuterRingRadius,
      Paint()
        ..color = outerRingColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = OrlinBrand.wordmarkOuterRingStroke
        ..isAntiAlias = true,
    );
    canvas.drawCircle(
      centre,
      OrlinBrand.wordmarkInnerRingRadius,
      Paint()
        ..color = innerRingColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = OrlinBrand.wordmarkInnerRingStroke
        ..isAntiAlias = true,
    );
    canvas.drawPath(
      _glyphs,
      Paint()
        ..color = textColor
        ..style = PaintingStyle.fill
        ..isAntiAlias = true,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant OrlinWordmarkPainter oldDelegate) {
    return outerRingColor != oldDelegate.outerRingColor ||
        innerRingColor != oldDelegate.innerRingColor ||
        textColor != oldDelegate.textColor ||
        centerContent != oldDelegate.centerContent ||
        alignContentStart != oldDelegate.alignContentStart;
  }
}

/// The mark on the app's identity tile, coloured from the theme roles
/// (`surfaceContainerLow` tile, `secondaryContainer` / `primary` rings).
class OrlinMark extends StatelessWidget {
  const OrlinMark({required this.size, this.showTile = true, super.key});

  final double size;
  final bool showTile;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: size,
      child: CustomPaint(
        painter: OrlinMarkPainter(
          tileColor: showTile ? colorScheme.surfaceContainerLow : null,
          outerRingColor: colorScheme.secondaryContainer,
          innerRingColor: colorScheme.primary,
        ),
      ),
    );
  }
}

/// The wordmark, coloured from the theme roles. Left-aligned in a box of the
/// given width; height follows the 600 : 160 aspect.
class OrlinWordmark extends StatelessWidget {
  const OrlinWordmark({
    required this.width,
    this.alignContentStart = false,
    super.key,
  });

  final double width;

  /// See [OrlinWordmarkPainter.alignContentStart].
  final bool alignContentStart;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Semantics(
      label: 'orlin',
      image: true,
      child: RepaintBoundary(
        child: CustomPaint(
          size: Size(
            width,
            width * OrlinBrand.wordmarkHeight / OrlinBrand.wordmarkWidth,
          ),
          painter: OrlinWordmarkPainter(
            outerRingColor: colorScheme.secondaryContainer,
            innerRingColor: colorScheme.primary,
            textColor: colorScheme.onSurface,
            alignContentStart: alignContentStart,
          ),
        ),
      ),
    );
  }
}
