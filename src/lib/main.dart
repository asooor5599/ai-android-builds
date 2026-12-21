import 'package:elhdf_store_webview/notification_service.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:location/location.dart';
import 'splash_screen.dart';
import 'pages/home_page.dart';
import 'firebase_options.dart';

final GlobalKey<NavigatorState> navKey = GlobalKey<NavigatorState>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);
    FirebaseMessaging.instance.getToken().then((token) {
      print("MY_TOKEN: $token");
    });
    /* await FirebaseMessaging.instance.subscribeToTopic('mahmoud_device_test');
    debugPrint('✅ Subscribed to topic: mahmoud_device_test');*/
    await NotificationService.instance.init(navKey: navKey);
    await _requestLocationPermission();
  } catch (e) {
    debugPrint("🔥 Firebase init error: $e");
  }
  runApp(const MyApp());
}

Future<void> _requestLocationPermission() async {
  try {
    final location = Location();
    bool serviceEnabled = await location.serviceEnabled();
    if (!serviceEnabled) {
      serviceEnabled = await location.requestService();
      if (!serviceEnabled) return;
    }
    PermissionStatus permissionGranted = await location.hasPermission();
    if (permissionGranted == PermissionStatus.denied) {
      permissionGranted = await location.requestPermission();
      if (permissionGranted != PermissionStatus.granted) return;
    }
  } catch (e) {
    debugPrint("❌ Location Error: $e");
  }
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navKey,
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.blue),
      ),
      home: const SplashScreen(),
      routes: {'/home': (_) => const HomePage()},
    );
  }
}
