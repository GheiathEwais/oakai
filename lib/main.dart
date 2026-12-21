import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:material_ui/material_ui.dart';

import 'account.dart';
import 'firebase_options.dart';
import 'sign_in.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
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
      ),
      scaffoldBackgroundColor: paper,
      visualDensity: VisualDensity.standard,
    );
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Oakai',
    debugShowCheckedModeBanner: false,
    theme: _theme(Brightness.light),
    darkTheme: _theme(Brightness.dark),
    home: const _Session(),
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
          : AccountScreen(key: ValueKey(user.uid), user: user);
    },
  );
}
