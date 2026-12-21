import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_storage/firebase_storage.dart';
import 'package:image_picker/image_picker.dart';
import 'package:material_ui/material_ui.dart';

const _maxBytes = 4 * 1024 * 1024;
const _maxSide = 800;

DocumentReference<Map<String, dynamic>> _profile(String uid) =>
    FirebaseFirestore.instance.collection('users').doc(uid);

Reference _avatar(String uid) =>
    FirebaseStorage.instance.ref('users/$uid/profile/avatar');

class AccountScreen extends StatefulWidget {
  const AccountScreen({super.key, required this.user, required this.onAi});

  final VoidCallback onAi;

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

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final user = widget.user;
    final background = colors.surfaceContainerLow;
    return Scaffold(
      backgroundColor: background,
      appBar: AppBar(
        title: const Text(
          'Settings',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
        ),
        centerTitle: true,
        backgroundColor: background,
        scrolledUnderElevation: 0,
      ),
      body: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 38, 20, 32),
              children: [
                StreamBuilder(
                  key: ValueKey(user.uid),
                  stream: _updates,
                  builder: (context, snapshot) {
                    if (snapshot.hasError) {
                      return Column(
                        children: [
                          const Text('Couldn’t load your profile.'),
                          TextButton(
                            onPressed: () => setState(
                              () => _updates = _profile(user.uid).snapshots(),
                            ),
                            child: const Text('Retry'),
                          ),
                        ],
                      );
                    }
                    if (!snapshot.hasData) {
                      return const SizedBox(
                        height: 180,
                        child: Center(
                          child: CircularProgressIndicator.adaptive(),
                        ),
                      );
                    }
                    final data = snapshot.data!.data();
                    final version = data?['avatarVersion'];
                    final name = data?['displayName'];
                    return _ProfileHeader(
                      key: ValueKey((user.uid, version)),
                      uid: user.uid,
                      name: name is String && name.trim().isNotEmpty
                          ? name.trim()
                          : user.displayName ??
                                user.email?.split('@').first ??
                                '',
                      hasPhoto: version is int && version > 0,
                    );
                  },
                ),
                const SizedBox(height: 36),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                  child: Text(
                    'Account',
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Material(
                  color: colors.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(24),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(18, 16, 18, 14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            const Row(
                              children: [
                                Icon(Icons.mail_outline_rounded, size: 21),
                                SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    'Email',
                                    style: TextStyle(fontSize: 16),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            SelectableText(
                              user.email ?? 'No email linked',
                              style: TextStyle(
                                fontSize: 16,
                                color: colors.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Divider(height: 1, indent: 18, endIndent: 18),
                      ListTile(
                        onTap: _signingOut ? null : widget.onAi,
                        leading: const Icon(Icons.tune, size: 21),
                        title: const Text('Providers, models and agents'),
                        trailing: const Icon(Icons.chevron_right),
                      ),
                      const Divider(height: 1, indent: 18, endIndent: 18),
                      ListTile(
                        enabled: !_signingOut,
                        onTap: _signingOut ? null : _signOut,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 18,
                        ),
                        textColor: colors.error,
                        iconColor: colors.error,
                        leading: const Icon(Icons.logout_rounded, size: 21),
                        minLeadingWidth: 21,
                        horizontalTitleGap: 12,
                        title: Text(_signingOut ? 'Signing out…' : 'Sign out'),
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
}

class _ProfileHeader extends StatefulWidget {
  const _ProfileHeader({
    super.key,
    required this.uid,
    required this.name,
    required this.hasPhoto,
  });

  final String uid;
  final String name;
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
          const SizedBox(height: 14),
          Text(
            widget.name.isEmpty ? 'Your profile' : widget.name,
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 27,
              fontWeight: FontWeight.w500,
              letterSpacing: -0.6,
            ),
          ),
          if (snapshot.hasError)
            TextButton(
              onPressed: () => setState(() => _photo = _readPhoto()),
              child: const Text('Retry loading photo'),
            ),
          const SizedBox(height: 12),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: colors.onSurface,
              side: BorderSide(color: colors.outlineVariant),
            ),
            onPressed: () => showModalBottomSheet<void>(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              enableDrag: false,
              isDismissible: false,
              constraints: const BoxConstraints(maxWidth: 480),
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
  const _Avatar({required this.name, required this.photo});
  final String name;
  final Uint8List? photo;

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
            style: const TextStyle(
              fontSize: 32,
              color: Colors.white,
              fontWeight: FontWeight.w500,
            ),
          );
    return ExcludeSemantics(
      child: Container(
        width: 96,
        height: 96,
        decoration: const BoxDecoration(
          shape: BoxShape.circle,
          color: Color(0xFF107F72),
        ),
        clipBehavior: Clip.antiAlias,
        alignment: Alignment.center,
        child: photo == null
            ? fallback
            : Image.memory(
                photo!,
                width: 96,
                height: 96,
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
    setState(() {
      _picking = true;
      _error = null;
    });
    try {
      final file = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: _maxSide.toDouble(),
        maxHeight: _maxSide.toDouble(),
        imageQuality: 90,
        requestFullMetadata: false,
      );
      if (file != null) _selected = await _preparePhoto(file);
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
    return PopScope(
      canPop: !_saving,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          child: Container(
            margin: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: colors.surface,
              borderRadius: BorderRadius.circular(34),
            ),
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(22, 32, 22, 18),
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
                          ),
                          Material(
                            elevation: 2,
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
                  const SizedBox(height: 28),
                  TextField(
                    controller: _name,
                    enabled: !busy,
                    textCapitalization: TextCapitalization.words,
                    autofillHints: const [AutofillHints.name],
                    maxLength: 60,
                    decoration: InputDecoration(
                      labelText: 'Display name',
                      counterText: '',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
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
                      minimumSize: const Size(168, 50),
                    ),
                    onPressed: busy ? null : _save,
                    child: Text(_saving ? 'Saving…' : 'Save profile'),
                  ),
                  const SizedBox(height: 6),
                  TextButton(
                    style: TextButton.styleFrom(
                      foregroundColor: colors.onSurface,
                    ),
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    child: const Text('Cancel'),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
