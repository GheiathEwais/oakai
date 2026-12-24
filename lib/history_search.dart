import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:material_ui/material_ui.dart';

import 'session.dart';
import 'notes_editor.dart';

enum _Scope { all, chats, documents, notes }
enum _ItemType { document, note, chat }

class HistorySearch extends StatefulWidget {
  const HistorySearch({
    required this.session,
    this.library = false,
    this.currentOnly = false,
    super.key,
  });

  final Session session;
  final bool library;
  final bool currentOnly;

  @override
  State<HistorySearch> createState() => _HistorySearchState();
}

class _Result {
  const _Result(
    this.chat,
    this.title,
    this.text, {
    this.type = _ItemType.chat,
    this.updated,
    this.folderId,
    this.noteId,
  });
  final Data? chat;
  final String title;
  final String text;
  final _ItemType type;
  final int? updated;
  final String? folderId;
  final String? noteId;
  bool get document => type == _ItemType.document;
}

class _HistorySearchState extends State<HistorySearch> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  _Scope _scope = _Scope.all;
  RegExp? _match;

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _search(String value) {
    final query = value.trim();
    setState(() {
      if (query.isEmpty) _scope = _Scope.all;
      _match = query.isEmpty
          ? null
          : RegExp(RegExp.escape(query), caseSensitive: false, unicode: true);
    });
  }

  void _clear() {
    _input.clear();
    _search('');
    _focus.requestFocus();
  }

  String? _currentFolderId;

  Iterable<_Result> _files(Data? chat, List messages) sync* {
    for (final message in messages.reversed) {
      if (message is! Map || message['files'] is! List) continue;
      for (final file in message['files']) {
        if (file case {'name': String name, 'text': String text}) {
          // Documents belong to chats, not folders.
          if (widget.library && _currentFolderId != null) continue;
          if (_match == null ||
              _match!.hasMatch(name) ||
              _match!.hasMatch(text)) {
            yield _Result(chat, name, text, type: _ItemType.document);
          }
        }
      }
    }
  }

  Iterable<_Result> _notes() sync* {
    for (final note in widget.session.notes) {
      final title = note['title'] as String? ?? 'Untitled';
      final content = note['content'] as String? ?? '';
      final folderId = note['folderId'] as String?;
      if (_currentFolderId != null && folderId != _currentFolderId) continue;
      if (_match == null ||
          _match!.hasMatch(title) ||
          _match!.hasMatch(content)) {
        yield _Result(
          null,
          title,
          content,
          type: _ItemType.note,
          updated: note['updated'] as int?,
          folderId: folderId,
          noteId: note['id'] as String?,
        );
      }
    }
  }

  // Work only from the session snapshot. A temporary conversation has no
  // history record and is visible only through its own Library.
  Iterable<_Result> _results() sync* {
    if (widget.library && widget.currentOnly) {
      yield* _files(null, widget.session.turns);
      return;
    }
    final query = _match;
    if (!widget.library && query == null) return;

    // Include notes when in library mode or searching notes scope
    if (widget.library || _scope == _Scope.all || _scope == _Scope.notes) {
      yield* _notes();
    }

    for (final chat in widget.session.chats) {
      if (chat['archived'] == true) continue;
      final messages = chat['messages'] as List? ?? const [];
      if (!widget.library &&
          _scope != _Scope.documents &&
          _scope != _Scope.notes &&
          query != null) {
        final title = chat['title'] as String? ?? '';
        final texts = messages.reversed
            .whereType<Data>()
            .map((m) => m['text'])
            .whereType<String>();
        final match = texts.where(query.hasMatch).firstOrNull;
        if (match != null || query.hasMatch(title)) {
          yield _Result(
            chat,
            title,
            match ?? texts.firstOrNull ?? '',
            updated: chat['updated'] as int?,
          );
        }
      }
      if (_scope != _Scope.chats && _scope != _Scope.notes) {
        yield* _files(chat, messages);
      }
    }
  }

  void _open(_Result result) {
    if (result.type == _ItemType.note) {
      _openNote(result.noteId);
      return;
    }
    if (result.chat == null) {
      Navigator.pop(context);
      return;
    }
    // The chat could have changed on another device during a preview.
    final latest = widget.session.chats
        .where((c) => c['id'] == result.chat!['id'] && c['archived'] != true)
        .firstOrNull;
    if (latest == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('This chat is no longer in your history.'),
        ),
      );
      return;
    }
    Navigator.pop(context, latest);
  }

  Future<void> _openNote(String? noteId) async {
    if (noteId == null) return;
    final note = widget.session.notes.where((n) => n['id'] == noteId).firstOrNull;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => NotesEditor(
          session: widget.session,
          note: note,
          folderId: _currentFolderId,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _createNote() async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => NotesEditor(
          session: widget.session,
          folderId: _currentFolderId,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _createFolder() async {
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final input = TextEditingController();
        return AlertDialog(
          title: const Text('New folder'),
          content: TextField(
            controller: input,
            autofocus: true,
            decoration: const InputDecoration(
              hintText: 'Folder name',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, input.text.trim()),
              child: const Text('Create'),
            ),
          ],
        );
      },
    );
    if (name == null || name.isEmpty) return;
    try {
      await widget.session.saveFolder({
        'id': 'folder-${DateTime.now().millisecondsSinceEpoch}',
        'name': name,
        'updated': DateTime.now().millisecondsSinceEpoch,
      });
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendly(e))),
        );
      }
    }
  }

  Future<void> _moveToFolder(_Result item) async {
    if (item.noteId == null) return;
    final folders = widget.session.folders;
    final target = await showDialog<String?>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Move to folder'),
        children: [
          SimpleDialogOption(
            onPressed: () => Navigator.pop(ctx, ''),
            child: const Text('No folder'),
          ),
          for (final folder in folders)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(ctx, folder['id'] as String),
              child: Text(folder['name'] as String? ?? 'Untitled'),
            ),
        ],
      ),
    );
    if (target == null) return;
    final note = widget.session.notes.where((n) => n['id'] == item.noteId).firstOrNull;
    if (note == null) return;
    try {
      await widget.session.saveNote({
        ...note,
        'folderId': target.isEmpty ? null : target,
      });
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendly(e))),
        );
      }
    }
  }

  Future<void> _deleteNote(_Result item) async {
    if (item.noteId == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete note?'),
        content: Text('Delete "${item.title}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: Colors.red),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await widget.session.deleteNote(item.noteId!);
      if (mounted) setState(() {});
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(friendly(e))),
        );
      }
    }
  }

  Future<void> _preview(_Result result) async {
    _focus.unfocus();
    final open = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(34)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (context) => FractionallySizedBox(
        heightFactor: .96,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  children: [
                    const SizedBox(width: 48),
                    Expanded(
                      child: Text(
                        result.title,
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 17,
                          letterSpacing: -.3,
                        ),
                      ),
                    ),
                    _close(context),
                  ],
                ),
              ),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 12,
                  ),
                  children: [
                    // Render plain text even for Markdown so embedded images
                    // and links cannot initiate requests from the preview.
                    SelectableText(
                      result.text,
                      style: const TextStyle(fontSize: 16, height: 1.5),
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(50),
                  ),
                  onPressed: () => Navigator.pop(context, true),
                  child: Text(
                    result.chat == null ? 'Back to chat' : 'Open chat',
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    if (mounted && open == true) _open(result);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: widget.library
          ? colors.surfaceContainerHighest
          : colors.surface,
      body: SafeArea(
        bottom: false,
        minimum: EdgeInsets.only(top: widget.library ? 54 : 0),
        child: Material(
          color: colors.surface,
          borderRadius: BorderRadius.vertical(
            top: Radius.circular(widget.library ? 38 : 0),
          ),
          clipBehavior: Clip.antiAlias,
          child: SafeArea(
            top: false,
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 760),
                child: ListenableBuilder(
                  listenable: widget.session,
                  builder: (context, _) {
                    final results = _results().toList();
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (widget.library)
                          _header(context, 'Library')
                        else if (_match != null)
                          _tabs(colors),
                        Expanded(child: _body(colors, results)),
                        if (!widget.library ||
                            results.isNotEmpty ||
                            _input.text.isNotEmpty)
                          _searchBar(colors),
                      ],
                    );
                  },
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _body(ColorScheme colors, List<_Result> results) {
    if (!widget.library && _match == null) {
      return _empty(colors, CupertinoIcons.search, 'Search chats and files');
    }

    // Show folders first when in library mode without search and not in a folder
    final folders = widget.library && _match == null && _currentFolderId == null
        ? widget.session.folders
        : <Data>[];

    if (results.isEmpty && folders.isEmpty) {
      if (widget.session.loading) {
        return const Center(child: CircularProgressIndicator.adaptive());
      }
      if (_match == null) {
        return _empty(colors, CupertinoIcons.doc_text, 'No files yet');
      }
      return _empty(colors, CupertinoIcons.search, 'No results', reset: true);
    }

    final key = ValueKey((_scope, _match?.pattern, _currentFolderId));
    final useGrid = widget.library && _match == null && widget.session.libraryGridView;

    if (useGrid) {
      return LayoutBuilder(
        builder: (context, box) {
          final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
          final totalCount = folders.length + results.length;
          return GridView.builder(
            key: key,
            padding: const EdgeInsets.fromLTRB(16, 2, 16, 18),
            itemCount: totalCount,
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: (box.maxWidth / (165 * scale)).floor().clamp(1, 4),
              crossAxisSpacing: 14,
              mainAxisSpacing: 14,
              mainAxisExtent: 164 * scale.clamp(1, 2),
            ),
            itemBuilder: (_, index) {
              if (index < folders.length) {
                return _folderCard(colors, folders[index]);
              }
              return _card(colors, results[index - folders.length]);
            },
          );
        },
      );
    }

    final totalCount = folders.length + results.length;
    return ListView.builder(
      key: key,
      padding: const EdgeInsets.symmetric(vertical: 8),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      itemCount: totalCount,
      itemBuilder: (_, index) {
        if (index < folders.length) {
          return _folderRow(colors, folders[index]);
        }
        return _row(colors, results[index - folders.length]);
      },
    );
  }

  Widget _folderCard(ColorScheme colors, Data folder) {
    final name = folder['name'] as String? ?? 'Untitled';
    return Semantics(
      button: true,
      label: 'Folder: $name',
      child: Material(
        color: colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => setState(() => _currentFolderId = folder['id'] as String?),
          onLongPress: () => _showFolderOptions(folder),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.folder_rounded, size: 48, color: colors.primary),
                const SizedBox(height: 12),
                Text(
                  name,
                  maxLines: 2,
                  textAlign: TextAlign.center,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w500, fontSize: 14),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _folderRow(ColorScheme colors, Data folder) {
    final name = folder['name'] as String? ?? 'Untitled';
    return Semantics(
      button: true,
      label: 'Folder: $name',
      child: InkWell(
        onTap: () => setState(() => _currentFolderId = folder['id'] as String?),
        onLongPress: () => _showFolderOptions(folder),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(11),
                  color: colors.primaryContainer,
                ),
                child: Icon(Icons.folder_rounded, size: 22, color: colors.primary),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Text(
                  name,
                  style: TextStyle(
                    fontSize: 17,
                    letterSpacing: -.25,
                    color: colors.onSurface,
                  ),
                ),
              ),
              Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _showFolderOptions(Data folder) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.edit_rounded),
              title: const Text('Rename'),
              onTap: () => Navigator.pop(ctx, 'rename'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_rounded, color: Colors.red),
              title: const Text('Delete', style: TextStyle(color: Colors.red)),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'rename') {
      final newName = await showDialog<String>(
        context: context,
        builder: (ctx) {
          final input = TextEditingController(text: folder['name'] as String?);
          return AlertDialog(
            title: const Text('Rename folder'),
            content: TextField(
              controller: input,
              autofocus: true,
              decoration: const InputDecoration(border: OutlineInputBorder()),
              onSubmitted: (v) => Navigator.pop(ctx, v.trim()),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              FilledButton(
                onPressed: () => Navigator.pop(ctx, input.text.trim()),
                child: const Text('Rename'),
              ),
            ],
          );
        },
      );
      if (newName != null && newName.isNotEmpty && mounted) {
        await widget.session.saveFolder({...folder, 'name': newName});
        setState(() {});
      }
    } else if (action == 'delete') {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Delete folder?'),
          content: const Text('Notes in this folder will be moved out, not deleted.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: FilledButton.styleFrom(backgroundColor: Colors.red),
              child: const Text('Delete'),
            ),
          ],
        ),
      );
      if (confirmed == true && mounted) {
        await widget.session.deleteFolder(folder['id'] as String);
        setState(() {});
      }
    }
  }

  Widget _empty(
    ColorScheme colors,
    IconData icon,
    String title, {
    bool reset = false,
  }) {
    final what = widget.library || _scope == _Scope.documents
        ? 'documents'
        : _scope == _Scope.chats
        ? 'chats'
        : 'chats or documents';
    final muted = colors.onSurfaceVariant;
    final noFiles = widget.library && !reset;
    return Align(
      alignment: noFiles ? Alignment.center : const Alignment(0, -.44),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (reset)
              _tileIcon(colors, icon, filled: true)
            else
              Icon(icon, size: 28, color: muted),
            SizedBox(height: reset ? 12 : 18),
            Text(
              title,
              style: TextStyle(
                fontSize: 17,
                letterSpacing: -.3,
                color: noFiles ? muted : colors.onSurface,
              ),
            ),
            if (reset) ...[
              const SizedBox(height: 4),
              Text(
                'No $what found for “${_input.text.trim()}”',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
                style: TextStyle(color: muted, fontSize: 15),
              ),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _clear,
                child: const Text('Clear search'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _tabs(ColorScheme colors) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
    child: Row(
      children: [
        for (final scope in _Scope.values)
          Semantics(
            selected: _scope == scope,
            child: TextButton(
              style: TextButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 17),
                minimumSize: const Size(0, 42),
                backgroundColor: _scope == scope
                    ? colors.surfaceContainer
                    : Colors.transparent,
                foregroundColor: _scope == scope
                    ? colors.onSurface
                    : colors.onSurfaceVariant,
                textStyle: TextStyle(
                  fontSize: 17,
                  fontWeight: _scope == scope
                      ? FontWeight.w500
                      : FontWeight.w400,
                ),
              ),
              onPressed: () => setState(() => _scope = scope),
              child: Text(switch (scope) {
                _Scope.all => 'All',
                _Scope.chats => 'Chats',
                _Scope.documents => 'Documents',
                _Scope.notes => 'Notes',
              }),
            ),
          ),
      ],
    ),
  );

  Widget _tileIcon(ColorScheme colors, IconData icon, {bool filled = false}) =>
      Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(11),
          color: filled ? colors.surfaceContainer : null,
          border: filled ? null : Border.all(color: colors.outlineVariant),
        ),
        child: Icon(icon, size: 22, color: colors.onSurface),
      );

  IconData _iconFor(_ItemType type) => switch (type) {
    _ItemType.document => CupertinoIcons.doc_text,
    _ItemType.note => CupertinoIcons.pencil,
    _ItemType.chat => CupertinoIcons.chat_bubble,
  };

  String _labelFor(_ItemType type) => switch (type) {
    _ItemType.document => 'Document',
    _ItemType.note => 'Note',
    _ItemType.chat => 'Chat',
  };

  Widget _card(ColorScheme colors, _Result item) {
    final isNote = item.type == _ItemType.note;
    return Semantics(
      button: true,
      label: '${_labelFor(item.type)}: ${item.title}',
      child: Material(
        color: colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => isNote ? _open(item) : _preview(item),
          onLongPress: isNote ? () => _showNoteOptions(item) : null,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(
                    item.text,
                    maxLines: 5,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.35,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                ExcludeSemantics(
                  child: Row(
                    children: [
                      Icon(_iconFor(item.type), size: 17),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          item.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w500,
                            fontSize: 14,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _showNoteOptions(_Result item) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.folder_rounded),
              title: const Text('Move to folder'),
              onTap: () => Navigator.pop(ctx, 'move'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_rounded, color: Colors.red),
              title: const Text('Delete', style: TextStyle(color: Colors.red)),
              onTap: () => Navigator.pop(ctx, 'delete'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || action == null) return;
    if (action == 'move') {
      await _moveToFolder(item);
    } else if (action == 'delete') {
      await _deleteNote(item);
    }
  }

  Widget _row(ColorScheme colors, _Result item) => Semantics(
    button: true,
    label:
        '${switch (item.type) {
          _ItemType.document => 'Document',
          _ItemType.note => 'Note',
          _ItemType.chat => 'Chat',
        }}: ${item.title}',
    child: InkWell(
      onTap: () => item.document ? _preview(item) : _open(item),
      onLongPress: item.noteId == null ? null : () => _showNoteOptions(item),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            ExcludeSemantics(
              child: _tileIcon(
                colors,
                _iconFor(item.type),
                filled: item.type != _ItemType.chat,
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _highlight(
                    item.title,
                    TextStyle(
                      fontSize: 17,
                      letterSpacing: -.25,
                      color: colors.onSurface,
                    ),
                  ),
                  const SizedBox(height: 1),
                  _highlight(
                    item.text,
                    TextStyle(fontSize: 13.5, color: colors.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
  );

  Widget _highlight(String source, TextStyle style) {
    // The Library lists items without a search.
    final match = _match?.firstMatch(source);
    final start = match?.start ?? 0;
    final end = match?.end ?? 0;
    // Keep the match in the visible part of long messages and documents.
    final leading = source
        .substring(0, start)
        .characters
        .takeLast(18)
        .toString();
    final trailing = source.substring(end).characters.take(110).toString();
    final space = RegExp(r'\s+');
    return Text.rich(
      TextSpan(
        children: [
          if (start > leading.length) const TextSpan(text: '…'),
          TextSpan(text: leading.replaceAll(space, ' ')),
          if (match != null)
            TextSpan(
              text: match.group(0)!.replaceAll(space, ' '),
              style: const TextStyle(fontWeight: FontWeight.w700),
            ),
          TextSpan(text: trailing.replaceAll(space, ' ')),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
  }

  Widget _header(BuildContext context, String title) {
    final colors = Theme.of(context).colorScheme;
    final inFolder = _currentFolderId != null;
    final folder = inFolder
        ? widget.session.folders
              .where((f) => f['id'] == _currentFolderId)
              .firstOrNull
        : null;
    final displayTitle = folder != null ? folder['name'] as String? ?? 'Folder' : title;

    return Padding(
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          if (widget.library && inFolder)
            IconButton(
              tooltip: 'Back',
              onPressed: () => setState(() => _currentFolderId = null),
              icon: const Icon(Icons.arrow_back_rounded),
            )
          else if (widget.library)
            PopupMenuButton<String>(
              tooltip: 'Options',
              icon: const Icon(Icons.add_rounded),
              onSelected: (v) {
                if (v == 'note') _createNote();
                if (v == 'folder') _createFolder();
              },
              itemBuilder: (_) => [
                const PopupMenuItem(value: 'note', child: Text('New note')),
                const PopupMenuItem(value: 'folder', child: Text('New folder')),
              ],
            )
          else
            const SizedBox(width: 48),
          Expanded(
            child: Text(
              displayTitle,
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 17,
                letterSpacing: -.3,
              ),
            ),
          ),
          if (widget.library && !inFolder) ...[
            IconButton(
              tooltip: widget.session.libraryGridView ? 'List view' : 'Grid view',
              onPressed: () =>
                  widget.session.setLibraryGridView(!widget.session.libraryGridView),
              icon: Icon(
                widget.session.libraryGridView
                    ? Icons.view_list_rounded
                    : Icons.grid_view_rounded,
                color: colors.onSurfaceVariant,
              ),
            ),
            _close(context),
          ] else
            _close(context),
        ],
      ),
    );
  }

  Widget _close(BuildContext context) => _floating(
    Theme.of(context).colorScheme,
    IconButton(
      tooltip: 'Close',
      onPressed: () => Navigator.pop(context),
      icon: const Icon(CupertinoIcons.xmark, size: 21),
    ),
  );

  Widget _floating(ColorScheme colors, Widget child) => Container(
    constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
    decoration: BoxDecoration(
      color: colors.surfaceContainerLowest,
      borderRadius: BorderRadius.circular(32),
      boxShadow: const [
        BoxShadow(
          color: Color(0x18000000),
          blurRadius: 30,
          offset: Offset(0, 6),
        ),
      ],
    ),
    child: child,
  );

  Widget _searchBar(ColorScheme colors) => Padding(
    padding: const EdgeInsets.fromLTRB(12, 12, 12, 14),
    child: Row(
      children: [
        Expanded(
          child: _floating(
            colors,
            TextField(
              controller: _input,
              focusNode: _focus,
              autofocus: true,
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.search,
              style: const TextStyle(fontSize: 17, letterSpacing: -.25),
              onChanged: _search,
              decoration: InputDecoration(
                hintText: widget.library ? 'Search documents' : 'Search',
                hintStyle: TextStyle(
                  color: colors.onSurfaceVariant,
                ),
                border: InputBorder.none,
                prefixIcon: Icon(
                  CupertinoIcons.search,
                  size: 20,
                  color: colors.onSurface,
                ),
                suffixIcon: _input.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(
                          CupertinoIcons.xmark_circle_fill,
                          size: 22,
                        ),
                        onPressed: _clear,
                      ),
              ),
            ),
          ),
        ),
        if (!widget.library) ...[const SizedBox(width: 12), _close(context)],
      ],
    ),
  );
}
