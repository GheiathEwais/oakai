import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart' show SystemUiOverlayStyle;
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'session.dart';

const _maxBytes = 4 * 1024 * 1024;
const _maxSide = 800;
const _themeKey = 'oakai.appearance';
const _accentKey = 'oakai.accent';
const _defaultAccent = Color(0xff3882f6);
final oakaiThemeMode = ValueNotifier(ThemeMode.system);
final oakaiAccent = ValueNotifier<Color>(_defaultAccent);

final _accentNames = <Color, String>{
  _defaultAccent: 'Default',
  const Color(0xffed6a26): 'Orange',
  const Color(0xfff4c442): 'Yellow',
  const Color(0xff55b45c): 'Green',
  const Color(0xff007aff): 'Blue',
  const Color(0xffe965ac): 'Pink',
};

Future<void> restoreOakaiTheme() async {
  try {
    final preferences = SharedPreferencesAsync();
    final name = await preferences.getString(_themeKey);
    final accent = await preferences.getString(_accentKey);
    oakaiAccent.value =
        _accentNames.keys
            .where((value) => value.toARGB32().toString() == accent)
            .firstOrNull ??
        _defaultAccent;
    oakaiThemeMode.value =
        ThemeMode.values.where((mode) => mode.name == name).firstOrNull ??
        ThemeMode.system;
  } catch (_) {
    // Web storage may be unavailable in a private browsing session.
    oakaiThemeMode.value = ThemeMode.system;
    oakaiAccent.value = _defaultAccent;
  }
}

const _modeNames = {
  ThemeMode.system: 'System',
  ThemeMode.dark: 'Dark',
  ThemeMode.light: 'Light',
};

const _rowText = TextStyle(fontSize: 17, height: 1.26, letterSpacing: -0.25);

bool _dark(BuildContext context) =>
    Theme.of(context).brightness == Brightness.dark;

Color _muted(BuildContext context) =>
    _dark(context) ? const Color(0xffaaaaae) : const Color(0xff78787d);

Color _group(BuildContext context) =>
    _dark(context) ? const Color(0xff2c2c2e) : Colors.white;

Future<bool?> _confirm(
  BuildContext context, {
  required String message,
  required String action,
  bool destructive = false,
}) => showDialog<bool>(
  context: context,
  barrierColor: Colors.black.withValues(alpha: .2),
  builder: (ctx) {
    final colors = Theme.of(ctx).colorScheme;
    Widget choice(bool yes) => Expanded(
      child: FilledButton(
        onPressed: () => Navigator.pop(ctx, yes),
        style: FilledButton.styleFrom(
          backgroundColor: colors.onSurface.withValues(alpha: .12),
          foregroundColor: destructive && yes ? colors.error : colors.onSurface,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          minimumSize: const Size(40, 48),
          textStyle: _rowText.copyWith(fontWeight: FontWeight.w500),
        ),
        child: Text(yes ? action : 'Cancel', textAlign: TextAlign.center),
      ),
    );
    return Dialog(
      constraints: const BoxConstraints(maxWidth: 320),
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
      backgroundColor: _group(ctx).withValues(alpha: .84),
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(36)),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 22, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(message, style: _rowText),
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  choice(false),
                  const SizedBox(width: 8),
                  choice(true),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  },
);

class SettingsSheet extends StatelessWidget {
  const SettingsSheet({
    super.key,
    required this.title,
    required this.child,
    this.plain = false,
    this.close = false,
    this.scrollUnder = false,
  });

  final String title;
  final Widget child;
  final bool plain;
  final bool close;
  final bool scrollUnder;
  static const headerHeight = 76.0;

