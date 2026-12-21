import 'package:elhdf_store_webview/pages/home_page.dart';
import 'package:flutter/material.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:firebase_messaging/firebase_messaging.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  Color _bg = const Color(0xFF303394);
  String _logo = "https://example.com/default_logo.png";
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _loadRemoteConfig();

    // Standard splash screen duration - notifications are handled directly by NotificationService
    Future.delayed(const Duration(seconds: 3), () async {
      if (!mounted) return;

      // Check for Firebase Messaging (for direct push notifications)
      final initialMessage = await FirebaseMessaging.instance.getInitialMessage();
      if (initialMessage != null) {
        final url = initialMessage.data["mydata"] ?? initialMessage.data["url"] ?? initialMessage.data["link"] ?? initialMessage.data["deeplink"];
        if (url != null && url.toString().startsWith("http")) {
          print("✅ Firebase Messaging URL found: $url");
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (_) => HomePage(initialUrl: url)),
          );
          return;
        }
      }

      // Default navigation to home page
      // Local notifications are handled directly by NotificationService
      print("✅ Navigating to home page (notifications handled directly)");
      Navigator.pushReplacementNamed(context, '/home');
    });
  }

  Future<void> _loadRemoteConfig() async {
    try {
      final rc = FirebaseRemoteConfig.instance;
      await rc.setDefaults({
        'background_color': '#303394',
        'app_logo_url': 'https://example.com/default_logo.png',
      });
      await rc.setConfigSettings(
        RemoteConfigSettings(
          fetchTimeout: const Duration(seconds: 10),
          minimumFetchInterval: const Duration(seconds: 0),
        ),
      );
      await rc.fetchAndActivate();
      final bgHex = rc.getString('background_color');
      final logoUrl = rc.getString('app_logo_url');
      if (!mounted) return;
      setState(() {
        _bg = _parseHex(bgHex);
        _logo = logoUrl.isNotEmpty ? logoUrl : _logo;
        _loaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loaded = true);
    }
  }

  Color _parseHex(String hex) {
    try {
      final clean = hex.replaceAll('#', '');
      return Color(int.parse('0xFF$clean'));
    } catch (_) {
      return const Color(0xFF303394);
    }
  }

  void _skip() {
    Navigator.pushReplacementNamed(context, '/home');
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: _bg,
      body: Stack(
        children: [
          Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _loaded
                    ? CachedNetworkImage(
                        imageUrl: _logo,
                        fit: BoxFit.cover,
                        width: MediaQuery.of(context).size.width,
                        placeholder: (_, __) =>
                            const CircularProgressIndicator(color: Colors.white),
                        errorWidget: (_, __, ___) =>
                            const Icon(Icons.error, size: 64, color: Colors.white),
                      )
                    : const CircularProgressIndicator(color: Colors.white),
              ],
            ),
          ),
          Positioned(
            top: 40,
            right: 20,
            child: OutlinedButton(
              onPressed: _skip,
              style: OutlinedButton.styleFrom(
                side: const BorderSide(color: Colors.white, width: 1.5),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(
                  horizontal: 18,
                  vertical: 8,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(30),
                ),
                backgroundColor: Colors.black.withOpacity(0.2),
              ),
              child: const Text(
                "تخطي",
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
              ),
            ),
          ),
        ],
      ),
    );
  }
}