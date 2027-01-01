import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/home.dart';
import 'package:app/hub.dart';
import 'package:app/icons.dart';
import 'package:app/login.dart';
import 'package:app/push.dart';
import 'package:app/ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    final loader = FontLoader('Lucide')..addFont(rootBundle.load('assets/files/lucide.ttf'));
    await loader.load();
  } catch (_) {}
  await SystemChrome.setPreferredOrientations(<DeviceOrientation>[DeviceOrientation.portraitUp]);
  await Prefs.load();
  await Hub.I.load();
  await Push.I.load();
  runApp(const RemoteApp());
}

/// Small per-phone choices.
class Prefs {
  static SharedPreferences? _p;
  static final ValueNotifier<ThemeMode> theme = ValueNotifier<ThemeMode>(ThemeMode.system);
  static final ValueNotifier<bool> lock = ValueNotifier<bool>(true);
  static final ValueNotifier<Set<String>> pins = ValueNotifier<Set<String>>(<String>{});
  static String quality = 'high';
  static bool sessionOpen = false;

  static Future<void> load() async {
    try {
      final p = await SharedPreferences.getInstance();
      _p = p;
      // The keychain survives deleting the app; a fresh install starts signed out.
      if (p.getBool('installed') != true) {
        await Hub.I.load();
        await Hub.I.logout();
        await p.setBool('installed', true);
      }
      theme.value = ThemeMode.values[(p.getInt('theme') ?? 0).clamp(0, 2)];
      lock.value = p.getBool('lock') ?? true;
      quality = p.getString('quality') ?? 'high';
      pins.value = (p.getStringList('pins') ?? <String>[]).toSet();
    } catch (_) {}
  }

  static void setTheme(ThemeMode m) {
    theme.value = m;
    unawaited(_p?.setInt('theme', m.index));
  }

  static void setLock(bool v) {
    lock.value = v;
    unawaited(_p?.setBool('lock', v));
  }

  static void togglePin(String id) {
    final s = Set<String>.of(pins.value);
    if (!s.remove(id)) s.add(id);
    pins.value = s;
    unawaited(_p?.setStringList('pins', s.toList()));
  }

  static void setQuality(String q) {
    quality = q;
    unawaited(_p?.setString('quality', q));
  }
}

class RemoteApp extends StatelessWidget {
  const RemoteApp({super.key});

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<ThemeMode>(
        valueListenable: Prefs.theme,
        builder: (BuildContext context, ThemeMode mode, Widget? _) => MaterialApp(
          title: 'HDF Remote',
          debugShowCheckedModeBanner: false,
          locale: const Locale('ar'),
          supportedLocales: const <Locale>[Locale('ar'), Locale('en')],
          localizationsDelegates: const <LocalizationsDelegate<dynamic>>[
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          theme: themeOf(Brightness.light),
          darkTheme: themeOf(Brightness.dark),
          themeMode: mode,
          home: const Gate(),
        ),
      );
}

/// Face ID lock, then sign-in or the device list.
class Gate extends StatefulWidget {
  const Gate({super.key});

  @override
  State<Gate> createState() => _GateState();
}

class _GateState extends State<Gate> with WidgetsBindingObserver {
  final LocalAuthentication _auth = LocalAuthentication();
  bool _locked = false, _asking = false;
  DateTime? _left;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Hub.I.addListener(_changed);
    if (Hub.I.hasToken) {
      _locked = Prefs.lock.value;
      WidgetsBinding.instance.addPostFrameCallback((_) => _locked ? unawaited(_unlock()) : unawaited(Hub.I.resume()));
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    Hub.I.removeListener(_changed);
    super.dispose();
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (_asking) return;
    if (s == AppLifecycleState.paused) {
      _left = DateTime.now();
      Hub.I.setPaused(true);
    } else if (s == AppLifecycleState.resumed) {
      final left = _left;
      _left = null;
      if (left == null) return;
      final away = DateTime.now().difference(left);
      if (Hub.I.hasToken && Prefs.lock.value && !Prefs.sessionOpen && away.inSeconds > 60) {
        Navigator.of(context).popUntil((Route<dynamic> r) => r.isFirst);
        setState(() => _locked = true);
        unawaited(_unlock());
      } else if (!_locked) {
        Hub.I.setPaused(false, stale: away.inSeconds > 20);
      }
    }
  }

  Future<void> _unlock() async {
    if (_asking) return;
    _asking = true;
    var ok = false;
    try {
      // A phone without any passcode has nothing to ask for.
      ok = !await _auth.isDeviceSupported() || await _auth.authenticate(localizedReason: 'افتح HDF Remote');
    } catch (_) {
      ok = false;
    }
    _asking = false;
    if (!mounted) return;
    if (ok) {
      setState(() => _locked = false);
      Hub.I.setPaused(false, stale: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_locked && Hub.I.hasToken) return _LockView(onTap: _unlock);
    if (!Hub.I.hasToken) return const LoginScreen();
    return const Home();
  }
}

class _LockView extends StatelessWidget {
  const _LockView({required this.onTap});
  final Future<void> Function() onTap;

  @override
  Widget build(BuildContext context) => AnnotatedRegion<SystemUiOverlayStyle>(
        value: SystemUiOverlayStyle.light,
        child: Scaffold(
          backgroundColor: const Color(0xFF16374D),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                children: <Widget>[
                  const Spacer(),
                  const Logo(size: 92),
                  const SizedBox(height: 14),
                  Text('HDF Remote', textDirection: TextDirection.ltr, style: ts(Colors.white, 28, kBold)),
                  Text('التطبيق مقفل', style: ts(const Color(0xFFB9D0DE), 16)),
                  const Spacer(),
                  Btn('افتح ببصمة الوجه',
                      icon: Lu.scanFace, height: 54, size: 17, radius: 15, bg: Colors.white, fg: const Color(0xFF16374D), onTap: () => unawaited(onTap())),
                ],
              ),
            ),
          ),
        ),
      );
}

class Logo extends StatelessWidget {
  const Logo({super.key, required this.size});
  final double size;

  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(size * .235),
        child: Image.asset('assets/files/logo.png', width: size, height: size, fit: BoxFit.cover),
      );
}
