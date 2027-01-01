import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'package:app/hub.dart';

enum Phase { asking, linking, live, ended }

/// One admin session with one device. Screen, input and files go over WebRTC;
/// the server only passes the connection signals.
class Peer extends ChangeNotifier {
  Peer({required this.device, required this.mode});

  final Device device;
  final String mode; // 'screen' | 'files'

  Phase phase = Phase.asking;
  String reason = '';
  bool? relayed;

  /// The link broke by itself, so coming back makes sense.
  bool lost = false;

  void Function(MediaStream stream)? onStream;
  void Function(Map<String, dynamic> data)? onHost;

  String _sid = '';
  RTCPeerConnection? _pc;
  RTCDataChannel? _dc;
  StreamSubscription<Map<String, dynamic>>? _sub;
  Timer? _timeout, _dropTimer;
  bool _open = false, _hostReady = false, _started = false, _remoteSet = false;
  final List<RTCIceCandidate> _queue = <RTCIceCandidate>[];
  final List<Map<String, dynamic>> _early = <Map<String, dynamic>>[];
  Future<void> _chain = Future<void>.value();

  bool get live => phase == Phase.live;
  bool get ended => phase == Phase.ended;

  Future<void> start() async {
    _sub = Hub.I.remote.listen(_signal);
    _timeout = Timer(const Duration(seconds: 50), () => end('الجهاز لم يستجب. تأكد أنه يعمل ومتصل بالإنترنت.'));
    final e = await Hub.I.request(<String, dynamic>{'type': 'remote-start', 'deviceId': device.id, 'mode': mode});
    if (e != null) end(e);
  }

  void _signal(Map<String, dynamic> m) {
    if (ended) return;
    final t = m['type'];
    if (t == 'remote-disconnected') {
      _end('انقطع الاتصال بالخادم', true);
      return;
    }
    if (t == 'remote-created') {
      if (_sid.isEmpty) _sid = '${m['sessionId'] ?? ''}';
      return;
    }
    if (_sid.isEmpty || m['sessionId'] != _sid) return;
    if (t == 'remote-end') {
      final r = '${m['reason'] ?? ''}';
      _end(_why(r), const <String>{'disconnected', 'reconnected', 'replaced', 'expired', 'admin-expired'}.contains(r));
    } else if (t == 'remote-ready') {
      if (_started) return;
      _started = true;
      phase = Phase.linking;
      notifyListeners();
      _run(_connect);
    } else if (t == 'remote-signal' && m['signal'] is Map) {
      final s = Map<String, dynamic>.from(m['signal'] as Map);
      if (_pc == null) {
        _early.add(s);
      } else {
        _run(() => _apply(s));
      }
    }
  }

  static String _why(String r) {
    switch (r) {
      case 'declined':
        return 'رُفض الطلب من الجهاز';
      case 'expired':
        return 'انتهت مهلة الجلسة';
      case 'disconnected':
        return 'انقطع اتصال الجهاز';
      case 'device-revoked':
        return 'أُلغي اعتماد الجهاز';
      default:
        return 'انتهت الجلسة';
    }
  }

  void _run(Future<void> Function() f) {
    _chain = _chain.then((_) async {
      if (ended) return;
      try {
        await f();
      } catch (e) {
        end('تعذر إنشاء الاتصال');
      }
    });
  }

  void _emit(Map<String, dynamic> signal) =>
      Hub.I.send(<String, dynamic>{'type': 'remote-signal', 'sessionId': _sid, 'signal': signal});

