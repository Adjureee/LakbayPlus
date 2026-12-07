import 'package:flutter/foundation.dart';

import '../services/lakbay_api_catalog_service.dart';

/// Text for an error shown to a traveler.
///
/// The Lakbay API's own errors carry a message written for travelers, so it is
/// shown. Anything else (no connection, a timeout, a file that cannot be read)
/// would print technical text such as "ClientException: Failed host lookup",
/// so [fallback] is shown instead and the details go to the debug log.
String userFacingError(Object error, {required String fallback}) {
  if (error is LakbayApiException) {
    final message = error.message.trim();
    if (message.isNotEmpty) return message;
  }
  debugPrint('$fallback ($error)');
  return fallback;
}
