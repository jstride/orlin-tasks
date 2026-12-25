import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:orlin_tasks/app/startup/startup_providers.dart';
import 'package:orlin_tasks/features/tasks/application/attachment_transfer.dart';
import 'package:orlin_tasks/features/tasks/domain/task_attachment.dart';

/// Used inside the same scrolling surface on phones and desktops.
class TaskAttachmentList extends ConsumerStatefulWidget {
  const TaskAttachmentList({super.key, required this.attachments});

  final List<TaskAttachment> attachments;

  @override
  ConsumerState<TaskAttachmentList> createState() => _TaskAttachmentListState();
}

class _TaskAttachmentListState extends ConsumerState<TaskAttachmentList> {
  static const _pageSize = 20;
  var _visible = _pageSize;
  AttachmentCancellation? _transfer;
  int? _active;
  bool _downloading = false;
  AttachmentFailure? _failure;
  bool _saved = false;

  @override
  void dispose() {
    _transfer?.cancel();
    super.dispose();
  }

  Future<void> _save(int index) async {
    if (_transfer != null) return;
    final cancellation = AttachmentCancellation();
    setState(() {
      _transfer = cancellation;
      _active = index;
      _downloading = widget.attachments[index] is LinkedTaskAttachment;
      _failure = null;
      _saved = false;
    });
    try {
      _saved = await ref
          .read(attachmentTransferProvider)
          .save(
            widget.attachments[index],
            number: index + 1,
            cancellation: cancellation,
            onChoosingDestination: () {
              // A slow download may finish after the user has switched
              // windows. Never open a picker over another application.
              if (!mounted ||
                  ModalRoute.of(context)?.isCurrent == false ||
                  WidgetsBinding.instance.lifecycleState !=
                      AppLifecycleState.resumed) {
                cancellation.cancel();
                return;
              }
              setState(() => _downloading = false);
            },
          );
    } on AttachmentFailure catch (failure) {
      if (failure != AttachmentFailure.cancelled) _failure = failure;
    } finally {
      if (mounted) setState(() => _transfer = null);
    }
  }

  String? get _feedback {
    if (_transfer != null) return _downloading ? 'Downloading…' : 'Saving…';
    return switch (_failure) {
      AttachmentFailure.tooLarge => 'This file exceeds the 10 MB save limit.',
      AttachmentFailure.unsafeLink =>
        'Download blocked. Check the file link with its sender.',
      AttachmentFailure.downloadFailed =>
        'Download failed. Check the link and your connection, then try again.',
      AttachmentFailure.saveFailed =>
        'Couldn’t save the file. Try another location.',
      AttachmentFailure.unavailable =>
        'Couldn’t read the file. Ask the sender for another copy.',
      AttachmentFailure.cancelled => null,
      null => _saved ? 'File saved.' : null,
    };
  }

  @override
  Widget build(BuildContext context) {
    final attachments = widget.attachments;
    return PopScope(
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _transfer?.cancel();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (index, file) in attachments.take(_visible).indexed) ...[
            if (index > 0) const Divider(height: 32),
            _AttachmentRow(
              key: ObjectKey(file),
              file: file,
              label: file.name ?? 'Attachment ${index + 1}',
              onSave: _transfer == null ? () => _save(index) : null,
              onCancel: _active == index && _downloading
                  ? _transfer?.cancel
                  : null,
              feedback: _active == index ? _feedback : null,
              hasError: _active == index && _failure != null,
            ),
          ],
          if (attachments.length > _visible)
            TextButton(
              onPressed: () => setState(() => _visible += _pageSize),
              child: const Text('Show more attachments'),
            ),
        ],
      ),
    );
  }
}

class _AttachmentRow extends StatefulWidget {
  const _AttachmentRow({
    super.key,
    required this.file,
    required this.label,
    required this.onSave,
    required this.onCancel,
    required this.feedback,
    required this.hasError,
  });

