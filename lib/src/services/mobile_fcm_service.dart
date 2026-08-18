import 'dart:async';
import 'dart:convert';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api_client.dart';
import 'auth_session.dart';

@pragma('vm:entry-point')
Future<void> mobileFcmBackgroundHandler(RemoteMessage message) async {
  if (!_isSupportedPlatform || message.notification != null) {
    return;
  }

  await MobileFcmLocalNotifications.initialize();
  await MobileFcmLocalNotifications.showRemoteMessage(message);
}

class MobileFcmService {
  MobileFcmService({
    ApiClient apiClient = const ApiClient(),
    void Function(Map<String, dynamic> data)? onNotificationTap,
  }) : _apiClient = apiClient,
       _onNotificationTap = onNotificationTap;

  static const _lastTokenKey = 'mobile_fcm_token';
  static const _permissionAskedKey = 'mobile_fcm_permission_asked';

  final ApiClient _apiClient;
  final void Function(Map<String, dynamic> data)? _onNotificationTap;
  StreamSubscription<String>? _tokenRefreshSubscription;
  StreamSubscription<RemoteMessage>? _foregroundMessageSubscription;
  StreamSubscription<RemoteMessage>? _openedMessageSubscription;
  String? _authToken;
  bool _isActivating = false;
  bool _messageHandlersReady = false;

  Future<void> activate(AuthSessionData session) async {
    if (!_isSupportedPlatform || _isActivating) {
      return;
    }

    _isActivating = true;
    _authToken = session.token;

    try {
      await _ensureFirebaseReady(session.token);
      await MobileFcmLocalNotifications.initialize(
        onNotificationTap: _handleNotificationTap,
      );
      _listenForMessages();
      final localLaunchData =
          await MobileFcmLocalNotifications.takeLaunchData();
      if (localLaunchData != null) {
        _handleNotificationTap(localLaunchData);
      }

      final messaging = FirebaseMessaging.instance;
      final authorized = await _ensureNotificationPermission(messaging);
      if (!authorized) {
        debugPrint('[MobileFCM] Notification permission is not granted.');
        return;
      }

      await messaging.setForegroundNotificationPresentationOptions(
        alert: false,
        badge: true,
        sound: false,
      );

      final fcmToken = await messaging.getToken();
      if (fcmToken == null || fcmToken.isEmpty) {
        debugPrint('[MobileFCM] Firebase returned an empty FCM token.');
        return;
      }

      await _registerToken(session.token, fcmToken);
      _listenForTokenRefresh();
      await _handleInitialMessage();
    } catch (exception) {
      // Push setup must never block login, restore, or dashboard use.
      debugPrint('[MobileFCM] Push setup failed: $exception');
    } finally {
      _isActivating = false;
    }
  }

  Future<void> unregister(String authToken) async {
    String? savedToken;
    if (_isSupportedPlatform) {
      final prefs = await SharedPreferences.getInstance();
      savedToken = prefs.getString(_lastTokenKey);
    }

    await deactivateLocally();

    if (!_isSupportedPlatform) {
      return;
    }

    try {
      final prefs = await SharedPreferences.getInstance();

      String? token = savedToken;
      if (token == null || token.isEmpty) {
        try {
          token = await FirebaseMessaging.instance.getToken();
        } catch (_) {
          token = null;
        }
      }

      if (token != null && token.isNotEmpty) {
        await _apiClient.delete(
          '/fcm-token',
          token: authToken,
          body: {'token': token},
        );
      }

      await prefs.remove(_lastTokenKey);
    } catch (_) {
      // Logout should continue even if the push token cannot be removed.
    }
  }

