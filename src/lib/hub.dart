import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

String newId() {
  final r = Random.secure();
  final b = List<int>.generate(16, (_) => r.nextInt(256));
  b[6] = (b[6] & 0x0f) | 0x40;
  b[8] = (b[8] & 0x3f) | 0x80;
  final h = b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();
  return '${h.substring(0, 8)}-${h.substring(8, 12)}-${h.substring(12, 16)}-${h.substring(16, 20)}-${h.substring(20)}';
}

class Device {
  Device(Map<String, dynamic> m)
      : id = '${m['id'] ?? ''}',
        name = '${m['name'] ?? ''}',
        employee = '${m['employee'] ?? ''}',
        host = '${m['host'] ?? ''}',
        code = '${m['code'] ?? ''}',
        version = '${m['version'] ?? ''}',
        approved = m['approved'] == true,
        blocked = m['blocked'] == true,
        online = m['online'] == true,
        lastSeen = m['lastSeen'] is num ? (m['lastSeen'] as num).toInt() : 0,
        os = _spec(m, 'os'),
        cpu = _spec(m, 'cpu'),
        ram = _spec(m, 'ram');

  final String id, name, employee, host, code, version, os, cpu, ram;
  final bool approved, blocked, online;
  final int lastSeen;

  static String _spec(Map<String, dynamic> m, String k) {
    final s = m['specs'];
    if (s is! Map) return '';
    final v = s[k];
    if (v == null || v == 0) return '';
    return '$v';
  }

  String get title => employee.isNotEmpty ? employee : name;
  String get subtitle => host.isNotEmpty ? host : name;
  bool get pending => !approved && !blocked;
  bool get ready => online && approved && !blocked;
  bool get isServer => '$title $name $os'.contains(RegExp('سيرفر|server', caseSensitive: false));

  String get shortVersion {
    final i = version.indexOf('beta');
    return i >= 0 ? version.substring(i) : version;
  }

  /// beta.28 and later can type any text directly.
  bool get typesText {
    final m = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:-beta\.(\d+))?').firstMatch(version);
    if (m == null) return false;
    final a = int.parse(m.group(1)!), b = int.parse(m.group(2)!), c = int.parse(m.group(3)!);
    if (a > 0 || b > 1 || (b == 1 && c > 0)) return true;
    final beta = m.group(4);
    return b == 1 && (beta == null || int.parse(beta) >= 28);
  }

  String get seenText {
    if (lastSeen <= 0) return subtitle;
    final d = DateTime.now().difference(DateTime.fromMillisecondsSinceEpoch(lastSeen));
    if (d.inMinutes < 2) return 'آخر اتصال قبل لحظات';
    if (d.inMinutes < 60) return 'آخر اتصال قبل ${d.inMinutes} دقيقة';
    if (d.inHours < 24) return 'آخر اتصال قبل ${d.inHours} ساعة';
    if (d.inDays == 1) return 'آخر اتصال أمس';
    return 'آخر اتصال قبل ${d.inDays} يوم';
  }
}

enum Link { idle, connecting, online, offline }

class Hub extends ChangeNotifier {
  Hub._();
  static final Hub I = Hub._();

  static const FlutterSecureStorage _store = FlutterSecureStorage();
  static const Duration _wait = Duration(seconds: 20);

  Link link = Link.idle;
  List<Device> devices = <Device>[];
  List<Map<String, dynamic>> ice = <Map<String, dynamic>>[];
  String url = '', user = '', _token = '', phone = '';
  String error = '';

  final StreamController<Map<String, dynamic>> _remote = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get remote => _remote.stream;

  WebSocket? _ws;
  Timer? _hb, _retry;
  int _delay = 1;
  int _gen = 0;
  Completer<String?>? _auth;
  final Map<String, Completer<String?>> _req = <String, Completer<String?>>{};

  bool get hasToken => _token.isNotEmpty;
  bool get online => link == Link.online;

  Device? byId(String id) {
    for (final d in devices) {
      if (d.id == id) return d;
    }
    return null;
  }

  Future<void> load() async {
    try {
      url = await _store.read(key: 'url') ?? '';
      user = await _store.read(key: 'user') ?? '';
      _token = await _store.read(key: 'token') ?? '';
      phone = await _store.read(key: 'phone') ?? '';
    } catch (_) {
      _token = '';
    }
    if (phone.isEmpty) {
      phone = newId();
      await _save('phone', phone);
    }
  }

