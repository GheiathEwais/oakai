import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:firebase_auth/firebase_auth.dart';
import 'package:material_ui/material_ui.dart';

import 'connections.dart' show Data;
import 'account.dart' show SettingsSheet;

class ProjectsPage extends StatefulWidget {
  const ProjectsPage({required this.user, super.key});
  final User user;

  @override
  State<ProjectsPage> createState() => _ProjectsPageState();
}

class _ProjectsPageState extends State<ProjectsPage> {
  late final _projects = FirebaseFirestore.instance
      .collection('users')
      .doc(widget.user.uid)
      .collection('projects')
      .orderBy('updated', descending: true)
      .snapshots();

  Future<void> _createProject() async {
    final result = await showModalBottomSheet<Data>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      isDismissible: false,
      builder: (_) => _ProjectEditor(uid: widget.user.uid),
    );
    if (result != null && mounted) {
      final detail = await Navigator.push<Data>(
        context,
        MaterialPageRoute(
          builder: (_) => ProjectDetailPage(
            user: widget.user,
            projectId: result['id'] as String,
          ),
        ),
      );
      if (detail != null && mounted) {
        Navigator.pop(context, detail);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Projects'),
        actions: [
          IconButton(
            icon: const Icon(Icons.add_rounded),
            tooltip: 'New project',
            onPressed: _createProject,
          ),
        ],
      ),
      body: StreamBuilder<QuerySnapshot>(
        stream: _projects,
        builder: (context, snapshot) {
          if (snapshot.connectionState == ConnectionState.waiting) {
            return const Center(child: CircularProgressIndicator());
          }
          final docs = snapshot.data?.docs ?? [];
          if (docs.isEmpty) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.folder_outlined,
                    size: 64,
                    color: colors.onSurface.withValues(alpha: .3),
                  ),
                  const SizedBox(height: 16),
                  Text(
                    'No projects yet',
                    style: TextStyle(
                      fontSize: 18,
                      color: colors.onSurface.withValues(alpha: .6),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Create a project to organize your work',
                    style: TextStyle(
                      fontSize: 14,
                      color: colors.onSurface.withValues(alpha: .4),
                    ),
                  ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _createProject,
                    icon: const Icon(Icons.add_rounded),
                    label: const Text('New project'),
                  ),
                ],
              ),
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: docs.length,
            separatorBuilder: (_, __) => const SizedBox(height: 12),
            itemBuilder: (context, i) {
              final doc = docs[i];
              final data = doc.data() as Data;
              return _ProjectCard(
                name: data['name'] as String? ?? 'Untitled',
                emoji: data['emoji'] as String? ?? '📁',
                description: data['description'] as String? ?? '',
                chatCount: (data['chatCount'] as int?) ?? 0,
                sourceCount: (data['sources'] as List?)?.length ?? 0,
                onTap: () async {
                  final result = await Navigator.push<Data>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => ProjectDetailPage(
                        user: widget.user,
                        projectId: doc.id,
                      ),
                    ),
                  );
                  if (result != null && mounted) {
                    Navigator.pop(context, result);
                  }
                },
              );
            },
          );
        },
      ),
    );
  }
}

class _ProjectCard extends StatelessWidget {
  const _ProjectCard({
    required this.name,
    required this.emoji,
    required this.description,
    required this.chatCount,
    required this.sourceCount,
    required this.onTap,
  });

