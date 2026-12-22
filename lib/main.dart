import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';

import 'chat.dart';
import 'account.dart' show oakaiThemeMode, restoreOakaiTheme;
import 'firebase_options.dart';
import 'sign_in.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await restoreOakaiTheme();
  runApp(const OakaiApp());
}

class OakaiApp extends StatelessWidget {
  const OakaiApp({super.key});

  ThemeData _theme(Brightness brightness) {
    final dark = brightness == Brightness.dark;
    final ink = dark ? Colors.white : Colors.black;
    final paper = dark ? Colors.black : Colors.white;
    return ThemeData(
      colorScheme: ColorScheme.fromSeed(
        brightness: brightness,
        seedColor: ink,
        primary: ink,
        onPrimary: paper,
        surface: paper,
        onSurface: ink,
        surfaceContainerLowest: dark ? const Color(0xff191919) : Colors.white,
        surfaceContainerLow: dark
            ? const Color(0xff151515)
            : const Color(0xfff9f9f9),
        surfaceContainer: dark
            ? const Color(0xff2f2f2f)
            : const Color(0xfff3f3f3),
        surfaceContainerHigh: dark
            ? const Color(0xff333333)
            : const Color(0xffefefef),
        surfaceContainerHighest: dark
            ? const Color(0xff393939)
            : const Color(0xffeaeaea),
        onSurfaceVariant: dark
            ? const Color(0xffc0c0c0)
            : const Color(0xff505050),
        outlineVariant: dark
            ? const Color(0xff414141)
            : const Color(0xffdedede),
        surfaceTint: Colors.transparent,
      ),
      scaffoldBackgroundColor: paper,
      visualDensity: VisualDensity.standard,
    );
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
    valueListenable: oakaiThemeMode,
    builder: (context, mode, _) => MaterialApp(
      themeMode: mode,
      title: 'Oakai',
      debugShowCheckedModeBanner: false,
      theme: _theme(Brightness.light),
      darkTheme: _theme(Brightness.dark),
      home: const _Session(),
    ),
  );
}

class _Session extends StatefulWidget {
  const _Session();

  @override
  State<_Session> createState() => _SessionState();
}

class _SessionState extends State<_Session> {
  late Stream<User?> _session = _start();

  Stream<User?> _start() async* {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    yield* FirebaseAuth.instance.authStateChanges();
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<User?>(
    stream: _session,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return Scaffold(
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('Couldn’t connect to Oakai.'),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: () => setState(() => _session = _start()),
                  child: const Text('Try again'),
                ),
              ],
            ),
          ),
        );
      }
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const Scaffold(
          body: Center(
            child: CircularProgressIndicator(semanticsLabel: 'Opening Oakai'),
          ),
        );
      }
      final user = snapshot.data;
      return user == null
          ? const SignInScreen()
          : ChatView(key: ValueKey(user.uid), user: user);
    },
  );
}