  Future<void> _save(String k, String v) async {
    try {
      if (v.isEmpty) {
        await _store.delete(key: k);
      } else {
        await _store.write(key: k, value: v);
      }
    } catch (_) {}
  }

  /// Accepts a bare host or a full address. Only encrypted addresses are allowed.
  static String? cleanUrl(String raw) {
    var s = raw.trim().replaceAll(' ', '');
    if (s.isEmpty) return null;
    s = s.replaceFirst(RegExp(r'^https://', caseSensitive: false), 'wss://');
    if (!s.contains('://')) s = 'wss://$s';
    final u = Uri.tryParse(s);
    if (u == null || u.scheme.toLowerCase() != 'wss' || u.host.isEmpty || !u.host.contains('.')) return null;
    final port = u.hasPort ? ':${u.port}' : '';
    final path = u.path.endsWith('/ws') ? u.path : '/ws';
    return 'wss://${u.host}$port$path';
  }

  /// Returns null on success, otherwise the reason.
  Future<String?> login(String address, String name, String password, String otp) async {
    final u = cleanUrl(address);
    if (u == null) return 'رابط الخادم غير صحيح';
    url = u;
    final e = await _open(<String, dynamic>{'user': name.trim(), 'password': password, 'otp': otp.trim()});
    if (e == null) {
      user = name.trim();
      await _save('url', url);
      await _save('user', user);
    }
    return e;
  }

  Future<String?> resume() async {
    if (_token.isEmpty || url.isEmpty) return 'سجّل الدخول';
    if (link == Link.online || link == Link.connecting) return null;
    return _open(<String, dynamic>{'token': _token});
  }

  Future<String?> _open(Map<String, dynamic> auth) async {
    _retry?.cancel();
    if (_ws != null) _remote.add(<String, dynamic>{'type': 'remote-disconnected'});
    _drop();
    final gen = ++_gen;
    link = Link.connecting;
    error = '';
    notifyListeners();
    final done = Completer<String?>();
    _auth = done;
    WebSocket ws;
    try {
      ws = await WebSocket.connect(url).timeout(_wait);
    } catch (_) {
      if (gen == _gen) _lost('تعذر الاتصال بالخادم');
      return 'تعذر الاتصال بالخادم';
    }
    if (gen != _gen) {
      unawaited(ws.close());
      return 'أُلغيت المحاولة';
    }
    _ws = ws;
    ws.pingInterval = const Duration(seconds: 15);
    ws.listen(
      (dynamic data) {
        if (gen == _gen && data is String) _receive(data);
      },
      onDone: () {
        if (gen == _gen) _lost(error.isEmpty ? 'انقطع الاتصال بالخادم' : error);
      },
      onError: (Object _) {
        if (gen == _gen) _lost('انقطع الاتصال بالخادم');
      },
      cancelOnError: true,
    );
    send(<String, dynamic>{'type': 'admin-login', 'requestId': 'login', 'client': phone, ...auth});
    return done.future.timeout(_wait, onTimeout: () {
      if (gen == _gen) _lost('انتهت مهلة الاتصال');
      return 'انتهت مهلة الاتصال';
    });
  }

  void _drop() {
    _hb?.cancel();
    final ws = _ws;
    _ws = null;
    if (ws != null) unawaited(ws.close().catchError((Object _) => null));
    for (final c in _req.values) {
      if (!c.isCompleted) c.complete('انقطع الاتصال بالخادم');
    }
    _req.clear();
    final a = _auth;
    _auth = null;
    if (a != null && !a.isCompleted) a.complete('انقطع الاتصال بالخادم');
  }

  void _lost(String reason) {
    final a = _auth;
    _auth = null;
    _gen++;
    _drop();
    link = Link.offline;
    error = reason;
    _remote.add(<String, dynamic>{'type': 'remote-disconnected'});
    if (a != null && !a.isCompleted) a.complete(reason);
    notifyListeners();
    if (_token.isNotEmpty && !_paused) {
      _retry?.cancel();
      _retry = Timer(Duration(seconds: _delay), () => unawaited(resume()));
      _delay = min(30, _delay * 2);
    }
  }