  @override
  Widget build(BuildContext context) {
    final dark = _dark(context);
    final colors = Theme.of(context).colorScheme;
    final large = MediaQuery.sizeOf(context).width >= 640;
    final background = plain
        ? colors.surface
        : dark
        ? const Color(0xff1c1c1e)
        : const Color(0xfff2f2f7);
    final header = SizedBox(
      width: double.infinity,
      height: headerHeight,
      child: Stack(
        alignment: Alignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 66),
            child: Semantics(
              header: true,
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: _rowText.copyWith(fontWeight: FontWeight.w600),
              ),
            ),
          ),
          PositionedDirectional(
            start: close ? null : 16,
            end: close ? 16 : null,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                    color: Color(0x16000000),
                    offset: Offset(0, 5),
                    blurRadius: 18,
                  ),
                ],
              ),
              child: Material(
                shape: CircleBorder(
                  side: BorderSide(
                    color: Colors.white.withValues(alpha: dark ? .1 : .9),
                  ),
                ),
                color: _group(context).withValues(alpha: .9),
                child: IconButton(
                  constraints: const BoxConstraints.tightFor(
                    width: 44,
                    height: 44,
                  ),
                  tooltip: close ? 'Close' : 'Back',
                  onPressed: () => Navigator.of(context).maybePop(),
                  color: colors.onSurface,
                  icon: Icon(
                    close
                        ? Icons.close_rounded
                        : Icons.arrow_back_ios_new_rounded,
                    size: close ? 24 : 20,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: dark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
        backgroundColor: dark ? Colors.black : const Color(0xffcccccc),
        body: SafeArea(
          bottom: false,
          child: Center(
            child: Padding(
              padding: large
                  ? const EdgeInsets.all(24)
                  : const EdgeInsets.only(top: 10),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: large ? 560 : double.infinity,
                  maxHeight: large ? 880 : double.infinity,
                ),
                child: Material(
                  color: background,
                  clipBehavior: Clip.antiAlias,
                  borderRadius: large
                      ? BorderRadius.circular(36)
                      : const BorderRadius.vertical(top: Radius.circular(38)),
                  child: SafeArea(
                    top: false,
                    child: scrollUnder
                        ? Stack(
                            fit: StackFit.expand,
                            children: [
                              child,
                              Align(
                                alignment: Alignment.topCenter,
                                child: ClipRect(
                                  child: BackdropFilter(
                                    filter: ui.ImageFilter.blur(
                                      sigmaX: 8,
                                      sigmaY: 8,
                                    ),
                                    child: ColoredBox(
                                      color: background.withValues(alpha: .72),
                                      child: header,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          )
                        : Column(
                            children: [
                              header,
                              Expanded(child: child),
                            ],
                          ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

DocumentReference<Map<String, dynamic>> _profile(String uid) =>
    FirebaseFirestore.instance.collection('users').doc(uid);

Reference _avatar(String uid) =>
    FirebaseStorage.instance.ref('users/$uid/profile/avatar');

class AccountScreen extends StatefulWidget {
  const AccountScreen({
    super.key,
    required this.user,
    required this.onAi,
    this.session,
  });

  final VoidCallback onAi;
  final Session? session;

  final User user;

  @override
  State<AccountScreen> createState() => _AccountScreenState();
}

class _AccountScreenState extends State<AccountScreen> {
  late var _updates = _profile(widget.user.uid).snapshots();
  bool _signingOut = false;

  @override
  void didUpdateWidget(AccountScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.user.uid != oldWidget.user.uid) {
      _updates = _profile(widget.user.uid).snapshots();
      _signingOut = false;
    }
  }

  Future<void> _signOut() async {
    if (!mounted || _signingOut) return;
    final user = widget.user;
    final confirmed = await _confirm(
      context,
      message: user.email == null
          ? 'Log out of Oakai?'
          : 'Log out of Oakai as ${user.email}?',
      action: 'Yes',
      destructive: true,
    );
    if (!mounted || confirmed != true || user.uid != widget.user.uid) return;
    setState(() => _signingOut = true);
    try {
      await FirebaseAuth.instance.signOut();
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } catch (_) {
      if (!mounted) return;
      setState(() => _signingOut = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Text('Couldn’t sign out. Please try again.'),
          action: SnackBarAction(label: 'Retry', onPressed: _signOut),
        ),
      );
    }
  }

  Future<void> _savePreference(String key, String value) async {
    try {
      await SharedPreferencesAsync().setString(key, value);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Couldn’t save the appearance for next time.'),
          ),
        );
      }
    }
  }

  Widget _picker<T extends Object>({
    required IconData icon,
    required String label,
    required ValueNotifier<T> selection,
    required Map<T, String> options,
    required ValueChanged<T> onSelected,
  }) => ValueListenableBuilder<T>(
    valueListenable: selection,
    builder: (context, current, _) {
      Widget option(T value, {bool muted = false}) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (value is Color) ...[
            Icon(Icons.circle, size: 14, color: value),
            const SizedBox(width: 7),
          ],
          Text(
            options[value]!,
            style: muted ? _rowText.copyWith(color: _muted(context)) : _rowText,
          ),
          if (muted && value is ThemeMode)
            Icon(Icons.unfold_more_rounded, size: 18, color: _muted(context)),
        ],
      );
      return PopupMenuButton<T>(
        tooltip: 'Choose ${label.toLowerCase()}',
        color: _group(context),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        onSelected: (value) {
          selection.value = value;
          onSelected(value);
        },
        itemBuilder: (context) => [
          for (final item in options.keys)
            CheckedPopupMenuItem(
              checked: item == current,
              value: item,
              child: option(item),
            ),
        ],
        child: _Row(
          icon: icon,
          label: label,
          trailing: option(current, muted: true),
        ),
      );
    },
  );

  Widget _profileHeader(User user) => StreamBuilder(
    key: ValueKey(user.uid),
    stream: _updates,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Column(
          children: [
            const Text('Couldn’t load your profile.'),
            TextButton(
              onPressed: () =>
                  setState(() => _updates = _profile(user.uid).snapshots()),
              child: const Text('Retry'),
            ),
          ],
        );
      }
      if (!snapshot.hasData) {
        return const SizedBox(
          height: 188,
          child: Center(child: CircularProgressIndicator.adaptive()),
        );
      }
      final data = snapshot.data!.data();
      final version = data?['avatarVersion'];
      final name = data?['displayName'];
      final handle = user.email?.split('@').first ?? '';
      return _ProfileHeader(
        key: ValueKey((user.uid, version)),
        uid: user.uid,
        name: name is String && name.trim().isNotEmpty
            ? name.trim()
            : user.displayName ?? handle,
        handle: handle,
        hasPhoto: version is int && version > 0,
      );
    },
  );

  @override
  Widget build(BuildContext context) {
    final user = widget.user;
    final session = widget.session;
    return SettingsSheet(
      title: 'Settings',
      close: true,
      scrollUnder: true,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(
          16,
          SettingsSheet.headerHeight + 29,
          16,
          32,
        ),
        children: [
          _profileHeader(user),
          _Group(
            title: 'Account',
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(
                  vertical: 13,
                  horizontal: 16,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const Row(
                      children: [
                        SizedBox(
                          width: 24,
                          child: Icon(Icons.mail_outline_rounded, size: 21),
                        ),
                        SizedBox(width: 12),
                        Text('Email', style: _rowText),
                      ],
                    ),
                    const SizedBox(height: 4),
                    SelectableText(
                      user.email ?? 'No email linked',
                      style: _rowText.copyWith(color: _muted(context)),
                    ),
                  ],
                ),
              ),
              _Row(
                icon: Icons.tune_rounded,
                label: 'Providers, models and agents',
                onTap: _signingOut ? null : widget.onAi,
              ),
              if (session != null)
                _Row(
                  icon: Icons.inventory_2_outlined,
                  label: 'Archived chats',
                  onTap: _signingOut
                      ? null
                      : () => Navigator.of(context).push(
                          MaterialPageRoute<void>(
                            builder: (_) => _Archive(session: session),
                          ),
                        ),
                ),
            ],
          ),
          _Group(
            title: 'Personalization',
            children: [
              _Row(
                icon: Icons.person_outline_rounded,
                label: 'Custom instructions',
                onTap: _signingOut
                    ? null
                    : () => Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => _CustomInstructions(user: user),
                        ),
                      ),
              ),
            ],
          ),
          _Group(
            title: 'App',
            children: [
              _picker<ThemeMode>(
                icon: Icons.wb_sunny_outlined,
                label: 'Appearance',
                selection: oakaiThemeMode,
                options: _modeNames,
                onSelected: (mode) => _savePreference(_themeKey, mode.name),
              ),
              _picker<Color>(
                icon: Icons.palette_outlined,
                label: 'Accent color',
                selection: oakaiAccent,
                options: _accentNames,
                onSelected: (color) =>
                    _savePreference(_accentKey, color.toARGB32().toString()),
              ),
            ],
          ),
          _Group(
            title: 'Support',
            children: [
              _Row(
                icon: Icons.help_outline_rounded,
                label: 'Help center',
                onTap: () => launchUrl(Uri.parse('https://oakai.app/help')),
              ),
              _Row(
                icon: Icons.privacy_tip_outlined,
                label: 'Privacy policy',
                onTap: () => launchUrl(Uri.parse('https://oakai.app/privacy')),
              ),
              _Row(
                icon: Icons.description_outlined,
                label: 'Terms of service',
                onTap: () => launchUrl(Uri.parse('https://oakai.app/terms')),
              ),
            ],
          ),
          _Group(
            children: [
              _Row(
                icon: Icons.info_outline_rounded,
                label: 'Version',
                trailing: Text(
                  '0.2.0',
                  style: _rowText.copyWith(color: _muted(context)),
                ),
                onTap: null,
              ),
              _Row(
                icon: Icons.logout_rounded,
                label: _signingOut ? 'Logging out…' : 'Log out',
                onTap: _signingOut ? null : _signOut,
                trailing: const SizedBox.shrink(),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Group extends StatelessWidget {
  const _Group({this.title, required this.children});
  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 28),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (title != null)
          Padding(
            padding: const EdgeInsets.only(left: 16, bottom: 10),
            child: Semantics(
              header: true,
              child: Text(
                title!,
                style: _rowText.copyWith(
                  color: _muted(context),
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ),
        Material(
          color: _group(context),
          borderRadius: BorderRadius.circular(26),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (int i = 0; i < children.length; i++) ...[
                if (i > 0)
                  Divider(
                    height: 1,
                    thickness: 0.8,
                    indent: i == 1 ? 16 : 52,
                    endIndent: 16,
                    color: _dark(context)
                        ? Colors.white12
                        : const Color(0xffe6e6e8),
                  ),
                children[i],
              ],
            ],
          ),
        ),
      ],
    ),
  );
}

class _Row extends StatelessWidget {
  const _Row({
    required this.icon,
    required this.label,
    this.onTap,
    this.trailing,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final row = Container(
      constraints: const BoxConstraints(minHeight: 52),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          SizedBox(width: 24, child: Icon(icon, size: 22)),
          const SizedBox(width: 12),
          Expanded(child: Text(label, style: _rowText)),
          const SizedBox(width: 6),
          trailing ??
              Icon(
                Icons.arrow_forward_ios_rounded,
                size: 14,
                color: _muted(context).withValues(alpha: .55),
              ),
        ],
      ),
    );
    if (onTap == null) return row;
    return InkWell(onTap: onTap, child: row);
  }
}

class _ProfileHeader extends StatefulWidget {
  const _ProfileHeader({
    super.key,
    required this.uid,
    required this.name,
    required this.handle,
    required this.hasPhoto,
  });

  final String uid;
  final String name;
  final String handle;
  final bool hasPhoto;

  @override
  State<_ProfileHeader> createState() => _ProfileHeaderState();
}

class _ProfileHeaderState extends State<_ProfileHeader> {
  // The header's key changes only when the user or the photo version changes.
  late Future<Uint8List?>? _photo = widget.hasPhoto ? _readPhoto() : null;

  Future<Uint8List?> _readPhoto() async {
    try {
      return await _avatar(widget.uid)
          .getData(_maxBytes)
          .timeout(const Duration(seconds: 20));
    } on FirebaseException catch (e) {
      if (e.code == 'object-not-found') return null;
      rethrow;
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final profile = widget;
    return FutureBuilder(
      future: _photo,
      builder: (context, snapshot) => Column(
        children: [
          _Avatar(name: widget.name, photo: snapshot.data),
          const SizedBox(height: 9),
          Text(
            widget.name.isEmpty ? 'Your profile' : widget.name,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 28,
              height: 1.16,
              fontWeight: FontWeight.w400,
              letterSpacing: -0.6,
            ),
          ),
          if (widget.handle.isNotEmpty && widget.handle != widget.name) ...[
            const SizedBox(height: 2),
            Text(
              widget.handle,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                color: colors.onSurfaceVariant,
                letterSpacing: -.15,
              ),
            ),
          ],
          if (snapshot.hasError)
            TextButton(
              onPressed: () => setState(() => _photo = _readPhoto()),
              child: const Text('Retry loading photo'),
            ),
          const SizedBox(height: 4),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(92, 34),
              padding: const EdgeInsets.symmetric(horizontal: 16),
              textStyle: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w400,
              ),
              foregroundColor: colors.onSurface,
              side: BorderSide(color: colors.onSurface.withValues(alpha: .15)),
            ),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              enableDrag: false,
              isDismissible: false,
              constraints: const BoxConstraints(maxWidth: 480),
              barrierColor: Colors.black.withValues(alpha: .12),
              backgroundColor: Colors.transparent,
              builder: (_) => _EditProfile(
                uid: profile.uid,
                name: profile.name,
                photo: snapshot.data,
              ),
            ),
            child: const Text('Edit profile'),
          ),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  const _Avatar({required this.name, required this.photo, this.size = 88});
  final String name;
  final Uint8List? photo;
  final double size;

  @override
  Widget build(BuildContext context) {
    final initials = name
        .trim()
        .split(RegExp(r'\s+'))
        .take(2)
        .map((part) => part.characters.take(1))
        .join()
        .toUpperCase();
    final fallback = initials.isEmpty
        ? const Icon(Icons.person_outline, size: 40, color: Colors.white)
        : Text(
            initials,
            style: TextStyle(
              fontSize: size * .375,
              color: Colors.white,
              fontWeight: FontWeight.w400,
            ),
          );
    return ExcludeSemantics(
      child: Container(
        width: size,
        height: size,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: Color(0xFF1ABC9C),
        ),
        clipBehavior: Clip.antiAlias,
        alignment: Alignment.center,
        child: photo == null
            ? fallback
            : Image.memory(
                photo!,
                width: size,
                height: size,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => Center(child: fallback),
              ),
      ),
    );
  }
}

