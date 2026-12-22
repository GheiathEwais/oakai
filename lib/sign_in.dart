import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:material_ui/material_ui.dart';

import 'brand.dart';

enum _Step { login, signup, reset, sent }

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  // Keep the sheet in the signed-out widget tree. A successful Firebase login
  // removes this navigator along with its routes, even after an auth refresh.
  final _navigator = GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    if ((kIsWeb ? size.width : size.shortestSide) >= 640) {
      return const Scaffold(
        body: SafeArea(child: Center(child: _Credentials(_Step.login))),
      );
    }

    return NavigatorPopHandler<void>(
      onPopWithResult: (_) => _navigator.currentState?.maybePop(),
      child: Navigator(
        key: _navigator,
        onGenerateRoute: (_) =>
            MaterialPageRoute<void>(builder: (_) => const _Welcome()),
      ),
    );
  }
}

const _actionSize = Size.fromHeight(54);
const _actionStyle = TextStyle(
  fontSize: 17,
  fontWeight: FontWeight.w500,
  letterSpacing: -0.2,
);

class _Welcome extends StatelessWidget {
  const _Welcome();

  void _open(BuildContext context, _Step step) {
    final colors = Theme.of(context).colorScheme;
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      backgroundColor: colors.surface,
      barrierColor: const Color(0x33000000),
      elevation: 0,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(40)),
      ),
      clipBehavior: Clip.antiAlias,
      builder: (context) => FractionallySizedBox(
        heightFactor: 0.965,
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SafeArea(top: false, child: _Credentials(step, sheet: true)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final muted = colors.brightness == Brightness.light
        ? const Color(0xff636363)
        : const Color(0xffb4b4b4);
    return Scaffold(
      resizeToAvoidBottomInset: false,
      body: SafeArea(
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: CustomScrollView(
              slivers: [
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(24, 24, 24, 16),
                  sliver: SliverFillRemaining(
                    hasScrollBody: false,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Spacer(flex: 3),
                        const Center(child: OakaiMark(size: 48)),
                        const SizedBox(height: 16),
                        Semantics(
                          header: true,
                          child: const Text(
                            'Oakai',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 30,
                              fontWeight: FontWeight.w600,
                              letterSpacing: -0.8,
                            ),
                          ),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          'Bring your ideas and your next big question. Log in to pick up where you left off.',
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            fontSize: 16,
                            height: 1.3,
                            color: muted,
                          ),
                        ),
                        const SizedBox(height: 40),
                        const Spacer(flex: 4),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 8),
                          child: Text(
                            'Oakai can make mistakes. Check important information. Local chats stay on your device unless you choose to sync them.',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 13,
                              height: 1.35,
                              color: muted,
                            ),
                          ),
                        ),
                        const SizedBox(height: 22),
                        FilledButton(
                          onPressed: () => _open(context, _Step.login),
                          style: FilledButton.styleFrom(
                            minimumSize: _actionSize,
                            textStyle: _actionStyle,
                            shape: const StadiumBorder(),
                          ),
                          child: const Text('Log in'),
                        ),
                        const SizedBox(height: 12),
                        OutlinedButton(
                          onPressed: () => _open(context, _Step.signup),
                          style: OutlinedButton.styleFrom(
                            minimumSize: _actionSize,
                            textStyle: _actionStyle,
                            side: BorderSide(color: colors.outlineVariant),
                            shape: const StadiumBorder(),
                          ),
                          child: const Text('Sign up'),
                        ),
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: () => _open(context, _Step.reset),
                          child: const Text(
                            'Forgot password?',
                            style: TextStyle(fontSize: 16),
                          ),
                        ),
                      ],
                    ),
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

class _Credentials extends StatefulWidget {
  const _Credentials(this.initialStep, {this.sheet = false});
  final _Step initialStep;
  final bool sheet;

  @override
  State<_Credentials> createState() => _CredentialsState();
}

