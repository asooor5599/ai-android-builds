import 'dart:async';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:gal/gal.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:app/hub.dart';
import 'package:app/icons.dart';
import 'package:app/keys.dart';
import 'package:app/main.dart';
import 'package:app/peer.dart';
import 'package:app/ui.dart';

const Color _bg = Color(0xFF0A141C);
const Color _panel = Color(0xFF13222D);
const Color _key = Color(0xFF1B2F3E);
const Color _ink = Color(0xFFEAF2F7);
const Color _soft = Color(0xFFA9BFCD);
const Color _hot = Color(0xFF2F86BD);
const Color _stop = Color(0xFFB93C3F);

class SessionScreen extends StatefulWidget {
  const SessionScreen({super.key, required this.device});
  final Device device;

  @override
  State<SessionScreen> createState() => _SessionScreenState();
}

class _SessionScreenState extends State<SessionScreen> with WidgetsBindingObserver {
  final RTCVideoRenderer _video = RTCVideoRenderer();
  late Peer _peer;
  late Typist _typist;
  final FocusNode _focus = FocusNode();
  final TextEditingController _text = TextEditingController();

  // pointer | touch | view
  String _mode = 'pointer';
  String _quality = Prefs.quality;
  bool _typing = false, _clip = false, _ready = false, _frame = false;

  // coming back after the link broke
  bool _returning = false, _leaving = false, _restarting = false, _blocked = false, _gone = false;
  DateTime? _away;
  String _lastClip = '';
  List<Map<String, dynamic>> _screens = <Map<String, dynamic>>[];
  String _screen = '';

  // picture geometry
  Size _box = Size.zero;
  double _zoom = 1;
  Offset _pan = Offset.zero;
  double _zoomBefore = 1;

