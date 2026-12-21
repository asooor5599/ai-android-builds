import 'dart:convert';
import 'package:elhdf_store_webview/pages/home_page.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:firebase_analytics/firebase_analytics.dart';
import 'package:timezone/timezone.dart' as tz;
import 'package:timezone/data/latest.dart' as tz;

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  await Firebase.initializeApp();
  print("APP_NOTIFICATION_BACKGROUND_MESSAGE");
  print("APP_NOTIFICATION_BACKGROUND_DATA: ${message.data}");
}

@pragma('vm:entry-point')
Future<void> backgroundNotificationHandler(
  NotificationResponse response,
) async {
  print("APP_LOCAL_NOTIFICATION_BACKGROUND_TAP");
  print("APP_LOCAL_NOTIFICATION_BACKGROUND_PAYLOAD: ${response.payload}");
}

class NotificationService {
  NotificationService._();

  static final NotificationService instance = NotificationService._();

  final FirebaseMessaging _messaging = FirebaseMessaging.instance;
  final FlutterLocalNotificationsPlugin _fln =
      FlutterLocalNotificationsPlugin();

  final Set<String> _receivedPushIds = {};
  final Set<String> _openedPushIds = {};
  final Set<String> _dismissedPushIds = {};

  late GlobalKey<NavigatorState> navigatorKey;

  String? _pendingUrl;

  bool _shouldTrackPushReceived(String? messageId) {
    return messageId != null &&
        messageId.isNotEmpty &&
        _receivedPushIds.add(messageId);
  }

  bool _shouldTrackPushOpen(String? messageId) {
    return messageId != null &&
        messageId.isNotEmpty &&
        _openedPushIds.add(messageId);
  }

  bool _shouldTrackPushDismiss(String? messageId) {
    return messageId != null &&
        messageId.isNotEmpty &&
        _dismissedPushIds.add(messageId);
  }

  Future<void> trackPushReceived(RemoteMessage message) async {
    final messageId = message.messageId ?? '';
    if (messageId.isNotEmpty && !_shouldTrackPushReceived(messageId)) {
      return;
    }

    debugPrint('PUSH_RECEIVED_TRACKED: $messageId');

    await FirebaseAnalytics.instance.logEvent(
      name: 'hdf_push_received',
      parameters: {
        'message_id': messageId,
        'title': message.notification?.title ?? '',
        'body': message.notification?.body ?? '',
        'source': 'firebase_messaging',
        'action': message.data['action']?.toString() ?? '',
      },
    );
  }

  Future<void> trackPushOpen(
    RemoteMessage message, {
    String source = 'firebase_messaging',
  }) async {
    final messageId = message.messageId ?? '';
    if (messageId.isNotEmpty && !_shouldTrackPushOpen(messageId)) {
      return;
    }

    debugPrint('PUSH_OPEN_TRACKED: $messageId');

    await FirebaseAnalytics.instance.logEvent(
      name: 'hdf_push_open',
      parameters: {
        'message_id': messageId,
        'title': message.notification?.title ?? '',
        'body': message.notification?.body ?? '',
        'source': source,
        'action': message.data['action']?.toString() ?? '',
      },
    );
  }

  Future<void> trackPushOpenFromPayload(
    Map<String, dynamic> data, {
    String source = 'local_notification',
  }) async {
    final messageId = data['__messageId']?.toString() ?? '';
    if (messageId.isNotEmpty && !_shouldTrackPushOpen(messageId)) {
      return;
    }

    debugPrint('PUSH_OPEN_TRACKED: $messageId');

    await FirebaseAnalytics.instance.logEvent(
      name: 'hdf_push_open',
      parameters: {
        'message_id': messageId,
        'source': source,
        'action': data['action']?.toString() ?? '',
        'mydata': data['mydata']?.toString() ?? '',
      },
    );
  }