  final String name;
  final String emoji;
  final String description;
  final int chatCount;
  final int sourceCount;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: '$name project, $chatCount chats, $sourceCount sources',
      child: Card(
        margin: EdgeInsets.zero,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                ExcludeSemantics(
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: colors.primaryContainer,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    alignment: Alignment.center,
                    child: Text(emoji, style: const TextStyle(fontSize: 24)),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (description.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          description,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: colors.onSurface.withValues(alpha: .6),
                          ),
                        ),
                      ],
                      const SizedBox(height: 6),
                      ExcludeSemantics(
                        child: Row(
                          children: [
                            Icon(
                              CupertinoIcons.chat_bubble_2,
                              size: 14,
                              color: colors.onSurface.withValues(alpha: .4),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '$chatCount',
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.onSurface.withValues(alpha: .5),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Icon(
                              Icons.attach_file_rounded,
                              size: 14,
                              color: colors.onSurface.withValues(alpha: .4),
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '$sourceCount',
                              style: TextStyle(
                                fontSize: 12,
                                color: colors.onSurface.withValues(alpha: .5),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                ExcludeSemantics(
                  child: Icon(
                    Icons.chevron_right_rounded,
                    color: colors.onSurface.withValues(alpha: .3),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class ProjectDetailPage extends StatefulWidget {
  const ProjectDetailPage({
    required this.user,
    required this.projectId,
    super.key,
  });

  final User user;
  final String projectId;

  @override
  State<ProjectDetailPage> createState() => _ProjectDetailPageState();
}

class _ProjectDetailPageState extends State<ProjectDetailPage> {
  late final _doc = FirebaseFirestore.instance
      .collection('users')
      .doc(widget.user.uid)
      .collection('projects')
      .doc(widget.projectId);

  Data? _project;
  StreamSubscription? _sub;

  @override
  void initState() {
    super.initState();
    _sub = _doc.snapshots().listen((snap) {
      if (mounted) setState(() => _project = snap.data());
    });
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _edit() async {
    if (_project == null) return;
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      enableDrag: false,
      isDismissible: false,
      builder: (_) => _ProjectEditor(
        uid: widget.user.uid,
        projectId: widget.projectId,
        initial: _project,
      ),
    );
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete project?'),
        content: const Text(
          'This will permanently delete the project and all its chats.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red,
            ),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      await _doc.delete();
      if (mounted) Navigator.pop(context);
    }
  }

  void _newChat() {
    Navigator.pop(context, {'action': 'newChat', 'projectId': widget.projectId});
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final project = _project;
    if (project == null) {
      return Scaffold(
        appBar: AppBar(),
        body: const Center(child: CircularProgressIndicator()),
      );
    }
    final name = project['name'] as String? ?? 'Untitled';
    final emoji = project['emoji'] as String? ?? '📁';
    final description = project['description'] as String? ?? '';
    final instructions = project['instructions'] as String? ?? '';
    final sources = (project['sources'] as List?)?.cast<Data>() ?? [];

    return Scaffold(
      appBar: AppBar(
        title: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(emoji),
            const SizedBox(width: 8),
            Text(name),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.edit_outlined),
            tooltip: 'Edit project',
            onPressed: _edit,
          ),
          PopupMenuButton<String>(
            onSelected: (v) {
              if (v == 'delete') _delete();
            },
            itemBuilder: (_) => [
              const PopupMenuItem(
                value: 'delete',
                child: Text('Delete project'),
              ),
            ],
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _newChat,
        icon: const Icon(Icons.add_rounded),
        label: const Text('New chat'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (description.isNotEmpty) ...[
            Text(
              description,
              style: TextStyle(
                fontSize: 15,
                color: colors.onSurface.withValues(alpha: .7),
              ),
            ),
            const SizedBox(height: 16),
          ],
          _SectionHeader(
            title: 'Instructions',
            icon: Icons.assignment_outlined,
            trailing: instructions.isEmpty
                ? TextButton(
                    onPressed: _edit,
                    child: const Text('Add'),
                  )
                : null,
          ),
          if (instructions.isNotEmpty)
            Card(
              margin: const EdgeInsets.only(top: 8),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Text(
                  instructions,
                  style: TextStyle(
                    fontSize: 14,
                    color: colors.onSurface.withValues(alpha: .8),
                  ),
                ),
              ),
            ),
          const SizedBox(height: 24),
          _SectionHeader(
            title: 'Sources',
            icon: Icons.attach_file_rounded,
            trailing: TextButton(
              onPressed: () {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Coming soon: add sources')),
                );
              },
              child: const Text('Add'),
            ),
          ),
          if (sources.isEmpty)
            Card(
              margin: const EdgeInsets.only(top: 8),
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  'No sources added yet',
                  style: TextStyle(
                    fontSize: 14,
                    color: colors.onSurface.withValues(alpha: .5),
                  ),
                ),
              ),
            )
          else
            Card(
              margin: const EdgeInsets.only(top: 8),
              child: Column(
                children: [
                  for (var i = 0; i < sources.length; i++) ...[
                    if (i > 0) const Divider(height: 1),
                    ListTile(
                      leading: const Icon(Icons.description_outlined),
                      title: Text(sources[i]['name'] as String? ?? 'Untitled'),
                      trailing: IconButton(
                        icon: const Icon(Icons.close_rounded),
                        onPressed: () async {
                          final updated = List<Data>.from(sources)..removeAt(i);
                          await _doc.update({'sources': updated});
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
          const SizedBox(height: 24),
          _SectionHeader(
            title: 'Chats',
            icon: CupertinoIcons.chat_bubble_2,
          ),
          const SizedBox(height: 8),
          _ProjectChats(
            user: widget.user,
            projectId: widget.projectId,
          ),
        ],
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({
    required this.title,
    required this.icon,
    this.trailing,
  });

  final String title;
  final IconData icon;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Icon(icon, size: 20, color: colors.primary),
        const SizedBox(width: 8),
        Text(
          title,
          style: TextStyle(
            fontSize: 14,
            fontWeight: FontWeight.w600,
            color: colors.primary,
          ),
        ),
        const Spacer(),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class _ProjectChats extends StatelessWidget {
  const _ProjectChats({required this.user, required this.projectId});
  final User user;
  final String projectId;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .collection('chats')
          .where('projectId', isEqualTo: projectId)
          .orderBy('updated', descending: true)
          .limit(20)
          .snapshots(),
      builder: (context, snapshot) {
        final docs = snapshot.data?.docs ?? [];
        if (docs.isEmpty) {
          return Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'No chats in this project yet',
                style: TextStyle(
                  fontSize: 14,
                  color: colors.onSurface.withValues(alpha: .5),
                ),
              ),
            ),
          );
        }
        return Card(
          child: Column(
            children: [
              for (var i = 0; i < docs.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                ListTile(
                  leading: const Icon(CupertinoIcons.chat_bubble),
                  title: Text(
                    (docs[i].data() as Data)['title'] as String? ?? 'Untitled',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.chevron_right_rounded),
                  onTap: () => Navigator.pop(context, {
                    'action': 'openChat',
                    'chatId': docs[i].id,
                    'projectId': projectId,
                  }),
                ),
              ],
            ],
          ),
        );
      },
    );
  }
}

class _ProjectEditor extends StatefulWidget {
  const _ProjectEditor({
    required this.uid,
    this.projectId,
    this.initial,
  });

  final String uid;
  final String? projectId;
  final Data? initial;

  @override
  State<_ProjectEditor> createState() => _ProjectEditorState();
}

class _ProjectEditorState extends State<_ProjectEditor> {
  final _name = TextEditingController();
  final _description = TextEditingController();
  final _instructions = TextEditingController();
  String _emoji = '📁';
  bool _saving = false;

  bool get _isNew => widget.projectId == null;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    if (initial != null) {
      _name.text = initial['name'] as String? ?? '';
      _description.text = initial['description'] as String? ?? '';
      _instructions.text = initial['instructions'] as String? ?? '';
      _emoji = initial['emoji'] as String? ?? '📁';
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    _instructions.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter a project name')),
      );
      return;
    }
    setState(() => _saving = true);
    try {
      final data = {
        'name': name,
        'description': _description.text.trim(),
        'instructions': _instructions.text.trim(),
        'emoji': _emoji,
        'updated': FieldValue.serverTimestamp(),
      };
      if (_isNew) {
        data['created'] = FieldValue.serverTimestamp();
        data['chatCount'] = 0;
        data['sources'] = [];
        final ref = await FirebaseFirestore.instance
            .collection('users')
            .doc(widget.uid)
            .collection('projects')
            .add(data);
        if (mounted) Navigator.pop(context, {'id': ref.id, ...data});
      } else {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(widget.uid)
            .collection('projects')
            .doc(widget.projectId)
            .update(data);
        if (mounted) Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  static const _emojis = ['📁', '💼', '🚀', '💡', '🎯', '📊', '🔬', '🎨', '📝', '🏠'];

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SettingsSheet(
      title: _isNew ? 'New project' : 'Edit project',
      plain: true,
      child: ListView(
        padding: EdgeInsets.fromLTRB(
          16,
          SettingsSheet.headerHeight + 16,
          16,
          32,
        ),
        children: [
          Row(
            children: [
              GestureDetector(
                onTap: () async {
                  final emoji = await showModalBottomSheet<String>(
                    context: context,
                    builder: (ctx) => Container(
                      padding: const EdgeInsets.all(24),
                      child: Wrap(
                        spacing: 16,
                        runSpacing: 16,
                        children: [
                          for (final e in _emojis)
                            GestureDetector(
                              onTap: () => Navigator.pop(ctx, e),
                              child: Container(
                                width: 48,
                                height: 48,
                                decoration: BoxDecoration(
                                  color: e == _emoji
                                      ? colors.primaryContainer
                                      : colors.surfaceContainerLow,
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                alignment: Alignment.center,
                                child: Text(e, style: const TextStyle(fontSize: 24)),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                  if (emoji != null) setState(() => _emoji = emoji);
                },
                child: Container(
                  width: 56,
                  height: 56,
                  decoration: BoxDecoration(
                    color: colors.surfaceContainerLow,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: colors.outline.withValues(alpha: .2)),
                  ),
                  alignment: Alignment.center,
                  child: Text(_emoji, style: const TextStyle(fontSize: 28)),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: TextField(
                  controller: _name,
                  decoration: InputDecoration(
                    labelText: 'Project name',
                    filled: true,
                    fillColor: colors.surfaceContainerLow,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _description,
            maxLines: 2,
            decoration: InputDecoration(
              labelText: 'Description (optional)',
              filled: true,
              fillColor: colors.surfaceContainerLow,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Project instructions',
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: colors.onSurface,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'These instructions apply to all chats in this project.',
            style: TextStyle(
              fontSize: 12,
              color: colors.onSurface.withValues(alpha: .6),
            ),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _instructions,
            maxLines: 5,
            maxLength: 2000,
            decoration: InputDecoration(
              hintText: 'e.g., Always respond in formal English...',
              filled: true,
              fillColor: colors.surfaceContainerLow,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide.none,
              ),
            ),
          ),
          const SizedBox(height: 24),
          FilledButton(
            onPressed: _saving ? null : _save,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(12),
              ),
            ),
            child: _saving
                ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : Text(_isNew ? 'Create project' : 'Save'),
          ),
        ],
      ),
    );
  }
}
