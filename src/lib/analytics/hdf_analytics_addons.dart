import 'package:flutter/foundation.dart';
import 'package:firebase_analytics/firebase_analytics.dart';

class HdfAnalyticsAddons {
  static String? _lastCartViewPath;
  static DateTime? _lastCartViewAt;
  static final RegExp _categoryUrlRegex = RegExp(
    r'^/ar/([^/]+)/c(\d+)(?:/|\?|#|$)',
    caseSensitive: false,
  );
  static final RegExp _productUrlRegex = RegExp(
    r'/p(\d+)(?:/|\?|#|$)',
    caseSensitive: false,
  );

  static Future<void> logCategoryViewIfNeeded(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;

    final match = _categoryUrlRegex.firstMatch(uri.path);
    if (match == null) return;

    final categoryName = Uri.decodeComponent(match.group(1) ?? '').trim();
    final categoryId = match.group(2) ?? '';

    if (categoryId.isEmpty) return;

    await FirebaseAnalytics.instance.logEvent(
      name: 'hdf_category_view',
      parameters: {
        'source': 'webview_category_load',
        'category_name': categoryName,
        'category_id': categoryId,
        'category_url': uri.toString(),
      },
    );
  }

  static Future<void> logProductLinkInteractionIfNeeded(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;

    final match = _productUrlRegex.firstMatch(uri.path);
    if (match == null) return;

    final productId = match.group(1) ?? '';
    if (productId.isEmpty) return;

    await FirebaseAnalytics.instance.logEvent(
      name: 'hdf_product_link_interaction',
      parameters: {
        'source': 'webview_product_navigation',
        'product_id': productId,
        'product_url': uri.toString(),
        'product_path': uri.path,
      },
    );
  }

  static Future<void> logCartViewIfNeeded(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;

    final normalizedPath = uri.path
        .replaceAll(RegExp(r'/+'), '/')
        .replaceFirst(RegExp(r'/$'), '')
        .toLowerCase();

    final isCartPage =
        normalizedPath == '/cart' || normalizedPath == '/ar/cart';
    if (!isCartPage) return;

    final now = DateTime.now();

    if (_lastCartViewPath == normalizedPath &&
        _lastCartViewAt != null &&
        now.difference(_lastCartViewAt!).inSeconds < 10) {
      return;
    }

    _lastCartViewPath = normalizedPath;
    _lastCartViewAt = now;

    debugPrint('HDF_ANALYTICS_CART_VIEW: $normalizedPath');

    await FirebaseAnalytics.instance.logEvent(
      name: 'hdf_cart_view',
      parameters: {
        'source': 'webview_cart_load',
        'page_name': 'cart',
        'page_path': normalizedPath,
        'page_url': uri.toString(),
      },
    );
  }

  static Future<void> trackWebViewUrl(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null) return;

    final lowerUrl = uri.toString().toLowerCase();
    final lowerPath = uri.path.toLowerCase();
    final queryParams = uri.queryParameters;
    String? eventName;

    if (lowerPath.contains('/checkout')) {
      eventName = 'checkout_start';
    } else if (lowerPath.contains('/success') ||
        lowerPath.contains('/thank-you')) {
      eventName = 'order_success';
    } else if (lowerUrl.contains('search') || queryParams.containsKey('q')) {
      eventName = 'search_view';
    } else if (lowerPath.contains('/product') || lowerPath.contains('/p')) {
      eventName = 'product_view';
    } else if (lowerPath.contains('/category') || lowerPath.contains('/c')) {
      eventName = 'category_view';
    }

    if (eventName == null) return;

    debugPrint('WEBVIEW_TRACKED: $eventName - ${uri.toString()}');

    await FirebaseAnalytics.instance.logEvent(
      name: eventName,
      parameters: {
        'source': 'webview_url',
        'page_url': uri.toString(),
        'page_path': uri.path,
        'search_query': queryParams['q']?.toString() ?? '',
      },
    );
  }

  /* static Future<void> logDebugTestEvent() async {
    await FirebaseAnalytics.instance.logEvent(
      name: 'hdf_debug_test',
      parameters: {
        'source': 'debug_test_event',
        'timestamp': DateTime.now().toString(),
      },
    );
  }*/
}
