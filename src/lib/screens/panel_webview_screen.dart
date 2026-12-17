import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

void openPanelScreen(BuildContext context, String title, String url) async {
  if (url.isEmpty) return;
  if (kIsWeb) {
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, webOnlyWindowName: '_self');
    }
  } else {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => PanelWebViewScreen(title: title, url: url),
      ),
    );
  }
}

class PanelWebViewScreen extends StatefulWidget {
  final String title;
  final String url;

  const PanelWebViewScreen({
    super.key,
    required this.title,
    required this.url,
  });

  @override
  State<PanelWebViewScreen> createState() => _PanelWebViewScreenState();
}

class _PanelWebViewScreenState extends State<PanelWebViewScreen> {
  late final WebViewController _controller;
  bool _isLoading = true;
  String _savedPassword = '';

  @override
  void initState() {
    super.initState();
    _loadPasswordAndInit();
  }

  void _loadPasswordAndInit() async {
    final prefs = await SharedPreferences.getInstance();
    _savedPassword = prefs.getString('builder_key') ?? '';

    final initialUri = Uri.parse(widget.url);

    _controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onPageStarted: (String url) {
            if (mounted) setState(() => _isLoading = true);
          },
          onPageFinished: (String url) {
            if (mounted) setState(() => _isLoading = false);
            _injectAutoLogin();
          },
          onNavigationRequest: (NavigationRequest request) {
            final reqUri = Uri.parse(request.url);
            if (reqUri.host.isNotEmpty && reqUri.host != initialUri.host) {
              launchUrl(reqUri, mode: LaunchMode.externalApplication);
              return NavigationDecision.prevent;
            }
            return NavigationDecision.navigate;
          },
        ),
      )
      ..loadRequest(initialUri);
  }

  void _injectAutoLogin() async {
    if (_savedPassword.isEmpty) return;
    final pwJson = jsonEncode(_savedPassword);
    final jsCode = '''
      (function(pw){
        var attempts = 0;
        function tryFill() {
          var i = document.querySelector('input[type=password]');
          if (i && i.offsetParent !== null && i.dataset.auto !== '1') {
            i.dataset.auto = '1';
            var set = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
            set.call(i, pw);
            i.dispatchEvent(new Event('input', {bubbles: true}));
            i.dispatchEvent(new Event('change', {bubbles: true}));
            var f = i.closest('form');
            var b = (f && f.querySelector('button,[type=submit]')) || (i.closest('section,div,.card') || document).querySelector('button');
            if (b) {
              b.click();
            } else {
              i.dispatchEvent(new KeyboardEvent('keydown', {key: 'Enter', code: 'Enter', keyCode: 13, bubbles: true}));
            }
            return;
          }
          attempts++;
          if (attempts < 6) {
            setTimeout(tryFill, 700);
          }
        }
        tryFill();
      })($pwJson);
    ''';
    try {
      await _controller.runJavaScript(jsCode);
    } catch (_) {}
  }

  Future<void> _handleBack() async {
    if (await _controller.canGoBack()) {
      await _controller.goBack();
    } else {
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        await _handleBack();
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: _handleBack,
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: () => _controller.reload(),
            ),
          ],
        ),
        body: Column(
          children: [
            if (_isLoading)
              const PreferredSize(
                preferredSize: Size.fromHeight(3),
                child: LinearProgressIndicator(minHeight: 3),
              ),
            Expanded(
              child: WebViewWidget(controller: _controller),
            ),
          ],
        ),
      ),
    );
  }
}