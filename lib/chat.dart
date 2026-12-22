import 'dart:async';
import 'dart:math' as math;
import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/rendering.dart'
    show RenderAbstractViewport, ScrollCacheExtent;
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:url_launcher/url_launcher.dart';

import 'session.dart';
import 'account.dart';

import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoIcons;
import 'package:file_selector/file_selector.dart' show XTypeGroup;
import 'package:share_plus/share_plus.dart';

import 'chat_controls.dart';
import 'voice.dart';
import 'model_library.dart';
import 'history_search.dart';
import 'document.dart';
import 'find_in_chat.dart';
import 'image_intent.dart';
import 'image_turn.dart';
import 'image_create.dart';
import 'live_voice.dart';
import 'pdf_text.dart';
import 'chat_images.dart';

import 'package:image_picker/image_picker.dart';

import 'ai_settings.dart';
import 'projects.dart';

typedef C = CupertinoIcons;

class ChatView extends StatefulWidget {
  const ChatView({super.key, required this.user});
  final User user;
  @override
  State<ChatView> createState() => _ChatViewState();
}

class _ChatViewState extends State<ChatView>
    with SingleTickerProviderStateMixin {
  final fieldKey = GlobalKey();
  late final s = Session(widget.user);
  final input = TextEditingController();
  final focus = FocusNode(), scroll = ScrollController();
  final files = <Data>[];
  // Photos waiting in the composer: {'id', 'mime', 'bytes'} (053–061).
  final pictures = <Data>[];
  final _pictureLoads = <String, Future<Uint8List?>>{};
  Future<Uint8List?> picture(String id) =>
      _pictureLoads.putIfAbsent(id, () => s.images.get(id));
  late final voice = VoiceController(onError: notice);
  late final slide = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 285),
  );
  bool drawerOpen = false,
      collapsed = false,
      voiceConsent = false,
      showDown = false,
      _wasSending = false;

  // Find in chat (references 047–048): a pill replaces the header, the
  // composer hides, and the current match is tinted and scrolled into view.
  final findInput = TextEditingController();
  final findFocus = FocusNode();
  final messageKeys = <int, GlobalKey>{};
  bool finding = false;

  /// The composer's Create image tool (072); sends go to an image model.
  bool imageMode = false;
  String? findChatId;
  List<FindMatch> matches = const [];
  int matchAt = -1;
  FindMatch? get currentMatch =>
      matchAt >= 0 && matchAt < matches.length ? matches[matchAt] : null;
  bool get wide => MediaQuery.sizeOf(context).width >= 850;
  Color get accent => oakaiAccent.value;
  ColorScheme get colors => Theme.of(context).colorScheme;
  bool get dark => colors.brightness == Brightness.dark;
  Color get muted => dark ? const Color(0xffb0b0b0) : const Color(0xff5f5f5f);

  @override
  void initState() {
    super.initState();
    if (s.speechSpeed != 1.0) voice.setSpeed(s.speechSpeed);
    s.addListener(_onChanged);
    scroll.addListener(() {
      final visible = scroll.hasClients && scroll.position.extentAfter > 180;
      if (mounted && visible != showDown) setState(() => showDown = visible);
    });
  }

  void notice(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20),
          ),
        ),
      );
  }

  void _onChanged() {
    if (!mounted) return;
    if (finding && s.currentId != findChatId) closeFind();
    if (finding) {
      setState(() {});
      return;
    }
    final wasSending = _wasSending;
    _wasSending = s.sending;
    if (wasSending && !s.sending && s.autoReadResponses && s.turns.isNotEmpty) {
      final last = s.turns.last;
      if (last['role'] == 'assistant' && last['text'] is String) {
        final text = (last['text'] as String).trim();
        if (text.isNotEmpty) useVoice(read: text);
      }
    }
    final bottom = !scroll.hasClients || scroll.position.extentAfter < 100;
    setState(() {});
    if (bottom) toEnd();
  }

  // The list lays items out lazily, so the end grows as long replies are
  // measured. Re-jump until it settles (bounded) to land on the latest turn.
  void toEnd([int frames = 6]) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!scroll.hasClients) return;
        final end = scroll.position.maxScrollExtent;
        scroll.jumpTo(end);
        if (frames > 1) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (scroll.hasClients && scroll.position.maxScrollExtent != end) {
              toEnd(frames - 1);
            }
          });
        }
      });
  @override
  void dispose() {
    slide.dispose();
    voice.dispose();
    s.removeListener(_onChanged);
    s.dispose();
    input.dispose();
    focus.dispose();
    findInput.dispose();
    findFocus.dispose();
    scroll.dispose();
    super.dispose();
  }

  void drawer(bool open) {
    focus.unfocus();
    unawaited(voice.stop());
    setState(() => drawerOpen = open);
    slide.animateTo(open ? 1 : 0, curve: Curves.easeOutCubic);
  }

  void navigate(Widget page) {
    drawer(false);
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        pageBuilder: (_, animation, __) => page,
        transitionsBuilder: (_, animation, __, child) {
          final curved = CurvedAnimation(
            parent: animation,
            curve: Curves.easeOutCubic,
          );
          return SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(1, 0),
              end: Offset.zero,
            ).animate(curved),
            child: child,
          );
        },
        transitionDuration: const Duration(milliseconds: 280),
      ),
    );
  }

  void settings() => navigate(AiSettings(session: s));
  void account() =>
      navigate(AccountScreen(user: widget.user, onAi: settings, session: s));
  void openFind() {
    drawer(false);
    focus.unfocus();
    setState(() {
      finding = true;
      findChatId = s.currentId;
    });
    findFocus.requestFocus();
  }

  void closeFind() {
    findFocus.unfocus();
    findInput.clear();
    setState(() {
      finding = false;
      matches = const [];
      matchAt = -1;
    });
  }

  void runFind(String query) {
    final next = findMatches(s.turns, query);
    // Like the reference, start at the most recent match (048: "3 of 3").
    setState(() {
      matches = next;
      matchAt = next.length - 1;
    });
    revealMatch();
  }

  void stepFind(int delta) {
    if (matches.isEmpty) return;
    setState(() => matchAt = (matchAt + delta) % matches.length);
    revealMatch();
  }

  void revealMatch() => WidgetsBinding.instance.addPostFrameCallback((_) {
    final m = currentMatch;
    final box =
        messageKeys[m?.message]?.currentContext?.findRenderObject()
            as RenderBox?;
    if (m == null || box == null || !box.attached || !scroll.hasClients) {
      return;
    }
    final viewport = RenderAbstractViewport.of(box);
    final top = viewport.getOffsetToReveal(box, 0).offset;
    // Long replies: aim at the match's approximate line, not the bubble top.
    final length = (s.turns[m.message]['text'] as String).length;
    final within = box.size.height * (m.start / (length == 0 ? 1 : length));
    final target = (top + within - scroll.position.viewportDimension * .35)
        .clamp(0.0, scroll.position.maxScrollExtent);
    scroll.animateTo(
      target,
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
    );
  });

  void reset() {
    drawer(false);
    input.clear();
    files.clear();
    pictures.clear();
    s.newChat();
  }

  void openChat(Data chat) {
    if (s.sending) return;
    drawer(false);
    input.clear();
    files.clear();
    pictures.clear();
    s.open(chat);
    toEnd();
  }

  Future<void> search({bool library = false, bool current = false}) async {
    drawer(false);
    final c = await Navigator.of(context).push<Data>(
      MaterialPageRoute(
        builder: (_) =>
            HistorySearch(session: s, library: library, currentOnly: current),
      ),
    );
    if (c != null && mounted) openChat(c);
  }

  void submit() {
    if (input.text.trim().isEmpty || s.sending) return;
    HapticFeedback.lightImpact();
    final pending = List<Data>.of(files);
    final photos = List<Data>.of(pictures);
    final text = input.text;
    // Picture requests go to an image model automatically when one exists;
    // the Create image tool forces it.
    final makeImage =
        imageMode ||
        (pending.isEmpty && s.tool('image') != null && wantsImage(text));
    if (makeImage) {
      unawaited(voice.stop());
      pictures.clear();
      input.clear();
      focus.unfocus();
      unawaited(
        s.createImage(text, pictures: photos).then((_) {
          if (mounted &&
              s.turns.isEmpty &&
              s.error != null &&
              input.text.isEmpty) {
            setState(() {
              input.text = text;
              pictures.addAll(photos);
            });
          }
        }),
      );
      toEnd();
      return;
    }
    if (s.selected == null) {
      picker();
      return;
    }
    unawaited(voice.stop());
    if (utf8.encode(text.trim()).length > 48000 || s.turns.length >= 79) {
      notice('Start a new conversation or send a shorter message.');
      return;
    }
    files.clear();
    pictures.clear();
    input.clear();
    focus.unfocus();
    unawaited(
      s.send(text, files: pending, pictures: photos).then((_) {
        if (mounted &&
            s.turns.isEmpty &&
            s.error != null &&
            input.text.isEmpty) {
          setState(() {
            input.text = text;
            files.addAll(pending);
            pictures.addAll(photos);
          });
        }
      }),
    );
    toEnd();
    if (wide) focus.requestFocus();
  }

  Future<void> useVoice({String? read, bool dictate = false}) async {
    if (!dictate && read == null && s.selected == null) {
      picker();
      return;
    }
    if (!voiceConsent) {
      voiceConsent =
          await showDialog<bool>(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Use device speech services?'),
              content: const Text(
                'Your device or browser may send audio and reply text to its speech service, even in a local chat. Review your words before sending them to your model.',
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx, false),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: () => Navigator.pop(ctx, true),
                  child: const Text('Continue'),
                ),
              ],
            ),
          ) ??
          false;
    }
    if (!mounted || !voiceConsent) return;
    // Natural voice is opt-in in Settings › AI › Voice; the reply text goes
    // to the provider that owns the chosen speech model.
    final speech = s.naturalVoice ? s.tool('speech') : null;
    voice.natural = speech == null
        ? null
        : (text) async {
            final r = await s.gateway.speech(
              connectionId: speech.connection['id'],
              text: text,
              voice: s.voiceName,
            );
            return (audio: r.audio, mime: r.mime);
          };
    // Apply device voice settings for TTS fallback.
    voice.deviceVoiceName = s.deviceVoiceName;
    voice.deviceVoiceLocale = s.deviceVoiceLocale;
    if (read != null) {
      await voice.read(read);
    } else if (dictate) {
      await voice.dictate(input);
    } else {
      navigate(VoicePage(session: s, voice: voice));
    }
  }

  Future<void> share(String text) async {
    try {
      final result = await SharePlus.instance.share(
        ShareParams(text: text, downloadFallbackEnabled: false),
      );
      if (result.status == ShareResultStatus.unavailable && mounted) {
        await Clipboard.setData(ClipboardData(text: text));
        notice('Sharing unavailable. Copied text.');
      }
    } catch (_) {
      notice('Sharing unavailable. Use Copy instead.');
    }
  }

  Future<void> addPhotos({bool camera = false}) async {
    final room = 4 - pictures.length;
    if (room <= 0) {
      notice('Attach up to four photos per message.');
      return;
    }
    final picker = ImagePicker();
    try {
      // Downscale on the device: every provider caps image size, and smaller
      // uploads keep requests and the local store light.
      final chosen = camera
          ? [
              ?await picker.pickImage(
                source: ImageSource.camera,
                maxWidth: 1568,
                maxHeight: 1568,
                imageQuality: 85,
              ),
            ]
          : await picker.pickMultiImage(
              maxWidth: 1568,
              maxHeight: 1568,
              imageQuality: 85,
              limit: room > 1 ? room : null,
            );
      var skipped = 0;
      for (final file in chosen.take(room)) {
        final bytes = await file.readAsBytes();
        final mime = imageMime(bytes);
        if (mime == null || bytes.length > 3000000) {
          skipped++;
          continue;
        }
        final id = await s.images.put(bytes);
        if (!mounted) return;
        if (pictures.any((p) => p['id'] == id)) continue;
        setState(() => pictures.add({'id': id, 'mime': mime, 'bytes': bytes}));
      }
      if (skipped > 0) notice('Use JPEG, PNG, WebP or GIF photos.');
      if (chosen.length > room) notice('Attach up to four photos per message.');
      if (pictures.isNotEmpty) focus.requestFocus();
    } on PlatformException catch (e) {
      notice(
        e.code.contains('denied') || e.code.contains('access')
            ? (camera
                  ? 'Camera access is off for Oakai. Allow it in Settings › Apps › Oakai › Permissions.'
                  : 'Photo access is off for Oakai. Allow it in Settings › Apps › Oakai › Permissions.')
            : (camera
                  ? 'Couldn’t open the camera on this device.'
                  : 'Couldn’t open your photos.'),
      );
    } catch (_) {
      notice('Couldn’t attach that photo.');
    }
  }

  void viewPicture(String id, Uint8List bytes) => Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: false,
      barrierColor: Colors.black,
      pageBuilder: (ctx, _, _) => _PictureViewer(id: id, bytes: bytes),
      transitionsBuilder: (_, a, _, child) =>
          FadeTransition(opacity: a, child: child),
    ),
  );

  Widget pictureTile(
    String id,
    Uint8List? bytes, {
    double size = 120,
    VoidCallback? onRemove,
  }) {
    final tile = ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: SizedBox.square(
        dimension: size,
        child: bytes == null
            ? ColoredBox(
                color: colors.surfaceContainerHighest,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(C.photo, color: muted),
                    const SizedBox(height: 6),
                    Text(
                      'On another device',
                      style: TextStyle(color: muted, fontSize: 12),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ),
              )
            : Hero(
                tag: 'picture-$id',
                child: Image.memory(
                  bytes,
                  fit: BoxFit.cover,
                  cacheWidth: (size * 3).round(),
                  gaplessPlayback: true,
                ),
              ),
      ),
    );
    return Semantics(
      image: true,
      label: bytes == null ? 'Photo not on this device' : 'Photo',
      child: Stack(
        children: [
          GestureDetector(
            onTap: bytes == null ? null : () => viewPicture(id, bytes),
            child: tile,
          ),
          if (onRemove != null) removeBadge('Remove photo', onRemove),
        ],
      ),
    );
  }

  Widget removeBadge(String label, VoidCallback onRemove) => Positioned(
    top: 6,
    right: 6,
    child: Material(
      color: Colors.black.withValues(alpha: .72),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onRemove,
        child: Tooltip(
          message: label,
          child: const SizedBox.square(
            dimension: 30,
            child: Icon(C.xmark, color: Colors.white, size: 14),
          ),
        ),
      ),
    ),
  );

  /// Document card from reference 068: type badge top left, two-line name at
  /// the bottom. Tapping opens the text the model receives.
  Widget fileTile(Data file, {VoidCallback? onRemove}) {
    final pdf = file['kind'] == 'pdf';
    final type = pdf
        ? 'PDF'
        : RegExp(
            r'\.(md|markdown)$',
            caseSensitive: false,
          ).hasMatch(file['name'])
        ? 'MD'
        : 'TXT';
    final tint = pdf ? const Color(0xffe5483f) : muted;
    return Semantics(
      button: true,
      label: '$type document, ${file['name']}',
      hint: 'Shows the text sent to the model',
      excludeSemantics: onRemove == null,
      child: Stack(
        children: [
          Material(
            color: dark ? const Color(0xff333333) : const Color(0xffededed),
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: () => previewFile(file),
              child: SizedBox.square(
                dimension: 120,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(14, 14, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(C.doc_text, color: tint, size: 20),
                      Text(
                        type,
                        style: TextStyle(
                          color: tint,
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: .3,
                        ),
                      ),
                      const Spacer(),
                      Text(
                        file['name'],
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.onSurface,
                          fontSize: 15,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (onRemove != null) removeBadge('Remove document', onRemove),
        ],
      ),
    );
  }

  void previewFile(Data file) {
    final text = file['text'] as String;
    final pages = file['pages'] as int?;
    final note = pages == null
        ? 'This text is sent to the model with your message.'
        : file['truncated'] == true
        ? 'Text from pages 1 to ${file['kept']} of $pages is sent to the model. The rest was too long.'
        : 'Text from all $pages ${pages == 1 ? 'page' : 'pages'} is sent to the model.';
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      backgroundColor: dark ? const Color(0xff212121) : Colors.white,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .72,
        maxChildSize: .95,
        builder: (ctx, controller) => ListView(
          controller: controller,
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 28),
          children: [
            Text(
              file['name'],
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(note, style: TextStyle(color: muted, fontSize: 14)),
            const SizedBox(height: 18),
            SelectableText(
              text,
              style: const TextStyle(fontSize: 15, height: 1.45),
            ),
          ],
        ),
      ),
    );
  }

  /// Text sent with one message across all attached documents, in UTF-8
  /// bytes. PDFs are cut to what remains; text files must fit whole.
  static const fileTextBudget = 64000;

  Future<void> addFile() async {
    if (files.length >= 3) {
      notice('Attach up to three documents per message.');
      return;
    }
    final used = files.fold<int>(
      0,
      (bytes, f) => bytes + utf8.encode(f['text']).length,
    );
    if (fileTextBudget - used < 2000) {
      notice('These documents already fill the text limit for one message.');
      return;
    }
    try {
      final doc = await Document.choose(
        type: const XTypeGroup(
          label: 'PDF, text and Markdown',
          extensions: ['pdf', 'txt', 'md', 'markdown'],
          mimeTypes: ['application/pdf', 'text/plain', 'text/markdown'],
        ),
      );
      if (doc == null || !mounted) return;
      if (RegExp(r'\.pdf$', caseSensitive: false).hasMatch(doc.name)) {
        final bytes = await doc.readBytes(
          20 * 1024 * 1024,
          'Choose a PDF under 20 MB.',
        );
        if (bytes.length < 5 ||
            String.fromCharCodes(bytes.sublist(0, 5)) != '%PDF-') {
          throw const OakError('This file is not a PDF.');
        }
        final pdf = await readPdfText(bytes, limit: fileTextBudget - used);
        if (!mounted) return;
        setState(
          () => files.add({
            'name': doc.name,
            'kind': 'pdf',
            'text': pdf.text,
            'pages': pdf.pages,
            'kept': pdf.kept,
            'truncated': pdf.truncated,
          }),
        );
        if (pdf.truncated) {
          notice(
            'Only pages 1 to ${pdf.kept} of ${pdf.pages} fit. The model is told the rest is missing.',
          );
        }
        return;
      }
      if (!RegExp(
        r'\.(txt|md|markdown)$',
        caseSensitive: false,
      ).hasMatch(doc.name)) {
        throw const OakError('Choose a PDF, text or Markdown document.');
      }
      final bytes = await doc.readBytes(
        fileTextBudget - used,
        'Text documents can total up to 64 KB per message.',
      );
      final content = utf8.decode(bytes, allowMalformed: true);
      if (content.trim().isEmpty ||
          content.contains('\u0000') ||
          content.contains('\uFFFD')) {
        throw const OakError('Choose a nonempty UTF-8 document.');
      }
      if (mounted) {
        setState(() => files.add({'name': doc.name, 'text': content}));
      }
    } on FormatException catch (e) {
      // Only readBytes throws these, with a message written for people.
      notice(e.message);
    } catch (e) {
      notice(friendly(e));
    }
  }

  Future<void> plus() async {
    focus.unfocus();
    unawaited(voice.stop());
    final choice = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black12,
      builder: (ctx) => SafeArea(
        child: Align(
          alignment: Alignment.bottomLeft,
          heightFactor: 1,
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: FloatSurface(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 500),
                child: SizedBox(
                  width: 270,
                  child: ListView(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shrinkWrap: true,
                  children: [
                    for (final (icon, label) in [
                      (C.camera, 'Camera'),
                      (C.photo, 'Photos'),
                      (C.paperclip, 'Files'),
                      (C.paintbrush, 'Create image'),
                      (C.book, 'Library'),
                      (C.square_grid_2x2, 'Models and agents'),
                      if (s.voiceEnabled) (C.waveform, 'Voice chat'),
                      if (s.voiceEnabled) (Icons.graphic_eq_rounded, 'Live voice'),
                    ])
                      ListTile(
                        leading: CircleAvatar(
                          radius: 22,
                          backgroundColor: colors.surfaceContainerHighest,
                          child: Icon(icon, color: colors.onSurface, size: 21),
                        ),
                        title: Text(label),
                        subtitle: label == 'Files'
                            ? const Text('PDF, text or Markdown')
                            : label == 'Create image'
                            ? Text(
                                s.tool('image') == null
                                    ? 'Needs an OpenAI or Gemini connection'
                                    : 'Describe it, or attach a photo to edit',
                              )
                            : label == 'Live voice'
                            ? Text(
                                s.tool('live') == null
                                    ? 'Needs an OpenAI connection'
                                    : 'Real-time voice conversation',
                              )
                            : null,
                        onTap: () => Navigator.pop(ctx, label),
                      ),
                  ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    if (!mounted) return;
    switch (choice) {
      case 'Camera':
        await addPhotos(camera: true);
      case 'Photos':
        await addPhotos();
      case 'Files':
        await addFile();
      case 'Create image':
        if (s.tool('image') == null) {
          notice(
            'Add an OpenAI or Gemini connection in Settings › AI to create images.',
          );
        } else {
          await showModalBottomSheet<void>(
            context: context,
            isScrollControlled: true,
            backgroundColor: Colors.transparent,
            builder: (_) => ImageCreateSheet(
              onSelect: (prompt, style, aspect) {
                unawaited(voice.stop());
                final photos = List<Data>.of(pictures);
                pictures.clear();
                unawaited(
                  s.createImage(prompt, pictures: photos, style: style, shape: aspect),
                );
              },
            ),
          );
        }
      case 'Library':
        await search(library: true);
      case 'Models and agents':
        await picker();
      case 'Voice chat':
        await useVoice();
      case 'Live voice':
        if (s.tool('live') == null) {
          notice('Add an OpenAI connection in Settings › AI to use live voice.');
        } else {
          await Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => LiveVoicePage(gateway: s.gateway)),
          );
        }
    }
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
                    ? 'Upload ${(c['messages'] as List).length} messages and ${(c['messages'] as List).expand((m) => m['files'] as List? ?? []).length} attached documents, including their text, to your Firebase account. New messages in this chat will sync. Your model stays local.${(c['messages'] as List).any((m) => (m['images'] as List?)?.isNotEmpty == true) ? ' Photos stay on this device and show as unavailable elsewhere.' : ''}'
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

  void _showArchivedChats() {
    final archived = s.chats.where((c) => c['archived'] == true).toList();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.6,
        minChildSize: 0.3,
        maxChildSize: 0.9,
        expand: false,
        builder: (_, controller) => Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Row(
                children: [
                  const Text(
                    'Archived chats',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  Text(
                    '${archived.length}',
                    style: TextStyle(
                      fontSize: 14,
                      color: colors.onSurface.withValues(alpha: .5),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: archived.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            C.archivebox,
                            size: 48,
                            color: colors.onSurface.withValues(alpha: .3),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No archived chats',
                            style: TextStyle(
                              fontSize: 16,
                              color: colors.onSurface.withValues(alpha: .5),
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      controller: controller,
                      itemCount: archived.length,
                      itemBuilder: (_, i) {
                        final c = archived[i];
                        return ListTile(
                          title: Text(
                            c['title'] ?? 'Untitled',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: PopupMenuButton<String>(
                            tooltip: 'Options',
                            onSelected: (v) async {
                              if (v == 'unarchive') {
                                await s.change(c, {'archived': false});
                                if (ctx.mounted) Navigator.pop(ctx);
                              } else if (v == 'delete') {
                                await s.change(c, null);
                                if (ctx.mounted) Navigator.pop(ctx);
                              }
                            },
                            itemBuilder: (_) => [
                              const PopupMenuItem(
                                value: 'unarchive',
                                child: Text('Unarchive'),
                              ),
                              PopupMenuItem(
                                value: 'delete',
                                child: Text(
                                  'Delete',
                                  style: TextStyle(color: colors.error),
                                ),
                              ),
                            ],
                          ),
                          onTap: () {
                            Navigator.pop(ctx);
                            s.open(c);
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget menu(Data c, {bool inChat = true}) => PopupMenuButton<String>(
    enabled: !s.sending,
    tooltip: 'Chat options',
    padding: EdgeInsets.zero,
    icon: const Icon(C.ellipsis, size: 23),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    elevation: 5,
    color: dark ? const Color(0xff282828) : Colors.white,
    onSelected: (v) {
      if (v == 'files') {
        search(library: true, current: true);
        return;
      }
      if (v == 'share') {
        share(
          [
            for (final m in c['messages'])
              "${m['role'] == 'user' ? 'You' : 'Oakai'}\n${m['text']}",
          ].join('\n\n'),
        );
        return;
      }
      if (v == 'model') {
        picker();
        return;
      }
      if (v == 'find') {
        openFind();
        return;
      }
      action(c, v);
    },
    itemBuilder: (_) => [
      for (final (key, label, icon) in [
        ('share', 'Share text', C.square_arrow_up),
        if (inChat) ('model', 'Models and agents', C.square_grid_2x2),
        if (inChat && (c['messages'] as List? ?? []).isNotEmpty)
          ('find', 'Find in chat', C.search),
        ('pin', c['pinned'] == true ? 'Unpin' : 'Pin', C.pin),
        ('rename', 'Rename', C.pencil),
        if (inChat) ('files', 'Uploaded files', C.paperclip),
        if (c['local'] == true) ('sync', 'Sync this chat', C.cloud_upload),
        (
          'archive',
          c['archived'] == true ? 'Unarchive' : 'Archive',
          C.archivebox,
        ),
        ('delete', 'Delete', C.trash),
      ])
        PopupMenuItem(
          value: key,
          height: 43,
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: key == 'delete' ? colors.error : colors.onSurface,
              ),
              const SizedBox(width: 14),
              Text(
                label,
                style: TextStyle(
                  fontSize: 16,
                  color: key == 'delete' ? colors.error : colors.onSurface,
                ),
              ),
            ],
          ),
        ),
    ],
  );

  Widget sidebar() {
    final chats = s.chats.where((c) => c['archived'] != true);
    final pinned = chats.where((c) => c['pinned'] == true).toList();
    final recents = chats.where((c) => c['pinned'] != true).toList();
    final pad = wide ? 16.0 : 24.0;
    Widget headline(String title) => Padding(
      padding: EdgeInsets.fromLTRB(pad, 22, 12, 8),
      child: Text(
        title,
        style: TextStyle(
          fontWeight: FontWeight.w600,
          fontSize: wide ? 14 : 17,
          letterSpacing: -.35,
        ),
      ),
    );
    Widget row(IconData icon, String label, VoidCallback callback) => ListTile(
      onTap: s.sending ? null : callback,
      contentPadding: EdgeInsets.symmetric(horizontal: pad),
      minTileHeight: wide ? 43 : 48,
      horizontalTitleGap: 14,
      minLeadingWidth: 22,
      leading: Icon(icon, size: wide ? 20 : 22, color: colors.onSurface),
      title: Text(
        label,
        style: TextStyle(
          fontSize: wide ? 15 : 17,
          letterSpacing: -.3,
          fontWeight: FontWeight.w500,
        ),
      ),
    );
    Widget chat(Data c) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Material(
        color: c['id'] == s.currentId
            ? colors.surfaceContainer
            : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: s.sending ? null : () => openChat(c),
          onLongPress: s.sending ? null : () => _showChatPreview(c),
          onSecondaryTap: s.sending ? null : () => chatActions(c),
          child: Container(
            padding: EdgeInsets.only(left: pad - 8, right: wide ? 0 : 10),
            constraints: BoxConstraints(minHeight: wide ? 42 : 48),
            child: Row(
              children: [
                if (c['pinned'] == true) ...[
                  const Icon(C.chat_bubble, size: 21),
                  const SizedBox(width: 14),
                ],
                Expanded(
                  child: Text(
                    c['title'],
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: wide ? 14 : 17,
                      letterSpacing: -.2,
                    ),
                  ),
                ),
                if (wide) menu(c, inChat: false),
              ],
            ),
          ),
        ),
      ),
    );
    return Material(
      color: wide ? colors.surfaceContainerLow : colors.surface,
      child: SafeArea(
        child: Stack(
          children: [
            ListView(
              padding: const EdgeInsets.only(bottom: 106),
              children: [
                Padding(
                  padding: EdgeInsets.fromLTRB(pad, 10, pad, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Oakai',
                          style: TextStyle(
                            fontWeight: FontWeight.w600,
                            fontSize: wide ? 20 : 23,
                            letterSpacing: -.7,
                          ),
                        ),
                      ),
                      FloatSurface(
                        child: chatButton(
                          'Search chats',
                          const Icon(C.search, size: 24),
                          s.sending ? null : () => search(),
                        ),
                      ),
                      if (wide)
                        chatButton(
                          'Hide sidebar',
                          const Icon(C.sidebar_left, size: 20),
                          () => setState(() => collapsed = true),
                        ),
                    ],
                  ),
                ),
                row(C.book, 'Library', () => search(library: true)),
                row(Icons.folder_outlined, 'Projects', () async {
                  drawer(false);
                  final result = await Navigator.push<Data>(
                    context,
                    MaterialPageRoute(builder: (_) => ProjectsPage(user: widget.user)),
                  );
                  if (result != null && mounted) {
                    final action = result['action'] as String?;
                    final projectId = result['projectId'] as String?;
                    if (projectId != null) {
                      await s.setProject(projectId);
                    }
                    if (action == 'newChat') {
                      s.newChat(keepProject: true);
                    } else if (action == 'openChat') {
                      final chatId = result['chatId'] as String?;
                      final chat = s.chats.where((c) => c['id'] == chatId).firstOrNull;
                      if (chat != null) s.open(chat);
                    }
                  }
                }),
                row(C.square_grid_2x2, 'Models and agents', settings),
                row(
                  C.arrow_down_circle,
                  'Local models',
                  () => navigate(ModelLibrary(session: s)),
                ),
                if (s.voiceEnabled)
                  row(C.waveform, 'Voice', () {
                    drawer(false);
                    useVoice();
                  }),
                row(C.archivebox, 'Archived', () {
                  drawer(false);
                  _showArchivedChats();
                }),
                if (pinned.isNotEmpty) ...[
                  headline('Pinned'),
                  ...pinned.map(chat),
                ],
                headline('Recents'),
                if (recents.isEmpty)
                  Padding(
                    padding: EdgeInsets.fromLTRB(pad, 12, 8, 0),
                    child: Text(
                      'No recent conversations',
                      style: TextStyle(fontSize: wide ? 14 : 16, color: muted),
                    ),
                  ),
                ...recents.map(chat),
              ],
            ),
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      (wide ? colors.surfaceContainerLow : colors.surface)
                          .withValues(alpha: 0),
                      wide ? colors.surfaceContainerLow : colors.surface,
                    ],
                  ),
                ),
                padding: EdgeInsets.fromLTRB(pad + 6, 26, pad, 14),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    FloatSurface(
                      fill: accent,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: accent.computeLuminance() > .55
                              ? Colors.black
                              : Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 19),
                          minimumSize: const Size(108, 48),
                        ),
                        onPressed: s.sending ? null : reset,
                        icon: const Icon(C.square_pencil, size: 22),
                        label: const Text(
                          'Chat',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
                    FloatSurface(
                      child: chatButton(
                        'Settings',
                        const Icon(C.gear_alt, size: 25),
                        s.sending ? null : account,
                        size: 48,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _showChatPreview(Data c) async {
    HapticFeedback.mediumImpact();
    final messages = (c['messages'] as List?)?.cast<Data>() ?? [];
    final open = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: colors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      builder: (ctx) => FractionallySizedBox(
        heightFactor: .7,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      c['title'] as String? ?? 'Chat',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: messages.isEmpty
                  ? Center(
                      child: Text(
                        'No messages yet',
                        style: TextStyle(color: muted),
                      ),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: messages.length,
                      itemBuilder: (_, i) {
                        final m = messages[i];
                        final isUser = m['role'] == 'user';
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              CircleAvatar(
                                radius: 14,
                                backgroundColor: isUser
                                    ? colors.primaryContainer
                                    : colors.secondaryContainer,
                                child: Icon(
                                  isUser ? Icons.person : C.sparkles,
                                  size: 14,
                                  color: isUser
                                      ? colors.onPrimaryContainer
                                      : colors.onSecondaryContainer,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  (m['text'] as String?)?.trim() ?? '',
                                  maxLines: 4,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 14,
                                    height: 1.4,
                                    color: colors.onSurface.withValues(alpha: .85),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    onPressed: () => Navigator.pop(ctx, true),
                    child: const Text('Open chat'),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
    if (open == true && mounted) openChat(c);
  }

  Future<void> chatActions(Data c) async {
    HapticFeedback.selectionClick();
    final value = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 10),
              child: Text(
                c['title'],
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontWeight: FontWeight.w600,
                  fontSize: 17,
                ),
              ),
            ),
            for (final (key, label, icon) in [
              ('pin', c['pinned'] == true ? 'Unpin' : 'Pin', C.pin),
              ('rename', 'Rename', C.pencil),
              if (c['local'] == true)
                ('sync', 'Sync this chat', C.cloud_upload),
              ('archive', 'Archive', C.archivebox),
              ('delete', 'Delete', C.trash),
            ])
              ListTile(
                leading: Icon(
                  icon,
                  color: key == 'delete' ? colors.error : colors.onSurface,
                ),
                title: Text(label),
                onTap: () => Navigator.pop(ctx, key),
              ),
          ],
        ),
      ),
    );
    if (mounted && value != null) await action(c, value);
  }

  Future<void> picker() async {
    unawaited(voice.stop());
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
                subtitle: Text(
                  c.connection == 'owner-lm'
                      ? 'LM Studio · PC gateway'
                      : c.isLocal && c.connection != 'gguf'
                      ? '${c.provider} · Direct LAN'
                      : c.provider,
                ),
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

  double get imageSide =>
      math.min(MediaQuery.sizeOf(context).width - 40, 420).toDouble();

  /// A created image: large, tappable for the full-screen viewer, with share,
  /// edit and feedback actions.
  Widget createdImage(Data m, int i) {
    final img = (m['images'] as List).cast<Map>().first;
    final id = img['id'] as String;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FutureBuilder<Uint8List?>(
            future: picture(id),
            builder: (_, snap) => snap.connectionState == ConnectionState.done
                ? pictureTile(id, snap.data, size: imageSide)
                : SizedBox.square(dimension: imageSide),
          ),
          if ((m['text'] as String).isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: SelectableText(
                m['text'],
                style: TextStyle(fontSize: 16, color: colors.onSurface),
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Wrap(
              children: [
                chatButton(
                  'Share image',
                  Icon(C.square_arrow_up, color: muted, size: 17),
                  () async {
                    final bytes = await picture(id);
                    if (bytes == null) return;
                    await SharePlus.instance.share(
                      ShareParams(
                        files: [
                          XFile.fromData(
                            bytes,
                            mimeType: img['mime'],
                            name:
                                'oakai-image.${(img['mime'] as String).split('/').last}',
                          ),
                        ],
                        downloadFallbackEnabled: true,
                      ),
                    );
                  },
                  size: 34,
                ),
                chatButton(
                  'Edit image',
                  Icon(C.paintbrush, color: muted, size: 18),
                  s.sending
                      ? null
                      : () {
                          setState(() => imageMode = true);
                          focus.requestFocus();
                        },
                  size: 34,
                ),
                if (!s.temporary && s.current != null)
                  for (final vote in [1, -1])
                    chatButton(
                      vote == 1 ? 'Helpful' : 'Not helpful',
                      Icon(
                        vote == 1
                            ? (m['rating'] == vote
                                  ? C.hand_thumbsup_fill
                                  : C.hand_thumbsup)
                            : (m['rating'] == vote
                                  ? C.hand_thumbsdown_fill
                                  : C.hand_thumbsdown),
                        color: muted,
                        size: 17,
                      ),
                      s.sending ? null : () => s.rate(i, vote),
                      size: 34,
                      selected: m['rating'] == vote,
                    ),
              ],
            ),
          ),
          if (m['model'] != null)
            Text(
              'Created with ${m['model']}',
              style: TextStyle(color: muted, fontSize: 13),
            ),
        ],
      ),
    );
  }

  Widget message(int i) {
    final m = s.turns[i];
    final last = i == s.turns.length - 1;
    final text = m['text'] as String;
    final hit = finding && currentMatch?.message == i ? currentMatch : null;
    if (m['role'] == 'user') {
      final bubble = dark
          ? Color.alphaBlend(accent.withValues(alpha: .3), colors.surface)
          : Color.alphaBlend(accent.withValues(alpha: .12), Colors.white);
      final ink = dark ? Colors.white : Color.lerp(accent, Colors.black, .32)!;
      return Align(
        alignment: Alignment.centerRight,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: MediaQuery.sizeOf(context).width.clamp(0, 730) * .75,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if ((m['images'] as List?)?.isNotEmpty == true)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final img in m['images'] as List)
                        FutureBuilder<Uint8List?>(
                          future: picture(img['id']),
                          builder: (_, snap) =>
                              snap.connectionState == ConnectionState.done
                              ? pictureTile(
                                  img['id'],
                                  snap.data,
                                  size: (m['images'] as List).length == 1
                                      ? 200
                                      : 120,
                                )
                              : SizedBox.square(
                                  dimension: (m['images'] as List).length == 1
                                      ? 200
                                      : 120,
                                ),
                        ),
                    ],
                  ),
                ),
              if ((m['files'] as List?)?.isNotEmpty == true)
                Padding(
                  padding: const EdgeInsets.only(top: 5),
                  child: Wrap(
                    alignment: WrapAlignment.end,
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final file in m['files'] as List)
                        fileTile(Data.from(file)),
                    ],
                  ),
                ),
              Container(
                margin: const EdgeInsets.only(bottom: 28, top: 5),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  color: bubble,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: SelectableText.rich(
                  highlightPlain(
                    text,
                    hit?.start ?? -1,
                    hit?.end ?? -1,
                    TextStyle(
                      fontSize: 17,
                      height: 1.45,
                      letterSpacing: -.2,
                      color: ink,
                    ),
                    colors.brightness,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (m['pending'] == 'image') {
      return Padding(
        padding: const EdgeInsets.only(bottom: 28),
        child: SceneLoader(size: imageSide),
      );
    }
    if (m['generated'] == 'image') return createdImage(m, i);
    if (text.isEmpty) {
      return Align(
        alignment: Alignment.centerLeft,
        child: Container(
          width: 14,
          height: 14,
          decoration: BoxDecoration(
            color: colors.onSurface,
            shape: BoxShape.circle,
          ),
        ),
      );
    }
    final thinking = m['thinking'] as String?;
    final isStreaming = last && s.sending;
    Widget content = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (thinking != null && thinking.isNotEmpty)
          ThinkingBlock(thinking: thinking, colors: colors),
        MarkdownBody(
          data: hit == null ? text : markFindMatch(text, hit.start, hit.end),
          inlineSyntaxes: [findMarkSyntax],
          builders: {
            'findmark': FindMarkBuilder(colors.brightness),
            if (s.canvasEnabled)
              'pre': CodeBlockBuilder(colors: colors, notice: notice),
          },
          // Models put one item per line without Markdown hard breaks; keep
          // those lines apart as ChatGPT does instead of joining them.
          softLineBreak: true,
          selectable: true,
          shrinkWrap: true,
          styleSheet: MarkdownStyleSheet(
            p: TextStyle(
              fontSize: 17,
              height: 1.48,
              letterSpacing: -.15,
              color: colors.onSurface,
            ),
            h1: const TextStyle(fontSize: 23, fontWeight: FontWeight.w600),
            h2: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600),
            h3: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
            strong: const TextStyle(fontWeight: FontWeight.w600),
            blockSpacing: 14,
            listIndent: 23,
            // Bullets and numbers default to a fixed dark colour, which
            // vanishes in dark mode; match the body text instead.
            listBullet: TextStyle(
              fontSize: 17,
              height: 1.48,
              color: colors.onSurface,
            ),
            code: TextStyle(
              fontFamily: 'monospace',
              fontSize: 14,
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
        if (!last || !s.sending) ...[
          if (voice.speaking)
            Padding(
              padding: const EdgeInsets.only(top: 12, bottom: 4),
              child: ReadAloudBar(voice: voice),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Wrap(
              children: [
                chatButton(
                  'Copy',
                  Icon(C.doc_on_doc, color: muted, size: 17),
                  () async {
                    await Clipboard.setData(ClipboardData(text: text));
                    notice('Message copied');
                  },
                  size: 34,
                ),
                if (!voice.speaking && s.voiceEnabled)
                  chatButton(
                    'Read aloud',
                    Icon(C.speaker_2, color: muted, size: 18),
                    () => useVoice(read: text),
                    size: 34,
                  ),
                if (!s.temporary && s.current != null)
                  for (final vote in [1, -1])
                    chatButton(
                      vote == 1 ? 'Helpful' : 'Not helpful',
                      Icon(
                        vote == 1
                            ? (m['rating'] == vote
                                  ? C.hand_thumbsup_fill
                                  : C.hand_thumbsup)
                            : (m['rating'] == vote
                                  ? C.hand_thumbsdown_fill
                                  : C.hand_thumbsdown),
                        color: muted,
                        size: 17,
                      ),
                      s.sending
                          ? null
                          : () async {
                              await s.rate(i, vote);
                              if (s.error == null) {
                                notice('Feedback saved in this chat.');
                              }
                            },
                      size: 34,
                      selected: m['rating'] == vote,
                    ),
                chatButton(
                  'Share response',
                  Icon(C.square_arrow_up, color: muted, size: 17),
                  () => share(text),
                  size: 34,
                ),
                PopupMenuButton<String>(
                  tooltip: 'Response options',
                  padding: EdgeInsets.zero,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(22),
                  ),
                  onSelected: (value) async {
                    if (value == 'retry') {
                      await s.retry();
                    }
                    if (value == 'branch') {
                      await s.branch(i);
                      if (mounted) toEnd();
                    }
                    if (value == 'models') picker();
                    if (value == 'details') _showMessageDetails(m);
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'models',
                      enabled: !s.sending,
                      child: Text(m['model'] ?? 'Models and agents'),
                    ),
                    if (last)
                      PopupMenuItem(
                        value: 'retry',
                        enabled: s.selected != null && !s.sending,
                        child: const Text('Retry'),
                      ),
                    if (!s.temporary && s.current != null)
                      PopupMenuItem(
                        value: 'branch',
                        enabled: s.selected != null && !s.sending,
                        child: const Text('Branch in new chat'),
                      ),
                    const PopupMenuItem(
                      value: 'details',
                      child: Text('Message details'),
                    ),
                  ],
                  child: SizedBox.square(
                    dimension: 34,
                    child: Icon(C.ellipsis, color: muted, size: 18),
                  ),
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
      ],
    );
    if (isStreaming && text.length < 100) {
      return AnimatedOpacity(
        opacity: 1.0,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeOut,
        child: content,
      );
    }
    return content;
  }

  void _showMessageDetails(Data m) {
    final colors = Theme.of(context).colorScheme;
    final model = m['model'] as String?;
    final role = m['role'] as String? ?? 'unknown';
    final text = m['text'] as String? ?? '';
    final thinking = m['thinking'] as String?;
    final images = m['images'] as List?;
    final files = m['files'] as List?;
    final rating = m['rating'] as int?;

    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Message details',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: colors.onSurface,
                ),
              ),
              const SizedBox(height: 16),
              _DetailRow(
                label: 'Role',
                value: role == 'user' ? 'You' : 'Assistant',
                colors: colors,
              ),
              if (model != null)
                _DetailRow(label: 'Model', value: model, colors: colors),
              _DetailRow(
                label: 'Characters',
                value: '${text.length}',
                colors: colors,
              ),
              _DetailRow(
                label: 'Words',
                value: '${text.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).length}',
                colors: colors,
              ),
              if (thinking != null && thinking.isNotEmpty)
                _DetailRow(
                  label: 'Thinking',
                  value: '${thinking.length} chars',
                  colors: colors,
                ),
              if (images != null && images.isNotEmpty)
                _DetailRow(
                  label: 'Images',
                  value: '${images.length}',
                  colors: colors,
                ),
              if (files != null && files.isNotEmpty)
                _DetailRow(
                  label: 'Attachments',
                  value: '${files.length}',
                  colors: colors,
                ),
              if (rating != null)
                _DetailRow(
                  label: 'Feedback',
                  value: rating == 1 ? 'Helpful' : 'Not helpful',
                  colors: colors,
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget composer() {
    final unavailable = s.turns.isNotEmpty && s.selected == null && !s.loading;
    return ValueListenableBuilder(
      valueListenable: input,
      builder: (context, value, _) {
        final expanded =
            value.text.isNotEmpty || files.isNotEmpty || pictures.isNotEmpty;
        final sendable = value.text.trim().isNotEmpty;
        final compact =
            MediaQuery.sizeOf(context).height -
                MediaQuery.viewInsetsOf(context).bottom <
            450;
        final field = Focus(
          key: fieldKey,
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
            controller: input,
            focusNode: focus,
            minLines: 1,
            maxLines: compact ? 2 : 5,
            maxLength: 12000,
            textInputAction: TextInputAction.newline,
            style: const TextStyle(
              fontSize: 17,
              letterSpacing: -.25,
              height: 1.4,
            ),
            decoration: InputDecoration(
              hintText: voice.listening
                  ? 'Listening…'
                  : imageMode
                  ? 'Create image'
                  : 'Ask Oakai',
              isCollapsed: true,
              hintStyle: TextStyle(
                color: imageMode && !voice.listening
                    ? const Color(0xff3884f5)
                    : dark
                    ? Colors.white54
                    : const Color(0xff888888),
              ),
              prefixIconConstraints: const BoxConstraints(
                minWidth: 0,
                minHeight: 0,
              ),
              prefixIcon: imageMode
                  ? Semantics(
                      button: true,
                      label: 'Create image is on. Turn off',
                      excludeSemantics: true,
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => setState(() => imageMode = false),
                        child: const Padding(
                          padding: EdgeInsets.fromLTRB(0, 0, 8, 0),
                          child: Icon(
                            C.photo_on_rectangle,
                            color: Color(0xff3884f5),
                            size: 21,
                          ),
                        ),
                      ),
                    )
                  : null,
              border: InputBorder.none,
              counterText: '',
            ),
          ),
        );
        final side = expanded || wide || MediaQuery.sizeOf(context).width < 360
            ? 12.0
            : 33.0;
        return Padding(
          padding: EdgeInsets.fromLTRB(
            side,
            5,
            side,
            MediaQuery.viewInsetsOf(context).bottom > 0 ? 8 : 14,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (s.error != null)
                Material(
                  color: colors.errorContainer,
                  borderRadius: BorderRadius.circular(20),
                  child: Padding(
                    padding: const EdgeInsets.only(left: 14),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            s.error!,
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: colors.onErrorContainer,
                              fontSize: 13,
                            ),
                          ),
                        ),
                        if (!s.sending &&
                            s.turns.isNotEmpty &&
                            s.selected != null)
                          TextButton(
                            onPressed: s.retry,
                            child: const Text('Retry'),
                          ),
                        chatButton(
                          'Dismiss error',
                          const Icon(C.xmark, size: 15),
                          s.clear,
                        ),
                      ],
                    ),
                  ),
                ),
              if (unavailable)
                TextButton(
                  onPressed: settings,
                  child: const Text(
                    'Reconnect the original model in AI settings',
                  ),
                ),
              if (!unavailable)
                FloatSurface(
                  fill: dark
                      ? const Color(0xff262626)
                      : const Color(0xfffcfcfc),
                  radius: 26,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (pictures.isNotEmpty || files.isNotEmpty)
                        SizedBox(
                          height: 136,
                          child: ListView(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.fromLTRB(14, 14, 10, 2),
                            children: [
                              for (final p in pictures)
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: pictureTile(
                                    p['id'],
                                    p['bytes'],
                                    onRemove: () =>
                                        setState(() => pictures.remove(p)),
                                  ),
                                ),
                              for (final file in files)
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: fileTile(
                                    file,
                                    onRemove: () =>
                                        setState(() => files.remove(file)),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      if (expanded)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                          child: field,
                        ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(2, 2, 8, 2),
                        child: Row(
                          children: [
                            chatButton(
                              'Add attachment or tool',
                              const Icon(C.plus, size: 24),
                              s.sending ? null : plus,
                            ),
                            if (expanded)
                              const Spacer()
                            else
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 3),
                                  child: field,
                                ),
                              ),
                            if (s.voiceEnabled)
                              chatButton(
                                voice.listening ? 'Stop dictation' : 'Dictate',
                                Icon(
                                  C.mic,
                                  size: 24,
                                  color: voice.listening
                                      ? accent
                                      : colors.onSurface,
                                ),
                                s.sending ? null : () => useVoice(dictate: true),
                              ),
                            const SizedBox(width: 6),
                            Material(
                              color: s.sending
                                  ? colors.onSurface
                                  : sendable || s.voiceEnabled
                                      ? accent
                                      : colors.onSurface.withValues(alpha: .3),
                              shape: const CircleBorder(),
                              child: chatButton(
                                s.sending
                                    ? 'Stop'
                                    : sendable
                                        ? 'Send'
                                        : s.voiceEnabled
                                            ? 'Voice chat'
                                            : 'Send',
                                s.sending
                                    ? Icon(
                                        C.stop_fill,
                                        color: colors.surface,
                                        size: 16,
                                      )
                                    : sendable
                                        ? const Icon(
                                            Icons.arrow_upward_rounded,
                                            size: 22,
                                            color: Colors.white,
                                          )
                                        : s.voiceEnabled
                                            ? const ChatGlyph(
                                                'wave',
                                                size: 20,
                                                color: Colors.white,
                                              )
                                            : Icon(
                                                Icons.arrow_upward_rounded,
                                                size: 22,
                                                color: Colors.white.withValues(alpha: .5),
                                              ),
                                s.sending
                                    ? s.stop
                                    : sendable
                                        ? submit
                                        : s.voiceEnabled
                                            ? () => useVoice()
                                            : null,
                                size: 33,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget findBar() {
    final query = findInput.text.trim();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: FloatSurface(
        child: SizedBox(
          height: 52,
          child: Row(
            children: [
              const SizedBox(width: 16),
              Icon(C.search, size: 21, color: muted),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: findInput,
                  focusNode: findFocus,
                  autofocus: true,
                  textInputAction: TextInputAction.search,
                  onChanged: runFind,
                  onSubmitted: (_) {
                    stepFind(1);
                    findFocus.requestFocus();
                  },
                  style: const TextStyle(fontSize: 17),
                  decoration: InputDecoration(
                    hintText: 'Find in chat',
                    hintStyle: TextStyle(color: muted),
                    border: InputBorder.none,
                    isCollapsed: true,
                  ),
                ),
              ),
              if (query.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(left: 8, right: 4),
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      matches.isEmpty
                          ? 'No results'
                          : '${matchAt + 1} of ${matches.length}',
                      style: TextStyle(color: muted, fontSize: 16),
                    ),
                  ),
                ),
              chatButton(
                'Next match',
                const Icon(C.chevron_down, size: 20),
                matches.isEmpty ? null : () => stepFind(1),
                size: 40,
              ),
              chatButton(
                'Previous match',
                const Icon(C.chevron_up, size: 20),
                matches.isEmpty ? null : () => stepFind(-1),
                size: 40,
              ),
              chatButton(
                'Close find',
                const Icon(C.xmark, size: 20),
                closeFind,
                size: 40,
              ),
              const SizedBox(width: 6),
            ],
          ),
        ),
      ),
    );
  }

  Widget header() {
    if (finding) return findBar();
    final has = s.turns.isNotEmpty;
    final model = s.selected;
    final name = model?.label ?? (s.choices.isEmpty ? 'Connect' : 'Models');
    // Always name the active model or agent; long names ellipsize and the
    // tooltip keeps the full label and provider. Bedrock inference profiles
    // prefix their geography, which the pill does not need.
    final short = name.replaceFirst(
      RegExp(r'^(US|EU|APAC|AU|JP|CA|Global)\s+'),
      '',
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: Row(
        children: [
          if (!wide || collapsed)
            FloatSurface(
              child: chatButton(
                'Open sidebar',
                const ChatGlyph('menu'),
                () => wide ? setState(() => collapsed = false) : drawer(true),
              ),
            ),
          if (!has || wide) ...[
            const SizedBox(width: 12),
            Expanded(
              // heightFactor keeps the header as tall as its controls; an
              // unbounded Align would stretch the row to the full pane.
              child: Align(
                alignment: Alignment.centerLeft,
                heightFactor: 1,
                child: FloatSurface(
                  child: Tooltip(
                    message: model == null
                        ? 'Models and agents'
                        : '${model.label} · ${model.provider}',
                    child: TextButton(
                      onPressed: s.sending ? null : picker,
                      style: TextButton.styleFrom(
                        minimumSize: const Size(80, 44),
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ChatGlyph('star', size: 21, color: accent),
                          const SizedBox(width: 5),
                          Flexible(
                            child: Text(
                              short,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: accent,
                                fontSize: 17,
                                fontWeight: FontWeight.w600,
                                letterSpacing: -.4,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(width: 10),
          if (!has) ...[
            FloatSurface(
              fill: s.temporary ? colors.onSurface : null,
              child: chatButton(
                s.temporary ? 'Use chat history' : 'Temporary chat',
                ChatGlyph(
                  'temporary',
                  color: s.temporary ? colors.surface : null,
                ),
                s.toggleTemporary,
              ),
            ),
          ] else ...[
            if (!wide) const Spacer(),
            FloatSurface(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  chatButton(
                    'New chat',
                    const Icon(C.square_pencil, size: 23),
                    s.sending ? null : reset,
                  ),
                  if (s.current != null)
                    SizedBox.square(dimension: 44, child: menu(s.current!))
                  else
                    chatButton(
                      'Models and agents',
                      const Icon(C.ellipsis, size: 22),
                      s.sending ? null : picker,
                    ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget suggestions() {
    Widget suggestion(IconData icon, String title, VoidCallback tap) => InkWell(
      borderRadius: BorderRadius.circular(20),
      onTap: tap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Row(
          children: [
            Icon(icon, size: 20, color: muted),
            const SizedBox(width: 16),
            Flexible(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 17,
                  height: 1.36,
                  color: muted,
                  letterSpacing: -.25,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 0, 10, 6),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (s.selected == null)
            suggestion(
              C.desktopcomputer,
              s.choices.isEmpty ? 'Connect a provider' : 'Choose a model',
              picker,
            )
          else if (s.voiceEnabled)
            suggestion(C.waveform, 'Start a voice chat', () => useVoice()),
          suggestion(C.doc_text, 'Add a document', addFile),
          suggestion(C.pencil, 'Write or edit', () {
            const v = 'Help me write ';
            input.value = TextEditingValue(
              text: v,
              selection: TextSelection.collapsed(offset: v.length),
            );
            focus.requestFocus();
          }),
        ],
      ),
    );
  }

  Widget mainPane() {
    final has = s.turns.isNotEmpty;
    final editing =
        MediaQuery.viewInsetsOf(context).bottom > 0 ||
        focus.hasFocus ||
        input.text.isNotEmpty ||
        files.isNotEmpty ||
        pictures.isNotEmpty;
    return Material(
      color: colors.surface,
      child: SafeArea(
        child: Stack(
          children: [
            if (has)
              Align(
                alignment: Alignment.topCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 770),
                  child: ListView.builder(
                    controller: scroll,
                    padding: const EdgeInsets.fromLTRB(16, 77, 16, 186),
                    keyboardDismissBehavior:
                        ScrollViewKeyboardDismissBehavior.onDrag,
                    itemCount: s.turns.length,
                    // Find needs every message laid out to scroll to a match;
                    // chats are capped at 80 turns, so this stays bounded.
                    scrollCacheExtent: finding
                        ? const ScrollCacheExtent.pixels(1e6)
                        : null,
                    itemBuilder: (_, i) => KeyedSubtree(
                      key: messageKeys.putIfAbsent(i, GlobalKey.new),
                      child: message(i),
                    ),
                  ),
                ),
              ),
            if (!has)
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: focus.unfocus,
                ),
              ),
            if (has)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                height: 78,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          colors.surface,
                          colors.surface.withValues(alpha: .0),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            Align(alignment: Alignment.topCenter, child: header()),
            if (!finding)
              Align(
                alignment: wide && !has
                    ? Alignment.center
                    : Alignment.bottomCenter,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 780),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (showDown && has)
                        FloatSurface(
                          child: chatButton(
                            'Scroll to bottom',
                            const Icon(C.arrow_down, size: 20),
                            toEnd,
                            size: 38,
                          ),
                        ),
                      Flexible(
                        child: SingleChildScrollView(
                          reverse: true,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                colors: [
                                  colors.surface.withValues(alpha: 0),
                                  colors.surface.withValues(alpha: .94),
                                  (dark
                                          ? Colors.black
                                          : const Color(0xfff8f8f8))
                                      .withValues(alpha: .98),
                                ],
                                stops: const [0, .52, 1],
                              ),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!has && !editing && s.temporary)
                                  Padding(
                                    padding: const EdgeInsets.fromLTRB(
                                      28,
                                      12,
                                      28,
                                      30,
                                    ),
                                    child: Column(
                                      children: [
                                        const Text(
                                          'Temporary chat',
                                          style: TextStyle(
                                            fontSize: 22,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                        const SizedBox(height: 8),
                                        Text(
                                          'This chat won’t appear in your history. Your provider may retain messages.',
                                          style: TextStyle(
                                            color: muted,
                                            fontSize: 15,
                                          ),
                                          textAlign: TextAlign.center,
                                        ),
                                      ],
                                    ),
                                  )
                                else if (!has && wide)
                                  const Padding(
                                    padding: EdgeInsets.only(bottom: 24),
                                    child: Text(
                                      'What can I help with?',
                                      style: TextStyle(
                                        fontSize: 32,
                                        fontWeight: FontWeight.w500,
                                        letterSpacing: -1,
                                      ),
                                    ),
                                  )
                                else if (!has && !editing && !s.loading)
                                  suggestions()
                                else
                                  const SizedBox(height: 10),
                                composer(),
                              ],
                            ),
                          ),
                        ),
                      ),
                      if (wide && !has && !editing && !s.temporary)
                        Wrap(
                          alignment: WrapAlignment.center,
                          spacing: 10,
                          children: [
                            if (s.voiceEnabled)
                              ActionChip(
                                avatar: const Icon(C.waveform, size: 18),
                                label: const Text('Voice chat'),
                                onPressed: () => useVoice(),
                              ),
                            ActionChip(
                              avatar: const Icon(C.paperclip, size: 18),
                              label: const Text('Add a document'),
                              onPressed: addFile,
                            ),
                            ActionChip(
                              avatar: const Icon(C.square_grid_2x2, size: 18),
                              label: const Text('Models and agents'),
                              onPressed: picker,
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([oakaiAccent, voice, focus, input]),
    builder: (context, _) => PopScope(
      canPop: !drawerOpen || wide,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) drawer(false);
      },
      child: Scaffold(
        body: wide
            ? Row(
                children: [
                  if (!collapsed) SizedBox(width: 275, child: sidebar()),
                  Expanded(child: mainPane()),
                ],
              )
            : LayoutBuilder(
                builder: (context, box) {
                  final width = (box.maxWidth * .765).clamp(0.0, 360.0);
                  void drag(DragUpdateDetails d) {
                    if (width > 0) {
                      slide.value = (slide.value + d.delta.dx / width).clamp(
                        0.0,
                        1.0,
                      );
                    }
                  }

                  void end(DragEndDetails d) {
                    final speed = d.primaryVelocity ?? 0;
                    drawer(speed.abs() > 200 ? speed > 0 : slide.value > .5);
                  }

                  return AnimatedBuilder(
                    animation: slide,
                    child: mainPane(),
                    builder: (ctx, pane) {
                      final t = slide.value;
                      return Stack(
                        children: [
                          // Keys keep the pane mounted when the sidebar
                          // leaves the stack; otherwise closing the drawer
                          // rebuilds the chat and resets its scroll position.
                          if (t > 0)
                            Positioned(
                              key: const ValueKey('sidebar'),
                              left: 0,
                              top: 0,
                              bottom: 0,
                              width: width,
                              child: GestureDetector(
                                onHorizontalDragUpdate: drag,
                                onHorizontalDragEnd: end,
                                child: sidebar(),
                              ),
                            ),
                          Positioned(
                            key: const ValueKey('pane'),
                            top: 0,
                            bottom: 0,
                            left: width * t,
                            width: box.maxWidth,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(56 * t),
                                boxShadow: [
                                  if (t > 0)
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: .12 * t,
                                      ),
                                      blurRadius: 34,
                                      offset: const Offset(-6, 0),
                                    ),
                                ],
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(56 * t),
                                child: Stack(
                                  children: [
                                    IgnorePointer(
                                      ignoring: t > 0,
                                      child: ExcludeSemantics(
                                        excluding: t > 0,
                                        child: pane!,
                                      ),
                                    ),
                                    if (t > 0)
                                      Positioned.fill(
                                        child: GestureDetector(
                                          onTap: () => drawer(false),
                                          onHorizontalDragUpdate: drag,
                                          onHorizontalDragEnd: end,
                                          child: ColoredBox(
                                            color: colors.surface.withValues(
                                              alpha: .52 * t,
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                          if (t == 0)
                            Positioned(
                              key: const ValueKey('edge'),
                              top: 0,
                              left: 0,
                              bottom: 0,
                              width: 24,
                              child: GestureDetector(
                                behavior: HitTestBehavior.translucent,
                                onHorizontalDragUpdate: drag,
                                onHorizontalDragEnd: end,
                              ),
                            ),
                        ],
                      );
                    },
                  );
                },
              ),
      ),
    ),
  );
}

/// Full-screen photo with pinch zoom (reference 065).
class _PictureViewer extends StatelessWidget {
  const _PictureViewer({required this.id, required this.bytes});
  final String id;
  final Uint8List bytes;

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: Colors.black,
    body: Stack(
      children: [
        Positioned.fill(
          child: InteractiveViewer(
            maxScale: 5,
            child: Center(
              child: Hero(
                tag: 'picture-$id',
                child: Image.memory(bytes, fit: BoxFit.contain),
              ),
            ),
          ),
        ),
        SafeArea(
          child: Align(
            alignment: Alignment.topRight,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: IconButton.filledTonal(
                tooltip: 'Close photo',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(C.xmark),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class ThinkingBlock extends StatefulWidget {
  const ThinkingBlock({super.key, required this.thinking, required this.colors});
  final String thinking;
  final ColorScheme colors;

  @override
  State<ThinkingBlock> createState() => _ThinkingBlockState();
}

class _ThinkingBlockState extends State<ThinkingBlock> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    final muted = widget.colors.onSurface.withValues(alpha: .5);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            onTap: () => setState(() => _expanded = !_expanded),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _expanded ? C.chevron_down : C.chevron_right,
                  size: 14,
                  color: muted,
                ),
                const SizedBox(width: 4),
                Text(
                  _expanded ? 'Hide thinking' : 'Show thinking',
                  style: TextStyle(
                    fontSize: 13,
                    color: muted,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
          ),
          if (_expanded)
            Container(
              margin: const EdgeInsets.only(top: 8),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: widget.colors.surfaceContainerLow,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: widget.colors.outlineVariant.withValues(alpha: .3),
                ),
              ),
              child: SelectableText(
                widget.thinking,
                style: TextStyle(
                  fontSize: 14,
                  height: 1.5,
                  color: widget.colors.onSurface.withValues(alpha: .7),
                  fontFamily: 'monospace',
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class CodeBlockBuilder extends MarkdownElementBuilder {
  CodeBlockBuilder({required this.colors, required this.notice});
  final ColorScheme colors;
  final void Function(String) notice;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final code = element.textContent;
    final language = element.attributes['class']?.replaceFirst('language-', '') ?? '';
    final lines = code.split('\n').length;
    final isLarge = lines > 15;

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: colors.surfaceContainer,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: colors.outlineVariant.withValues(alpha: .3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: colors.surfaceContainerHighest.withValues(alpha: .5),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(11)),
            ),
            child: Row(
              children: [
                if (language.isNotEmpty)
                  Text(
                    language,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: colors.onSurface.withValues(alpha: .6),
                    ),
                  ),
                const Spacer(),
                _CodeButton(
                  icon: C.doc_on_doc,
                  label: 'Copy',
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: code));
                    notice('Code copied');
                  },
                  colors: colors,
                ),
                if (isLarge) ...[
                  const SizedBox(width: 8),
                  _CodeButton(
                    icon: C.arrow_down_to_line,
                    label: 'Download',
                    onTap: () {
                      final ext = _languageExtension(language);
                      final name = 'code.$ext';
                      SharePlus.instance.share(
                        ShareParams(
                          files: [
                            XFile.fromData(
                              Uint8List.fromList(utf8.encode(code)),
                              name: name,
                              mimeType: 'text/plain',
                            ),
                          ],
                        ),
                      );
                    },
                    colors: colors,
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: SelectableText(
              code.trimRight(),
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 13,
                height: 1.5,
                color: colors.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static String _languageExtension(String lang) => switch (lang.toLowerCase()) {
    'python' || 'py' => 'py',
    'javascript' || 'js' => 'js',
    'typescript' || 'ts' => 'ts',
    'java' => 'java',
    'kotlin' || 'kt' => 'kt',
    'swift' => 'swift',
    'dart' => 'dart',
    'go' => 'go',
    'rust' || 'rs' => 'rs',
    'c' => 'c',
    'cpp' || 'c++' => 'cpp',
    'csharp' || 'c#' || 'cs' => 'cs',
    'ruby' || 'rb' => 'rb',
    'php' => 'php',
    'html' => 'html',
    'css' => 'css',
    'sql' => 'sql',
    'json' => 'json',
    'yaml' || 'yml' => 'yaml',
    'xml' => 'xml',
    'bash' || 'sh' || 'shell' => 'sh',
    'markdown' || 'md' => 'md',
    _ => 'txt',
  };
}

class _CodeButton extends StatelessWidget {
  const _CodeButton({
    required this.icon,
    required this.label,
    required this.onTap,
    required this.colors,
  });
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final ColorScheme colors;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: colors.onSurface.withValues(alpha: .6)),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  color: colors.onSurface.withValues(alpha: .6),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  const _DetailRow({
    required this.label,
    required this.value,
    required this.colors,
  });
  final String label;
  final String value;
  final ColorScheme colors;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Expanded(
            flex: 2,
            child: Text(
              label,
              style: TextStyle(
                fontSize: 14,
                color: colors.onSurface.withValues(alpha: .6),
              ),
            ),
          ),
          Expanded(
            flex: 3,
            child: Text(
              value,
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.w500,
                color: colors.onSurface,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