  bool _paused = false;
  void setPaused(bool v, {bool stale = false}) {
    _paused = v;
    if (v) {
      _retry?.cancel();
    } else if (stale && _token.isNotEmpty && link != Link.connecting) {
      // The phone froze the connection while the app was away, so open a fresh one.
      _delay = 1;
      unawaited(_open(<String, dynamic>{'token': _token}));
    } else if (_token.isNotEmpty && link != Link.online) {
      _delay = 1;
      if (link == Link.connecting) return;
      unawaited(resume());
    } else if (link == Link.online) {
      send(<String, dynamic>{'type': 'refresh'});
    }
  }

  bool send(Map<String, dynamic> m) {
    final ws = _ws;
    if (ws == null || ws.readyState != WebSocket.open) return false;
    try {
      ws.add(jsonEncode(m));
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Returns null on success, otherwise the reason.
  Future<String?> request(Map<String, dynamic> m) {
    if (!online) return Future<String?>.value('الخادم غير متصل');
    final id = newId();
    final c = Completer<String?>();
    _req[id] = c;
    if (!send(<String, dynamic>{...m, 'requestId': id})) {
      _req.remove(id);
      return Future<String?>.value('تعذر الإرسال');
    }
    return c.future.timeout(const Duration(seconds: 12), onTimeout: () {
      _req.remove(id);
      return 'انتهت مهلة الطلب';
    });
  }

  Future<String?> deviceAction(String id, String action) =>
      request(<String, dynamic>{'type': 'device-action', 'deviceId': id, 'action': action});

  void refresh() {
    if (online) {
      send(<String, dynamic>{'type': 'refresh'});
    } else if (link != Link.connecting) {
      _delay = 1;
      unawaited(resume());
    }
  }

  void _receive(String raw) {
    Map<String, dynamic> m;
    try {
      final Object? d = jsonDecode(raw);
      if (d is! Map<String, dynamic>) return;
      m = d;
    } catch (_) {
      return;
    }
    final t = m['type'];
    if (t is! String) return;
    if (t == 'result' && m['id'] == 'login') {
      if (m['ok'] != true) {
        error = '${m['error'] ?? 'تعذر الدخول'}';
        _token = '';
        unawaited(_save('token', ''));
        final a = _auth;
        _auth = null;
        if (a != null && !a.isCompleted) a.complete(error);
      }
      return;
    }
    if (t == 'welcome' && m['admin'] == true) {
      link = Link.online;
      _delay = 1;
      error = '';
      final list = m['ice'];
      ice = <Map<String, dynamic>>[
        if (list is List)
          for (final x in list)
            if (x is Map) Map<String, dynamic>.from(x),
      ];
      if (m['token'] is String) {
        _token = m['token'] as String;
        unawaited(_save('token', _token));
      }
      _hb?.cancel();
      _hb = Timer.periodic(const Duration(seconds: 15), (_) => send(<String, dynamic>{'type': 'hb'}));
      final a = _auth;
      _auth = null;
      notifyListeners();
      if (a != null && !a.isCompleted) a.complete(null);
      return;
    }
    if (t == 'dashboard') {
      final list = m['devices'];
      devices = <Device>[
        if (list is List)
          for (final x in list)
            if (x is Map) Device(Map<String, dynamic>.from(x)),
      ];
      notifyListeners();
      return;
    }
    if (t == 'admin-expired') {
      error = 'انتهت الجلسة. سجّل الدخول من جديد.';
      _token = '';
      unawaited(_save('token', ''));
      return;
    }
    if (t == 'result') {
      final c = _req.remove(m['id']);
      if (c != null && !c.isCompleted) c.complete(m['ok'] == true ? null : '${m['error'] ?? 'تعذر التنفيذ'}');
      return;
    }
    if (t.startsWith('remote-')) _remote.add(m);
  }

  Future<void> logout() async {
    if (_token.isNotEmpty) send(<String, dynamic>{'type': 'admin-logout', 'token': _token});
    _token = '';
    await _save('token', '');
    _gen++;
    _retry?.cancel();
    _drop();
    devices = <Device>[];
    link = Link.idle;
    error = '';
    notifyListeners();
  }
}
