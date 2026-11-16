import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:orlin_tasks/app/brand/orlin_brand.dart';
import 'package:orlin_tasks/app/orlin_app.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  _registerAppLicense();
  _ignoreBenignWindowsAltKeyAssertion();

  if (Platform.isWindows) {
    runApp(const WindowsStartupWarmUp(child: ProviderScope(child: OrlinApp())));
    return;
  }

  runApp(const ProviderScope(child: OrlinApp()));
}

void _registerAppLicense() {
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString('LICENSE');
    yield LicenseEntryWithLineBreaks(const ['orlin tasks'], text);
  });
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString(
      'assets/fonts/licenses/Roboto-OFL.txt',
    );
    yield LicenseEntryWithLineBreaks(const ['Roboto'], text);
  });
  LicenseRegistry.addLicense(() async* {
    final text = await rootBundle.loadString(
      'assets/fonts/licenses/RobotoFlex-OFL.txt',
    );
    yield LicenseEntryWithLineBreaks(const ['Roboto Flex'], text);
  });
}

class WindowsStartupWarmUp extends StatefulWidget {
  const WindowsStartupWarmUp({required this.child, super.key});

  final Widget child;

  @override
  State<WindowsStartupWarmUp> createState() => _WindowsStartupWarmUpState();
}

class _WindowsStartupWarmUpState extends State<WindowsStartupWarmUp> {
  static const _surface = Color(0xFF0F1512);
  static const _onSurface = Color(0xFFEDEFEA);
  static const _outlineVariant = Color(0xFF404942);
  static const _primary = Color(0xFF9FD3AD);
  static const _outerRing = Color(0xFF38493D);
  static const _warmUpFrameCount = 16;
  static const _warmUpFrameInterval = Duration(milliseconds: 250);

  Timer? _warmUpTimer;
  int _warmUpFrame = 0;

  @override
  void initState() {
    super.initState();

    _warmUpTimer = Timer.periodic(_warmUpFrameInterval, (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }

      if (_warmUpFrame >= _warmUpFrameCount) {
        timer.cancel();
        return;
      }

      setState(() {
        _warmUpFrame++;
      });
    });
  }

  @override
  void dispose() {
    _warmUpTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_warmUpFrame >= _warmUpFrameCount) {
      return widget.child;
    }

    final progress = (_warmUpFrame / _warmUpFrameCount).clamp(0.0, 1.0);

    return Directionality(
      textDirection: TextDirection.ltr,
      child: ColoredBox(
        color: _surface,
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // The outlined wordmark: no bitmap, no font, so the first frame is
              // the brand rather than a fallback typeface.
              const CustomPaint(
                key: ValueKey('startup-wordmark'),
                size: Size(
                  300,
                  300 * OrlinBrand.wordmarkHeight / OrlinBrand.wordmarkWidth,
                ),
                // Centre the visible lockup (ring + letters) over the
                // progress bar, not the wordmark's wider box.
                painter: OrlinWordmarkPainter(
                  outerRingColor: _outerRing,
                  innerRingColor: _primary,
                  textColor: _onSurface,
                  centerContent: true,
                ),
              ),
              const SizedBox(height: 32),
              SizedBox(
                width: 180,
                height: 3,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      const ColoredBox(color: _outlineVariant),
                      FractionallySizedBox(
                        alignment: Alignment.centerLeft,
                        widthFactor: progress,
                        child: const ColoredBox(color: _primary),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

void _ignoreBenignWindowsAltKeyAssertion() {
  final previousOnError = FlutterError.onError;

  FlutterError.onError = (details) {
    if (_isBenignWindowsAltKeyAssertion(details)) {
      return;
    }

    if (previousOnError != null) {
      previousOnError(details);
    } else {
      FlutterError.presentError(details);
    }
  };
}

bool _isBenignWindowsAltKeyAssertion(FlutterErrorDetails details) {
  final message = details.exceptionAsString();

  return message.contains(
        'Attempted to send a key down event when no keys are in keysPressed',
      ) &&
      message.contains('Alt Left') &&
      message.contains('RawKeyEventDataWindows');
}