  Future<void> deactivateLocally() async {
    await _tokenRefreshSubscription?.cancel();
    _tokenRefreshSubscription = null;
    await _foregroundMessageSubscription?.cancel();
    _foregroundMessageSubscription = null;
    await _openedMessageSubscription?.cancel();
    _openedMessageSubscription = null;
    _messageHandlersReady = false;
    _authToken = null;

    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_lastTokenKey);
  }

  void dispose() {
    unawaited(_tokenRefreshSubscription?.cancel());
    _tokenRefreshSubscription = null;
    unawaited(_foregroundMessageSubscription?.cancel());
    _foregroundMessageSubscription = null;
    unawaited(_openedMessageSubscription?.cancel());
    _openedMessageSubscription = null;
    _authToken = null;
  }

  Future<void> _ensureFirebaseReady(String authToken) async {
    if (Firebase.apps.any((app) => app.name == '[DEFAULT]')) {
      return;
    }

    final response = await _apiClient.post(
      '/firebase/custom-token',
      token: authToken,
    );

    if (!response.isOk) {
      throw MobileFcmException(response.message);
    }

    final options = _firebaseOptionsFromConfig(
      _asMap(response.body['firebase']),
    );
    await Firebase.initializeApp(options: options);
  }

  Future<bool> _ensureNotificationPermission(
    FirebaseMessaging messaging,
  ) async {
    final settings = await messaging.getNotificationSettings();
    if (_isAuthorized(settings.authorizationStatus)) {
      return true;
    }

    if (settings.authorizationStatus == AuthorizationStatus.denied) {
      return false;
    }

    final requested = await messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );

    final localNotificationsAllowed =
        await MobileFcmLocalNotifications.requestPermission();

    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_permissionAskedKey, true);

    return _isAuthorized(requested.authorizationStatus) ||
        localNotificationsAllowed;
  }

  Future<void> _registerToken(String authToken, String fcmToken) async {
    final response = await _apiClient.post(
      '/fcm-token',
      token: authToken,
      body: {'token': fcmToken, 'device_type': _deviceType},
    );

    if (!response.isOk) {
      throw MobileFcmException(response.message);
    }

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastTokenKey, fcmToken);
  }

  void _listenForTokenRefresh() {
    _tokenRefreshSubscription ??= FirebaseMessaging.instance.onTokenRefresh
        .listen((fcmToken) async {
          final authToken = _authToken;
          if (authToken == null || authToken.isEmpty || fcmToken.isEmpty) {
            return;
          }

          try {
            await _registerToken(authToken, fcmToken);
          } catch (_) {
            // The next app/session activation will try registration again.
          }
        });
  }

  void _listenForMessages() {
    if (_messageHandlersReady) {
      return;
    }

    _foregroundMessageSubscription = FirebaseMessaging.onMessage.listen((
      message,
    ) async {
      await MobileFcmLocalNotifications.showRemoteMessage(message);
    });

    _openedMessageSubscription = FirebaseMessaging.onMessageOpenedApp.listen(
      (message) => _handleNotificationTap(message.data),
    );

    _messageHandlersReady = true;
  }

  Future<void> _handleInitialMessage() async {
    final message = await FirebaseMessaging.instance.getInitialMessage();
    if (message == null) {
      return;
    }

    _handleNotificationTap(message.data);
  }

  void _handleNotificationTap(Map<String, dynamic> data) {
    _onNotificationTap?.call(data);
  }
}

class MobileFcmLocalNotifications {
  static const AndroidNotificationChannel _channel = AndroidNotificationChannel(
    'school_service_mobile_alerts_v2',
    'School Service Alerts',
    description: 'Live school service alerts and status updates.',
    importance: Importance.max,
  );

  static final FlutterLocalNotificationsPlugin _plugin =
      FlutterLocalNotificationsPlugin();
  static bool _isInitialized = false;
  static void Function(Map<String, dynamic> data)? _onNotificationTap;

  static Future<void> initialize({
    void Function(Map<String, dynamic> data)? onNotificationTap,
  }) async {
    if (!_isSupportedPlatform) {
      return;
    }

    _onNotificationTap = onNotificationTap ?? _onNotificationTap;
    if (_isInitialized) {
      return;
    }

    const androidSettings = AndroidInitializationSettings(
      '@mipmap/ic_launcher',
    );
    const darwinSettings = DarwinInitializationSettings(
      requestAlertPermission: false,
      requestBadgePermission: false,
      requestSoundPermission: false,
    );
    const settings = InitializationSettings(
      android: androidSettings,
      iOS: darwinSettings,
    );

    await _plugin.initialize(
      settings,
      onDidReceiveNotificationResponse: (response) {
        final data = _decodePayload(response.payload);
        if (data != null) {
          _onNotificationTap?.call(data);
        }
      },
    );

    await _plugin
        .resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin
        >()
        ?.createNotificationChannel(_channel);

    await requestPermission();

    _isInitialized = true;
  }

  static Future<bool> requestPermission() async {
    if (!_isSupportedPlatform) {
      return false;
    }

    if (defaultTargetPlatform == TargetPlatform.android) {
      return await _plugin
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >()
              ?.requestNotificationsPermission() ??
          false;
    }

    if (defaultTargetPlatform == TargetPlatform.iOS) {
      return await _plugin
              .resolvePlatformSpecificImplementation<
                IOSFlutterLocalNotificationsPlugin
              >()
              ?.requestPermissions(alert: true, badge: true, sound: true) ??
          false;
    }

    return false;
  }