  // mouse position inside the remote screen, 0..1
  Offset _at = const Offset(.5, .5);
  int _lastMove = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    Prefs.sessionOpen = true;
    _newPeer();
    _focus.addListener(_focusChanged);
    unawaited(WakelockPlus.enable().catchError((Object _) {}));
    unawaited(SystemChrome.setPreferredOrientations(<DeviceOrientation>[
      DeviceOrientation.portraitUp,
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]));
    unawaited(_begin());
  }

  void _newPeer() {
    final p = Peer(device: Hub.I.byId(widget.device.id) ?? widget.device, mode: 'screen');
    _peer = p;
    _typist = Typist(p);
    p.onStream = (MediaStream s) {
      if (!mounted || _peer != p) return;
      _video.srcObject = s;
      setState(() {});
    };
    p.onHost = _host;
    p.addListener(_changed);
  }

  /// Reconnect to the same device and keep the same view and settings.
  Future<void> _comeBack() async {
    if (_returning || _leaving || _gone) return;
    _resetTouch();
    setState(() {
      _returning = true;
      _blocked = false;
    });
    final until = DateTime.now().add(_restarting ? const Duration(minutes: 7) : const Duration(seconds: 100));
    await Future<void>.delayed(const Duration(milliseconds: 1200));
    while (mounted && !_leaving && DateTime.now().isBefore(until)) {
      final d = Hub.I.byId(widget.device.id);
      if (!Hub.I.online || d == null || !d.ready) {
        if (!Hub.I.online) Hub.I.refresh();
        await Future<void>.delayed(const Duration(seconds: 2));
        continue;
      }
      final old = _peer, oldTypist = _typist;
      old.removeListener(_changed);
      _ready = false;
      _frame = false;
      _newPeer();
      oldTypist.dispose();
      old.dispose();
      if (mounted) setState(() {});
      final p = _peer;
      await p.start();
      final limit = DateTime.now().add(const Duration(seconds: 25));
      while (mounted && !_leaving && !p.live && !p.ended && DateTime.now().isBefore(limit)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (!mounted || _leaving) return;
      if (p.live) {
        setState(() {
          _returning = false;
          _restarting = false;
        });
        if (_clip) _peer.control(<String, dynamic>{'clipSync': true});
        return;
      }
      p.end();
      await Future<void>.delayed(const Duration(seconds: 3));
    }
    if (mounted && !_leaving) setState(() => _returning = _restarting = false);
  }

  Future<void> _begin() async {
    await _video.initialize();
    _video.onResize = () {
      if (mounted) setState(() => _clampPan());
    };
    _video.onFirstFrameRendered = () {
      if (mounted) setState(() => _frame = true);
    };
    if (mounted) await _peer.start();
  }

  @override
  void dispose() {
    _gone = _leaving = true;
    WidgetsBinding.instance.removeObserver(this);
    Prefs.sessionOpen = false;
    _peer.removeListener(_changed);
    _peer.dispose();
    _typist.dispose();
    _focus.dispose();
    _text.dispose();
    _hold?.cancel();
    unawaited(() async {
      try {
        _video.srcObject = null;
        await _video.dispose();
      } catch (_) {}
    }());
    unawaited(WakelockPlus.disable().catchError((Object _) {}));
    unawaited(SystemChrome.setPreferredOrientations(<DeviceOrientation>[DeviceOrientation.portraitUp]));
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.paused || s == AppLifecycleState.inactive) {
      _resetTouch();
      if (s == AppLifecycleState.paused) _away = DateTime.now();
    } else if (s == AppLifecycleState.resumed) {
      final a = _away;
      _away = null;
      // iOS freezes the picture when the app is left for a while: start a fresh link instead of a dead one.
      if (a != null && DateTime.now().difference(a).inSeconds > 20 && !_peer.ended) {
        _peer.drop('طلعت من التطبيق');
      } else if (_clip) {
        unawaited(_pushClip());
      }
    }
  }

  void _changed() {
    if (!mounted) return;
    if (_peer.live && !_ready) {
      _ready = true;
      unawaited(HapticFeedback.mediumImpact());
      Timer(const Duration(milliseconds: 500), () {
        _peer.control(<String, dynamic>{'getDisplays': true});
        if (_quality != 'high') _peer.control(<String, dynamic>{'quality': _quality});
      });
    }
    if (_peer.ended) _focus.unfocus();
    setState(() {});
    if (_peer.ended && (_peer.lost || _restarting) && !_returning && !_leaving) unawaited(_comeBack());
  }

  void _host(Map<String, dynamic> d) {
    if (!mounted) return;
    if (d['displays'] is List) {
      setState(() {
        _screens = <Map<String, dynamic>>[
          for (final x in d['displays'] as List)
            if (x is Map) Map<String, dynamic>.from(x),
        ];
        _screen = '${d['current'] ?? ''}';
      });
    } else if (d['control'] is Map) {
      final c = d['control'] as Map;
      setState(() => _blocked = c['blocked'] == true);
      if (c['recovered'] == true && c['blocked'] != true) toast(context, 'رجع التحكم');
    } else if (d['clip'] is String && _clip) {
      _lastClip = d['clip'] as String;
      unawaited(Clipboard.setData(ClipboardData(text: _lastClip)));
    }
  }

  // ---------------------------------------------------------------- geometry

  Size get _fit {
    final w = _video.videoWidth, h = _video.videoHeight;
    final ratio = w > 0 && h > 0 ? w / h : 16 / 9;
    if (_box.width <= 0 || _box.height <= 0) return Size.zero;
    return _box.width / _box.height > ratio ? Size(_box.height * ratio, _box.height) : Size(_box.width, _box.width / ratio);
  }

  double get _ratio {
    final w = _video.videoWidth, h = _video.videoHeight;
    return w > 0 && h > 0 ? w / h : 16 / 9;
  }

  Rect get _rect {
    final f = _fit * _zoom;
    final c = Offset(_box.width / 2, _box.height / 2) + _pan;
    return Rect.fromCenter(center: c, width: f.width, height: f.height);
  }

  void _clampPan() {
    final f = _fit * _zoom;
    final x = max(0.0, (f.width - _box.width) / 2), y = max(0.0, (f.height - _box.height) / 2);
    _pan = Offset(_pan.dx.clamp(-x, x), _pan.dy.clamp(-y, y));
  }

  Offset? _norm(Offset local) {
    final r = _rect;
    if (r.width <= 0 || !r.contains(local)) return null;
    return Offset(((local.dx - r.left) / r.width).clamp(0.0, 1.0), ((local.dy - r.top) / r.height).clamp(0.0, 1.0));
  }

  void _setZoom(double z, Offset focal) {
    final next = z.clamp(1.0, 6.0);
    final c = Offset(_box.width / 2, _box.height / 2);
    final k = next / _zoom;
    _pan = (focal - c) - ((focal - c) - _pan) * k;
    _zoom = next;
    _clampPan();
  }

  /// Keep the mouse visible while the picture is enlarged.
  void _follow() {
    if (_zoom <= 1.01) return;
    final r = _rect;
    final p = Offset(r.left + _at.dx * r.width, r.top + _at.dy * r.height);
    final mx = _box.width * .22, my = _box.height * .22;
    var dx = 0.0, dy = 0.0;
    if (p.dx < mx) dx = mx - p.dx;
    if (p.dx > _box.width - mx) dx = _box.width - mx - p.dx;
    if (p.dy < my) dy = my - p.dy;
    if (p.dy > _box.height - my) dy = _box.height - my - p.dy;
    if (dx != 0 || dy != 0) {
      setState(() {
        _pan += Offset(dx, dy);
        _clampPan();
      });
    }
  }

  // ---------------------------------------------------------------- mouse

  bool get _can => _peer.live && _mode != 'view';

  void _move({bool force = false}) {
    if (!_can) return;
    final n = DateTime.now().millisecondsSinceEpoch;
    if (!force && n - _lastMove < 22) return;
    _lastMove = n;
    _peer.input(<String, dynamic>{'type': 'move', 'x': _at.dx, 'y': _at.dy});
  }

  void _button(int b, bool down) {
    if (!_can) return;
    _peer.input(<String, dynamic>{'type': 'button', 'x': _at.dx, 'y': _at.dy, 'button': b, 'down': down});
  }

  void _click(int b) {
    _button(b, true);
    _button(b, false);
    if (b == 2) unawaited(HapticFeedback.mediumImpact());
  }

  void _wheel(double delta) {
    if (!_can) return;
    _peer.input(<String, dynamic>{'type': 'wheel', 'x': _at.dx, 'y': _at.dy, 'delta': delta.round()});
  }

  /// Forget every finger and let go of every button. Called whenever a sheet covers the picture.
  void _resetTouch() {
    _hold?.cancel();
    _fingers.clear();
    _most = 0;
    _moved = _held = false;
    _pair = '';
    _release();
  }

  void _recover() {
    _resetTouch();
    if (_mode == 'view') _mode = 'pointer';
    _typist.freeKeys();
    _peer.control(<String, dynamic>{'recover': true});
    unawaited(HapticFeedback.mediumImpact());
    setState(() => _blocked = false);
    if (!widget.device.typesText) toast(context, 'تم تحرير الأزرار');
  }

  void _release() {
    _dragging = false;
    if (_peer.live) _peer.input(<String, dynamic>{'type': 'release'});
  }

  // ---------------------------------------------------------------- touches

  final Map<int, Offset> _fingers = <int, Offset>{};
  Offset _start = Offset.zero;
  int _startAt = 0, _most = 0;
  bool _moved = false, _dragging = false, _held = false;
  Timer? _hold;
  double _span = 0, _spanStart = 0, _scroll = 0;
  Offset _mid = Offset.zero;
  String _pair = ''; // zoom | scroll

  int _touchAt = 0;

  void _down(PointerDownEvent e, bool pad) {
    final t = DateTime.now().millisecondsSinceEpoch;
    if (_fingers.isNotEmpty && t - _touchAt > 4000) _resetTouch();
    _touchAt = t;
    _fingers[e.pointer] = e.localPosition;
    _most = max(_most, _fingers.length);
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_fingers.length == 1) {
      _start = e.localPosition;
      _startAt = now;
      _most = 1;
      _moved = false;
      _held = false;
      _hold?.cancel();
      if (!pad && _mode == 'touch') {
        _hold = Timer(const Duration(milliseconds: 520), () {
          final n = _norm(_start);
          if (_moved || _fingers.length != 1 || n == null) return;
          _held = true;
          _at = n;
          _click(2);
        });
      } else if (_mode == 'pointer') {
        _hold = Timer(const Duration(milliseconds: 520), () {
          if (_moved || _fingers.length != 1) return;
          _held = true;
          _dragging = true;
          _button(0, true);
          unawaited(HapticFeedback.mediumImpact());
        });
      }
    } else if (_fingers.length == 2) {
      _hold?.cancel();
      if (_dragging) {
        _dragging = false;
        _button(0, false);
      }
      final v = _fingers.values.toList();
      _spanStart = _span = (v[0] - v[1]).distance;
      _mid = (v[0] + v[1]) / 2;
      _pair = '';
      _scroll = 0;
    }
  }

  void _motion(PointerMoveEvent e, bool pad) {
    final old = _fingers[e.pointer];
    if (old == null) return;
    _touchAt = DateTime.now().millisecondsSinceEpoch;
    _fingers[e.pointer] = e.localPosition;
    if (_fingers.length == 1 && _most == 1) {
      if (!_moved && (e.localPosition - _start).distance < 7) return;
      final first = !_moved;
      _moved = true;
      if (!_held) _hold?.cancel();
      final d = first ? Offset.zero : e.localPosition - old;
      if (_mode == 'view') {
        if (!pad) {
          setState(() {
            _pan += d;
            _clampPan();
          });
        }
      } else if (_mode == 'touch' && !pad) {
        if (_held) return;
        final n = _norm(e.localPosition);
        if (!_dragging) {
          final s = _norm(_start);
          if (s == null) return;
          _at = s;
          _dragging = true;
          _button(0, true);
        }
        if (n != null) {
          _at = n;
          _move();
        }
      } else {
        final f = _fit;
        if (f.width <= 0) return;
        final speed = 1.35 + min(1.6, d.distance / 14);
        _at = Offset(
          (_at.dx + d.dx * speed / (f.width * _zoom)).clamp(0.0, 1.0),
          (_at.dy + d.dy * speed / (f.height * _zoom)).clamp(0.0, 1.0),
        );
        _move();
        _follow();
      }
    } else if (_fingers.length == 2) {
      final v = _fingers.values.toList();
      final span = (v[0] - v[1]).distance, mid = (v[0] + v[1]) / 2;
      final dm = mid - _mid;
      if (_pair.isEmpty) {
        if ((span - _spanStart).abs() > 22) {
          _pair = 'zoom';
        } else if (dm.distance > 9) {
          _pair = 'scroll';
        } else {
          return;
        }
        _moved = true;
        _span = span;
        _mid = mid;
        return;
      }
      if (_pair == 'zoom') {
        setState(() {
          final focal = pad ? Offset(_rect.left + _at.dx * _rect.width, _rect.top + _at.dy * _rect.height) : mid;
          if (_span > 0) _setZoom(_zoom * span / _span, focal);
          if (!pad) _pan += dm;
          _clampPan();
        });
      } else if (!pad && (_zoom > 1.01 || _mode == 'view')) {
        setState(() {
          _pan += dm;
          _clampPan();
        });
      } else {
        _scroll += dm.dy;
        if (_scroll.abs() >= 9) {
          final steps = (_scroll / 9).truncate();
          _scroll -= steps * 9;
          _wheel(steps * 40.0);
        }
      }
      _span = span;
      _mid = mid;
    }
  }

  void _up(PointerEvent e, bool pad, {bool cancel = false}) {
    if (_fingers.remove(e.pointer) == null) return;
    if (_fingers.isNotEmpty) return;
    _hold?.cancel();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (_dragging) {
      _dragging = false;
      _move(force: true);
      _button(0, false);
      return;
    }
    if (cancel || _held) return;
    if (_moved) {
      if (_most == 1) _move(force: true);
      return;
    }
    if (now - _startAt > 420) return;
    if (_most == 2) {
      if (_mode == 'pointer') _click(2);
      return;
    }
    if (_most != 1) return;
    if (_mode == 'touch' && !pad) {
      final n = _norm(_start);
      if (n == null) return;
      _at = n;
    }
    _click(0);
  }

  Widget _touch({required bool pad, required Widget child}) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerDown: (PointerDownEvent e) => _down(e, pad),
        onPointerMove: (PointerMoveEvent e) => _motion(e, pad),
        onPointerUp: (PointerUpEvent e) => _up(e, pad),
        onPointerCancel: (PointerCancelEvent e) => _up(e, pad, cancel: true),
        child: child,
      );

  // ---------------------------------------------------------------- keyboard

  void _focusChanged() {
    if (!mounted) return;
    final on = _focus.hasFocus;
    if (on == _typing) return;
    setState(() {
      _typing = on;
      if (on) {
        _zoomBefore = _zoom;
        if (_zoom < 1.6 && MediaQuery.orientationOf(context) == Orientation.portrait) {
          _zoom = 2;
          _pan = Offset((.5 - _at.dx) * _fit.width * 2, (.5 - _at.dy) * _fit.height * 2);
          _clampPan();
        }
      } else {
        _typist.clearMods();
        _zoom = _zoomBefore;
        _clampPan();
      }
    });
  }

  void _toggleKeys() {
    if (!_peer.live) return;
    if (_mode == 'view') setState(() => _mode = 'pointer');
    if (_focus.hasFocus) {
      _focus.unfocus();
    } else {
      _typist.reset(_text);
      _focus.requestFocus();
    }
  }

  // ---------------------------------------------------------------- tools

  Future<void> _pushClip() async {
    try {
      final d = await Clipboard.getData(Clipboard.kTextPlain);
      final t = d?.text ?? '';
      if (t.isEmpty || t == _lastClip) return;
      _lastClip = t;
      if (!_peer.control(<String, dynamic>{'clip': t}) && mounted) toast(context, 'النص طويل جداً', bad: true);
    } catch (_) {}
  }

  void _setClip(bool v) {
    setState(() => _clip = v);
    _peer.control(<String, dynamic>{'clipSync': v});
    if (v) unawaited(_pushClip());
    toast(context, v ? 'مزامنة الحافظة شغّالة' : 'توقفت مزامنة الحافظة');
  }

  Future<void> _message() async {
    _resetTouch();
    final t = await askText(context, title: 'رسالة للموظف', hint: 'تظهر على شاشة الجهاز', ok: 'إرسال', lines: 3);
    if (t == null || !mounted) return;
    final ok = _peer.control(<String, dynamic>{'message': t});
    toast(context, ok ? 'أُرسلت الرسالة' : 'تعذر الإرسال', bad: !ok);
  }

  Future<void> _restart() async {
    if (!await confirm(context,
        title: 'إعادة تشغيل الجهاز؟', text: 'يُعاد تشغيل «${widget.device.title}» وتنتهي الجلسة. أي عمل غير محفوظ على الجهاز يضيع.', ok: 'إعادة التشغيل')) {
      return;
    }
    if (!mounted) return;
    _restarting = true;
    _peer.control(<String, dynamic>{'restart': true});
    toast(context, 'يُعاد التشغيل، وترجع الجلسة لحالها إذا اشتغل');
  }

  void _shortcut(String s) {
    unawaited(HapticFeedback.selectionClick());
    _resetTouch();
    final keys = _combos[s];
    if (keys != null) {
      _typist.combo(keys);
    } else {
      _peer.control(<String, dynamic>{'shortcut': s});
    }
  }

  Future<void> _shot() async {
    try {
      final tracks = _video.srcObject?.getVideoTracks() ?? <MediaStreamTrack>[];
      if (tracks.isEmpty) return;
      final ByteBuffer b = await tracks.first.captureFrame().timeout(const Duration(seconds: 8));
      if (!await Gal.hasPermission() && !await Gal.requestPermission()) {
        if (mounted) toast(context, 'اسمح للتطبيق بالحفظ في الصور', bad: true);
        return;
      }
      final n = DateTime.now();
      await Gal.putImageBytes(b.asUint8List(), name: 'HDF-${n.year}${n.month.toString().padLeft(2, '0')}${n.day.toString().padLeft(2, '0')}-${n.millisecondsSinceEpoch % 100000}');
      unawaited(HapticFeedback.mediumImpact());
      if (mounted) toast(context, 'انحفظت اللقطة في صورك');
    } catch (_) {
      if (mounted) toast(context, 'تعذر حفظ اللقطة', bad: true);
    }
  }

  static const Map<String, List<String>> _combos = <String, List<String>>{
    'copy': <String>['ControlLeft', 'KeyC'],
    'paste': <String>['ControlLeft', 'KeyV'],
    'cut': <String>['ControlLeft', 'KeyX'],
    'all': <String>['ControlLeft', 'KeyA'],
    'undo': <String>['ControlLeft', 'KeyZ'],
    'save': <String>['ControlLeft', 'KeyS'],
    'refresh': <String>['F5'],
  };

  static const Map<String, String> _shortcuts = <String, String>{
    'taskmgr': 'مدير المهام',
    'showDesktop': 'سطح المكتب',
    'explorer': 'المستكشف',
    'altTab': 'تبديل النوافذ',
    'winMenu': 'قائمة ابدأ',
    'lock': 'قفل الجهاز',
    'copy': 'نسخ',
    'paste': 'لصق',
    'cut': 'قص',
    'all': 'تحديد الكل',
    'undo': 'تراجع',
    'save': 'حفظ',
    'refresh': 'تحديث الصفحة',
    'altF4': 'إغلاق النافذة',
    'run': 'تشغيل',
  };

  void _tools({bool onlyShortcuts = false}) {
    if (!_peer.live) return;
    _focus.unfocus();
    _resetTouch();
    unawaited(showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: .35),
      builder: (BuildContext c) => StatefulBuilder(
        builder: (BuildContext c, StateSetter set) {
          final p = Pal.of(c);
          Widget label(String t) =>
              Padding(padding: const EdgeInsets.only(top: 13, bottom: 7), child: Text(t, style: ts(p.mute, 14, FontWeight.w500)));
          return Container(
            constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(c).height * .88),
            decoration: BoxDecoration(color: p.bg, borderRadius: const BorderRadius.vertical(top: Radius.circular(28))),
            child: SafeArea(
              top: false,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(20, 9, 20, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Center(child: Container(width: 38, height: 5, decoration: BoxDecoration(color: p.line, borderRadius: BorderRadius.circular(3)))),
                    const SizedBox(height: 9),
                    Text(onlyShortcuts ? 'اختصارات ويندوز' : 'أدوات الجلسة', style: ts(p.ink, 20, kBold)),
                    if (!onlyShortcuts) ...<Widget>[
                      label('طريقة التحكم'),
                      Segments(
                        items: const <String, String>{'pointer': 'مؤشر', 'touch': 'لمس مباشر', 'view': 'مشاهدة فقط'},
                        value: _mode,
                        onChanged: (String v) {
                          _setMode(v);
                          set(() {});
                        },
                      ),
                      label('جودة الصورة'),
                      Segments(
                        items: const <String, String>{'low': 'منخفضة', 'medium': 'متوسطة', 'high': 'عالية', 'ultra': 'عالية جداً'},
                        value: _quality,
                        onChanged: (String v) {
                          setState(() => _quality = v);
                          Prefs.setQuality(v);
                          _peer.control(<String, dynamic>{'quality': v});
                          set(() {});
                        },
                      ),
                      if (_screens.length > 1) ...<Widget>[
                        label('الشاشة المعروضة'),
                        Wrap(
                          spacing: 10,
                          runSpacing: 10,
                          children: <Widget>[
                            for (var i = 0; i < _screens.length; i++)
                              _monitor(p, i, () {
                                final id = '${_screens[i]['id']}';
                                setState(() {
                                  _screen = id;
                                  _zoom = 1;
                                  _pan = Offset.zero;
                                });
                                _peer.control(<String, dynamic>{'display': id});
                                set(() {});
                              }),
                          ],
                        ),
                      ],
                      label('اختصارات ويندوز'),
                    ] else
                      const SizedBox(height: 12),
                    Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: <Widget>[
                        for (final e in _shortcuts.entries)
                          Tap(
                            onTap: () {
                              _shortcut(e.key);
                              if (onlyShortcuts) Navigator.pop(c);
                            },
                            child: Container(
                              height: onlyShortcuts ? 46 : 38,
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(11)),
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: <Widget>[Text(e.value, style: ts(p.ink, 14, FontWeight.w500))],
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: <Widget>[
                        Expanded(
                          child: Btn('استعادة التحكم', icon: Lu.rotateCcw, height: 48, radius: 14, bg: p.blueSoft, fg: p.blue, onTap: () {
                            Navigator.pop(c);
                            _recover();
                          }),
                        ),
                        const SizedBox(width: 9),
                        Expanded(
                          child: Btn('لقطة شاشة', icon: Lu.camera, height: 48, radius: 14, bg: p.blueSoft, fg: p.blue, onTap: () {
                            Navigator.pop(c);
                            unawaited(_shot());
                          }),
                        ),
                      ],
                    ),
                    if (!onlyShortcuts) ...<Widget>[
                      const SizedBox(height: 11),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(color: p.card, borderRadius: BorderRadius.circular(15)),
                        child: Row(
                          children: <Widget>[
                            Icon(Lu.clipboardCopy, size: 21, color: p.blue),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: <Widget>[
                                  Text('مزامنة الحافظة', style: ts(p.ink, 15, kBold)),
                                  Text('انسخ من جوالك والصق في الجهاز', style: ts(p.mute, 13)),
                                ],
                              ),
                            ),
                            Switch.adaptive(
                              value: _clip,
                              activeTrackColor: const Color(0xFF18835C),
                              onChanged: (bool v) {
                                _setClip(v);
                                set(() {});
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 11),
                      Btn('إعادة تشغيل الجهاز', icon: Lu.power, height: 48, radius: 14, bg: p.red.withValues(alpha: .13), fg: p.red, onTap: () {
                        Navigator.pop(c);
                        unawaited(_restart());
                      }),
                    ],
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ).whenComplete(_resetTouch));
  }

  Widget _monitor(Pal p, int i, VoidCallback onTap) {
    final s = _screens[i];
    final on = '${s['id']}' == _screen;
    return Tap(
      onTap: onTap,
      child: Container(
        width: 162,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: p.card,
          borderRadius: BorderRadius.circular(15),
          border: Border.all(color: on ? p.blue : Colors.transparent, width: 2),
        ),
        child: Row(
          children: <Widget>[
            Container(width: 42, height: 28, decoration: BoxDecoration(color: on ? p.blue : p.line, borderRadius: BorderRadius.circular(5))),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[
                  Text(s['primary'] == true ? 'الرئيسية' : 'شاشة ${i + 1}', style: ts(p.ink, 14.5, kBold)),
                  Text('${s['width']}×${s['height']}', textDirection: TextDirection.ltr, style: ts(p.mute, 12.5)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _setMode(String v) {
    if (v == 'view') _release();
    setState(() => _mode = v);
  }

  Future<void> _leave() async {
    _leaving = true;
    _peer.end();
    if (mounted) await Navigator.of(context).maybePop();
  }

  void _wide(bool on) {
    unawaited(SystemChrome.setPreferredOrientations(on
        ? <DeviceOrientation>[DeviceOrientation.landscapeRight, DeviceOrientation.landscapeLeft]
        : <DeviceOrientation>[DeviceOrientation.portraitUp]));
  }

  // ---------------------------------------------------------------- view

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.orientationOf(context) == Orientation.landscape;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: PopScope(
        onPopInvokedWithResult: (bool did, Object? _) {
          if (did) {
            _leaving = true;
            _peer.end();
          }
        },
        child: Scaffold(
          backgroundColor: _bg,
          body: Stack(
            children: <Widget>[
              // the hidden field that receives the phone keyboard
              Positioned(
                left: 0,
                bottom: 0,
                width: 2,
                height: 2,
                child: Opacity(
                  opacity: 0,
                  child: TextField(
                    controller: _text,
                    focusNode: _focus,
                    autocorrect: false,
                    enableSuggestions: false,
                    smartDashesType: SmartDashesType.disabled,
                    smartQuotesType: SmartQuotesType.disabled,
                    textCapitalization: TextCapitalization.none,
                    keyboardType: TextInputType.multiline,
                    textInputAction: TextInputAction.newline,
                    enableInteractiveSelection: false,
                    showCursor: false,
                    minLines: 1,
                    maxLines: 2,
                    onChanged: (String _) => _typist.changed(_text),
                  ),
                ),
              ),
              Positioned.fill(child: _peer.ended && !_returning ? _over() : (wide ? _landscape() : _portrait())),
            ],
          ),
        ),
      ),
    );
  }

  Widget _picture() => LayoutBuilder(
        builder: (BuildContext context, BoxConstraints b) {
          final size = Size(b.maxWidth, b.maxHeight);
          if (size != _box) {
            _box = size;
            _clampPan();
          }
          final r = _rect;
          return ClipRect(
            child: _touch(
              pad: false,
              child: Stack(
                children: <Widget>[
                  Positioned.fill(child: Container(color: Colors.black)),
                  if (_video.srcObject != null)
                    Positioned.fromRect(
                      rect: r,
                      child: RTCVideoView(
                        _video,
                        objectFit: RTCVideoViewObjectFit.RTCVideoViewObjectFitContain,
                        filterQuality: FilterQuality.medium,
                      ),
                    ),
                  if (!_peer.live || !_frame) Positioned.fill(child: _waiting()),
                  if (_blocked && _peer.live)
                    Positioned(
                      left: 10,
                      right: 10,
                      bottom: 10,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(8, 8, 13, 8),
                        decoration: BoxDecoration(color: const Color(0xF20E1D28), borderRadius: BorderRadius.circular(14)),
                        child: Row(
                          children: <Widget>[
                            Expanded(child: Text('نافذة بصلاحيات مدير توقف التحكم', style: ts(_ink, 13.5, FontWeight.w500))),
                            SizedBox(width: 92, child: Btn('استعادة', height: 38, size: 13.5, bg: _hot, fg: Colors.white, onTap: _recover)),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      );

  Widget _waiting() {
    final t = _returning
        ? (_restarting ? 'بانتظار رجوع الجهاز بعد إعادة التشغيل…' : 'انقطع الاتصال، جاري الرجوع…')
        : switch (_peer.phase) {
      Phase.asking => 'جاري الاتصال بالجهاز…',
      Phase.linking => 'جاري فتح الشاشة…',
      _ => 'بانتظار أول صورة…',
    };
    return ColoredBox(
      color: const Color(0xFF0E1D28),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            const SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.6, color: Color(0xFF5BB4E6))),
            const SizedBox(height: 12),
            Text(t, textAlign: TextAlign.center, style: ts(const Color(0xFFC3D4DF), 15, FontWeight.w500)),
          ],
        ),
      ),
    );
  }

  Widget _route() {
    const green = Color(0xFF5BCF9F);
    final live = _peer.live;
    final relayed = _peer.relayed == true;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Icon(relayed ? Lu.server : Lu.zap, size: 13, color: live ? green : _soft),
        const SizedBox(width: 4),
        Text(!live ? 'جاري الاتصال' : (relayed ? 'عبر خادم الشركة' : 'اتصال مباشر'), style: ts(live ? green : _soft, 13)),
      ],
    );
  }

  Widget _portrait() {
    final safe = MediaQuery.paddingOf(context);
    final w = MediaQuery.sizeOf(context).width;
    final h = _typing ? max(w / _ratio, 236.0) : min(w / _ratio, MediaQuery.sizeOf(context).height * .42);
    return Padding(
      padding: EdgeInsets.only(top: safe.top),
      child: Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 12),
            child: Row(
              children: <Widget>[
                RoundBtn(Lu.logOut, label: 'إنهاء الجلسة', bg: _stop, fg: Colors.white, onTap: () => unawaited(_leave())),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    children: <Widget>[
                      Text(widget.device.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(_ink, 16.5, kBold)),
                      _route(),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                RoundBtn(Lu.maximize, label: 'ملء الشاشة بالعرض', bg: _key, fg: _ink, onTap: () => _wide(true)),
              ],
            ),
          ),
          if (_typing) Expanded(child: _picture()) else SizedBox(height: h, width: w, child: _picture()),
          if (_typing)
            _keyRows()
          else ...<Widget>[
            Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 11), child: _modes()),
            Expanded(child: _pad()),
            _bar(),
            SizedBox(height: max(safe.bottom, 10)),
          ],
        ],
      ),
    );
  }

  Widget _modes() {
    const items = <(String, IconData, String)>[
      ('pointer', Lu.mousePointer2, 'مؤشر'),
      ('touch', Lu.hand, 'لمس مباشر'),
      ('view', Lu.eye, 'مشاهدة فقط'),
    ];
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: const Color(0xFF14242F), borderRadius: BorderRadius.circular(13)),
      child: Row(
        children: <Widget>[
          for (final (String id, IconData icon, String text) in items)
            Expanded(
              child: Tap(
                onTap: () {
                  unawaited(HapticFeedback.selectionClick());
                  _setMode(id);
                },
                child: Container(
                  height: 37,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: _mode == id ? _hot : Colors.transparent, borderRadius: BorderRadius.circular(10)),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Row(
                      children: <Widget>[
                        Icon(icon, size: 16, color: _mode == id ? Colors.white : const Color(0xFF9DB3C2)),
                        const SizedBox(width: 6),
                        Text(text, style: ts(_mode == id ? Colors.white : const Color(0xFF9DB3C2), 13.5, _mode == id ? kBold : FontWeight.w500)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _pad() {
    final (IconData icon, String a, String b) = switch (_mode) {
      'touch' => (Lu.hand, 'المس الشاشة فوق مباشرة', 'لمسة للنقر، ولمسة مطولة للزر الأيمن'),
      'view' => (Lu.eye, 'مشاهدة بدون تحكم', 'قرّب بإصبعين لتكبير الشاشة'),
      _ => (Lu.move, 'حرّك إصبعك لتحريك المؤشر', 'إصبعان للتمرير أو التكبير، واضغط مطولاً للسحب'),
    };
    final buttons = _mode == 'pointer';
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: <Widget>[
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.vertical(top: const Radius.circular(20), bottom: Radius.circular(buttons ? 0 : 20)),
              child: _touch(
                pad: true,
                child: CustomPaint(
                  painter: const _Dots(),
                  child: Center(
                    child: Container(
                      color: _panel,
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: <Widget>[
                          Icon(icon, size: 26, color: const Color(0xFFC3D4DF)),
                          const SizedBox(height: 7),
                          Text(a, textAlign: TextAlign.center, style: ts(const Color(0xFFC3D4DF), 15.5, FontWeight.w500)),
                          Text(b, textAlign: TextAlign.center, style: ts(const Color(0xFF8EA6B7), 13)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (buttons)
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Row(
                children: <Widget>[
                  _mouseKey('يمين', 2, const BorderRadius.only(bottomRight: Radius.circular(20))),
                  const SizedBox(width: 2),
                  _mouseKey('يسار', 0, const BorderRadius.only(bottomLeft: Radius.circular(20))),
                ],
              ),
            ),
        ],
      ),
    );
  }

  int _pressed = -1;
  Widget _mouseKey(String text, int b, BorderRadius r) => Expanded(
        child: Listener(
          onPointerDown: (PointerDownEvent _) {
            unawaited(HapticFeedback.lightImpact());
            setState(() => _pressed = b);
            _button(b, true);
          },
          onPointerUp: (PointerUpEvent _) {
            setState(() => _pressed = -1);
            _button(b, false);
          },
          onPointerCancel: (PointerCancelEvent _) {
            setState(() => _pressed = -1);
            _button(b, false);
          },
          child: Container(
            height: 54,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: _pressed == b ? _hot : _key, borderRadius: r),
            child: Text(text, style: ts(const Color(0xFFDBE7EE), 15, FontWeight.w500)),
          ),
        ),
      );

  Widget _bar() {
    Widget item(IconData i, String t, VoidCallback f, {bool on = false}) => Expanded(
          child: Tap(
            onTap: _peer.live ? f : null,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: <Widget>[
                Icon(i, size: 23, color: on ? const Color(0xFF5BB4E6) : _soft),
                const SizedBox(height: 4),
                Text(t, style: ts(on ? const Color(0xFF5BB4E6) : _soft, 12.5, FontWeight.w500)),
              ],
            ),
          ),
        );
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 14, 8, 4),
      child: Row(
        children: <Widget>[
          item(Lu.keyboard, 'الكيبورد', _toggleKeys),
          item(Lu.command, 'اختصارات', () => _tools(onlyShortcuts: true)),
          item(Lu.messageSquare, 'رسالة', () => unawaited(_message())),
          item(Lu.clipboardCopy, 'الحافظة', () => _setClip(!_clip), on: _clip),
          item(Lu.slidersHorizontal, 'الأدوات', _tools),
        ],
      ),
    );
  }

  Widget _keyRows() {
    Widget k(String code, {String? text, IconData? icon, bool mod = false}) {
      final on = mod && _typist.mods.contains(code);
      return Expanded(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: Tap(
            label: text ?? code,
            onTap: () {
              unawaited(HapticFeedback.selectionClick());
              setState(() => mod ? _typist.toggle(code) : _typist.press(code));
            },
            child: Container(
              height: 39,
              alignment: Alignment.center,
              decoration: BoxDecoration(color: on ? _hot : const Color(0xFF1F3443), borderRadius: BorderRadius.circular(9)),
              child: icon != null
                  ? Icon(icon, size: 18, color: _ink)
                  : FittedBox(child: Text(text ?? code, style: ts(_ink, 13.5, on ? kBold : FontWeight.w500))),
            ),
          ),
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(5, 8, 5, 7),
      child: Column(
        children: <Widget>[
          Row(
            textDirection: TextDirection.ltr,
            children: <Widget>[
              k('Escape', text: 'Esc'),
              k('Tab'),
              k('ControlLeft', text: 'Ctrl', mod: true),
              k('AltLeft', text: 'Alt', mod: true),
              k('ShiftLeft', text: 'Shift', mod: true),
              k('MetaLeft', text: 'Win', mod: true),
              k('Delete', text: 'Del'),
            ],
          ),
          const SizedBox(height: 7),
          Row(
            textDirection: TextDirection.ltr,
            children: <Widget>[
              k('ArrowLeft', icon: Lu.arrowLeft),
              k('ArrowUp', icon: Lu.arrowUp),
              k('ArrowDown', icon: Lu.arrowDown),
              k('ArrowRight', icon: Lu.arrowRight),
              k('Home'),
              k('End'),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 3),
                  child: Tap(
                    label: 'إخفاء الكيبورد',
                    onTap: _focus.unfocus,
                    child: Container(
                      height: 39,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: const Color(0xFF1F3443), borderRadius: BorderRadius.circular(9)),
                      child: const Icon(Lu.keyboardOff, size: 18, color: Color(0xFF8EA6B7)),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _landscape() {
    final safe = MediaQuery.paddingOf(context);
    Widget b(IconData i, String label, VoidCallback f, {Color? bg, Color fg = const Color(0xFFD5E3EC)}) => Tap(
          label: label,
          onTap: f,
          child: Container(
            width: 44,
            height: 44,
            alignment: Alignment.center,
            decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(15)),
            child: Icon(i, size: 21, color: fg),
          ),
        );
    return Row(
      children: <Widget>[
        SizedBox(width: max(safe.right, 10)),
        if (!_typing)
          Center(
            child: Container(
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(color: const Color(0xFF0E1D28), borderRadius: BorderRadius.circular(20)),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    b(Lu.logOut, 'إنهاء الجلسة', () => unawaited(_leave()), bg: _stop, fg: Colors.white),
                    const SizedBox(height: 3),
                    b(Lu.keyboard, 'الكيبورد', _toggleKeys),
                    b(Lu.command, 'اختصارات', () => _tools(onlyShortcuts: true)),
                    b(Lu.messageSquare, 'رسالة', () => unawaited(_message())),
                    b(Lu.slidersHorizontal, 'الأدوات', _tools),
                    b(Lu.minimize, 'الوضع الطولي', () => _wide(false)),
                  ],
                ),
              ),
            ),
          ),
        const SizedBox(width: 6),
        Expanded(
          child: Column(
            children: <Widget>[
              Expanded(child: _picture()),
              if (_typing) _keyRows(),
            ],
          ),
        ),
        SizedBox(width: max(safe.left, 6)),
      ],
    );
  }

  Widget _over() => SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Center(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: <Widget>[
                  const IconTile(Lu.monitor, size: 74, bg: _key, fg: _soft),
                  const SizedBox(height: 16),
                  Text('انتهت الجلسة', style: ts(_ink, 22, kBold)),
                  const SizedBox(height: 4),
                  Text(_peer.reason, textAlign: TextAlign.center, style: ts(_soft, 15.5)),
                  const SizedBox(height: 26),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 340),
                    child: Column(
                      children: <Widget>[
                        Btn('اتصال من جديد', icon: Lu.refreshCw, height: 52, size: 16.5, radius: 15, bg: _hot, fg: Colors.white, onTap: () {
                          unawaited(Navigator.of(context)
                              .pushReplacement(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => SessionScreen(device: Hub.I.byId(widget.device.id) ?? widget.device))));
                        }),
                        const SizedBox(height: 10),
                        Btn('رجوع للأجهزة', height: 52, size: 16.5, radius: 15, bg: _key, fg: _ink, onTap: () => unawaited(_leave())),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
}

class _Dots extends CustomPainter {
  const _Dots();

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _panel);
    final dot = Paint()..color = const Color(0xFF2C4557).withValues(alpha: .75);
    for (var y = 10.0; y < size.height; y += 20) {
      for (var x = 10.0; x < size.width; x += 20) {
        canvas.drawCircle(Offset(x, y), 1.3, dot);
      }
    }
  }

  @override
  bool shouldRepaint(_Dots oldDelegate) => false;
}
