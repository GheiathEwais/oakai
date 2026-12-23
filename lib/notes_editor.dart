import 'dart:async';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import 'connections.dart' show Data, friendly;
import 'session.dart';

class NotesEditor extends StatefulWidget {
  const NotesEditor({
    required this.session,
    this.note,
    this.folderId,
    super.key,
  });

  final Session session;
  final Data? note;
  final String? folderId;

  @override
  State<NotesEditor> createState() => _NotesEditorState();
}

class _NotesEditorState extends State<NotesEditor> {
  late final _title = TextEditingController(text: widget.note?['title'] as String? ?? '');
  late final _content = TextEditingController(text: widget.note?['content'] as String? ?? '');
  final _undoStack = <_Snapshot>[];
  final _redoStack = <_Snapshot>[];
  bool _dirty = false;
  bool _revising = false;
  String? _proposed;
  String? _error;

  @override
  void initState() {
    super.initState();
    _pushUndo(initial: true);
    _title.addListener(_onEdit);
    _content.addListener(_onEdit);
  }

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    super.dispose();
  }

  void _onEdit() {
    if (!_dirty) setState(() => _dirty = true);
  }

  void _pushUndo({bool initial = false}) {
    if (!initial) _redoStack.clear();
    _undoStack.add(_Snapshot(_title.text, _content.text, _content.selection));
    if (_undoStack.length > 50) _undoStack.removeAt(0);
  }

  void _undo() {
    if (_undoStack.length <= 1) return;
    _redoStack.add(_undoStack.removeLast());
    final snap = _undoStack.last;
    _title.text = snap.title;
    _content.value = TextEditingValue(text: snap.content, selection: snap.selection);
    setState(() {});
  }

  void _redo() {
    if (_redoStack.isEmpty) return;
    final snap = _redoStack.removeLast();
    _undoStack.add(snap);
    _title.text = snap.title;
    _content.value = TextEditingValue(text: snap.content, selection: snap.selection);
    setState(() {});
  }

  Future<void> _save() async {
    final title = _title.text.trim();
    if (title.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Enter a title for your note')),
      );
      return;
    }
    _pushUndo();
    try {
      final note = <String, dynamic>{
        'id': widget.note?['id'] ?? 'note-${DateTime.now().millisecondsSinceEpoch}',
        'title': title,
        'content': _content.text,
        'updated': DateTime.now().millisecondsSinceEpoch,
        'folderId': widget.folderId ?? widget.note?['folderId'],
      };
      await widget.session.saveNote(note);
      if (mounted) {
        setState(() => _dirty = false);
        Navigator.pop(context, note);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendly(e))),
        );
      }
    }
  }

  Future<void> _requestRevision() async {
    final model = widget.session.selected;
    if (model == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Select a model to request revisions')),
      );
      return;
    }
    final content = _content.text.trim();
    if (content.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Write some content first')),
      );
      return;
    }
    setState(() {
      _revising = true;
      _error = null;
      _proposed = null;
    });
    try {
      final buffer = StringBuffer();
      final local = widget.session.device
          .where((c) => c['id'] == model.connection)
          .firstOrNull;
      await for (final chunk in widget.session.gateway.generate(
        model,
        [
          {
            'role': 'user',
            'text': 'Please revise and improve this text. Return only the revised text, no explanations:\n\n$content',
          },
        ],
        local,
      )) {
        if (chunk['text'] != null) buffer.write(chunk['text']);
      }
      if (mounted) {
        setState(() {
          _proposed = buffer.toString().trim();
          _revising = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = friendly(e);
          _revising = false;
        });
      }
    }
  }

  void _acceptRevision() {
    if (_proposed == null) return;
    _pushUndo();
    _content.text = _proposed!;
    setState(() {
      _proposed = null;
      _dirty = true;
    });
  }

  void _rejectRevision() {
    setState(() => _proposed = null);
  }

  Future<bool> _onWillPop() async {
    if (!_dirty) return true;
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Discard changes?'),
        content: const Text('You have unsaved changes.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Discard'),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isNew = widget.note == null;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop && await _onWillPop() && mounted) Navigator.pop(context);
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(isNew ? 'New note' : 'Edit note'),
          actions: [
            IconButton(
              icon: const Icon(Icons.undo_rounded),
              tooltip: 'Undo',
              onPressed: _undoStack.length > 1 ? _undo : null,
            ),
            IconButton(
              icon: const Icon(Icons.redo_rounded),
              tooltip: 'Redo',
              onPressed: _redoStack.isNotEmpty ? _redo : null,
            ),
            IconButton(
              icon: const Icon(Icons.auto_fix_high_rounded),
              tooltip: 'AI revision',
              onPressed: _revising ? null : _requestRevision,
            ),
            IconButton(
              icon: const Icon(Icons.check_rounded),
              tooltip: 'Save',
              onPressed: _dirty ? _save : null,
            ),
          ],
        ),
        body: _proposed != null
            ? _revisionView(colors)
            : _editorView(colors),
      ),
    );
  }

  Widget _editorView(ColorScheme colors) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: TextField(
            controller: _title,
            style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            decoration: const InputDecoration(
              hintText: 'Title',
              border: InputBorder.none,
            ),
            onSubmitted: (_) => FocusScope.of(context).nextFocus(),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: _content,
              maxLines: null,
              expands: true,
              textAlignVertical: TextAlignVertical.top,
              style: const TextStyle(fontSize: 16, height: 1.5),
              decoration: const InputDecoration(
                hintText: 'Start writing...',
                border: InputBorder.none,
              ),
            ),
          ),
        ),
        if (_revising)
          const LinearProgressIndicator()
        else if (_error != null)
          Container(
            padding: const EdgeInsets.all(12),
            color: colors.errorContainer,
            child: Row(
              children: [
                Icon(Icons.error_outline, color: colors.onErrorContainer),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _error!,
                    style: TextStyle(color: colors.onErrorContainer),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(() => _error = null),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _revisionView(ColorScheme colors) {
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Icon(Icons.auto_fix_high_rounded, color: colors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  'AI revision',
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: Row(
            children: [
              Expanded(
                child: _comparePane(
                  colors,
                  'Original',
                  _content.text,
                  colors.surfaceContainerLow,
                ),
              ),
              Container(width: 1, color: colors.outlineVariant),
              Expanded(
                child: _comparePane(
                  colors,
                  'Revised',
                  _proposed!,
                  colors.primaryContainer.withValues(alpha: .3),
                ),
              ),
            ],
          ),
        ),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: colors.surfaceContainerHighest,
            border: Border(top: BorderSide(color: colors.outlineVariant)),
          ),
          child: Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _rejectRevision,
                  icon: const Icon(CupertinoIcons.xmark),
                  label: const Text('Reject'),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton.icon(
                  onPressed: _acceptRevision,
                  icon: const Icon(CupertinoIcons.checkmark_alt),
                  label: const Text('Accept'),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _comparePane(ColorScheme colors, String label, String text, Color bg) {
    return Container(
      color: bg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: colors.onSurfaceVariant,
              ),
            ),
          ),
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
              child: SelectableText(
                text,
                style: TextStyle(
                  fontSize: 15,
                  height: 1.5,
                  color: colors.onSurface,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _Snapshot {
  const _Snapshot(this.title, this.content, this.selection);
  final String title;
  final String content;
  final TextSelection selection;
}