// Decode by content and export one frame, stripping original photo metadata.
Future<Uint8List> _preparePhoto(XFile file) async {
  if (await file.length() >= _maxBytes) {
    throw const FormatException('Choose a smaller photo, under 4 MB.');
  }
  final bytes = await file.readAsBytes();
  final supported = switch (bytes) {
    [0xff, 0xd8, 0xff, ...] => true,
    [0x89, 0x50, 0x4e, 0x47, 13, 10, 26, 10, ...] => true,
    [82, 73, 70, 70, _, _, _, _, 87, 69, 66, 80, ...] => true,
    _ => false,
  };
  if (!supported) {
    throw const FormatException('Choose a JPEG, PNG or WebP photo.');
  }
  final codec = await ui.instantiateImageCodecWithSize(
    await ui.ImmutableBuffer.fromUint8List(bytes),
    getTargetSize: (width, height) {
      if (width <= _maxSide && height <= _maxSide) {
        return const ui.TargetImageSize();
      }
      return width > height
          ? const ui.TargetImageSize(width: _maxSide)
          : const ui.TargetImageSize(height: _maxSide);
    },
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      final png = await image.toByteData(format: ui.ImageByteFormat.png);
      if (png == null ||
          png.lengthInBytes >= _maxBytes ||
          image.width > _maxSide ||
          image.height > _maxSide) {
        throw const FormatException('Choose a smaller photo, under 4 MB.');
      }
      return Uint8List.sublistView(png);
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

class _EditProfile extends StatefulWidget {
  const _EditProfile({
    required this.uid,
    required this.name,
    required this.photo,
  });

  final String uid;
  final String name;
  final Uint8List? photo;

  @override
  State<_EditProfile> createState() => _EditProfileState();
}

class _EditProfileState extends State<_EditProfile> {
  late final _name = TextEditingController(text: widget.name);
  Uint8List? _selected;
  bool _picking = false;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    final source = kIsWeb
        ? ImageSource.gallery
        : await showModalBottomSheet<ImageSource>(
            context: context,
            showDragHandle: true,
            useSafeArea: true,
            backgroundColor: _group(context),
            builder: (ctx) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _Row(
                    icon: Icons.photo_library_outlined,
                    label: 'Photo library',
                    trailing: const SizedBox.shrink(),
                    onTap: () => Navigator.pop(ctx, ImageSource.gallery),
                  ),
                  _Row(
                    icon: Icons.camera_alt_outlined,
                    label: 'Take photo',
                    trailing: const SizedBox.shrink(),
                    onTap: () => Navigator.pop(ctx, ImageSource.camera),
                  ),
                ],
              ),
            ),
          );
    if (!mounted || source == null) return;
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final file = await ImagePicker().pickImage(
        source: source,
        maxWidth: _maxSide.toDouble(),
        maxHeight: _maxSide.toDouble(),
        imageQuality: 90,
        requestFullMetadata: false,
      );
      if (file != null && mounted) {
        final prepared = await _preparePhoto(file);
        final cropped = await showDialog<Uint8List>(
          context: context,
          barrierDismissible: false,
          builder: (_) => _PhotoCropper(image: prepared),
        );
        if (cropped != null) _selected = cropped;
      }
    } on FormatException catch (error) {
      _error = error.message;
    } catch (_) {
      _error = 'Couldn’t open that photo. Try another JPEG, PNG or WebP.';
    } finally {
      if (mounted) setState(() => _picking = false);
    }
  }

  Future<void> _save() async {
    final name = _name.text.trim();
    if (name.isEmpty || name.runes.length > 60) {
      setState(() => _error = 'Enter a name between 1 and 60 characters.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    final photo = _selected;
    var uploaded = false;
    try {
      if (photo != null) {
        await _avatar(widget.uid).putData(
          photo,
          SettableMetadata(
            contentType: 'image/png',
            cacheControl: 'private, no-store',
          ),
        );
        uploaded = true;
      }
      await _profile(widget.uid)
          .set({
            'displayName': name,
            'updatedAt': FieldValue.serverTimestamp(),
            if (uploaded) 'avatarVersion': FieldValue.increment(1),
          }, SetOptions(merge: true))
          .timeout(const Duration(seconds: 20));
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = uploaded
            ? 'Your photo uploaded, but we couldn’t confirm the profile update. Try saving again.'
            : 'Couldn’t save your profile. Check your connection and try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final busy = _saving || _picking;
    final shape = BorderRadius.circular(34);
    return PopScope(
      canPop: !_saving,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          minimum: const EdgeInsets.all(10),
          child: ClipRRect(
            borderRadius: shape,
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 10, sigmaY: 10),
              child: Material(
                color: _group(context).withValues(alpha: .77),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(16, 52, 16, 20),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Semantics(
                        button: true,
                        label: 'Choose profile photo',
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: busy ? null : _choose,
                          child: Stack(
                            alignment: Alignment.bottomRight,
                            children: [
                              _Avatar(
                                name: widget.name,
                                photo: _selected ?? widget.photo,
                                size: 108,
                              ),
                              Material(
                                elevation: 1,
                                color: colors.surface,
                                shape: const CircleBorder(),
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: _picking
                                      ? const SizedBox.square(
                                          dimension: 20,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                          ),
                                        )
                                      : const Icon(
                                          Icons.photo_camera_outlined,
                                          size: 20,
                                        ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: 15,
                          bottom: 7,
                        ),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            'Name',
                            style: TextStyle(
                              fontSize: 13,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ),
                      ),
                      Semantics(
                        label: 'Display name',
                        child: TextField(
                          controller: _name,
                          enabled: !busy,
                          textCapitalization: TextCapitalization.words,
                          autofillHints: const [AutofillHints.name],
                          maxLength: 60,
                          decoration: InputDecoration(
                            hintText: 'Display name',
                            contentPadding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 14,
                            ),
                            counterText: '',
                            enabledBorder: OutlineInputBorder(
                              borderSide: BorderSide(
                                color: colors.onSurface.withValues(alpha: .15),
                              ),
                              borderRadius: BorderRadius.circular(30),
                            ),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(30),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 20),
                      Text(
                        'Your name and photo appear in Oakai on your signed-in devices.',
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 13,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                      if (_error != null)
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            _error!,
                            textAlign: TextAlign.center,
                            style: TextStyle(color: colors.error),
                          ),
                        ),
                      const SizedBox(height: 24),
                      FilledButton(
                        style: FilledButton.styleFrom(
                          backgroundColor: colors.onSurface,
                          foregroundColor: colors.surface,
                          minimumSize: const Size(144, 48),
                          textStyle: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        onPressed: busy ? null : _save,
                        child: Text(_saving ? 'Saving…' : 'Save profile'),
                      ),
                      const SizedBox(height: 6),
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: colors.onSurface,
                          textStyle: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w400,
                          ),
                        ),
                        onPressed: busy ? null : () => Navigator.pop(context),
                        child: const Text('Cancel'),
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
  }
}

class _PhotoCropper extends StatefulWidget {
  const _PhotoCropper({required this.image});
  final Uint8List image;

  @override
  State<_PhotoCropper> createState() => _PhotoCropperState();
}

class _PhotoCropperState extends State<_PhotoCropper> {
  final _controller = TransformationController();
  final _cropKey = GlobalKey();
  bool _cropping = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _crop() async {
    setState(() => _cropping = true);
    try {
      final boundary = _cropKey.currentContext?.findRenderObject()
          as RenderRepaintBoundary?;
      if (boundary == null) {
        if (mounted) Navigator.pop(context);
        return;
      }
      final image = await boundary.toImage(pixelRatio: 2.0);
      final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
      image.dispose();
      if (byteData == null) {
        if (mounted) Navigator.pop(context);
        return;
      }
      if (mounted) Navigator.pop(context, Uint8List.sublistView(byteData));
    } catch (_) {
      if (mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final size = MediaQuery.sizeOf(context);
    final cropSize = size.width < 400 ? size.width - 48 : 320.0;

    return Dialog(
      insetPadding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              'Adjust photo',
              style: TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w600,
                color: colors.onSurface,
              ),
            ),
          ),
          Stack(
            alignment: Alignment.center,
            children: [
              ClipOval(
                child: SizedBox.square(
                  dimension: cropSize,
                  child: RepaintBoundary(
                    key: _cropKey,
                    child: InteractiveViewer(
                      transformationController: _controller,
                      minScale: 1.0,
                      maxScale: 4.0,
                      constrained: false,
                      child: Image.memory(
                        widget.image,
                        fit: BoxFit.cover,
                        width: cropSize,
                        height: cropSize,
                      ),
                    ),
                  ),
                ),
              ),
              IgnorePointer(
                child: Container(
                  width: cropSize,
                  height: cropSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: colors.primary,
                      width: 2,
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Pinch to zoom, drag to position',
            style: TextStyle(
              fontSize: 12,
              color: colors.onSurface.withValues(alpha: .6),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                TextButton(
                  onPressed: _cropping ? null : () => Navigator.pop(context),
                  child: const Text('Cancel'),
                ),
                FilledButton(
                  onPressed: _cropping ? null : _crop,
                  child: _cropping
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('Done'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Archive extends StatefulWidget {
  const _Archive({required this.session});

  final Session session;

  @override
  State<_Archive> createState() => _ArchiveState();
}

class _ArchiveState extends State<_Archive> {
  String _query = '';
  bool _busy = false;

  Future<void> _action(Data chat, String action) async {
    if (_busy) return;
    if (action == 'View') {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => _ArchivedConversation(chat: chat),
        ),
      );
      return;
    }
    final delete = action == 'Delete';
    final confirmed = await _confirm(
      context,
      message: delete
          ? 'Permanently delete this conversation?'
          : 'Return this conversation to your chat history?',
      action: action,
      destructive: delete,
    );
    if (confirmed != true || !mounted) return;
    final session = widget.session;
    final current = session.chats
        .where((e) => e['id'] == chat['id'] && e['archived'] == true)
        .firstOrNull;
    if (current == null || session.sending) return;
    setState(() => _busy = true);
    await session.change(current, delete ? null : {'archived': false});
    if (!mounted) return;
    setState(() => _busy = false);
    if (session.chats.any(
      (e) => e['id'] == chat['id'] && e['archived'] == true,
    )) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            session.error ?? 'Couldn’t update that chat. Try again.',
          ),
        ),
      );
    }
  }

  Widget _entry(Data chat) => PopupMenuButton<String>(
    enabled: !_busy && !widget.session.sending,
    onSelected: (value) => _action(chat, value),
    tooltip: 'Chat options',
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    color: _group(context),
    itemBuilder: (_) => [
      for (final (name, icon) in [
        ('View', Icons.visibility_outlined),
        ('Unarchive', Icons.unarchive_outlined),
        ('Delete', Icons.delete_outline_rounded),
      ])
        PopupMenuItem(
          value: name,
          child: Row(
            children: [
              Icon(icon, size: 21),
              const SizedBox(width: 16),
              Text(name, style: _rowText),
            ],
          ),
        ),
    ],
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Text(
        chat['title'],
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: _rowText,
      ),
    ),
  );

  String _date(Data chat) {
    final date = DateTime.fromMillisecondsSinceEpoch(chat['updated']);
    final now = DateTime.now();
    if (DateUtils.isSameDay(now, date)) return 'Today';
    if (DateUtils.isSameDay(DateTime(now.year, now.month, now.day - 1), date)) {
      return 'Yesterday';
    }
    return MaterialLocalizations.of(context).formatMediumDate(date);
  }

  @override
  Widget build(BuildContext context) => SettingsSheet(
    title: 'Archived chats',
    plain: true,
    child: ListenableBuilder(
      listenable: widget.session,
      builder: (context, _) {
        final chats =
            widget.session.chats
                .where(
                  (chat) =>
                      chat['archived'] == true &&
                      (_query.isEmpty ||
                          chat['title'].toString().toLowerCase().contains(
                            _query,
                          ) ||
                          (chat['messages'] as List).any(
                            (m) => m['text'].toString().toLowerCase().contains(
                              _query,
                            ),
                          )),
                )
                .toList()
              ..sort(
                (a, b) => (b['updated'] as int).compareTo(a['updated'] as int),
              );
        return Column(
          children: [
            Expanded(
              child: chats.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            _query.isEmpty ? 'No archived chats' : 'No matches',
                            style: const TextStyle(fontSize: 22),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _query.isEmpty
                                ? 'Archived conversations will appear here.'
                                : 'Try a different search.',
                            style: TextStyle(
                              fontSize: 15,
                              color: _muted(context),
                            ),
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      itemCount: chats.length,
                      padding: const EdgeInsets.symmetric(horizontal: 18),
                      keyboardDismissBehavior:
                          ScrollViewKeyboardDismissBehavior.onDrag,
                      itemBuilder: (context, i) {
                        final label = _date(chats[i]);
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (i == 0 || label != _date(chats[i - 1]))
                              Padding(
                                padding: const EdgeInsets.only(top: 18),
                                child: Text(
                                  label,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            _entry(chats[i]),
                            const Divider(height: 1),
                          ],
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 24, 20),
              child: Material(
                color: _group(context),
                shape: const StadiumBorder(),
                elevation: 6,
                shadowColor: Colors.black26,
                child: TextField(
                  onChanged: (value) =>
                      setState(() => _query = value.trim().toLowerCase()),
                  textInputAction: TextInputAction.search,
                  decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search_rounded),
                    border: InputBorder.none,
                    hintText: 'Search Archive',
                    contentPadding: EdgeInsets.symmetric(
                      vertical: 15,
                      horizontal: 16,
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    ),
  );
}

class _ArchivedConversation extends StatelessWidget {
  const _ArchivedConversation({required this.chat});
  final Data chat;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final messages = chat['messages'] as List;
    return SettingsSheet(
      title: chat['title'],
      plain: true,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        itemCount: messages.length,
        separatorBuilder: (context, i) => const SizedBox(height: 20),
        itemBuilder: (context, i) {
          final message = messages[i];
          final text = message['text'].toString();
          if (message['role'] == 'user') {
            return Align(
              alignment: AlignmentDirectional.centerEnd,
              child: Container(
                margin: const EdgeInsetsDirectional.only(start: 55),
                padding: const EdgeInsets.symmetric(
                  horizontal: 15,
                  vertical: 12,
                ),
                decoration: BoxDecoration(
                  color: colors.surfaceContainer,
                  borderRadius: BorderRadius.circular(22),
                ),
                child: SelectableText(text, style: _rowText),
              ),
            );
          }
          return MarkdownBody(
            data: text,
            selectable: true,
            styleSheet: MarkdownStyleSheet(p: _rowText.copyWith(height: 1.5)),
            imageBuilder: (_, title, alt) => Text(alt ?? title ?? 'Image'),
            onTapLink: (_, href, _) {
              final url = Uri.tryParse(href ?? '');
              if (url != null && ['http', 'https'].contains(url.scheme)) {
                launchUrl(url);
              }
            },
          );
        },
      ),
    );
  }
}

class _CustomInstructions extends StatefulWidget {
  const _CustomInstructions({required this.user});
  final User user;

  @override
  State<_CustomInstructions> createState() => _CustomInstructionsState();
}

class _CustomInstructionsState extends State<_CustomInstructions> {
  final _aboutYou = TextEditingController();
  final _responseStyle = TextEditingController();
  bool _loading = true;
  bool _saving = false;
  bool _searchEnabled = true;
  bool _canvasEnabled = true;
  bool _voiceEnabled = true;
  int _warmth = 3;
  int _enthusiasm = 3;
  int _structure = 3;
  int _emoji = 2;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final doc = await FirebaseFirestore.instance
        .collection('users')
        .doc(widget.user.uid)
        .collection('settings')
        .doc('personalization')
        .get();
    if (!mounted) return;
    final data = doc.data();
    _aboutYou.text = data?['aboutYou'] ?? '';
    _responseStyle.text = data?['responseStyle'] ?? '';
    _searchEnabled = data?['searchEnabled'] ?? true;
    _canvasEnabled = data?['canvasEnabled'] ?? true;
    _voiceEnabled = data?['voiceEnabled'] ?? true;
    _warmth = (data?['warmth'] as int?) ?? 3;
    _enthusiasm = (data?['enthusiasm'] as int?) ?? 3;
    _structure = (data?['structure'] as int?) ?? 3;
    _emoji = (data?['emoji'] as int?) ?? 2;
    setState(() => _loading = false);
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await FirebaseFirestore.instance
          .collection('users')
          .doc(widget.user.uid)
          .collection('settings')
          .doc('personalization')
          .set({
        'aboutYou': _aboutYou.text.trim(),
        'responseStyle': _responseStyle.text.trim(),
        'searchEnabled': _searchEnabled,
        'canvasEnabled': _canvasEnabled,
        'voiceEnabled': _voiceEnabled,
        'warmth': _warmth,
        'enthusiasm': _enthusiasm,
        'structure': _structure,
        'emoji': _emoji,
      }, SetOptions(merge: true));
      if (mounted) Navigator.pop(context);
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

  @override
  void dispose() {
    _aboutYou.dispose();
    _responseStyle.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SettingsSheet(
      title: 'Custom instructions',
      plain: true,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : ListView(
              padding: EdgeInsets.fromLTRB(
                16,
                SettingsSheet.headerHeight + 16,
                16,
                32,
              ),
              children: [
                Text(
                  'What would you like Oakai to know about you?',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Share context about yourself that helps the assistant give better answers.',
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurface.withValues(alpha: .6),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _aboutYou,
                  maxLines: 4,
                  maxLength: 1500,
                  decoration: InputDecoration(
                    hintText: 'e.g., I am a software developer working on mobile apps...',
                    filled: true,
                    fillColor: colors.surfaceContainerLow,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                Text(
                  'How would you like Oakai to respond?',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Describe your preferred response style, tone, or format.',
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurface.withValues(alpha: .6),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _responseStyle,
                  maxLines: 4,
                  maxLength: 1500,
                  decoration: InputDecoration(
                    hintText: 'e.g., Be concise and direct. Use code examples when relevant...',
                    filled: true,
                    fillColor: colors.surfaceContainerLow,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide.none,
                    ),
                  ),
                ),
                const SizedBox(height: 32),
                Text(
                  'Conversation style',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Adjust how the assistant communicates with you.',
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurface.withValues(alpha: .6),
                  ),
                ),
                const SizedBox(height: 16),
                _TraitSlider(
                  label: 'Warmth',
                  leftLabel: 'Formal',
                  rightLabel: 'Casual',
                  value: _warmth,
                  onChanged: (v) => setState(() => _warmth = v),
                ),
                _TraitSlider(
                  label: 'Enthusiasm',
                  leftLabel: 'Reserved',
                  rightLabel: 'Expressive',
                  value: _enthusiasm,
                  onChanged: (v) => setState(() => _enthusiasm = v),
                ),
                _TraitSlider(
                  label: 'Structure',
                  leftLabel: 'Freeform',
                  rightLabel: 'Structured',
                  value: _structure,
                  onChanged: (v) => setState(() => _structure = v),
                ),
                _TraitSlider(
                  label: 'Emoji use',
                  leftLabel: 'Never',
                  rightLabel: 'Frequent',
                  value: _emoji,
                  onChanged: (v) => setState(() => _emoji = v),
                ),
                const SizedBox(height: 32),
                Text(
                  'Feature toggles',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: colors.onSurface,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Enable or disable specific features.',
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurface.withValues(alpha: .6),
                  ),
                ),
                const SizedBox(height: 12),
                _FeatureToggle(
                  icon: Icons.search_rounded,
                  title: 'Search the web',
                  subtitle: 'Allow searching online for answers',
                  value: _searchEnabled,
                  onChanged: (v) => setState(() => _searchEnabled = v),
                ),
                _FeatureToggle(
                  icon: Icons.code_rounded,
                  title: 'Canvas',
                  subtitle: 'Show code blocks with copy and download',
                  value: _canvasEnabled,
                  onChanged: (v) => setState(() => _canvasEnabled = v),
                ),
                _FeatureToggle(
                  icon: Icons.mic_rounded,
                  title: 'Voice',
                  subtitle: 'Enable voice input and playback',
                  value: _voiceEnabled,
                  onChanged: (v) => setState(() => _voiceEnabled = v),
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
                      : const Text('Save'),
                ),
              ],
            ),
    );
  }
}

class _FeatureToggle extends StatelessWidget {
  const _FeatureToggle({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.value,
    required this.onChanged,
  });
  final IconData icon;
  final String title;
  final String subtitle;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(icon, size: 22, color: colors.onSurfaceVariant),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 15)),
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: colors.onSurface.withValues(alpha: .55),
                  ),
                ),
              ],
            ),
          ),
          Switch.adaptive(
            value: value,
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }
}

class _TraitSlider extends StatelessWidget {
  const _TraitSlider({
    required this.label,
    required this.leftLabel,
    required this.rightLabel,
    required this.value,
    required this.onChanged,
  });
  final String label;
  final String leftLabel;
  final String rightLabel;
  final int value;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label, style: const TextStyle(fontSize: 14)),
              Text(
                ['', 'Very low', 'Low', 'Medium', 'High', 'Very high'][value],
                style: TextStyle(
                  fontSize: 12,
                  color: colors.primary,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Text(
                leftLabel,
                style: TextStyle(
                  fontSize: 11,
                  color: colors.onSurface.withValues(alpha: .5),
                ),
              ),
              Expanded(
                child: SliderTheme(
                  data: SliderTheme.of(context).copyWith(
                    trackHeight: 4,
                    thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
                  ),
                  child: Slider(
                    value: value.toDouble(),
                    min: 1,
                    max: 5,
                    divisions: 4,
                    onChanged: (v) => onChanged(v.round()),
                  ),
                ),
              ),
              Text(
                rightLabel,
                style: TextStyle(
                  fontSize: 11,
                  color: colors.onSurface.withValues(alpha: .5),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
