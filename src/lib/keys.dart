import 'dart:async';

import 'package:flutter/material.dart';

import 'package:app/peer.dart';

/// Turns what the phone keyboard writes into Windows keys and text.
class Typist {
  Typist(this.peer);
  final Peer peer;

  /// Held keys: ControlLeft, AltLeft, ShiftLeft, MetaLeft.
  final Set<String> mods = <String>{};

  // Invisible characters kept in the hidden field so "delete" always has something to remove.
  static final String _seed = '\u200b' * 12;
  String _last = _seed;
  String _waiting = '';
  Timer? _flush;
  bool _off = false;

  void dispose() {
    _off = true;
    _flush?.cancel();
  }

  void reset(TextEditingController c) {
    _last = _seed;
    c.value = TextEditingValue(text: _seed, selection: TextSelection.collapsed(offset: _seed.length));
  }

  void toggle(String code) {
    if (!mods.remove(code)) mods.add(code);
  }

  void clearMods() => mods.clear();

  void _key(String code, bool down) => peer.input(<String, dynamic>{'type': 'key', 'code': code, 'down': down});

  // Everything typed leaves in order, even when a paste needs a short wait.
  Future<void> _line = Future<void>.value();
  void _then(Future<void> Function() f) {
    _line = _line.then((_) async {
      if (!_off) await f();
    });
  }

  /// A fixed combination such as Ctrl+C.
  void combo(List<String> codes) {
    _flushNow();
    mods.clear();
    _then(() async {
      for (final c in codes) {
        _key(c, true);
      }
      for (final c in codes.reversed) {
        _key(c, false);
      }
    });
  }

  /// Let go of everything that could still be held on the device.
  void freeKeys() {
    mods.clear();
    _then(() async {
      for (final c in const <String>['ControlLeft', 'ControlRight', 'AltLeft', 'AltRight', 'ShiftLeft', 'ShiftRight', 'MetaLeft', 'MetaRight']) {
        _key(c, false);
      }
    });
  }

  void press(String code) {
    _flushNow();
    final held = mods.toList();
    mods.clear();
    _then(() async {
      for (final m in held) {
        _key(m, true);
      }
      _key(code, true);
      _key(code, false);
      for (final m in held.reversed) {
        _key(m, false);
      }
    });
  }

  void changed(TextEditingController c) {
    final now = c.text;
    var same = 0;
    final n = now.length < _last.length ? now.length : _last.length;
    while (same < n && now.codeUnitAt(same) == _last.codeUnitAt(same)) {
      same++;
    }
    final removed = _last.length - same;
    final added = now.substring(same).replaceAll('\u200b', '');
    _last = now;
    for (var i = 0; i < removed && i < 200; i++) {
      press('Backspace');
    }
    if (added.isNotEmpty) _write(added);
    final busy = c.value.composing.isValid && !c.value.composing.isCollapsed;
    if (!busy && (now.length < 4 || now.length > 160 || now.contains('\n'))) reset(c);
  }

  void _write(String s) {
    if (mods.isNotEmpty) {
      final code = codeOf(s.substring(0, 1));
      if (code != null) press(code);
      return;
    }
    final parts = s.split('\n');
    for (var i = 0; i < parts.length; i++) {
      if (i > 0) press('Enter');
      if (parts[i].isNotEmpty) _say(parts[i]);
    }
  }

  void _say(String t) {
    if (peer.device.typesText) {
      for (var i = 0; i < t.length; i += 200) {
        final part = t.substring(i, i + 200 > t.length ? t.length : i + 200);
        _then(() async => peer.input(<String, dynamic>{'type': 'text', 'text': part}));
      }
      return;
    }
    // Older app on the device: it only knows keys, so text is pasted once typing pauses.
    if (_waiting.isEmpty && RegExp(r'^[0-9 ]+$').hasMatch(t)) {
      for (final ch in t.split('')) {
        press(ch == ' ' ? 'Space' : 'Digit$ch');
      }
      return;
    }
    _waiting += t;
    _flush?.cancel();
    _flush = Timer(const Duration(milliseconds: 380), _flushNow);
  }

  void _flushNow() {
    _flush?.cancel();
    if (_waiting.isEmpty || _off) return;
    final t = _waiting;
    _waiting = '';
    _then(() async {
      peer.control(<String, dynamic>{'clip': t});
      await Future<void>.delayed(const Duration(milliseconds: 140));
      _key('ControlLeft', true);
      _key('KeyV', true);
      _key('KeyV', false);
      _key('ControlLeft', false);
      await Future<void>.delayed(const Duration(milliseconds: 120));
    });
  }

  static const String _rows = 'qwertyuiopasdfghjklzxcvbnm';
  static const Map<String, String> _arabic = <String, String>{
    'ض': 'KeyQ', 'ص': 'KeyW', 'ث': 'KeyE', 'ق': 'KeyR', 'ف': 'KeyT', 'غ': 'KeyY', 'ع': 'KeyU', 'ه': 'KeyI', 'خ': 'KeyO', 'ح': 'KeyP',
    'ش': 'KeyA', 'س': 'KeyS', 'ي': 'KeyD', 'ب': 'KeyF', 'ل': 'KeyG', 'ا': 'KeyH', 'ت': 'KeyJ', 'ن': 'KeyK', 'م': 'KeyL',
    'ئ': 'KeyZ', 'ء': 'KeyX', 'ؤ': 'KeyC', 'ر': 'KeyV', 'ى': 'KeyN', 'ة': 'KeyM',
  };
  static const Map<String, String> _signs = <String, String>{
    ' ': 'Space', '-': 'Minus', '=': 'Equal', '+': 'Equal', ',': 'Comma', '.': 'Period', '/': 'Slash', ';': 'Semicolon', '[': 'BracketLeft',
    ']': 'BracketRight', '\\': 'Backslash', '\n': 'Enter', "'": 'Quote', '`': 'Backquote',
  };

  /// The physical key that carries this character, for Ctrl/Alt/Win combinations.
  static String? codeOf(String ch) {
    final l = ch.toLowerCase();
    if (_rows.contains(l)) return 'Key${l.toUpperCase()}';
    if (RegExp(r'^[0-9]$').hasMatch(l)) return 'Digit$l';
    return _arabic[l] ?? _signs[l];
  }
}
