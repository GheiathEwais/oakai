import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import 'session.dart';
import 'account.dart';
import 'brand.dart';
import 'ai_settings.dart';

class ChatView extends StatefulWidget {
  const ChatView({super.key, required this.user});
  final User user;
  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView> {
  late final s = Session(widget.user);
  final input = TextEditingController(), filter = TextEditingController();
  final focus = FocusNode(), scroll = ScrollController();
  final shell = GlobalKey<ScaffoldState>();
  bool archive = false;
  @override
  void initState() {
    super.initState();
    s.addListener(_onChanged);
  }

  void _onChanged() {
    if (!mounted) return;
    final bottom = !scroll.hasClients || scroll.position.extentAfter < 100;
    setState(() {});
    if (bottom) toEnd();
  }

  void toEnd() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (scroll.hasClients) scroll.jumpTo(scroll.position.maxScrollExtent);
  });
  @override
  void dispose() {
    s.removeListener(_onChanged);
    s.dispose();
    input.dispose();
    focus.dispose();
    scroll.dispose();
    filter.dispose();
    super.dispose();
  }

  void closeDrawer() {
    if (shell.currentState?.isDrawerOpen == true) {
      shell.currentState!.closeDrawer();
    }
  }

  void navigate(Widget page) {
    closeDrawer();
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));
  }

  void settings() => navigate(AiSettings(session: s));
  void reset() {
    closeDrawer();
    input.clear();
    s.newChat();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) focus.requestFocus();
    });
  }

  void submit() {
    if (input.text.trim().isEmpty || s.selected == null || s.sending) return;
    final text = input.text;
    input.clear();
    unawaited(s.send(text));
    toEnd();
    focus.requestFocus();
  }

  Future<void> action(Data c, String act) async {
    if (act == 'pin' || act == 'archive') {
      final key = act == 'pin' ? 'pinned' : 'archived';
      await s.change(c, {key: c[key] != true});
      return;
    }
    final rename = act == 'rename', sync = act == 'sync';
    var title = c['title'] as String;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          rename
              ? 'Rename chat'
              : sync
              ? 'Sync this chat?'
              : 'Delete chat?',
        ),
        content: rename
            ? TextFormField(
                initialValue: title,
                autofocus: true,
                maxLength: 120,
                onChanged: (v) => title = v.trim(),
              )
            : Text(
                sync
                    ? 'Upload this conversation to your Firebase account and keep new messages in it synced. Your model stays local.'
                    : 'This permanently removes the conversation from your history.',
              ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(
              rename
                  ? 'Save'
                  : sync
                  ? 'Sync'
                  : 'Delete',
            ),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    if (rename && title.isEmpty) return;
    await s.change(
      c,
      rename
          ? {'title': title}
          : sync
          ? {'local': false}
          : null,
    );
  }

  Widget menu(Data c) => PopupMenuButton<String>(
    enabled: !s.sending,
    tooltip: 'Chat options',
    icon: const Icon(Icons.more_horiz, size: 21),
    onSelected: (v) => action(c, v),
    itemBuilder: (_) => [
      PopupMenuItem(
        value: 'pin',
        child: Text(c['pinned'] == true ? 'Unpin' : 'Pin'),
      ),
      const PopupMenuItem(value: 'rename', child: Text('Rename')),
      if (c['local'] == true)
        const PopupMenuItem(value: 'sync', child: Text('Sync this chat')),
      PopupMenuItem(
        value: 'archive',
        child: Text(c['archived'] == true ? 'Unarchive' : 'Archive'),
      ),
      PopupMenuItem(
        value: 'delete',
        child: Text(
          'Delete',
          style: TextStyle(color: Theme.of(context).colorScheme.error),
        ),
      ),
    ],
  );
  Widget sidebar() {
    final colors = Theme.of(context).colorScheme;
    final query = filter.text.trim().toLowerCase();
    final rows = s.chats
        .where(
          (c) =>
              c['archived'] == archive &&
              (query.isEmpty ||
                  c['title'].toString().toLowerCase().contains(query) ||
                  (c['messages'] as List).any(
                    (m) => m['text'].toString().toLowerCase().contains(query),
                  )),
        )
        .toList();
    return ColoredBox(
      color: colors.surfaceContainerLow,
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 14, 12, 10),
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 0, 8),
                child: Row(
                  children: [
                    const OakaiMark(size: 26),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Oakai',
                        style: TextStyle(
                          fontSize: 21,
                          letterSpacing: -.6,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: 'New chat',
                      onPressed: s.sending ? null : reset,
                      icon: const Icon(Icons.edit_square, size: 21),
                    ),
                  ],
                ),
              ),
              TextField(
                controller: filter,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: 'Search chats',
                  prefixIcon: const Icon(Icons.search, size: 21),
                  filled: true,
                  fillColor: colors.surface,
                  border: OutlineInputBorder(
                    borderSide: BorderSide.none,
                    borderRadius: BorderRadius.circular(28),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              ListTile(
                leading: const Icon(Icons.tune, size: 21),
                title: const Text('Models and agents'),
                onTap: settings,
                enabled: !s.sending,
              ),
              Row(
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 14),
                    child: Text(
                      archive ? 'Archived' : 'Recent',
                      style: TextStyle(
                        fontWeight: FontWeight.w600,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip: archive ? 'Show recent' : 'Show archived',
                    onPressed: () => setState(() => archive = !archive),
                    icon: Icon(
                      archive ? Icons.history : Icons.archive_outlined,
                      size: 19,
                    ),
                  ),
                ],
              ),
              Expanded(
                child: rows.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.all(20),
                        child: Text(
                          filter.text.isNotEmpty
                              ? 'No matches'
                              : archive
                              ? 'No archived chats'
                              : 'No conversations yet',
                          style: TextStyle(
                            color: colors.onSurfaceVariant,
                            fontSize: 14,
                          ),
                        ),
                      )
                    : ListView.builder(
                        itemCount: rows.length,
                        itemBuilder: (_, i) {
                          final c = rows[i];
                          return ListTile(
                            dense: true,
                            selected: c['id'] == s.currentId,
                            selectedTileColor: colors.surfaceContainerHighest,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                            contentPadding: const EdgeInsets.only(left: 14),
                            title: Text(
                              c['title'],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            leading: c['pinned'] == true
                                ? const Icon(Icons.push_pin_outlined, size: 16)
                                : c['local'] == true
                                ? const Icon(Icons.devices, size: 16)
                                : null,
                            trailing: menu(c),
                            enabled: !s.sending,
                            onTap: () {
                              closeDrawer();
                              input.clear();
                              s.open(c);
                              toEnd();
                            },
                          );
                        },
                      ),
              ),
              const Divider(height: 14),
              ListTile(
                leading: CircleAvatar(
                  radius: 17,
                  backgroundColor: const Color(0xff107f72),
                  foregroundColor: Colors.white,
                  child: Text(
                    (widget.user.email ?? 'O').characters.first.toUpperCase(),
                    style: const TextStyle(fontSize: 15),
                  ),
                ),
                title: Text(
                  widget.user.email ?? 'Account',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14),
                ),
                trailing: const Icon(Icons.settings_outlined, size: 20),
                onTap: () =>
                    navigate(AccountScreen(user: widget.user, onAi: settings)),
                enabled: !s.sending,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> picker() async {
    if (s.choices.isEmpty) {
      settings();
      return;
    }
    final id = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(ctx).height * .7,
        ),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 28),
          children: [
            for (final c in s.choices)
              ListTile(
                leading: Icon(
                  c.agent != null
                      ? Icons.auto_awesome_outlined
                      : c.isLocal
                      ? Icons.computer
                      : Icons.cloud_outlined,
                ),
                title: Text(c.label),
                subtitle: Text(c.provider),
                trailing: c.id == s.selected?.id
                    ? const Icon(Icons.check)
                    : null,
                onTap: () => Navigator.pop(ctx, c.id),
              ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: const Text('Manage models and agents'),
              onTap: () => Navigator.pop(ctx, 'settings'),
            ),
          ],
        ),
      ),
    );
    if (id == null || !mounted) return;
    if (id == 'settings') {
      settings();
      return;
    }
    if (s.turns.isNotEmpty && id != s.selectedId) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Start a new chat?'),
          content: Text(
            s.temporary
                ? 'This ends your temporary conversation and starts a fresh temporary chat.'
                : 'Your existing conversation stays in history. Its messages won’t be sent to the new model.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('New chat'),
            ),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    s.select(id);
  }

  Widget message(int i) {
    final m = s.turns[i];
    final mine = m['role'] == 'user', last = i == s.turns.length - 1;
    final text = m['text'] as String;
    final colors = Theme.of(context).colorScheme;
    if (mine) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width.clamp(0, 740) * .76,
          ),
          margin: const EdgeInsets.only(bottom: 24, top: 10),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            color: colors.surfaceContainer,
          ),
          child: SelectableText(
            text,
            style: const TextStyle(fontSize: 16, height: 1.45),
          ),
        ),
      );
    }
    if (text.isEmpty) {
      return const Align(
        alignment: Alignment.centerLeft,
        child: SizedBox.square(
          dimension: 16,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MarkdownBody(
          data: text,
          selectable: true,
          shrinkWrap: true,
          styleSheet: MarkdownStyleSheet(
            p: TextStyle(fontSize: 16, height: 1.6, color: colors.onSurface),
            code: TextStyle(
              fontFamily: 'monospace',
              fontSize: 14,
              color: colors.onSurface,
              backgroundColor: colors.surfaceContainer,
            ),
            codeblockDecoration: BoxDecoration(
              color: colors.surfaceContainer,
              borderRadius: BorderRadius.circular(14),
            ),
          ),
          imageBuilder: (_, title, alt) => Text(alt ?? title ?? 'Image'),
          onTapLink: (_, href, _) {
            final uri = Uri.tryParse(href ?? '');
            if (uri != null && ['http', 'https'].contains(uri.scheme)) {
              launchUrl(uri);
            }
          },
        ),
        if (!last || !s.sending)
          Row(
            children: [
              IconButton(
                tooltip: 'Copy',
                icon: const Icon(Icons.copy_outlined, size: 17),
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: text));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Copied'),
                      duration: Duration(seconds: 1),
                    ),
                  );
                },
              ),
              if (last)
                IconButton(
                  tooltip: 'Regenerate',
                  onPressed: s.selected == null ? null : s.retry,
                  icon: const Icon(Icons.refresh, size: 20),
                ),
              if (!s.temporary && !s.sending && s.current != null)
                IconButton(
                  tooltip: 'Branch in new chat',
                  onPressed: s.selected == null
                      ? null
                      : () async {
                          await s.branch(i);
                          if (mounted) toEnd();
                        },
                  icon: const Icon(Icons.fork_right_rounded, size: 20),
                ),
              Expanded(
                child: Text(
                  m['model'] ?? '',
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontSize: 12,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        const SizedBox(height: 14),
      ],
    );
  }

  Widget composer() {
    final color = Theme.of(context).colorScheme;
    final unavailable = s.turns.isNotEmpty && s.selected == null && !s.loading;
    return Padding(
      key: const ValueKey('chat-composer'),
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (s.error != null)
            Row(
              children: [
                Expanded(
                  child: Text(s.error!, style: TextStyle(color: color.error)),
                ),
                if (!s.sending && s.turns.isNotEmpty)
                  TextButton(onPressed: s.retry, child: const Text('Retry')),
                IconButton(
                  onPressed: s.clear,
                  icon: const Icon(Icons.close, size: 18),
                ),
              ],
            ),
          if (unavailable)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                'Reconnect the original model to continue this chat.',
                textAlign: TextAlign.center,
                style: TextStyle(color: color.onSurfaceVariant),
              ),
            ),
          if (!s.loading && s.selected == null)
            FilledButton(
              onPressed: unavailable || s.choices.isEmpty ? settings : picker,
              child: Text(
                unavailable
                    ? 'Open AI settings'
                    : s.choices.isEmpty
                    ? 'Connect a provider'
                    : 'Choose an available model',
              ),
            )
          else
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: color.surfaceContainerLow,
                borderRadius: BorderRadius.circular(30),
                border: Border.all(color: color.outlineVariant),
                boxShadow: [
                  BoxShadow(
                    blurRadius: 16,
                    color: Colors.black.withValues(alpha: .05),
                  ),
                ],
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  IconButton(
                    tooltip: 'Models and agents',
                    onPressed: s.sending ? null : picker,
                    icon: const Icon(Icons.tune, size: 22),
                  ),
                  Expanded(
                    child: Focus(
                      onKeyEvent: (_, event) {
                        if (event.logicalKey == LogicalKeyboardKey.enter &&
                            !HardwareKeyboard.instance.isShiftPressed &&
                            input.value.composing.isCollapsed) {
                          if (event is KeyDownEvent) submit();
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: TextField(
                        focusNode: focus,
                        controller: input,
                        minLines: 1,
                        maxLines: 6,
                        maxLength: 12000,
                        textInputAction: TextInputAction.newline,
                        decoration: const InputDecoration(
                          hintText: 'Ask Oakai',
                          border: InputBorder.none,
                          counterText: '',
                        ),
                      ),
                    ),
                  ),
                  ValueListenableBuilder(
                    valueListenable: input,
                    builder: (_, value, _) => IconButton.filled(
                      tooltip: s.sending ? 'Stop' : 'Send',
                      onPressed: s.sending
                          ? s.stop
                          : value.text.trim().isEmpty || s.loading
                          ? null
                          : submit,
                      icon: Icon(
                        s.sending
                            ? Icons.stop_rounded
                            : Icons.arrow_upward_rounded,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          if (s.temporary || s.selected?.isLocal == true)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                s.temporary
                    ? 'Temporary · No Oakai history. Your provider may retain messages.'
                    : s.localOnly
                    ? 'Local chat · Saved on this device'
                    : 'Local model · Chat synced',
                style: TextStyle(fontSize: 12, color: color.onSurfaceVariant),
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 850;
    final has = s.turns.isNotEmpty;
    return Scaffold(
      key: shell,
      drawer: wide ? null : Drawer(child: sidebar()),
      body: Row(
        children: [
          if (wide) SizedBox(width: 275, child: sidebar()),
          Expanded(
            child: SafeArea(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 8, 4),
                    child: Row(
                      children: [
                        if (!wide)
                          IconButton(
                            onPressed: () => shell.currentState?.openDrawer(),
                            tooltip: 'Open sidebar',
                            icon: const Icon(Icons.menu_rounded),
                          ),
                        Flexible(
                          child: TextButton(
                            onPressed: s.sending ? null : picker,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Flexible(
                                  child: Text(
                                    s.selected?.label ??
                                        (has ? 'Model unavailable' : 'Oakai'),
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 17,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                const Icon(
                                  Icons.keyboard_arrow_down_rounded,
                                  size: 19,
                                ),
                              ],
                            ),
                          ),
                        ),
                        const Spacer(),
                        if (!has && s.selected != null)
                          IconButton(
                            tooltip: s.temporary
                                ? 'Use chat history'
                                : 'Temporary chat',
                            isSelected: s.temporary,
                            onPressed: s.toggleTemporary,
                            selectedIcon: const Icon(Icons.visibility_off),
                            icon: const Icon(Icons.visibility_off_outlined),
                          ),
                        if (!wide)
                          IconButton(
                            onPressed: s.sending ? null : reset,
                            tooltip: 'New chat',
                            icon: const Icon(Icons.edit_square, size: 21),
                          ),
                        if (s.current != null) menu(s.current!),
                      ],
                    ),
                  ),
                  Expanded(
                    child: Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 800),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            if (has)
                              Expanded(
                                child: ListView.builder(
                                  controller: scroll,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 22,
                                    vertical: 16,
                                  ),
                                  itemCount: s.turns.length,
                                  itemBuilder: (_, i) => message(i),
                                ),
                              )
                            else ...[
                              if (!wide) const Spacer(),
                              if (s.loading)
                                const CircularProgressIndicator.adaptive()
                              else ...[
                                const OakaiMark(size: 44),
                                const SizedBox(height: 18),
                                Text(
                                  s.choices.isEmpty
                                      ? 'Set up Oakai'
                                      : s.temporary
                                      ? 'Temporary chat'
                                      : 'What can I help with?',
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    fontSize: wide ? 32 : 26,
                                    fontWeight: FontWeight.w500,
                                    letterSpacing: -.8,
                                  ),
                                ),
                              ],
                              if (!wide)
                                const Spacer()
                              else
                                const SizedBox(height: 22),
                            ],
                            composer(),
                            if (!has && wide) const SizedBox(height: 86),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
