import 'package:material_ui/material_ui.dart';
import 'package:orlin_tasks/features/tasks/domain/task_attachment.dart';

/// Used inside the same scrolling surface on phones and desktops.
class TaskAttachmentList extends StatefulWidget {
  const TaskAttachmentList({super.key, required this.attachments});

  final List<TaskAttachment> attachments;

  @override
  State<TaskAttachmentList> createState() => _TaskAttachmentListState();
}

class _TaskAttachmentListState extends State<TaskAttachmentList> {
  static const _pageSize = 20;
  var _visible = _pageSize;

  @override
  Widget build(BuildContext context) {
    final attachments = widget.attachments;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (index, file) in attachments.take(_visible).indexed) ...[
          if (index > 0) const Divider(height: 32),
          Text(
            file.name ?? 'Attachment ${index + 1}',
            style: theme.textTheme.titleMedium,
          ),
          const SizedBox(height: 4),
          Text(
            switch (file) {
              InlineTaskAttachment(:final byteLength) =>
                '${file.mediaType} · $byteLength ${byteLength == 1 ? 'byte' : 'bytes'}',
              LinkedTaskAttachment(:final host) => 'Linked file · $host',
              UnavailableTaskAttachment() => 'Unsupported attachment',
            },
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          if (file is InlineTaskAttachment && file.canPreview)
            _TextPreview(
              key: ObjectKey(file),
              file: file,
              label: file.name ?? 'Attachment ${index + 1}',
            ),
        ],
        if (attachments.length > _visible)
          TextButton(
            onPressed: () => setState(() => _visible += _pageSize),
            child: const Text('Show more attachments'),
          ),
      ],
    );
  }
}

class _TextPreview extends StatefulWidget {
  const _TextPreview({super.key, required this.file, required this.label});

  final InlineTaskAttachment file;
  final String label;

  @override
  State<_TextPreview> createState() => _TextPreviewState();
}

class _TextPreviewState extends State<_TextPreview> {
  String? _preview;

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton(
          onPressed: () => setState(() {
            _preview = preview == null
                ? widget.file.previewText() ?? 'Text preview unavailable'
                : null;
          }),
          child: Text(
            preview == null ? 'Preview text' : 'Hide preview',
            semanticsLabel: preview == null
                ? 'Preview text from ${widget.label}'
                : 'Hide preview of ${widget.label}',
          ),
        ),
        if (preview != null)
          SelectableText(
            preview,
            style: Theme.of(context).textTheme.bodyMedium,
          ),
      ],
    );
  }
}