class _CredentialsState extends State<_Credentials> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  late _Step _step = widget.initialStep;
  bool _busy = false;
  bool _showPassword = false;
  String? _error;

  @override
  void dispose() {
    _email.dispose();
    _password.dispose();
    super.dispose();
  }

  void _changeStep(_Step step) {
    FocusScope.of(context).unfocus();
    _password.clear();
    setState(() {
      _step = step;
      _showPassword = false;
      _error = null;
    });
  }

  String _errorMessage(String code) => switch (code) {
    'invalid-email' => 'Enter a valid email address.',
    'user-not-found' ||
    'wrong-password' ||
    'invalid-credential' ||
    'invalid-login-credentials' =>
      'Check your email and password and try again.',
    'email-already-in-use' =>
      'An account already uses this email. Try logging in.',
    'weak-password' || 'password-does-not-meet-requirements' =>
      'Try a longer password with a mix of letters, numbers and symbols.',
    'user-disabled' => 'This account is disabled. Contact support for help.',
    'too-many-requests' =>
      'Too many attempts. Please wait a few minutes and try again.',
    'network-request-failed' => 'Check your internet connection and try again.',
    'operation-not-allowed' =>
      'Email and password sign-in is currently unavailable.',
    _ => 'Something went wrong. Please try again.',
  };

  Future<void> _submit() async {
    if (_busy) return;
    if (_step == _Step.sent) {
      _changeStep(_Step.login);
      return;
    }
    if (!_form.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = null;
    });
    final email = _email.text.trim();
    try {
      final auth = FirebaseAuth.instance;
      switch (_step) {
        case _Step.login:
          await auth.signInWithEmailAndPassword(
            email: email,
            password: _password.text,
          );
        case _Step.signup:
          await auth.createUserWithEmailAndPassword(
            email: email,
            password: _password.text,
          );
        case _Step.reset:
          await auth.sendPasswordResetEmail(email: email);
          if (mounted) _changeStep(_Step.sent);
        case _Step.sent:
          return;
      }
    } on FirebaseAuthException catch (e) {
      if (!mounted) return;
      // Preserve the same reset response even when email enumeration protection is off.
      if (_step == _Step.reset && e.code == 'user-not-found') {
        _changeStep(_Step.sent);
      } else {
        setState(() => _error = _errorMessage(e.code));
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'Couldn’t complete the request. Please try again.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String? _validateEmail(String? value) {
    final email = value?.trim() ?? '';
    if (email.isEmpty) return 'Enter your email address.';
    if (!RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]+$').hasMatch(email)) {
      return 'Enter a valid email address.';
    }
    return null;
  }

  String? _validatePassword(String? value) {
    if (value == null || value.isEmpty) return 'Enter your password.';
    if (_step == _Step.signup && value.length < 6) {
      return 'Use at least 6 characters.';
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final reset = _step == _Step.reset;
    final signup = _step == _Step.signup;
    final sent = _step == _Step.sent;
    final (title, subtitle, action) = switch (_step) {
      _Step.login => ('Log in to Oakai', null, 'Continue'),
      _Step.signup => (
        'Create your account',
        'Set your password for Oakai to continue.',
        'Continue',
      ),
      _Step.reset => (
        'Reset your password',
        'Enter your email to get a password reset link.',
        'Send reset link',
      ),
      _Step.sent => (
        'Check your inbox',
        'If there’s an account for ${_email.text.trim()}, we sent a password reset link to that address.',
        'Back to log in',
      ),
    };
    InputDecoration field(String label, {Widget? suffix}) => InputDecoration(
      labelText: label,
      labelStyle: TextStyle(
        fontSize: 16,
        color: colors.onSurface.withValues(alpha: 0.57),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      suffixIcon: suffix,
      isDense: true,
      border: InputBorder.none,
      errorMaxLines: 3,
    );

    final form = AutofillGroup(
      child: Form(
        key: _form,
        onChanged: () {
          if (_error != null) setState(() => _error = null);
        },
        child: Column(
          key: ValueKey(_step),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(child: OakaiMark(size: widget.sheet ? 36 : 42)),
            const SizedBox(height: 16),
            Semantics(
              header: true,
              liveRegion: true,
              child: Text(
                title,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: widget.sheet ? 22 : 26,
                  fontWeight: widget.sheet ? FontWeight.w400 : FontWeight.w500,
                  height: 1.2,
                  letterSpacing: -0.5,
                ),
              ),
            ),
            if (subtitle != null) ...[
              const SizedBox(height: 10),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 16,
                  height: 1.3,
                  color: colors.onSurfaceVariant,
                ),
              ),
            ],
            if (!sent) ...[
              SizedBox(height: subtitle == null ? 40 : 30),
              _FieldOutline(
                child: TextFormField(
                  controller: _email,
                  readOnly: _busy,
                  decoration: field('Email'),
                  keyboardType: TextInputType.emailAddress,
                  autofillHints: reset || signup
                      ? const [AutofillHints.email]
                      : const [AutofillHints.username, AutofillHints.email],
                  autocorrect: false,
                  enableSuggestions: false,
                  textInputAction: reset
                      ? TextInputAction.done
                      : TextInputAction.next,
                  onFieldSubmitted: reset ? (_) => _submit() : null,
                  autovalidateMode: AutovalidateMode.onUserInteractionIfError,
                  validator: _validateEmail,
                ),
              ),
              if (!reset) ...[
                const SizedBox(height: 12),
                _FieldOutline(
                  child: TextFormField(
                    controller: _password,
                    readOnly: _busy,
                    obscureText: !_showPassword,
                    autocorrect: false,
                    enableSuggestions: false,
                    keyboardType: TextInputType.visiblePassword,
                    autofillHints: signup
                        ? const [AutofillHints.newPassword]
                        : const [AutofillHints.password],
                    textInputAction: TextInputAction.done,
                    onFieldSubmitted: (_) => _submit(),
                    autovalidateMode: AutovalidateMode.onUserInteractionIfError,
                    validator: _validatePassword,
                    decoration: field(
                      'Password',
                      suffix: IconButton(
                        tooltip: _showPassword
                            ? 'Hide password'
                            : 'Show password',
                        onPressed: _busy
                            ? null
                            : () => setState(
                                () => _showPassword = !_showPassword,
                              ),
                        icon: Icon(
                          _showPassword
                              ? Icons.visibility_off_outlined
                              : Icons.visibility_outlined,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
              if (signup)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: ValueListenableBuilder(
                    valueListenable: _password,
                    builder: (_, value, _) => Row(
                      children: [
                        Icon(
                          value.text.length >= 6
                              ? Icons.check_circle_outline
                              : Icons.circle_outlined,
                          size: 15,
                        ),
                        const SizedBox(width: 6),
                        const Expanded(
                          child: Text(
                            'At least 6 characters',
                            style: TextStyle(fontSize: 13),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 12),
              Semantics(
                liveRegion: true,
                child: Text(_error!, style: TextStyle(color: colors.error)),
              ),
            ],
            const SizedBox(height: 24),
            ListenableBuilder(
              listenable: Listenable.merge([_email, _password]),
              builder: (_, _) {
                final ready =
                    sent ||
                    (_email.text.trim().isNotEmpty &&
                        (reset || _password.text.isNotEmpty));
                return FilledButton(
                  onPressed: ready && !_busy ? _submit : null,
                  style: FilledButton.styleFrom(
                    minimumSize: _actionSize,
                    shape: const StadiumBorder(),
                    textStyle: _actionStyle,
                    disabledBackgroundColor: colors.primary.withValues(
                      alpha: _busy ? 1 : 0.38,
                    ),
                    disabledForegroundColor: colors.onPrimary,
                  ),
                  child: _busy
                      ? SizedBox.square(
                          dimension: 20,
                          child: CircularProgressIndicator(
                            color: colors.onPrimary,
                            strokeWidth: 2,
                            semanticsLabel: 'Please wait',
                          ),
                        )
                      : Text(action, textAlign: TextAlign.center),
                );
              },
            ),
            if (_step == _Step.login)
              TextButton(
                onPressed: _busy ? null : () => _changeStep(_Step.reset),
                child: const Text(
                  'Forgot password?',
                  style: TextStyle(fontSize: 16),
                ),
              ),
            if (!widget.sheet && !sent) ...[
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _changeStep(
                        _step == _Step.login ? _Step.signup : _Step.login,
                      ),
                style: OutlinedButton.styleFrom(
                  minimumSize: _actionSize,
                  shape: const StadiumBorder(),
                  side: BorderSide(color: colors.outlineVariant),
                  textStyle: _actionStyle,
                ),
                child: Text(
                  _step == _Step.login ? 'Sign up' : 'Back to log in',
                ),
              ),
            ],
          ],
        ),
      ),
    );
    return SingleChildScrollView(
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.only(top: widget.sheet ? 14 : 32, bottom: 32),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (widget.sheet)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 16),
              child: Row(
                children: [
                  if (reset || signup)
                    _roundButton(
                      'Back to log in',
                      Icons.arrow_back_ios_new_rounded,
                      () => _changeStep(_Step.login),
                      size: 18,
                    ),
                  const Spacer(),
                  _roundButton(
                    'Close',
                    Icons.close_rounded,
                    () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: form,
            ),
          ),
        ],
      ),
    );
  }

  Widget _roundButton(
    String label,
    IconData icon,
    VoidCallback action, {
    double size = 26,
  }) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: colors.surfaceContainerLowest,
        boxShadow: const [
          BoxShadow(
            color: Color(0x16000000),
            blurRadius: 24,
            offset: Offset(0, 5),
          ),
        ],
      ),
      child: IconButton(
        tooltip: label,
        onPressed: _busy ? null : action,
        color: colors.onSurface,
        iconSize: size,
        icon: Icon(icon),
      ),
    );
  }
}

// Keep the floating label inside the field as it shrinks above the input.
class _FieldOutline extends StatelessWidget {
  const _FieldOutline({required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) => Focus(
    canRequestFocus: false,
    child: Builder(
      builder: (context) {
        final colors = Theme.of(context).colorScheme;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: Focus.of(context).hasFocus
                  ? colors.onSurface
                  : colors.outlineVariant,
            ),
          ),
          child: child,
        );
      },
    ),
  );
}
