/// The app's public settings, compiled in with `--dart-define` (or
/// `--dart-define-from-file=.env`), so only the keys named here ever ship.
///
/// `.env` is not an asset: bundled, the whole file was downloadable from the web
/// build and readable in the APK, whatever else was in it. Values here are still
/// visible in the built app, so only public client values belong: never an AI
/// provider key or any server credential (those live in the Lakbay API).
class EnvConfig {
  EnvConfig._();

  static final Map<String, String> _testValues = {};

  /// Sets values for unit and widget tests (compile-time values still win).
  static void seedForTesting(Map<String, String> values) {
    _testValues
      ..clear()
      ..addAll(values);
  }

  static const String _mapbox = String.fromEnvironment('MAPBOX_ACCESS_TOKEN');
  static const String _cloudName = String.fromEnvironment('CLOUDINARY_CLOUD_NAME');
  static const String _uploadPreset = String.fromEnvironment('CLOUDINARY_UPLOAD_PRESET');
  static const String _apiBaseUrl = String.fromEnvironment('LAKBAY_API_BASE_URL');
  static const String _googleClientId = String.fromEnvironment('GOOGLE_OAUTH_CLIENT_ID');

  static String _value(String defined, String key) =>
      defined.isNotEmpty ? defined : (_testValues[key] ?? '');

  static String get mapboxAccessToken => _value(_mapbox, 'MAPBOX_ACCESS_TOKEN');

  // AI runs on the Lakbay backend (POST /ai/chat, /ai/chat/guest, /ai/trip-draft).

  // Cloudinary: the cloud name and unsigned preset only build delivery URLs.
  // Uploads go through the Lakbay API, which holds the Cloudinary key and secret.
  static String get cloudinaryCloudName => _value(_cloudName, 'CLOUDINARY_CLOUD_NAME');
  static String get cloudinaryUploadPreset =>
      _value(_uploadPreset, 'CLOUDINARY_UPLOAD_PRESET');

  static String get lakbayApiBaseUrl => _value(_apiBaseUrl, 'LAKBAY_API_BASE_URL');
  static String get googleOAuthClientId =>
      _value(_googleClientId, 'GOOGLE_OAUTH_CLIENT_ID');
  static bool get hasLakbayApi => lakbayApiBaseUrl.trim().isNotEmpty;
  static bool get hasGoogleOAuth => googleOAuthClientId.trim().isNotEmpty;
  static bool get hasCloudinaryConfig => cloudinaryCloudName.trim().isNotEmpty;
}
