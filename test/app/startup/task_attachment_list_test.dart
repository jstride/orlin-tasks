import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:orlin_tasks/app/startup/startup_providers.dart';
import 'package:orlin_tasks/app/startup/task_attachment_list.dart';
import 'package:orlin_tasks/app/theme/app_theme.dart';
import 'package:orlin_tasks/features/tasks/application/attachment_transfer.dart';
import 'package:orlin_tasks/features/tasks/domain/task_attachment.dart';

void main() {
  late _Files files;

  setUpAll(() async {
    // Use the app's label widths when checking wrapping and alignment.
    await (FontLoader('OrlinRoboto')
          ..addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'))
          ..addFont(rootBundle.load('assets/fonts/Roboto-Medium.ttf')))
        .load();
  });

  Future<void> showList(
    WidgetTester tester, {
    double width = 300,
    double textScale = 1,
    bool includeBinary = false,
    ThemeData? theme,
  }) async {
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    files = _Files();
    final entries = [
      InlineTaskAttachment(
        name: 'Notes.txt',
        mediaType: 'text/plain',
        byteLength: 2,
        readBytes: () => Uint8List.fromList('Hi'.codeUnits),
      ),
      if (includeBinary)
        InlineTaskAttachment(
          name: 'Sample.bin',
          mediaType: 'application/octet-stream',
          byteLength: 3,
          readBytes: () => Uint8List.fromList([0, 1, 2]),
        ),
      LinkedTaskAttachment(
        name: null,
        mediaType: 'application/octet-stream',
        downloadUri: Uri.parse('http://files.example.test/path?secret=1'),
      ),
      const UnavailableTaskAttachment(name: null, mediaType: 'text/plain'),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          attachmentTransferProvider.overrideWithValue(
            AttachmentTransfer(downloader: files, saver: files),
          ),
        ],
        child: MaterialApp(
          theme: theme ?? OrlinTheme.dark,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: width,
                child: MediaQuery(
                  data: MediaQueryData(
                    textScaler: TextScaler.linear(textScale),
                  ),
                  child: SingleChildScrollView(
                    child: TaskAttachmentList(attachments: entries),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Download'), findsOneWidget);
    expect(find.text('Save'), findsNWidgets(includeBinary ? 2 : 1));
    expect(find.textContaining('unencrypted'), findsOneWidget);
    expect(find.textContaining('secret'), findsNothing);
    expect(find.text('Unsupported attachment'), findsOneWidget);
    expect(files.started, isFalse);
    expect(files.saved, isEmpty);
  }

  Future<void> tap(WidgetTester tester, String label) async {
    final button = find.text(label);
    await tester.ensureVisible(button);
    await tester.tap(button);
    await tester.pumpAndSettle();
  }

  testWidgets(
    'desktop transfer buttons stay aligned through picking and saving',
    (tester) async {
      // The 500dp attachment dialog has 24dp padding on each side.
      await showList(tester, width: 452, includeBinary: true);
      final list = find.byType(TaskAttachmentList);
      final bounds = tester.getRect(list);
      final saves = find.widgetWithText(TextButton, 'Save');
      final download = find.widgetWithText(TextButton, 'Download');
      final preview = find.widgetWithText(TextButton, 'Preview text');
      final original = [
        saves.first,
        saves.last,
        download,
        preview,
      ].map(tester.getRect).toList();
      expect(original[0].center.dy, original[3].center.dy);
      expect(original[0].left - original[3].right, 8);
      for (final button in original.take(3)) {
        expect(button.right, bounds.right);
      }

      void expectStable() {
        expect(tester.getRect(list), bounds);
        expect(
          [saves.first, saves.last, download, preview].map(tester.getRect),
          original,
        );
      }

      for (final (index, name) in ['Notes.txt', 'Sample.bin'].indexed) {
        final picker = files.picker = Completer<bool>();
        await tester.tap(saves.at(index));
        await tester.pumpAndSettle();
        expectStable();
        expect(tester.widget<TextButton>(saves.at(index)).enabled, isFalse);
        expect(tester.widget<TextButton>(download).enabled, isFalse);
        final saving = find.text('Saving…');
        expect(tester.getTopLeft(saving).dx, bounds.left);
        expect(tester.getCenter(saving).dy, original[index].center.dy);
        expect(
          tester.getSemantics(saving),
          isSemantics(isLiveRegion: true, label: '$name. Saving…'),
        );
        picker.complete(true);
        await tester.pumpAndSettle();
        expectStable();
        final saved = find.text('File saved.');
        expect(tester.getTopLeft(saved).dx, bounds.left);
        expect(tester.getCenter(saved).dy, original[index].center.dy);
        expect(
          tester.getSemantics(saved),
          isSemantics(isLiveRegion: true, label: '$name. File saved.'),
        );
      }

      final picker = files.picker = Completer<bool>();
      await tap(tester, 'Download');
      expectStable();
      expect(tester.getCenter(find.text('Cancel')).dy, original[2].center.dy);
      expect(
        tester.getCenter(find.text('Downloading…')).dy,
        original[2].center.dy,
      );
      files.result.complete(Uint8List(2));
      await tester.pumpAndSettle();
      expectStable();
      expect(find.text('Cancel'), findsNothing);
      expect(tester.getCenter(find.text('Saving…')).dy, original[2].center.dy);
      picker.complete(true);
      await tester.pumpAndSettle();
      expectStable();
      expect(
        tester.getCenter(find.text('File saved.')).dy,
        original[2].center.dy,
      );
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets('compact large text wraps controls and keeps errors readable', (
    tester,
  ) async {
    await showList(tester, width: 240, textScale: 2, theme: OrlinTheme.light);
    final bounds = tester.getRect(find.byType(TaskAttachmentList));
    final save = tester.getRect(find.widgetWithText(TextButton, 'Save'));
    final preview = tester.getRect(
      find.widgetWithText(TextButton, 'Preview text'),
    );
    expect(save.top, greaterThanOrEqualTo(preview.bottom + 8));
    expect(save.right, bounds.right);
    expect(preview.right, bounds.right);
    expect(save.height, greaterThanOrEqualTo(48));
    await tap(tester, 'Download');
    final cancel = tester.getRect(find.widgetWithText(TextButton, 'Cancel'));
    final download = tester.getRect(
      find.widgetWithText(TextButton, 'Download'),
    );
    final progress = tester.getRect(find.text('Downloading…'));
    expect(progress.left, bounds.left);
    expect(progress.bottom, lessThan(cancel.top));
    expect(cancel.height, greaterThanOrEqualTo(48));
    expect(download.top, greaterThanOrEqualTo(cancel.bottom + 8));
    expect(download.right, bounds.right);
    files.result.completeError(AttachmentFailure.downloadFailed);
    await tester.pumpAndSettle();
    final error = find.textContaining('Download failed.');
    await tester.ensureVisible(error);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(error).dx, bounds.left);
    expect(
      tester.getBottomRight(error).dy,
      lessThan(tester.getTopLeft(find.text('Download')).dy),
    );
    expect(tester.getSemantics(error), isSemantics(isLiveRegion: true));
    expect(find.textContaining('secret'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('preview and save stay offline and keep the preview visible', (
    tester,
  ) async {
    await showList(tester);
    await tap(tester, 'Preview text');
    expect(find.text('Hi'), findsOneWidget);
    expect(files.saved, isEmpty);
    await tap(tester, 'Save');
    expect(files.saved, ['Notes.txt']);
    expect(files.bytes, 'Hi'.codeUnits);
    expect(files.started, isFalse);
    expect(find.text('Hi'), findsOneWidget);
    expect(find.text('File saved.'), findsOneWidget);
    files.dismiss = true;
    await tap(tester, 'Save');
    expect(find.text('File saved.'), findsNothing);
  });

  testWidgets('a download needs a tap and opens the picker only on success', (
    tester,
  ) async {
    await showList(tester);
    await tap(tester, 'Download');
    expect(files.started, isTrue);
    expect(files.saved, isEmpty);
    expect(find.text('Downloading…'), findsOneWidget);
    files.result.complete(Uint8List.fromList([0, 255]));
    await tester.pumpAndSettle();
    expect(files.saved, ['attachment-2.bin']);
    expect(files.bytes, [0, 255]);
    expect(find.text('File saved.'), findsOneWidget);
  });

  testWidgets('a backgrounded download needs a new tap after resume', (
    tester,
  ) async {
    await showList(tester);
    await tap(tester, 'Download');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    try {
      files.result.complete(Uint8List(3));
      await tester.pumpAndSettle();
      expect(files.saved, isEmpty);
      expect(find.text('File saved.'), findsNothing);
      expect(find.text('Download'), findsOneWidget);
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    await tester.pumpAndSettle();
    expect(files.saved, isEmpty);
    await tap(tester, 'Download');
    expect(files.saved, ['attachment-2.bin']);
    expect(find.text('File saved.'), findsOneWidget);
  });

  testWidgets('a denied save keeps the preview and permits a private retry', (
    tester,
  ) async {
    await showList(tester);
    await tap(tester, 'Preview text');
    final picker = files.picker = Completer<bool>();
    await tap(tester, 'Save');
    // A native document picker can take focus before reporting an error.
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    try {
      picker.completeError(
        PlatformException(
          code: 'permission_denied',
          message: 'Cannot write content://private-folder/Notes.txt',
        ),
      );
      await tester.pumpAndSettle();
    } finally {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    await tester.pumpAndSettle();
    expect(find.textContaining('Try another location.'), findsOneWidget);
    expect(find.textContaining('private-folder'), findsNothing);
    expect(find.text('File saved.'), findsNothing);
    expect(find.text('Hi'), findsOneWidget);

    files.picker = null;
    await tap(tester, 'Save');
    expect(files.saved, ['Notes.txt', 'Notes.txt']);
    expect(files.bytes, 'Hi'.codeUnits);
    expect(files.started, isFalse);
    expect(find.textContaining('Try another location.'), findsNothing);
    expect(find.text('File saved.'), findsOneWidget);
  });

  for (final close in [true, false]) {
    testWidgets('cancel a download with close=$close', (tester) async {
      await showList(tester);
      await tap(tester, 'Download');
      if (close) {
        await tester.pumpWidget(const SizedBox.shrink());
      } else {
        await tap(tester, 'Cancel');
      }
      expect(files.cancellation.isCancelled, isTrue);
      files.result.complete(Uint8List(2));
      await tester.pumpAndSettle();
      expect(files.saved, isEmpty);
      expect(find.text('File saved.'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('failed downloads leave a private error and allow retry', (
    tester,
  ) async {
    await showList(tester);
    await tap(tester, 'Download');
    files.result.completeError(AttachmentFailure.downloadFailed);
    await tester.pumpAndSettle();
    expect(find.textContaining('Download failed.'), findsOneWidget);
    expect(find.textContaining('secret'), findsNothing);
    expect(find.text('Download'), findsOneWidget);
    expect(files.saved, isEmpty);
  });
}

class _Files implements AttachmentDownloader, AttachmentSaver {
  final result = Completer<Uint8List>();
  Completer<bool>? picker;
  bool started = false;
  bool dismiss = false;
  late AttachmentCancellation cancellation;
  final saved = <String>[];
  Uint8List? bytes;

  @override
  Future<Uint8List> download(Uri uri, AttachmentCancellation cancellation) {
    this.cancellation = cancellation;
    started = true;
    return result.future;
  }

  @override
  Future<bool> save(String suggestedName, Uint8List bytes) async {
    saved.add(suggestedName);
    this.bytes = bytes;
    return picker?.future ?? !dismiss;
  }
}
