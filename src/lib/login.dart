import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:app/hub.dart';
import 'package:app/icons.dart';
import 'package:app/main.dart';
import 'package:app/ui.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final TextEditingController _url = TextEditingController(text: Hub.I.url);
  final TextEditingController _user = TextEditingController(text: Hub.I.user);
  final TextEditingController _pass = TextEditingController();
  final TextEditingController _otp = TextEditingController();
  final FocusNode _otpFocus = FocusNode();
  bool _show = false, _busy = false;
  bool _editUrl = Hub.I.url.isEmpty;
  String _error = Hub.I.error;

  @override
  void initState() {
    super.initState();
    _otpFocus.addListener(_paint);
  }

  void _paint() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _url.dispose();
    _user.dispose();
    _pass.dispose();
    _otp.dispose();
    _otpFocus.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    if (_busy) return;
    if (_url.text.trim().isEmpty) {
      setState(() => _error = 'اكتب رابط الخادم');
      return;
    }
    if (_user.text.trim().isEmpty || _pass.text.isEmpty) {
      setState(() => _error = 'اكتب اسم المستخدم وكلمة المرور');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _error = '';
    });
    final e = await Hub.I.login(_url.text, _user.text, _pass.text, _otp.text);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _error = e ?? '';
      _otp.clear();
    });
    if (e != null) unawaited(HapticFeedback.heavyImpact());
  }

  Widget _field(Pal p, String label, TextEditingController c,
      {bool secret = false, TextInputType? type, String hint = '', Iterable<String>? fill}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 17),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Text(label, style: ts(p.mute, 14, FontWeight.w500)),
          const SizedBox(height: 7),
          Container(
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: 16),
            decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(14), border: Border.all(color: p.line)),
            child: Row(
              textDirection: TextDirection.ltr,
              children: <Widget>[
                Expanded(
                  child: TextField(
                    controller: c,
                    textDirection: TextDirection.ltr,
                    textAlign: TextAlign.left,
                    obscureText: secret && !_show,
                    autocorrect: false,
                    enableSuggestions: false,
                    textCapitalization: TextCapitalization.none,
                    keyboardType: type,
                    autofillHints: fill,
                    textInputAction: TextInputAction.next,
                    style: ts(p.ink, 17, FontWeight.w500),
                    decoration: InputDecoration(
                      isCollapsed: true,
                      border: InputBorder.none,
                      hintText: hint,
                      hintTextDirection: TextDirection.ltr,
                      hintStyle: ts(p.mute.withValues(alpha: .6), 16),
                    ),
                  ),
                ),
                if (secret)
                  Tap(
                    label: 'إظهار كلمة المرور',
                    onTap: () => setState(() => _show = !_show),
                    child: SizedBox(width: 40, height: 44, child: Icon(_show ? Lu.eyeOff : Lu.eye, size: 20, color: p.mute)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _code(Pal p) {
    final t = _otp.text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        Text('رمز التحقق (إذا كان مفعّلاً)', style: ts(p.mute, 14, FontWeight.w500)),
        const SizedBox(height: 7),
        Stack(
          children: <Widget>[
            Row(
              textDirection: TextDirection.ltr,
              children: <Widget>[
                for (var i = 0; i < 6; i++) ...<Widget>[
                  if (i > 0) const SizedBox(width: 9),
                  Expanded(
                    child: Container(
                      height: 54,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: p.card,
                        borderRadius: BorderRadius.circular(13),
                        border: _otpFocus.hasFocus && i == t.length.clamp(0, 5)
                            ? Border.all(color: p.blue, width: 2)
                            : Border.all(color: p.line),
                      ),
                      child: Text(i < t.length ? t[i] : '', style: ts(p.ink, 23, kBold)),
                    ),
                  ),
                ],
              ],
            ),
            Positioned.fill(
              child: Opacity(
                opacity: 0,
                child: TextField(
                  controller: _otp,
                  focusNode: _otpFocus,
                  keyboardType: TextInputType.number,
                  autofillHints: const <String>[AutofillHints.oneTimeCode],
                  maxLength: 6,
                  showCursor: false,
                  enableInteractiveSelection: false,
                  inputFormatters: <TextInputFormatter>[FilteringTextInputFormatter.digitsOnly],
                  onChanged: (String v) {
                    _paint();
                    if (v.length == 6) unawaited(_go());
                  },
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        body: ListView(
          padding: EdgeInsets.zero,
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          children: <Widget>[
            Container(
              color: const Color(0xFF16374D),
              padding: EdgeInsets.fromLTRB(20, MediaQuery.paddingOf(context).top + 28, 20, 32),
              child: Column(
                children: <Widget>[
                  const Logo(size: 88),
                  const SizedBox(height: 12),
                  Text('HDF Remote', textDirection: TextDirection.ltr, style: ts(Colors.white, 29, kBold)),
                  Text('إدارة أجهزة الشركة من جوالك', style: ts(const Color(0xFFB9D0DE), 16)),
                ],
              ),
            ),
            Padding(
              padding: EdgeInsets.fromLTRB(24, 26, 24, MediaQuery.paddingOf(context).bottom + 20),
              child: AutofillGroup(
                child: Column(
                  children: <Widget>[
                    if (_editUrl) _field(p, 'رابط الخادم', _url, type: TextInputType.url, hint: 'remote.example.com'),
                    _field(p, 'اسم المستخدم', _user, fill: const <String>[AutofillHints.username]),
                    _field(p, 'كلمة المرور', _pass, secret: true, fill: const <String>[AutofillHints.password]),
                    _code(p),
                    if (_error.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Row(
                          children: <Widget>[
                            Icon(Lu.triangleAlert, size: 19, color: p.red),
                            const SizedBox(width: 8),
                            Expanded(child: Text(_error, style: ts(p.red, 15, FontWeight.w500))),
                          ],
                        ),
                      ),
                    const SizedBox(height: 22),
                    Btn(_busy ? 'جاري الدخول…' : 'دخول', height: 54, size: 17, radius: 15, onTap: _busy ? null : () => unawaited(_go())),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: <Widget>[
                        Icon(Lu.scanFace, size: 22, color: p.mute),
                        const SizedBox(width: 9),
                        Flexible(child: Text('بعد أول دخول تفتح التطبيق ببصمة الوجه', style: ts(p.mute, 14))),
                      ],
                    ),
                    if (!_editUrl) ...<Widget>[
                      const SizedBox(height: 30),
                      Tap(
                        onTap: () => setState(() => _editUrl = true),
                        child: Container(
                          height: 48,
                          padding: const EdgeInsets.symmetric(horizontal: 15),
                          decoration: BoxDecoration(color: p.fill, borderRadius: BorderRadius.circular(14)),
                          child: Row(
                            children: <Widget>[
                              Icon(Lu.server, size: 19, color: p.mute),
                              const SizedBox(width: 10),
                              Expanded(child: Text('رابط الخادم محفوظ على جوالك', style: ts(p.mute, 14))),
                              Text('تغيير', style: ts(p.blue, 14, kBold)),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