  Future<void> trackPushDismissFromPayload(
    Map<String, dynamic> data, {
    String source = 'local_notification',
  }) async {
    final messageId = data['__messageId']?.toString() ?? '';
    if (messageId.isNotEmpty && !_shouldTrackPushDismiss(messageId)) {
      return;
    }

    debugPrint('PUSH_DISMISS_TRACKED: $messageId');

    await FirebaseAnalytics.instance.logEvent(
      name: 'hdf_push_dismiss',
      parameters: {
        'message_id': messageId,
        'source': source,
        'action': data['action']?.toString() ?? '',
      },
    );
  }

  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'default_channel_id',
    'General Notifications',
    description: 'Default channel for general notifications',
    importance: Importance.high,
    playSound: true,
    enableVibration: true,
    showBadge: true,
  );

  Future<void> init({required GlobalKey<NavigatorState> navKey}) async {
    navigatorKey = navKey;

    tz.initializeTimeZones();
    tz.setLocalLocation(tz.getLocation('Asia/Riyadh'));

    await FirebaseMessaging.instance.requestPermission(
      alert: true,
      badge: true,
      sound: true,
      provisional: false,
      announcement: false,
      carPlay: false,
      criticalAlert: false,
    );

    await _messaging.setForegroundNotificationPresentationOptions(
      alert: true,
      badge: true,
      sound: true,
    );

    final initSettings = InitializationSettings(
      android: const AndroidInitializationSettings('@mipmap/ic_launcher'),
      iOS: const DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
        defaultPresentAlert: true,
        defaultPresentBadge: true,
        defaultPresentSound: true,
      ),
    );

    await _fln.initialize(
      initSettings,
      onDidReceiveNotificationResponse: (NotificationResponse response) async {
        print("APP_LOCAL_NOTIFICATION_TAP_CALLED");
        print("APP_LOCAL_NOTIFICATION_PAYLOAD: ${response.payload}");

        final type = (response as dynamic).notificationResponseType;
        final isDismissed =
            type?.toString().toLowerCase().contains('dismissed') == true;

        if (isDismissed) {
          if (response.payload != null && response.payload!.isNotEmpty) {
            try {
              final payloadData =
                  jsonDecode(response.payload!) as Map<String, dynamic>;
              await trackPushDismissFromPayload(payloadData);
            } catch (_) {
              // ignore invalid payload for dismiss tracking
            }
          }
          return;
        }

        await _handleLocalNotificationTap(response);
      },
      onDidReceiveBackgroundNotificationResponse: backgroundNotificationHandler,
    );

    final androidPlugin = _fln
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >();

    if (androidPlugin != null) {
      await androidPlugin.createNotificationChannel(_channel);
      await androidPlugin.requestNotificationsPermission();
    }

    FirebaseMessaging.onMessage.listen((RemoteMessage message) async {
      print("APP_NOTIFICATION_FOREGROUND_MESSAGE");
      print("APP_NOTIFICATION_FOREGROUND_DATA: ${message.data}");
      await trackPushReceived(message);
      await _showLocal(message);
    });

    FirebaseMessaging.onMessageOpenedApp.listen((RemoteMessage message) async {
      print("APP_NOTIFICATION_OPEN_CALLED");
      print("APP_NOTIFICATION_OPEN_DATA: ${message.data}");
      print("APP_NOTIFICATION_OPEN_TITLE: ${message.notification?.title}");
      print("APP_NOTIFICATION_OPEN_BODY: ${message.notification?.body}");

      await trackPushOpen(message);

      await FirebaseAnalytics.instance.logEvent(
        name: "app_notification_open",
        parameters: {
          "source": "push_notification_background",
          "id": message.messageId ?? "",
          "action": message.data['action']?.toString() ?? '',
          "mydata": message.data['mydata']?.toString() ?? '',
        },
      );

      _handleNotificationData(message.data);
    });
  }

  Future<void> checkAndHandleInitialMessage() async {
    try {
      final launchDetails = await _fln.getNotificationAppLaunchDetails();

      if (launchDetails?.didNotificationLaunchApp == true) {
        final response = launchDetails!.notificationResponse;

        print("APP_LOCAL_NOTIFICATION_INITIAL_CALLED");
        print("APP_LOCAL_NOTIFICATION_INITIAL_PAYLOAD: ${response?.payload}");

        if (response != null) {
          await _handleLocalNotificationTap(response);
          return;
        }
      }

      final initialMessage = await _messaging.getInitialMessage();

      if (initialMessage != null) {
        print("APP_NOTIFICATION_OPEN_INITIAL_CALLED");
        print("APP_NOTIFICATION_OPEN_INITIAL_DATA: ${initialMessage.data}");
        print(
          "APP_NOTIFICATION_OPEN_INITIAL_TITLE: ${initialMessage.notification?.title}",
        );
        print(
          "APP_NOTIFICATION_OPEN_INITIAL_BODY: ${initialMessage.notification?.body}",
        );

        await trackPushOpen(
          initialMessage,
          source: 'firebase_messaging_terminated',
        );

        await FirebaseAnalytics.instance.logEvent(
          name: "app_notification_open",
          parameters: {
            "source": "push_notification_terminated",
            "id": initialMessage.messageId ?? "",
            "action": initialMessage.data['action']?.toString() ?? '',
            "mydata": initialMessage.data['mydata']?.toString() ?? '',
          },
        );

        WidgetsBinding.instance.addPostFrameCallback((_) {
          _handleNotificationData(initialMessage.data);
        });
      }

      if (_pendingUrl != null) {
        final url = _pendingUrl!;
        _pendingUrl = null;

        WidgetsBinding.instance.addPostFrameCallback((_) {
          _navigateToUrl(url);
        });
      }
    } catch (e) {
      print("APP_NOTIFICATION_INITIAL_ERROR: $e");
    }
  }

  Future<void> _showLocal(RemoteMessage message) async {
    final notif = message.notification;
    final title = notif?.title ?? message.data['title'] ?? 'Notification';
    final body = notif?.body ?? message.data['body'] ?? '';
    final payloadData = Map<String, dynamic>.from(message.data);
    if (message.messageId != null && message.messageId!.isNotEmpty) {
      payloadData['__messageId'] = message.messageId;
    }
    final payload = jsonEncode(payloadData);

    final androidDetails = AndroidNotificationDetails(
      _channel.id,
      _channel.name,
      channelDescription: _channel.description,
      importance: Importance.high,
      priority: Priority.high,
      playSound: true,
      enableVibration: true,
      showWhen: true,
      when: DateTime.now().millisecondsSinceEpoch,
      autoCancel: true,
      ongoing: false,
      silent: false,
      category: AndroidNotificationCategory.message,
      visibility: NotificationVisibility.public,
      channelShowBadge: true,
      icon: 'splash_icon',
      largeIcon: const DrawableResourceAndroidBitmap('app_icon'),
      color: const Color(0xFF303394),
    );

    await _fln.show(
      message.hashCode,
      title,
      body,
      NotificationDetails(
        android: androidDetails,
        iOS: const DarwinNotificationDetails(
          presentAlert: true,
          presentBadge: true,
          presentSound: true,
          sound: 'default',
          badgeNumber: 1,
          categoryIdentifier: 'MESSAGE_CATEGORY',
          threadIdentifier: 'notification_thread',
          interruptionLevel: InterruptionLevel.active,
        ),
      ),
      payload: payload,
    );
  }

  Future<void> _handleLocalNotificationTap(
    NotificationResponse response,
  ) async {
    final payload = response.payload;

    if (payload == null || payload.isEmpty) {
      print("APP_LOCAL_NOTIFICATION_EMPTY_PAYLOAD");
      return;
    }

    try {
      final data = jsonDecode(payload) as Map<String, dynamic>;

      print("APP_LOCAL_NOTIFICATION_DATA: $data");

      await trackPushOpenFromPayload(data);

      await FirebaseAnalytics.instance.logEvent(
        name: "app_notification_open",
        parameters: {
          "source": "local_notification",
          "action": data['action']?.toString() ?? '',
          "mydata": data['mydata']?.toString() ?? '',
        },
      );

      _handleNotificationData(data);
    } catch (e) {
      print("APP_LOCAL_NOTIFICATION_PARSE_ERROR: $e");
    }
  }

  void _handleNotificationData(Map<String, dynamic> data) {
    final action = data['action']?.toString();

    print("APP_NOTIFICATION_HANDLE_ACTION: $action");
    print("APP_NOTIFICATION_HANDLE_DATA: $data");

    String? targetUrl;

    switch (action) {
      case 'navigate_to_url':
      case 'open_link':
      case 'navigate':
        targetUrl =
            (data['mydata'] ?? data['url'] ?? data['link'] ?? data['deeplink'])
                ?.toString();
        break;

      case 'open_product':
        final productId = data['product_id']?.toString();
        if (productId != null && productId.isNotEmpty) {
          targetUrl = "https://hdf.com.sa/product/$productId";
        }
        break;

      case 'open_category':
        final category = data['category']?.toString();
        if (category != null && category.isNotEmpty) {
          targetUrl = "https://hdf.com.sa/category/$category";
        }
        break;

      default:
        targetUrl =
            (data['mydata'] ?? data['url'] ?? data['link'] ?? data['deeplink'])
                ?.toString();
        break;
    }

    if (targetUrl == null || !targetUrl.startsWith("http")) {
      print("APP_NOTIFICATION_INVALID_URL: $targetUrl");
      return;
    }

    _navigateToUrl(targetUrl);
  }

  void _navigateToUrl(String url) {
    print("APP_NOTIFICATION_TRY_NAVIGATE: $url");

    final context = navigatorKey.currentContext;

    if (context == null) {
      print("APP_NOTIFICATION_CONTEXT_NULL_SAVE_PENDING");
      _pendingUrl = url;

      WidgetsBinding.instance.addPostFrameCallback((_) {
        final pending = _pendingUrl;
        if (pending != null) {
          _pendingUrl = null;
          _navigateToUrl(pending);
        }
      });

      return;
    }

    print("APP_NOTIFICATION_NAVIGATING_TO_URL: $url");

    Navigator.of(context).pushReplacement(
      MaterialPageRoute(builder: (_) => HomePage(initialUrl: url)),
    );
  }
}