  final TaskAttachment file;
  final String label;
  final VoidCallback? onSave;
  final VoidCallback? onCancel;
  final String? feedback;
  final bool hasError;

  @override
  State<_AttachmentRow> createState() => _AttachmentRowState();
}

class _AttachmentRowState extends State<_AttachmentRow> {
  String? _preview;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final file = widget.file;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(widget.label, style: theme.textTheme.titleMedium),
        const SizedBox(height: 4),
        Text(
          switch (file) {
            InlineTaskAttachment(:final byteLength) =>
              '${file.mediaType} · $byteLength ${byteLength == 1 ? 'byte' : 'bytes'}',
            LinkedTaskAttachment(:final host) => 'Linked file · $host',
            UnavailableTaskAttachment() => 'Unsupported attachment',
          },
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        if (file is LinkedTaskAttachment && !file.isSecure) ...[
          const SizedBox(height: 4),
          Text(
            'This download uses an unencrypted connection.',
            style: theme.textTheme.bodyMedium,
          ),
        ],
        if (file is InlineTaskAttachment &&
            file.byteLength > maxAttachmentBytes) ...[
          const SizedBox(height: 4),
          Text(
            'This file exceeds the 10 MB save limit.',
            style: theme.textTheme.bodyMedium,
          ),
        ] else if (file is! UnavailableTaskAttachment) ...[
          const SizedBox(height: 8),
          _actions(),
        ],
        if (_preview case final preview?) ...[
          const SizedBox(height: 8),
          SelectableText(preview, style: theme.textTheme.bodyMedium),
        ],
      ],
    );
  }

  Widget _feedback(BuildContext context, String message) {
    final theme = Theme.of(context);
    final text = Semantics(
      container: true,
      liveRegion: true,
      child: Text(
        message,
        semanticsLabel: '${widget.label}. $message',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: widget.hasError
              ? theme.colorScheme.error
              : theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
    // Allow the same space for the longest action pair (Cancel + Download)
    // on every file. When stacked, feedback still starts under the filename.
    return LayoutBuilder(
      builder: (context, constraints) {
        final labelSize = theme.textTheme.labelLarge!.fontSize!;
        final scale =
            MediaQuery.textScalerOf(context).scale(labelSize) / labelSize;
        final ownLine = widget.hasError || constraints.maxWidth < 320 * scale;
        return SizedBox(width: ownLine ? double.infinity : null, child: text);
      },
    );
  }

  Widget _actions() {
    final file = widget.file;
    final action = file is LinkedTaskAttachment ? 'Download' : 'Save';
    final feedback = widget.feedback;
    // Keep the transfer button on the same edge as Close, even when the
    // file has a preview or the system save picker is open.
    return OverflowBar(
      alignment: feedback == null
          ? MainAxisAlignment.end
          : MainAxisAlignment.spaceBetween,
      overflowAlignment: OverflowBarAlignment.end,
      spacing: 12,
      overflowSpacing: 8,
      children: [
        if (feedback != null) _feedback(context, feedback),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.end,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (file is InlineTaskAttachment && file.canPreview)
              TextButton(
                onPressed: () => setState(() {
                  _preview = _preview == null
                      ? file.previewText() ?? 'Text preview unavailable'
                      : null;
                }),
                child: Text(
                  _preview == null ? 'Preview text' : 'Hide preview',
                  semanticsLabel: _preview == null
                      ? 'Preview text from ${widget.label}'
                      : 'Hide preview of ${widget.label}',
                ),
              ),
            if (widget.onCancel != null)
              TextButton(
                key: const ValueKey('cancel-download'),
                onPressed: widget.onCancel,
                child: Text(
                  'Cancel',
                  semanticsLabel: 'Cancel download of ${widget.label}',
                ),
              ),
            TextButton(
              onPressed: widget.onSave,
              child: Text(action, semanticsLabel: '$action ${widget.label}'),
            ),
          ],
        ),
      ],
    );
  }
}
