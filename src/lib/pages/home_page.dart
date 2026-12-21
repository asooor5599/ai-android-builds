import 'dart:async';
import 'dart:developer';
import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:elhdf_store_webview/analytics/hdf_analytics_addons.dart';
import '../config/app_urls.dart';

class HomePage extends StatefulWidget {
  final String? initialUrl;
  const HomePage({super.key, this.initialUrl});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  InAppWebViewController? _controller;
  late PullToRefreshController _pullToRefreshController;
  bool _isLoading = false;
  bool _hasInternet = true;

  @override
  void initState() {
    super.initState();
    _requestPermissions();
    _pullToRefreshController = PullToRefreshController(
      onRefresh: () async {
        if (_controller != null) {
          if (await _controller!.canGoBack()) {
            _controller!.reload();
          } else {
            final url = widget.initialUrl ?? AppUrls.activeStore;
            _controller!.loadUrl(urlRequest: URLRequest(url: WebUri(url)));
          }
        }
      },
    );

    _checkInternet();
  }

  Future<void> _requestPermissions() async {
    await [Permission.location, Permission.locationWhenInUse].request();
    await Permission.notification.request();
  }

  Future<void> _checkInternet() async {
    final connectivityResult = await Connectivity().checkConnectivity();
    setState(() {
      _hasInternet = connectivityResult != ConnectivityResult.none;
    });
  }
  /* bool _shouldLaunchExternally(String url) {
>>>>>>> Stashed changes
    final uri = Uri.tryParse(url);
    if (uri == null) return false;
    if (!['http', 'https'].contains(uri.scheme) && url != "about:blank") return true;
    final host = uri.host.toLowerCase();
    if (host.contains('wa.me') ||
        host.contains('whatsapp') ||
        host.contains('t.me') ||
        host.contains('telegram') ||
        host.contains('facebook') ||
        host.contains('instagram') ||
        host.contains('twitter') ||
        host.contains('x.com') ||
        host.contains('youtube') ||
        host.contains('maps.google')) {
      return true;
    }
    if (url.startsWith('intent://') ||
        url.startsWith('mailto:') ||
        url.startsWith('tel:')) {
      return true;
    }
    return false;
  }*/

  bool _shouldLaunchExternally(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null) return false;

    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();

    const externalSchemes = [
      'tel',
      'mailto',
      'whatsapp',
      'tg',
      'facebook',
      'instagram',
      'twitter',
      'fb',
      'intent',
    ];

    const externalHosts = [
      'wa.me',
      'whatsapp.com',
      'api.whatsapp.com',
      'telegram.me',
      't.me',
      'facebook.com',
      'fb.me',
      'instagram.com',
      'twitter.com',
      'x.com',
      'maps.google.com',
    ];

    if (externalSchemes.contains(scheme)) {
      return true;
    }