  Future<void> _connect() async {
    final pc = await createPeerConnection(<String, dynamic>{
      'iceServers': Hub.I.ice.isNotEmpty
          ? Hub.I.ice
          : <Map<String, dynamic>>[
              <String, dynamic>{'urls': 'stun:stun.l.google.com:19302'}
            ],
      'bundlePolicy': 'max-bundle',
      'sdpSemantics': 'unified-plan',
    });
    if (ended) {
      await pc.close();
      return;
    }
    _pc = pc;
    pc.onIceCandidate = (RTCIceCandidate c) {
      final text = c.candidate ?? '';
      if (ended || text.isEmpty) return;
      _emit(<String, dynamic>{
        'type': 'ice',
        'candidate': <String, dynamic>{'candidate': text, 'sdpMid': c.sdpMid, 'sdpMLineIndex': c.sdpMLineIndex},
      });
    };
    pc.onConnectionState = _onState;
    pc.onTrack = (RTCTrackEvent e) {
      if (e.streams.isNotEmpty) onStream?.call(e.streams.first);
    };
    final dc = await pc.createDataChannel('mahami-direct', RTCDataChannelInit()..ordered = true);
    _dc = dc;
    dc.onDataChannelState = (RTCDataChannelState s) {
      if (s == RTCDataChannelState.RTCDataChannelOpen) {
        _open = true;
        _check();
      } else if (s == RTCDataChannelState.RTCDataChannelClosed) {
        // A wanted stop also arrives through the server with its reason; give it a moment to win.
        Timer(const Duration(milliseconds: 900), () => _end('أُغلق الاتصال من الجهاز', true));
      }
    };
    dc.onMessage = (RTCDataChannelMessage m) {
      if (!m.isBinary) _message(m.text);
    };
    if (mode == 'screen') {
      await pc.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
        init: RTCRtpTransceiverInit(direction: TransceiverDirection.RecvOnly),
      );
    }
    final made = await pc.createOffer(<String, dynamic>{'mandatory': <String, dynamic>{}, 'optional': <dynamic>[]});
    final offer = RTCSessionDescription(_vp8First(made.sdp ?? ''), 'offer');
    await pc.setLocalDescription(offer);
    _emit(<String, dynamic>{'type': 'offer', 'sdp': offer.sdp});
    for (final s in List<Map<String, dynamic>>.of(_early)) {
      await _apply(s);
    }
    _early.clear();
  }

  /// Same picture format the desktop admin uses with these devices.
  static String _vp8First(String sdp) {
    final ids = RegExp(r'a=rtpmap:(\d+) VP8/', caseSensitive: false).allMatches(sdp).map((RegExpMatch m) => m.group(1)!).toList();
    if (ids.isEmpty) return sdp;
    return sdp.replaceAllMapped(RegExp(r'^(m=video \S+ \S+ )([0-9 ]+)', multiLine: true), (Match m) {
      final all = m.group(2)!.trim().split(' ');
      return '${m.group(1)}${<String>[...ids.where(all.contains), ...all.where((String x) => !ids.contains(x))].join(' ')}';
    });
  }

  Future<void> _apply(Map<String, dynamic> s) async {
    final pc = _pc;
    if (pc == null || ended) return;
    if (s['type'] == 'answer' && s['sdp'] is String) {
      await pc.setRemoteDescription(RTCSessionDescription(s['sdp'] as String, 'answer'));
      _remoteSet = true;
      for (final c in List<RTCIceCandidate>.of(_queue)) {
        await pc.addCandidate(c);
      }
      _queue.clear();
    } else if (s['type'] == 'ice' && s['candidate'] is Map) {
      final c = s['candidate'] as Map;
      final text = '${c['candidate'] ?? ''}';
      if (text.isEmpty) return;
      final line = c['sdpMLineIndex'];
      final cand = RTCIceCandidate(text, c['sdpMid'] as String?, line is num ? line.toInt() : null);
      if (_remoteSet) {
        await pc.addCandidate(cand);
      } else {
        _queue.add(cand);
      }
    }
  }

  void _onState(RTCPeerConnectionState s) {
    _dropTimer?.cancel();
    if (s == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
      _end('تعذر الوصول للجهاز من هذه الشبكة', live);
    } else if (s == RTCPeerConnectionState.RTCPeerConnectionStateDisconnected) {
      _dropTimer = Timer(const Duration(seconds: 8), () => _end('انقطع الاتصال بالجهاز', true));
    } else if (s == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
      _check();
    }
  }

  void _check() {
    if (ended || live || !_open || !_hostReady) return;
    _timeout?.cancel();
    phase = Phase.live;
    notifyListeners();
    unawaited(_route());
  }

  /// Tells whether the link is direct or passes through the company relay.
  Future<void> _route() async {
    for (var i = 0; i < 4 && !ended; i++) {
      try {
        final stats = await _pc!.getStats();
        final map = <String, StatsReport>{for (final r in stats) r.id: r};
        StatsReport? pair;
        for (final r in stats) {
          final id = r.type == 'transport' ? r.values['selectedCandidatePairId'] : null;
          if (id != null) pair = map['$id'];
        }
        for (final r in stats) {
          if (pair == null && r.type == 'candidate-pair' && '${r.values['nominated']}' == 'true' && '${r.values['state']}' == 'succeeded') {
            pair = r;
          }
        }
        if (pair != null) {
          final a = map['${pair.values['localCandidateId']}'], b = map['${pair.values['remoteCandidateId']}'];
          if (a != null && b != null) {
            relayed = '${a.values['candidateType']}' == 'relay' || '${b.values['candidateType']}' == 'relay';
            if (!ended) notifyListeners();
            return;
          }
        }
      } catch (_) {}
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
  }

  void _message(String text) {
    if (ended || text.length > 60000) return;
    Map<String, dynamic> m;
    try {
      final Object? d = jsonDecode(text);
      if (d is! Map<String, dynamic>) return;
      m = d;
    } catch (_) {
      return;
    }
    if (m['kind'] == 'ready') {
      _hostReady = true;
      _check();
    } else if (m['kind'] == 'response') {
      final c = _pending.remove(m['id']);
      if (c != null && !c.isCompleted) c.complete(m['result'] is Map ? Map<String, dynamic>.from(m['result'] as Map) : <String, dynamic>{});
    } else if (m['kind'] == 'hostctrl' && m['data'] is Map) {
      onHost?.call(Map<String, dynamic>.from(m['data'] as Map));
    }
  }

  bool _send(Map<String, dynamic> m) {
    final dc = _dc;
    if (!live || dc == null) return false;
    final s = jsonEncode(m);
    if (utf8.encode(s).length > 48000) return false;
    unawaited(dc.send(RTCDataChannelMessage(s)).catchError((Object _) {}));
    return true;
  }

  bool control(Map<String, dynamic> data) => _send(<String, dynamic>{'kind': 'ctrl', 'data': data});
  bool input(Map<String, dynamic> data) => _send(<String, dynamic>{'kind': 'input', 'data': data});

  // ---- file requests: the device handles one at a time, so they are queued here
  final Map<Object?, Completer<Map<String, dynamic>>> _pending = <Object?, Completer<Map<String, dynamic>>>{};
  Future<void> _turn = Future<void>.value();

  Future<Map<String, dynamic>> files(String op, [Map<String, dynamic> args = const <String, dynamic>{}]) {
    final out = Completer<Map<String, dynamic>>();
    _turn = _turn.then((_) async {
      try {
        out.complete(await _ask(op, args));
      } catch (e) {
        out.completeError(e);
      }
    });
    return out.future;
  }

  Future<Map<String, dynamic>> _ask(String op, Map<String, dynamic> args) async {
    if (!live) throw Oops(reason.isEmpty ? 'انتهت الجلسة' : reason);
    final id = newId();
    final c = Completer<Map<String, dynamic>>();
    _pending[id] = c;
    if (!_send(<String, dynamic>{'kind': 'request', 'id': id, 'op': op, 'args': args})) {
      _pending.remove(id);
      throw Oops('تعذر الإرسال');
    }
    final r = await c.future.timeout(const Duration(seconds: 120), onTimeout: () {
      _pending.remove(id);
      throw Oops('انتهت مهلة العملية');
    });
    if (r['ok'] != true) throw Oops('${r['error'] ?? 'تعذر التنفيذ'}');
    return r;
  }

  void end([String why = 'انتهت الجلسة']) => _end(why, false);

  void drop(String why) => _end(why, true);

  void _end(String why, bool broke) {
    if (ended) return;
    lost = broke;
    if (live && mode == 'screen') input(<String, dynamic>{'type': 'release'});
    phase = Phase.ended;
    reason = why;
    _timeout?.cancel();
    _dropTimer?.cancel();
    unawaited(_sub?.cancel());
    if (_sid.isNotEmpty) Hub.I.send(<String, dynamic>{'type': 'remote-end', 'sessionId': _sid});
    for (final c in _pending.values) {
      if (!c.isCompleted) c.completeError(Oops(why));
    }
    _pending.clear();
    final dc = _dc, pc = _pc;
    _dc = null;
    _pc = null;
    unawaited(() async {
      try {
        await dc?.close();
      } catch (_) {}
      try {
        await pc?.close();
        await pc?.dispose();
      } catch (_) {}
    }());
    if (!_gone) notifyListeners();
  }

  bool _gone = false;
  @override
  void dispose() {
    _gone = true;
    end();
    super.dispose();
  }
}

class Oops implements Exception {
  Oops(this.text);
  final String text;
  @override
  String toString() => text;
}
