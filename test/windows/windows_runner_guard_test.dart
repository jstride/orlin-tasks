import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('windows runner manifest keeps per-monitor DPI awareness enabled', () {
    final manifest = File('windows/runner/runner.exe.manifest')
        .readAsStringSync();
    final win32Window = File('windows/runner/win32_window.cpp')
        .readAsStringSync();

    expect(manifest, contains('PerMonitorV2'));
    expect(manifest, isNot(contains('>unaware<')));
    expect(win32Window, contains('FlutterDesktopGetDpiForMonitor'));
    expect(win32Window, contains('Scale(size.width, scale_factor)'));
  });

  test(
    'windows runner gates startup with native cover and first-frame handoff',
    () {
      final flutterWindow = File('windows/runner/flutter_window.cpp')
          .readAsStringSync();
      final win32Window = File('windows/runner/win32_window.cpp')
          .readAsStringSync();

      expect(flutterWindow, isNot(contains('#ifndef NDEBUG')));
      expect(
        flutterWindow,
        contains('std::make_unique<flutter::FlutterViewController>'),
      );
      expect(flutterWindow, contains('SetChildContent('));
      expect(flutterWindow, contains('CreateWindowEx(0, L"STATIC"'));
      expect(flutterWindow, contains('startup_cover_'));
      expect(flutterWindow, contains('WS_CHILD | WS_VISIBLE'));
      expect(flutterWindow, contains('SetNextFrameCallback([&]()'));
      expect(flutterWindow, contains('this->Show();'));
      expect(flutterWindow, contains('flutter_controller_->ForceRedraw();'));
      expect(
        flutterWindow,
        contains('SetTimer(GetHandle(), kRemoveStartupCoverTimer'),
      );
      expect(
        flutterWindow,
        contains('SetTimer(GetHandle(), kStartupCoverFallbackTimer'),
      );
      expect(
        flutterWindow,
        contains('SetTimer(GetHandle(), kStartupRedrawBurstTimer'),
      );
      expect(flutterWindow, contains('RemoveStartupCover();'));
      expect(flutterWindow, contains('StartFlutterRedrawBurst();'));
      expect(flutterWindow, contains('RedrawFlutterContent();'));
      expect(flutterWindow, contains('SetWindowPos(flutter_window'));
      expect(flutterWindow, contains('InvalidateRect(flutter_window'));
      expect(flutterWindow, contains('UpdateWindow(flutter_window)'));
      expect(flutterWindow, isNot(contains('this->Show(false);')));
      expect(win32Window, isNot(contains('SWP_HIDEWINDOW')));
    },
  );

  test('app shell respects system theme before preferences load', () {
    final appShell = File('lib/app/orlin_app.dart').readAsStringSync();

    expect(appShell, contains('?? ThemeMode.system'));
    expect(appShell, isNot(contains('?? ThemeMode.dark')));
  });

  test('app shell suppresses automatic desktop edge scrollbars', () {
    final appShell = File('lib/app/orlin_app.dart').readAsStringSync();

    expect(appShell, contains('scrollBehavior: const _OrlinScrollBehavior()'));
    expect(appShell, contains('Widget buildScrollbar('));
    expect(appShell, contains('return child;'));
  });

  test('windows runner resizes hosted Flutter content and startup cover', () {
    final win32WindowHeader = File('windows/runner/win32_window.h')
        .readAsStringSync();
    final win32Window = File('windows/runner/win32_window.cpp')
        .readAsStringSync();
    final flutterWindowHeader = File('windows/runner/flutter_window.h')
        .readAsStringSync();
    final flutterWindow = File('windows/runner/flutter_window.cpp')
        .readAsStringSync();

    // Regression guard for the startup bug where the Flutter child HWND painted
    // only a top-left rectangle while the rest of the Win32 host stayed black.
    // Revisit this if the Windows runner lifecycle changes upstream.
    expect(win32WindowHeader, contains('bool Show();'));
    expect(win32Window, contains('bool Win32Window::Show()'));
    expect(win32Window, contains('case WM_SIZE:'));
    expect(win32Window, contains('MoveWindow(child_content_'));
    expect(flutterWindowHeader, contains('void ResizeStartupCover();'));
    expect(flutterWindow, contains('ResizeStartupCover();'));
    expect(flutterWindow, contains('SetWindowPos(startup_cover_'));
    expect(flutterWindow, contains('SetWindowPos(flutter_window'));
    expect(flutterWindow, contains('SWP_SHOWWINDOW'));
  });

  test(
    'windows runner clamps WM_DPICHANGED rect to the target monitor work area',
    () {
      final win32Window = File('windows/runner/win32_window.cpp')
          .readAsStringSync();

      // Regression guard for the bug where the app jumped halfway across the
      // screen after sleep/lock + wake with an external monitor connected.
      // Windows can suggest a WM_DPICHANGED rect computed against transient
      // monitor topology; blindly applying it via SetWindowPos can straddle
      // two monitors. Revisit this if the Windows runner lifecycle changes
      // upstream.
      expect(win32Window, contains('RECT ClampRectToMonitorWorkArea('));
      expect(win32Window, contains('MonitorFromRect('));
      expect(win32Window, contains('GetMonitorInfo('));

      final dpiChangedCase = _extractCaseBlock(win32Window, 'WM_DPICHANGED');
      expect(
        dpiChangedCase,
        contains('ClampRectToMonitorWorkArea('),
        reason:
            'WM_DPICHANGED must clamp the suggested rect before moving '
            'the window.',
      );
      expect(
        dpiChangedCase,
        isNot(contains('SetWindowPos(hwnd, nullptr, newRectSize->left')),
        reason:
            'WM_DPICHANGED must not apply the raw OS-suggested rect '
            'without clamping it to the monitor work area.',
      );
    },
  );

  test(
    'windows runner paints dark launch background before Flutter is ready',
    () {
      final win32Window = File('windows/runner/win32_window.cpp')
          .readAsStringSync();

      expect(
        win32Window,
        contains('kStartupBackgroundColor = RGB(15, 21, 18)'),
      );
      expect(win32Window, contains('case WM_ERASEBKGND:'));
      expect(win32Window, contains('case WM_PAINT:'));
      expect(
        win32Window,
        contains('CreateSolidBrush(kStartupBackgroundColor)'),
      );
      expect(win32Window, contains('FillRect(reinterpret_cast<HDC>(wparam)'));
    },
  );
}

/// Extracts the source text of a `case <caseLabel>:` block from a switch
/// statement, from the case label up to the next `case` at the same
/// indentation (or the end of the switch, whichever comes first).
String _extractCaseBlock(String source, String caseLabel) {
  final marker = 'case $caseLabel:';
  final start = source.indexOf(marker);
  expect(
    start,
    greaterThanOrEqualTo(0),
    reason: 'Expected to find `$marker` in the source.',
  );

  final searchFrom = start + marker.length;
  final nextCase = source.indexOf('\n    case ', searchFrom);
  final switchEnd = source.indexOf('\n  }', searchFrom);
  final candidates = [nextCase, switchEnd].where((index) => index != -1);
  expect(
    candidates,
    isNotEmpty,
    reason: 'Could not find end of `$caseLabel` block.',
  );

  final end = candidates.reduce((a, b) => a < b ? a : b);
  return source.substring(start, end);
}
