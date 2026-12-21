import 'package:firebase_auth/firebase_auth.dart';
import 'package:material_ui/material_ui.dart';

import 'brand.dart';

enum _Step { login, signup, reset, sent }

class SignInScreen extends StatefulWidget {
  const SignInScreen({super.key});

  @override
  State<SignInScreen> createState() => _SignInScreenState();
}

class _SignInScreenState extends State<SignInScreen> {
  final _form = GlobalKey<FormState>();
  final _email = TextEditingController();
  final _password = TextEditingController();
  _Step _step = _Step.login;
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
    final theme = Theme.of(context);
    final dark = theme.brightness == Brightness.dark;
    final ink = dark ? Colors.white : Colors.black;
    final paper = dark ? Colors.black : Colors.white;

    return Scaffold(
      backgroundColor: paper,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 24),
            keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 380),
              child: AutofillGroup(
                child: Form(
                  key: _form,
                  onChanged: () {
                    if (_error != null) setState(() => _error = null);
                  },
                  child: _formContents(theme, ink, paper),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _formContents(ThemeData theme, Color ink, Color paper) {
    final dark = theme.brightness == Brightness.dark;
    final border = BorderSide(
      color: dark ? const Color(0xFF504F4C) : const Color(0xFFDAD9D6),
    );
    final outline = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: border,
    );
    final (title, action) = switch (_step) {
      _Step.login => ('Log in to Oakai', 'Log in'),
      _Step.signup => ('Create your account', 'Create account'),
      _Step.reset => ('Reset your password', 'Send reset link'),
      _Step.sent => ('Check your inbox', 'Back to log in'),
    };
    final reset = _step == _Step.reset;
    final signup = _step == _Step.signup;
    const buttonSize = Size.fromHeight(52);
    const buttonText = TextStyle(fontSize: 16, fontWeight: FontWeight.w500);

    InputDecoration field(String label, {Widget? suffix}) => InputDecoration(
      labelText: label,
      labelStyle: TextStyle(
        color: dark ? const Color(0xFFB8B7B4) : const Color(0xFF666561),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
      suffixIcon: suffix,
      border: outline,
      enabledBorder: outline,
      focusedBorder: outline.copyWith(
        borderSide: BorderSide(color: ink, width: 1.5),
      ),
      errorMaxLines: 3,
    );

    return Column(
      key: ValueKey(_step),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Center(child: OakaiMark(size: 46)),
        const SizedBox(height: 20),
        Semantics(
          header: true,
          liveRegion: true,
          child: Text(
            title,
            textAlign: TextAlign.center,
            style: theme.textTheme.headlineSmall?.copyWith(
              color: ink,
              fontWeight: FontWeight.w500,
              letterSpacing: -0.5,
            ),
          ),
        ),
        const SizedBox(height: 30),
        if (_step == _Step.sent)
          Text(
            'If there’s an account for ${_email.text.trim()}, we sent a password reset link to that address.',
            textAlign: TextAlign.center,
            style: theme.textTheme.bodyLarge,
          )
        else ...[
          TextFormField(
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
          if (!reset) ...[
            const SizedBox(height: 14),
            TextFormField(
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
                  tooltip: _showPassword ? 'Hide password' : 'Show password',
                  onPressed: _busy
                      ? null
                      : () => setState(() => _showPassword = !_showPassword),
                  icon: Icon(
                    _showPassword
                        ? Icons.visibility_off_outlined
                        : Icons.visibility_outlined,
                  ),
                ),
              ),
            ),
          ],
        ],
        if (_error != null) ...[
          const SizedBox(height: 12),
          Semantics(
            liveRegion: true,
            child: Text(
              _error!,
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        ],
        const SizedBox(height: 24),
        FilledButton(
          onPressed: _busy ? null : _submit,
          style: FilledButton.styleFrom(
            minimumSize: buttonSize,
            shape: const StadiumBorder(),
            backgroundColor: ink,
            foregroundColor: paper,
            textStyle: buttonText,
            disabledBackgroundColor: ink,
            disabledForegroundColor: paper,
          ),
          child: _busy
              ? SizedBox.square(
                  dimension: 20,
                  child: CircularProgressIndicator(
                    color: paper,
                    strokeWidth: 2,
                    semanticsLabel: 'Please wait',
                  ),
                )
              : Text(action, textAlign: TextAlign.center),
        ),
        if (_step != _Step.sent) ...[
          const SizedBox(height: 8),
          TextButton(
            onPressed: _busy
                ? null
                : () => _changeStep(
                    _step == _Step.login ? _Step.reset : _Step.login,
                  ),
            style: TextButton.styleFrom(foregroundColor: ink),
            child: Text(
              _step == _Step.login ? 'Forgot password?' : 'Back to log in',
            ),
          ),
        ],
        if (_step == _Step.login) ...[
          const SizedBox(height: 8),
          OutlinedButton(
            onPressed: _busy ? null : () => _changeStep(_Step.signup),
            style: OutlinedButton.styleFrom(
              minimumSize: buttonSize,
              shape: const StadiumBorder(),
              foregroundColor: ink,
              side: border,
              textStyle: buttonText,
            ),
            child: const Text('Create account', textAlign: TextAlign.center),
          ),
        ],
      ],
    );
  }
}