  static Future<Map<String, dynamic>?> takeLaunchData() async {
    if (!_isSupportedPlatform) {
      return null;
    }

    await initialize();

    final details = await _plugin.getNotificationAppLaunchDetails();
    if (details?.didNotificationLaunchApp != true) {
      return null;
    }

    return _decodePayload(details?.notificationResponse?.payload);
  }

  static Future<void> showRemoteMessage(RemoteMessage message) async {
    if (!_isSupportedPlatform) {
      return;
    }

    await initialize();

    final title = _notificationTitle(message);
    final body = _notificationBody(message);
    if (title.isEmpty && body.isEmpty) {
      return;
    }

    final details = NotificationDetails(
      android: AndroidNotificationDetails(
        _channel.id,
        _channel.name,
        channelDescription: _channel.description,
        importance: Importance.max,
        priority: Priority.max,
        icon: '@drawable/ic_notification',
      ),
      iOS: const DarwinNotificationDetails(
        presentAlert: true,
        presentBadge: true,
        presentSound: true,
      ),
    );

    try {
      await _plugin.show(
        _notificationId(message),
        title.isEmpty ? 'School Service' : title,
        body,
        details,
        payload: jsonEncode(message.data),
      );
    } on PlatformException catch (exception) {
      debugPrint('[MobileFCM] Local notification display failed: $exception');
    }
  }

  static Map<String, dynamic>? _decodePayload(String? payload) {
    if (payload == null || payload.isEmpty) {
      return null;
    }

    try {
      final decoded = jsonDecode(payload);
      return decoded is Map<String, dynamic> ? decoded : null;
    } catch (_) {
      return null;
    }
  }
}

class MobileFcmException implements Exception {
  const MobileFcmException(this.message);

  final String message;

  @override
  String toString() => message;
}

bool get _isSupportedPlatform {
  if (kIsWeb) {
    return false;
  }

  return defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
}

String get _deviceType {
  if (defaultTargetPlatform == TargetPlatform.android) {
    return 'android';
  }

  if (defaultTargetPlatform == TargetPlatform.iOS) {
    return 'ios';
  }

  return 'mobile';
}

bool _isAuthorized(AuthorizationStatus status) {
  return status == AuthorizationStatus.authorized ||
      status == AuthorizationStatus.provisional;
}

String _notificationTitle(RemoteMessage message) {
  return _firstNotEmpty([
    message.notification?.title,
    message.data['title'],
    message.data['notification_title'],
    message.data['subject'],
  ]);
}

String _notificationBody(RemoteMessage message) {
  return _firstNotEmpty([
    message.notification?.body,
    message.data['body'],
    message.data['message'],
    message.data['notification_body'],
  ]);
}

String _firstNotEmpty(List<Object?> values) {
  for (final value in values) {
    final text = _string(value).trim();
    if (text.isNotEmpty) {
      return text;
    }
  }

  return '';
}

int _notificationId(RemoteMessage message) {
  final source = message.messageId;
  if (source != null && source.isNotEmpty) {
    return source.hashCode & 0x7fffffff;
  }

  return DateTime.now().millisecondsSinceEpoch & 0x7fffffff;
}

Map<String, dynamic> _asMap(Object? value) {
  return value is Map<String, dynamic> ? value : <String, dynamic>{};
}

FirebaseOptions _firebaseOptionsFromConfig(Map<String, dynamic> config) {
  final apiKey = _string(config['apiKey']);
  final appId = _string(config['appId']);
  final messagingSenderId = _string(config['messagingSenderId']);
  final projectId = _string(config['projectId']);

  if (apiKey.isEmpty ||
      appId.isEmpty ||
      messagingSenderId.isEmpty ||
      projectId.isEmpty) {
    throw const MobileFcmException('Firebase mobile configuration is missing.');
  }

  return FirebaseOptions(
    apiKey: apiKey,
    appId: appId,
    messagingSenderId: messagingSenderId,
    projectId: projectId,
    authDomain: _emptyToNull(config['authDomain']),
    storageBucket: _emptyToNull(config['storageBucket']),
    measurementId: _emptyToNull(config['measurementId']),
    iosBundleId: _emptyToNull(config['iosBundleId']),
    androidClientId: _emptyToNull(config['androidClientId']),
    iosClientId: _emptyToNull(config['iosClientId']),
  );
}

String _string(Object? value) {
  if (value == null) {
    return '';
  }

  return value.toString();
}

String? _emptyToNull(Object? value) {
  final text = _string(value);
  return text.isEmpty ? null : text;
}
