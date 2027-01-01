import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:app/hub.dart';

/// Notifications that arrive even while the app is closed.
/// The phone's id is given only to the company server, after signing in.
class Push extends ChangeNotifier {
  Push._();
  static final Push I = Push._();

  bool on = true, off = true, ask = true;
  Set<String> mute = <String>{};
  String state = ''; // '' | ready | waiting | denied | the server's answer
  SharedPreferences? _p;
  String _sent = '';
  bool _busy = false;
  Timer? _again;

  bool get ready => state == 'ready';
  bool get any => on || off || ask;

  String get text {
    switch (state) {
      case 'ready':
        return 'شغّالة على هذا الجوال';
      case 'denied':
        return 'مقفلة من إعدادات الآيفون';
      case 'waiting':
      case '':
        return 'جاري التجهيز…';
      default:
        return state;
    }
  }

  Future<void> load() async {
    try {
      final p = _p = await SharedPreferences.getInstance();
      on = p.getBool('push_on') ?? true;
      off = p.getBool('push_off') ?? true;
      ask = p.getBool('push_ask') ?? true;
      mute = (p.getStringList('push_mute') ?? <String>[]).toSet();
    } catch (_) {}
    Hub.I.addListener(_hub);
  }

  bool _was = false;
  void _hub() {
    final now = Hub.I.online;
    if (now && !_was) {
      _sent = '';
      unawaited(sync());
    }
    _was = now;
  }

  Map<String, dynamic> get _prefs => <String, dynamic>{'on': on, 'off': off, 'ask': ask, 'mute': mute.toList()};

  void _set(String s) {
    if (state == s) return;
    state = s;
    notifyListeners();
  }

  Future<void> sync({int attempt = 0}) async {
    if (_busy || !Hub.I.online) return;
    _busy = true;
    _again?.cancel();
    try {
      final p = _p ?? await SharedPreferences.getInstance();
      await p.reload();
      final token = p.getString('hdf_push_token') ?? '';
      final auth = p.getString('hdf_push_auth') ?? '';
      if (auth == 'denied') {
        _set('denied');
      } else if (token.isEmpty) {
        final why = p.getString('hdf_push_apnsError') ?? '';
        _set(why.isEmpty ? 'waiting' : 'لم يكتمل التسجيل عند Apple');
        if (attempt < 20) _again = Timer(Duration(seconds: 3 + attempt), () => unawaited(sync(attempt: attempt + 1)));
      } else {
        final mark = '$token|$on$off$ask|${mute.join(',')}';
        if (mark != _sent) {
          final e = await Hub.I.request(<String, dynamic>{'type': 'push-register', 'phone': Hub.I.phone, 'token': token, 'prefs': _prefs});
          if (e == null) _sent = mark;
          _set(e == null ? 'ready' : (e == 'انتهت مهلة الطلب' ? 'الخادم يحتاج تحديث' : e));
        }
      }
    } catch (_) {
    } finally {
      _busy = false;
    }
  }

  void change({bool? on, bool? off, bool? ask}) {
    this.on = on ?? this.on;
    this.off = off ?? this.off;
    this.ask = ask ?? this.ask;
    unawaited(_p?.setBool('push_on', this.on));
    unawaited(_p?.setBool('push_off', this.off));
    unawaited(_p?.setBool('push_ask', this.ask));
    notifyListeners();
    unawaited(sync());
  }

  void toggle(String id) {
    if (!mute.remove(id)) mute.add(id);
    unawaited(_p?.setStringList('push_mute', mute.toList()));
    notifyListeners();
    unawaited(sync());
  }

  Future<String?> test() => Hub.I.request(<String, dynamic>{'type': 'push-test', 'phone': Hub.I.phone});

  Future<void> forget() async {
    if (Hub.I.online) await Hub.I.request(<String, dynamic>{'type': 'push-remove', 'phone': Hub.I.phone}).timeout(const Duration(seconds: 3), onTimeout: () => null);
    _sent = '';
    state = '';
  }

  /// What the tapped notification was about: kind and device id.
  Future<(String, String)?> opened() async {
    try {
      final p = _p ?? await SharedPreferences.getInstance();
      await p.reload();
      final v = p.getString('hdf_push_open') ?? '';
      if (v.isEmpty) return null;
      await p.remove('hdf_push_open');
      final i = v.indexOf('|');
      return i < 0 ? (v, '') : (v.substring(0, i), v.substring(i + 1));
    } catch (_) {
      return null;
    }
  }
}
