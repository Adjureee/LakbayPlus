import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:geolocator/geolocator.dart';

import 'push_notification_service.dart';

const AndroidNotificationChannel lakbayAiNotificationChannel =
    AndroidNotificationChannel(
  'lakbay_ai_channel',
  'Lakbay AI & Updates',
  description:
      'Alerts for completed Lakbay AI plans, friend requests, and trip updates.',
  importance: Importance.high,
);

/// Top-level background FCM handler required by `firebase_messaging`.
@pragma('vm:entry-point')
Future<void> lakbayFirebaseMessagingBackgroundHandler(
  RemoteMessage message,
) async {
  try {
    await Firebase.initializeApp();
  } catch (_) {}
}

/// Connects [PushNotificationService] to Firebase Cloud Messaging and local notifications.
class FirebasePush {
  FirebasePush._();

  static Future<PushNotificationService> create() async {
    if (kIsWeb) return PushNotificationService();

    final localPlugin = FlutterLocalNotificationsPlugin();
    final openedController = StreamController<Map<String, dynamic>>.broadcast();
    StreamSubscription<RemoteMessage>? openedSub;
    Map<String, dynamic>? initialLocalTap;

    try {
      await localPlugin.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@mipmap/ic_launcher'),
          iOS: DarwinInitializationSettings(),
        ),
        onDidReceiveNotificationResponse: (resp) {
          final raw = resp.payload?.trim();
          if (raw == null || raw.isEmpty) return;
          try {
            final decoded = jsonDecode(raw);
            if (decoded is Map<String, dynamic>) {
              openedController.add(decoded);
            }
          } catch (_) {}
        },
      );
      await localPlugin
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.createNotificationChannel(lakbayAiNotificationChannel);
      final launch = await localPlugin.getNotificationAppLaunchDetails();
      final launchPayload = launch?.notificationResponse?.payload?.trim();
      if (launch?.didNotificationLaunchApp == true &&
          launchPayload != null &&
          launchPayload.isNotEmpty) {
        try {
          final decoded = jsonDecode(launchPayload);
          if (decoded is Map<String, dynamic>) {
            initialLocalTap = decoded;
          }
        } catch (_) {}
      }
    } catch (error) {
      debugPrint('Local notifications setup skipped: $error');
    }

    Future<void> showLocal({
      required int id,
      required String title,
      required String body,
      required Map<String, dynamic> data,
    }) async {
      await localPlugin.show(
        id: id,
        title: title,
        body: body,
        notificationDetails: const NotificationDetails(
          android: AndroidNotificationDetails(
            'lakbay_ai_channel',
            'Lakbay AI & Updates',
            channelDescription:
                'Alerts for completed Lakbay AI plans, friend requests, and trip updates.',
            importance: Importance.high,
            priority: Priority.high,
          ),
          iOS: DarwinNotificationDetails(
            presentAlert: true,
            presentBanner: true,
            presentSound: true,
          ),
        ),
        payload: jsonEncode(data),
      );
    }

    try {
      await Firebase.initializeApp();
      FirebaseMessaging.onBackgroundMessage(
        lakbayFirebaseMessagingBackgroundHandler,
      );
      final messaging = FirebaseMessaging.instance;
      await messaging.setForegroundNotificationPresentationOptions(
        alert: true,
        badge: true,
        sound: true,
      );
      final initialFcm = await messaging.getInitialMessage();
      openedSub = FirebaseMessaging.onMessageOpenedApp.listen((m) {
        openedController.add(_data(m));
      });
      if (initialFcm != null) {
        scheduleMicrotask(() => openedController.add(_data(initialFcm)));
      }
      if (initialLocalTap != null) {
        final payload = initialLocalTap;
        scheduleMicrotask(() => openedController.add(payload));
      }
      return PushNotificationService(
        tokenFetcher: () => _requestPermissionAndToken(messaging),
        tokenRefreshStream: messaging.onTokenRefresh,
        foregroundMessageStream:
            FirebaseMessaging.onMessage.map((m) => _foregroundData(m)),
        openedMessageStream: openedController.stream,
        localNotifier: showLocal,
        permissionChecker: () =>
            _checkPermission(localPlugin, messaging: messaging),
        permissionRequester: () =>
            _requestPermission(localPlugin, messaging: messaging),
        notificationSettingsOpener: () => _openNotificationSettings(localPlugin),
      );
    } catch (error) {
      openedSub?.cancel();
      debugPrint('Push notifications are off (Firebase not set up): $error');
      if (initialLocalTap != null) {
        final payload = initialLocalTap;
        scheduleMicrotask(() => openedController.add(payload));
      }
      return PushNotificationService(
        openedMessageStream: openedController.stream,
        localNotifier: showLocal,
        permissionChecker: () => _checkPermission(localPlugin),
        permissionRequester: () => _requestPermission(localPlugin),
        notificationSettingsOpener: () => _openNotificationSettings(localPlugin),
      );
    }
  }

  static Future<bool?> _checkPermission(
    FlutterLocalNotificationsPlugin localPlugin, {
    FirebaseMessaging? messaging,
  }) async {
    try {
      final android = localPlugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final androidEnabled = await android?.areNotificationsEnabled();
      if (androidEnabled == false) return false;
      if (messaging != null) {
        final settings = await messaging.getNotificationSettings();
        return settings.authorizationStatus == AuthorizationStatus.authorized ||
            settings.authorizationStatus == AuthorizationStatus.provisional;
      }
      return androidEnabled;
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _requestPermission(
    FlutterLocalNotificationsPlugin localPlugin, {
    FirebaseMessaging? messaging,
  }) async {
    try {
      final android = localPlugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final androidGranted = await android?.requestNotificationsPermission();
      if (messaging != null) {
        final settings = await messaging.requestPermission();
        final ok =
            settings.authorizationStatus == AuthorizationStatus.authorized ||
                settings.authorizationStatus == AuthorizationStatus.provisional;
        if (ok) return true;
      }
      return androidGranted == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> _openNotificationSettings(
    FlutterLocalNotificationsPlugin localPlugin,
  ) async {
    try {
      final android = localPlugin.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      final openedAndroid = await android?.openAppNotificationSettings();
      if (openedAndroid == true) return true;
      return await Geolocator.openAppSettings();
    } catch (_) {
      return false;
    }
  }

  /// Asks for the notification permission (Android 13+ shows a prompt) and
  /// returns this device's token, or null when the traveler said no.
  static Future<String?> _requestPermissionAndToken(
    FirebaseMessaging messaging,
  ) async {
    final settings = await messaging.requestPermission();
    if (settings.authorizationStatus == AuthorizationStatus.denied) {
      return null;
    }
    return messaging.getToken();
  }

  static Map<String, dynamic> _data(RemoteMessage message) =>
      Map<String, dynamic>.from(message.data);

  static Map<String, dynamic> _foregroundData(RemoteMessage message) {
    final map = Map<String, dynamic>.from(message.data);
    final title = message.notification?.title?.trim();
    final body = message.notification?.body?.trim();
    if (title != null && title.isNotEmpty) map['_title'] = title;
    if (body != null && body.isNotEmpty) map['_body'] = body;
    return map;
  }
}
