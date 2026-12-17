import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:webview_flutter/webview_flutter.dart';

class PanelWebViewScreen extends StatefulWidget {
  final String title;
  final String initialUrl;

  const PanelWebViewScreen({
    super.key,
    required this.title,
    required this.initialUrl,
  });

  static void open(BuildContext context, String title, String url) async {
    if (url.isEmpty) return;
    if (kIsWeb) {
      final uri = Uri.parse(url);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, webOnlyWindowName: '_self');
      }
    } else {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => PanelWebViewScreen(title: title, initialUrl: url),
        ),
      );
    }
  }

  @override
  State<PanelWebViewScreen> createState() => _PanelWebViewScreenState();
}

class _PanelWebViewScreenState extends State<PanelWebViewScreen> {
  WebViewController? _controller;
  int _loadingProgress = 0;
  bool _isLoading = true;
  String _savedPassword = '';

  @override
  void initState() {
    super.initState();
    _loadPasswordAndInitWebView();
  }

  void _loadPasswordAndInitWebView() async {
    final prefs = await SharedPreferences.getInstance();
    _savedPassword = prefs.getString('builder_key') ?? '';

    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setNavigationDelegate(
        NavigationDelegate(
          onProgress: (progress) {
            if (mounted) {
              setState(() {
                _loadingProgress = progress;
                _isLoading = progress < 100;
              });
            }
          },
          onPageStarted: (url) {
            if (mounted) {
              setState(() {
                _isLoading = true;
                _loadingProgress = 0;
              });
            }
          },
          onPageFinished: (url) {
            if (mounted) {
              setState(() {
                _isLoading = false;
              });
            }
            _injectAutoLoginJS();
          },
          onNavigationRequest: (request) async {
            try {
              final initialHost = Uri.parse(widget.initialUrl).host;
              final targetHost = Uri.parse(request.url).host;
              if (targetHost.isNotEmpty && initialHost.isNotEmpty && targetHost != initialHost) {
                final uri = Uri.parse(request.url);
                if (await canLaunchUrl(uri)) {
                  await launchUrl(uri, mode: LaunchMode.externalApplication);
                }
                return NavigationDecision.prevent;
              }
            } catch (e) {
              // fallthrough
            }
            return NavigationDecision.navigate;
          },
        ),
      );

    controller.loadRequest(Uri.parse(widget.initialUrl));
    if (mounted) {
      setState(() {
        _controller = controller;
      });
    }
  }

  void _injectAutoLoginJS() async {
    if (_controller == null || _savedPassword.isEmpty) return;
    final jsEncodedPw = jsonEncode(_savedPassword);
    final script = '''
      (function(pw){
        var count = 0;
        function attempt() {
          count++;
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
          } else if (count < 6) {
            setTimeout(attempt, 700);
          }
        }
        attempt();
      })($jsEncodedPw);
    ''';
    try {
      await _controller!.runJavaScript(script);
    } catch (e) {
      // JS execution errors ignored safely
    }
  }

  Future<bool> _onWillPop() async {
    if (_controller != null && await _controller!.canGoBack()) {
      await _controller!.goBack();
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        final shouldPop = await _onWillPop();
        if (shouldPop && context.mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          leading: IconButton(
            icon: const Icon(Icons.arrow_back),
            onPressed: () async {
              final shouldPop = await _onWillPop();
              if (shouldPop && context.mounted) {
                Navigator.of(context).pop();
              }
            },
          ),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh),
              onPressed: () {
                _controller?.reload();
              },
            ),
          ],
        ),
        body: Column(
          children: [
            if (_isLoading)
              LinearProgressIndicator(
                value: _loadingProgress > 0 ? _loadingProgress / 100.0 : null,
                backgroundColor: Colors.transparent,
                color: Theme.of(context).colorScheme.secondary,
              ),
            Expanded(
              child: _controller == null
                  ? const Center(child: CircularProgressIndicator())
                  : Directionality(
                      textDirection: TextDirection.rtl,
                      child: WebViewWidget(controller: _controller!),
                    ),
            ),
          ],
        ),
      ),
    );
  }
}