    return externalHosts.any(
      (pattern) => host == pattern || host.endsWith('.$pattern'),
    );
  }

  Future<void> _launchExternally(String url) async {
    try {
      final uri = Uri.parse(url);
      log("Attempting to launch URL: $url", name: "LAUNCH_EXTERNAL");

      // For mailto URLs, try different launch modes
      if (url.startsWith('mailto:')) {
        try {
          // Try external application first
          await launchUrl(uri, mode: LaunchMode.externalApplication);
          log(
            "Successfully launched mailto with externalApplication",
            name: "MAILTO_LAUNCH",
          );
          return;
        } catch (e) {
          log(
            "External application failed, trying platform default: $e",
            name: "MAILTO_LAUNCH",
          );
          try {
            // Try platform default
            await launchUrl(uri, mode: LaunchMode.platformDefault);
            log(
              "Successfully launched mailto with platformDefault",
              name: "MAILTO_LAUNCH",
            );
            return;
          } catch (e2) {
            log("Platform default failed: $e2", name: "MAILTO_LAUNCH");
          }
        }
      }

      // For other URLs, use the standard approach
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        if (url.startsWith('intent://')) {
          final https = url.replaceFirst('intent://', 'https://');
          final httpsUri = Uri.tryParse(https);
          if (httpsUri != null && await canLaunchUrl(httpsUri)) {
            await launchUrl(httpsUri, mode: LaunchMode.externalApplication);
            return;
          }
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("تعذّر فتح الرابط خارجيًا")),
          );
        }
      }
    } on Exception catch (e, s) {
      log(e.toString(), stackTrace: s);
      // TODO
    }
  }

  bool _isStoreHomeUrl(String? url) {
    if (url == null || url.isEmpty) return true;

    final uri = Uri.tryParse(url);
    if (uri == null) return false;

    final host = uri.host.toLowerCase();
    final path = uri.path.replaceAll(RegExp(r'/+$'), '');

    return (host == 'hdf.com.sa' || host == 'www.hdf.com.sa') &&
        (path.isEmpty || path == '/ar');
  }

  Future<bool> _onWillPop() async {
    if (_controller != null && await _controller!.canGoBack()) {
      await _controller!.goBack();
      return false;
    }

    final currentUrl = (await _controller?.getUrl())?.toString();
    if (currentUrl == null || !_isStoreHomeUrl(currentUrl)) {
      await _controller?.loadUrl(
        urlRequest: URLRequest(url: WebUri(AppUrls.activeStore)),
      );
      return false;
    }

    if (Navigator.of(context).canPop()) {
      return true;
    }

    return true;
  }

  @override
  Widget build(BuildContext context) {
    final startUrl = widget.initialUrl ?? AppUrls.activeStore;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;

        if (_controller != null && await _controller!.canGoBack()) {
          await _controller!.goBack();
          return;
        }

        final currentUrl = (await _controller?.getUrl())?.toString();
        if (currentUrl != null && !_isStoreHomeUrl(currentUrl)) {
          await _controller?.loadUrl(
            urlRequest: URLRequest(url: WebUri(AppUrls.activeStore)),
          );
          return;
        }

        if (context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: Stack(
            children: [
              InAppWebView(
                initialUrlRequest: URLRequest(url: WebUri(startUrl)),
                pullToRefreshController: _pullToRefreshController,
                initialOptions: InAppWebViewGroupOptions(
                  crossPlatform: InAppWebViewOptions(
                    javaScriptEnabled: true,
                    useOnDownloadStart: true,
                    disableHorizontalScroll: false,
                    disableVerticalScroll: false,
                    javaScriptCanOpenWindowsAutomatically: true,
                    mediaPlaybackRequiresUserGesture: false,
                    userAgent:
                        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1",
                    // "Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/122.0.0.0 Mobile Safari/537.36",
                  ),
                  android: AndroidInAppWebViewOptions(
                    domStorageEnabled: true,
                    databaseEnabled: true,
                    useHybridComposition: true,
                    thirdPartyCookiesEnabled: true,
                    allowFileAccess: true,
                    safeBrowsingEnabled: false,
                    mixedContentMode:
                        AndroidMixedContentMode.MIXED_CONTENT_ALWAYS_ALLOW,
                  ),
                  ios: IOSInAppWebViewOptions(
                    allowsInlineMediaPlayback: true,
                    sharedCookiesEnabled: true,
                    allowsBackForwardNavigationGestures: false,
                  ),
                ),
                onGeolocationPermissionsShowPrompt: (controller, origin) async {
                  return GeolocationPermissionShowPromptResponse(
                    origin: origin,
                    allow: true,
                    retain: true,
                  );
                },
                onWebViewCreated: (controller) async {
                  _controller = controller;
                },
                onLoadStart: (controller, url) {
                  final urlString = url.toString();
                  if (_shouldLaunchExternally(urlString)) {
                    controller.stopLoading();
                    _launchExternally(urlString);
                    return;
                  }
                  // setState(() => _isLoading = true);
                },
                onLoadStop: (controller, url) async {
                  _pullToRefreshController.endRefreshing();
                  await controller.scrollTo(x: 0, y: 0);
                  await controller.evaluateJavascript(
                    source: """
                  var meta = document.createElement('meta');
                  meta.name = 'viewport';
                  meta.content = 'width=device-width, initial-scale=1.0, maximum-scale=1.0, user-scalable=no';
                  document.getElementsByTagName('head')[0].appendChild(meta);
                  """,
                  );

                  final urlString = url?.toString() ?? '';
                  log('HDF_LOAD_STOP_URL: $urlString', name: 'HDF_ANALYTICS');
                  await HdfAnalyticsAddons.trackWebViewUrl(urlString);
                  await HdfAnalyticsAddons.logCategoryViewIfNeeded(urlString);
                  await HdfAnalyticsAddons.logCartViewIfNeeded(urlString);
                  await HdfAnalyticsAddons.logProductLinkInteractionIfNeeded(
                    urlString,
                  );

                  setState(() => _isLoading = false);
                },
                shouldOverrideUrlLoading: (controller, navigationAction) async {
                  final url = navigationAction.request.url.toString();
                  if (_shouldLaunchExternally(url)) {
                    _launchExternally(url);
                    return NavigationActionPolicy.CANCEL;
                  }

                  await HdfAnalyticsAddons.logProductLinkInteractionIfNeeded(
                    url,
                  );
                  return NavigationActionPolicy.ALLOW;
                },
                onUpdateVisitedHistory: (controller, url, isReload) async {
                  final urlString = url?.toString() ?? '';
                  log('HDF_HISTORY_URL: $urlString', name: 'HDF_ANALYTICS');
                  await HdfAnalyticsAddons.logCategoryViewIfNeeded(urlString);
                  await HdfAnalyticsAddons.logProductLinkInteractionIfNeeded(
                    urlString,
                  );
                  await HdfAnalyticsAddons.logCartViewIfNeeded(urlString);
                },
              ),

              /*This is backpressed button (ios only) */
              Positioned(
                right: 0,
                top: MediaQuery.of(context).size.height / 2 - 25,
                child: GestureDetector(
                  onTap: () async {
                    if (_controller != null && await _controller!.canGoBack()) {
                      await _controller!.goBack();
                      await Future.delayed(const Duration(milliseconds: 300));
                      _controller!.scrollTo(x: 0, y: 0);
                    } else {
                      Navigator.of(context).maybePop();
                    }
                  },
                  child: Container(
                    width: 40,
                    height: 60,
                    decoration: BoxDecoration(
                      color: Colors.black.withOpacity(0.7),
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(10),
                        bottomLeft: Radius.circular(10),
                      ),
                    ),
                    child: Icon(
                      Icons.arrow_forward_ios,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                ),
              ),
              if (_isLoading)
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      vertical: 16,
                      horizontal: 20,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black54,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Image.asset(
                          "assets/splash_icon.png",
                          width: 56,
                          height: 56,
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          "جاري التحميل",
                          style: TextStyle(color: Colors.white, fontSize: 16),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
