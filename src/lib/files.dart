import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart' as ip;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart' as sp;
import 'package:wakelock_plus/wakelock_plus.dart';

import 'package:app/home.dart';
import 'package:app/hub.dart';
import 'package:app/icons.dart';
import 'package:app/main.dart';
import 'package:app/peer.dart';
import 'package:app/ui.dart';

class Entry {
  Entry(Map<String, dynamic> m)
      : name = '${m['name'] ?? ''}',
        path = '${m['path'] ?? ''}',
        dir = m['dir'] == true,
        file = m['file'] == true,
        root = false,
        size = m['size'] is num ? (m['size'] as num).toInt() : 0,
        modified = m['modified'] is num ? (m['modified'] as num).toInt() : 0;
  Entry.drive(this.path)
      : name = 'القرص ${path.replaceAll(RegExp(r'[:\\/]'), '')}',
        dir = true,
        file = false,
        root = true,
        size = 0,
        modified = 0;

  final String name, path;
  final bool dir, file, root;
  final int size, modified;

  String get ext => name.contains('.') ? name.split('.').last.toLowerCase() : '';
}

String sizeText(int n) {
  if (n < 1024) return '$n بايت';
  if (n < 1048576) return '${(n / 1024).toStringAsFixed(n < 10240 ? 1 : 0)} كيلو';
  if (n < 1073741824) return '${(n / 1048576).toStringAsFixed(1)} ميجا';
  return '${(n / 1073741824).toStringAsFixed(2)} قيقا';
}

String dateText(int ms) {
  if (ms <= 0) return '';
  const months = <String>['يناير', 'فبراير', 'مارس', 'أبريل', 'مايو', 'يونيو', 'يوليو', 'أغسطس', 'سبتمبر', 'أكتوبر', 'نوفمبر', 'ديسمبر'];
  final d = DateTime.fromMillisecondsSinceEpoch(ms), n = DateTime.now();
  final days = DateTime(n.year, n.month, n.day).difference(DateTime(d.year, d.month, d.day)).inDays;
  if (days == 0) return 'اليوم';
  if (days == 1) return 'أمس';
  return '${d.day} ${months[d.month - 1]}${d.year == n.year ? '' : ' ${d.year}'}';
}

class Job {
  Job(this.name, this.size, this.up);
  final String name;
  final int size;
  final bool up;
  int done = 0;
  bool paused = false, stop = false;
}

class FilesScreen extends StatefulWidget {
  const FilesScreen({super.key, required this.device});
  final Device device;

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen> {
  late final Peer _peer = Peer(device: widget.device, mode: 'files');
  final TextEditingController _search = TextEditingController();
  List<Entry> _all = <Entry>[];
  String? _dir, _parent;
  int? _next;
  Entry? _sel;
  bool _busy = false, _loaded = false;
  Job? _job;

  // copy/move waiting for a destination
  Entry? _carry;
  bool _cut = false;

  @override
  void initState() {
    super.initState();
    Prefs.sessionOpen = true;
    _peer.addListener(_changed);
    unawaited(_peer.start());
  }

  @override
  void dispose() {
    Prefs.sessionOpen = false;
    _job?.stop = true;
    _peer.removeListener(_changed);
    _peer.dispose();
    _search.dispose();
    unawaited(WakelockPlus.disable().catchError((Object _) {}));
    super.dispose();
  }

  void _changed() {
    if (!mounted) return;
    setState(() {});
    if (_peer.live && !_loaded) {
      _loaded = true;
      unawaited(_open(null));
    }
  }

  Future<bool> _try(Future<void> Function() f) async {
    if (_busy) return false;
    setState(() => _busy = true);
    var ok = false;
    try {
      await f();
      ok = true;
    } catch (e) {
      if (mounted && !_peer.ended) toast(context, e is Oops ? e.text : 'تعذر التنفيذ', bad: true);
    }
    if (mounted) setState(() => _busy = false);
    return ok;
  }

  Future<void> _load(String? path, {bool more = false}) async {
    if (path == null) {
      final r = await _peer.files('roots');
      final list = r['roots'];
      _all = <Entry>[if (list is List) for (final x in list) Entry.drive('$x')];
      _dir = _parent = null;
      _next = null;
    } else {
      final r = await _peer.files('list', <String, dynamic>{'path': path, 'offset': more ? (_next ?? 0) : 0});
      final list = r['entries'];
      final page = <Entry>[
        if (list is List)
          for (final x in list)
            if (x is Map) Entry(Map<String, dynamic>.from(x)),
      ];
      _all = more ? <Entry>[..._all, ...page] : page;
      _dir = '${r['path'] ?? path}';
      _parent = r['parent'] is String ? r['parent'] as String : null;
      _next = r['next'] is num ? (r['next'] as num).toInt() : null;
    }
    _sel = null;
    if (!more) _search.clear();
  }

  Future<void> _open(String? path, {bool more = false}) async {
    await _try(() => _load(path, more: more));
  }

  void _back() {
    if (_peer.live && _dir != null) {
      if (!_busy) unawaited(_open(_parent));
    } else {
      Navigator.of(context).pop();
    }
  }

  Future<void> _finish() async {
    if (_job != null &&
        !await confirm(context, title: 'إنهاء الجلسة؟', text: 'يوجد نقل لم يكتمل وسيتوقف.', ok: 'إنهاء')) {
      return;
    }
    if (!mounted) return;
    _peer.end();
    Navigator.of(context).pop();
  }

  String get _title {
    final d = _dir;
    if (d == null) return 'الأقراص';
    final parts = d.split(RegExp(r'[\\/]')).where((String x) => x.isNotEmpty).toList();
    if (parts.length <= 1) return 'القرص ${d.replaceAll(RegExp(r'[:\\/]'), '')}';
    return parts.last;
  }

  String get _crumb {
    final d = _dir;
    if (d == null) return widget.device.title;
    final parts = d.split(RegExp(r'[\\/]')).where((String x) => x.isNotEmpty).toList();
    if (parts.isEmpty) return d;
    final shown = parts.length > 4 ? <String>['…', ...parts.sublist(parts.length - 3)] : parts.sublist(1);
    return <String>['القرص \u2068${parts.first.replaceAll(':', '')}\u2069', for (final x in shown) '\u2068$x\u2069'].join(' \u2039 ');
  }

  // ---------------------------------------------------------------- transfer

  void _startJob(Job j) {
    unawaited(WakelockPlus.enable().catchError((Object _) {}));
    setState(() => _job = j);
  }

  void _endJob() {
    unawaited(WakelockPlus.disable().catchError((Object _) {}));
    if (mounted) setState(() => _job = null);
  }

  Future<void> _gate(Job j) async {
    while (j.paused && !j.stop && !_peer.ended) {
      await Future<void>.delayed(const Duration(milliseconds: 150));
    }
    if (_peer.ended) throw Oops(_peer.reason);
    if (j.stop) throw Oops('أُلغي النقل');
  }

  int _painted = 0;
  void _progress(Job j, int n) {
    j.done = n;
    final t = DateTime.now().millisecondsSinceEpoch;
    if (mounted && (t - _painted > 120 || n == j.size)) {
      _painted = t;
      setState(() {});
    }
  }

  static String _safe(String n) => n.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]'), '_').replaceAll(RegExp(r'[. ]+$'), '');

  Future<void> _download(Entry e) async {
    if (_job != null) return;
    final j = Job(e.name, e.size, false);
    _startJob(j);
    String? id;
    File? ready;
    String? failed;
    try {
      final src = await _peer.files('read-start', <String, dynamic>{'path': e.path});
      id = '${src['id']}';
      final size = (src['size'] as num).toInt();
      final base = await getApplicationSupportDirectory();
      final parts = Directory('${base.path}/parts');
      await parts.create(recursive: true);
      final mark = sha1.convert(utf8.encode('${widget.device.id}|${e.path}|$size|${e.modified}')).toString();
      final part = File('${parts.path}/$mark');

      // Continue an unfinished download from where it stopped.
      final sink = _Digest();
      final hash = sha256.startChunkedConversion(sink);
      var at = 0;
      if (await part.exists()) {
        final had = await part.length();
        if (had > 0 && had <= size) {
          final r = await _peer.files('seek', <String, dynamic>{'id': id, 'offset': had});
          if ((r['offset'] as num?)?.toInt() == had) {
            await for (final c in part.openRead()) {
              hash.add(c);
            }
            at = had;
          }
        }
        if (at == 0) await part.delete();
      }
      final out = await part.open(mode: at > 0 ? FileMode.append : FileMode.write);
      String? want;
      try {
        _progress(j, at);
        while (true) {
          await _gate(j);
          final r = await _peer.files('read', <String, dynamic>{'id': id});
          final data = '${r['data'] ?? ''}';
          if (data.isNotEmpty) {
            final b = base64.decode(data);
            await out.writeFrom(b);
            hash.add(b);
            at += b.length;
            _progress(j, at);
          }
          if (r['done'] == true) {
            want = r['hash'] as String?;
            id = null;
            break;
          }
        }
      } finally {
        await out.close();
      }
      hash.close();
      if (want != null && sink.value?.toString() != want) {
        await part.delete();
        throw Oops('الملف وصل ناقصاً، جرّب من جديد');
      }
      final tmp = await getTemporaryDirectory();
      final dir = Directory('${tmp.path}/out');
      if (await dir.exists()) await dir.delete(recursive: true);
      await dir.create(recursive: true);
      ready = await part.rename('${dir.path}/${_safe(e.name)}');
    } catch (x) {
      failed = x is Oops ? x.text : 'تعذر التنزيل';
    }
    if (id != null && !_peer.ended) {
      unawaited(_peer.files('cancel', <String, dynamic>{'id': id}).catchError((Object _) => <String, dynamic>{}));
    }
    _endJob();
    if (!mounted) return;
    if (failed != null) {
      toast(context, failed, bad: !j.stop);
      return;
    }
    unawaited(HapticFeedback.mediumImpact());
    final box = context.findRenderObject() as RenderBox?;
    try {
      await sp.SharePlus.instance.share(sp.ShareParams(
        files: <XFile>[XFile(ready!.path)],
        sharePositionOrigin: box == null ? null : box.localToGlobal(Offset.zero) & Size(box.size.width, box.size.height / 2),
      ));
    } catch (_) {
      if (mounted) toast(context, 'اكتمل التنزيل لكن تعذر فتح المشاركة', bad: true);
    }
  }

  Future<void> _upload(XFile? f) async {
    final dir = _dir;
    if (f == null || dir == null || _job != null) return;
    final name = _safe(f.name.isEmpty ? f.path.split('/').last : f.name);
    final size = await f.length();
    final j = Job(name, size, true);
    _startJob(j);
    String? id;
    String? failed;
    try {
      final sep = dir.endsWith('\\') || dir.endsWith('/') ? '' : (dir.contains('\\') ? '\\' : '/');
      final r = await _peer.files('write-start', <String, dynamic>{'path': '$dir$sep$name', 'size': size});
      id = '${r['id']}';
      final skip = (r['resumeOffset'] as num?)?.toInt() ?? 0;
      final sink = _Digest();
      final hash = sha256.startChunkedConversion(sink);
      final src = await File(f.path).open();
      try {
        var at = 0;
        const block = 24 * 1024;
        while (at < size) {
          await _gate(j);
          final want = at < skip ? (skip - at < block ? skip - at : block) : block;
          final Uint8List b = await src.read(want);
          if (b.isEmpty) throw Oops('تغيّر الملف أثناء الرفع');
          hash.add(b);
          if (at >= skip) await _peer.files('write', <String, dynamic>{'id': id, 'data': base64.encode(b)});
          at += b.length;
          _progress(j, at);
        }
      } finally {
        await src.close();
      }
      hash.close();
      await _peer.files('finish', <String, dynamic>{'id': id, 'hash': '${sink.value}'});
      id = null;
    } catch (x) {
      failed = x is Oops ? x.text : 'تعذر الرفع';
    }
    if (id != null && !_peer.ended) {
      unawaited(_peer.files('cancel', <String, dynamic>{'id': id}).catchError((Object _) => <String, dynamic>{}));
    }
    _endJob();
    if (!mounted) return;
    if (failed != null) {
      toast(context, failed, bad: !j.stop);
      return;
    }
    unawaited(HapticFeedback.mediumImpact());
    toast(context, 'اكتمل رفع $name');
    if (_dir == dir) await _open(dir);
  }

  Future<void> _pick() async {
    final from = await _sheet<String>('رفع إلى $_title', <(IconData, String, String, bool)>[
      (Lu.folder, 'من الملفات', 'file', false),
      (Lu.image, 'من الصور والفيديو', 'photo', false),
    ]);
    if (from == null || !mounted) return;
    try {
      if (from == 'file') {
        await _upload(await openFile());
      } else {
        final x = await ip.ImagePicker().pickMedia();
        await _upload(x);
      }
    } catch (_) {
      if (mounted) toast(context, 'تعذر اختيار الملف', bad: true);
    }
  }

  // ---------------------------------------------------------------- actions

  Future<T?> _sheet<T>(String title, List<(IconData, String, T, bool)> items) => showModalBottomSheet<T>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (BuildContext c) {
          final p = Pal.of(c);
          return Container(
            decoration: BoxDecoration(color: p.bg, borderRadius: const BorderRadius.vertical(top: Radius.circular(28))),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 9, 20, 14),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    Container(width: 38, height: 5, decoration: BoxDecoration(color: p.line, borderRadius: BorderRadius.circular(3))),
                    const SizedBox(height: 12),
                    Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(p.ink, 17, kBold)),
                    const SizedBox(height: 12),
                    Rows(<Widget>[
                      for (final (IconData icon, String text, T value, bool red) in items)
                        ActRow(icon, text, color: red ? p.red : null, onTap: () => Navigator.pop(c, value)),
                    ]),
                  ],
                ),
              ),
            ),
          );
        },
      );

  Future<void> _more(Entry e) async {
    if (e.root) return;
    final a = await _sheet<String>(e.name, <(IconData, String, String, bool)>[
      if (e.file) (Lu.download, 'تنزيل للجوال', 'get', false),
      (Lu.pencil, 'إعادة تسمية', 'rename', false),
      (Lu.copy, 'نسخ', 'copy', false),
      (Lu.scissors, 'نقل', 'move', false),
      (Lu.trash2, 'سلة المحذوفات', 'trash', true),
    ]);
    if (a == null || !mounted) return;
    final dir = _dir;
    switch (a) {
      case 'get':
        await _download(e);
      case 'rename':
        final n = await askText(context, title: 'الاسم الجديد', initial: e.name, ok: 'حفظ');
        if (n == null || n == e.name) return;
        await _try(() async {
          await _peer.files('rename', <String, dynamic>{'path': e.path, 'name': n});
          await _load(dir);
        });
      case 'copy':
      case 'move':
        setState(() {
          _carry = e;
          _cut = a == 'move';
          _sel = null;
        });
      case 'trash':
        if (!await confirm(context, title: 'نقل إلى سلة المحذوفات؟', text: e.name, ok: 'حذف')) return;
        final ok = await _try(() async {
          await _peer.files('trash', <String, dynamic>{'path': e.path});
          await _load(dir);
        });
        if (ok && mounted) toast(context, 'نُقل إلى سلة المحذوفات');
    }
  }

  Future<void> _drop() async {
    final e = _carry, dir = _dir;
    if (e == null || dir == null) return;
    final ok = await _try(() async {
      await _peer.files(_cut ? 'move' : 'copy', <String, dynamic>{'path': e.path, 'dir': dir});
      await _load(dir);
    });
    if (!mounted || !ok) return;
    toast(context, _cut ? 'تم النقل' : 'تم النسخ');
    setState(() => _carry = null);
  }

  Future<void> _newFolder() async {
    final dir = _dir;
    if (dir == null) return;
    final n = await askText(context, title: 'مجلد جديد', hint: 'اسم المجلد', ok: 'إنشاء');
    if (n == null) return;
    await _try(() async {
      await _peer.files('mkdir', <String, dynamic>{'dir': dir, 'name': n});
      await _load(dir);
    });
  }

  // ---------------------------------------------------------------- view

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    final q = _search.text.trim().toLowerCase();
    final list = q.isEmpty ? _all : _all.where((Entry e) => e.name.toLowerCase().contains(q)).toList();
    return PopScope(
      canPop: !(_peer.live && _dir != null),
      onPopInvokedWithResult: (bool did, Object? _) {
        if (!did) _back();
      },
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: <Widget>[
              NavBar(
                _peer.live && _dir != null ? 'السابق' : widget.device.title,
                onBack: _back,
                trailing: Tap(
                  onTap: () => unawaited(_finish()),
                  child: SizedBox(height: 44, width: 70, child: Center(child: Text('إنهاء', style: ts(p.red, 16.5, kBold)))),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                child: Row(
                  children: <Widget>[
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(_title, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(p.ink, 29, kBold).copyWith(height: 1.35)),
                          Text(_crumb, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(p.mute, 14)),
                        ],
                      ),
                    ),
                    if (_dir != null) RoundBtn(Lu.folderPlus, label: 'مجلد جديد', onTap: _busy ? null : () => unawaited(_newFolder())),
                  ],
                ),
              ),
              Expanded(child: _peer.ended ? _over(p) : (!_peer.live ? _wait(p) : _listing(p, list))),
              if (_job != null) _jobCard(p, _job!),
              if (_peer.live) _bottom(p),
            ],
          ),
        ),
      ),
    );
  }

  Widget _wait(Pal p) => Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            SizedBox(width: 26, height: 26, child: CircularProgressIndicator(strokeWidth: 2.6, color: p.blue)),
            const SizedBox(height: 12),
            Text('جاري الاتصال بالجهاز…', style: ts(p.mute, 15, FontWeight.w500)),
          ],
        ),
      );

  Widget _over(Pal p) => ListView(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        children: <Widget>[
          EmptyNote(Lu.folder, 'انتهت الجلسة', _peer.reason),
          Btn('اتصال من جديد', icon: Lu.refreshCw, height: 52, size: 16.5, radius: 15, onTap: () {
            unawaited(Navigator.of(context)
                .pushReplacement(MaterialPageRoute<void>(builder: (_) => FilesScreen(device: Hub.I.byId(widget.device.id) ?? widget.device))));
          }),
        ],
      );

  Widget _listing(Pal p, List<Entry> list) => Column(
        children: <Widget>[
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: SearchBox(hint: 'ابحث في هذا المجلد', controller: _search, onChanged: (String _) => setState(() {})),
          ),
          SizedBox(
            height: 13,
            child: _busy
                ? Center(child: SizedBox(height: 2, width: 120, child: LinearProgressIndicator(color: p.blue, backgroundColor: p.fill)))
                : null,
          ),
          Expanded(
            child: RefreshIndicator(
              color: p.blue,
              backgroundColor: p.card,
              onRefresh: () => _open(_dir),
              child: list.isEmpty
                  ? ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      children: <Widget>[if (!_busy) const EmptyNote(Lu.inbox, 'لا توجد ملفات', 'المجلد فارغ أو لا يوجد ما يطابق البحث.')],
                    )
                  : ListView.builder(
                      physics: const AlwaysScrollableScrollPhysics(),
                      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 16),
                      itemCount: list.length + (_next != null ? 1 : 0),
                      itemBuilder: (BuildContext _, int i) {
                        if (i == list.length) {
                          return Padding(
                            padding: const EdgeInsets.only(top: 11),
                            child: Btn('عرض المزيد', bg: p.card, fg: p.blue, onTap: _busy ? null : () => unawaited(_open(_dir, more: true))),
                          );
                        }
                        return _row(p, list[i], i == 0, i == list.length - 1);
                      },
                    ),
            ),
          ),
        ],
      );

  Widget _row(Pal p, Entry e, bool first, bool last) {
    final on = _sel?.path == e.path;
    final (IconData icon, Color bg, Color fg) = _look(p, e);
    final meta = e.root ? '' : (e.dir ? dateText(e.modified) : <String>[sizeText(e.size), dateText(e.modified)].where((String x) => x.isNotEmpty).join('، '));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      decoration: BoxDecoration(
        color: p.card,
        borderRadius: BorderRadius.vertical(top: Radius.circular(first ? 19 : 0), bottom: Radius.circular(last ? 19 : 0)),
      ),
      child: Tap(
        onTap: _busy
            ? null
            : () {
                if (e.dir) {
                  unawaited(_open(e.path));
                } else {
                  setState(() => _sel = on ? null : e);
                }
              },
        onLongPress: () {
          unawaited(HapticFeedback.mediumImpact());
          unawaited(_more(e));
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
          decoration: BoxDecoration(
            color: on ? p.blueSoft : null,
            borderRadius: on ? BorderRadius.circular(13) : null,
            border: on || last ? null : Border(bottom: BorderSide(color: p.line)),
          ),
          child: Row(
            children: <Widget>[
              IconTile(icon, size: 42, bg: on ? p.card : bg, fg: fg),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: <Widget>[
                    Text('\u2068${e.name}\u2069', maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(p.ink, 15.5, FontWeight.w500)),
                    if (meta.isNotEmpty) Text(meta, maxLines: 1, style: ts(p.mute, 13)),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              if (on)
                Container(
                  width: 25,
                  height: 25,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(color: p.blue, shape: BoxShape.circle),
                  child: Icon(Lu.check, size: 15, color: p.onBlue),
                )
              else if (e.root)
                Icon(Lu.chevronLeft, size: 20, color: p.mute)
              else
                Tap(
                  label: 'خيارات',
                  onTap: () => unawaited(_more(e)),
                  child: SizedBox(width: 38, height: 42, child: Icon(Lu.ellipsis, size: 20, color: p.mute)),
                ),
            ],
          ),
        ),
      ),
    );
  }

  (IconData, Color, Color) _look(Pal p, Entry e) {
    if (e.root) return (Lu.hardDrive, p.blueSoft, p.blue);
    if (e.dir) return (Lu.folder, p.amberSoft, p.amber);
    const sheet = <String>{'xls', 'xlsx', 'csv', 'xlsm'};
    const text = <String>{'pdf', 'doc', 'docx', 'txt', 'rtf', 'ppt', 'pptx'};
    const pic = <String>{'jpg', 'jpeg', 'png', 'gif', 'webp', 'heic', 'bmp', 'psd'};
    const film = <String>{'mp4', 'mov', 'avi', 'mkv', 'wmv', 'webm'};
    const sound = <String>{'mp3', 'wav', 'm4a', 'ogg', 'aac'};
    const pack = <String>{'zip', 'rar', '7z', 'tar', 'gz', 'iso'};
    final x = e.ext;
    if (sheet.contains(x)) return (Lu.fileSpreadsheet, p.greenSoft, p.green);
    if (text.contains(x)) return (Lu.fileText, p.blueSoft, p.blue);
    if (pic.contains(x)) return (Lu.fileImage, p.blueSoft, p.blue);
    if (film.contains(x)) return (Lu.fileVideo, p.blueSoft, p.blue);
    if (sound.contains(x)) return (Lu.fileMusic, p.blueSoft, p.blue);
    if (pack.contains(x)) return (Lu.fileArchive, p.amberSoft, p.amber);
    return (Lu.file, p.fill, p.mute);
  }

  Widget _jobCard(Pal p, Job j) {
    final k = j.size > 0 ? (j.done / j.size).clamp(0.0, 1.0) : 0.0;
    final what = j.paused ? 'متوقف مؤقتاً' : (j.up ? 'يُرفع من الجوال' : 'يُنزّل للجوال');
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
      child: CardBox(
        padding: const EdgeInsets.fromLTRB(15, 11, 15, 8),
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                Expanded(child: Text('\u2068${j.name}\u2069', maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(p.ink, 15, FontWeight.w500))),
                const SizedBox(width: 10),
                Text('${(k * 100).floor()}%', textDirection: TextDirection.ltr, style: ts(p.blue, 15, kBold)),
              ],
            ),
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(value: k, minHeight: 6, color: p.blue, backgroundColor: p.fill),
            ),
            Row(
              children: <Widget>[
                Expanded(child: Text('$what، ${sizeText(j.done)} من ${sizeText(j.size)}', maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(p.mute, 13))),
                Tap(
                  label: j.paused ? 'استئناف' : 'إيقاف مؤقت',
                  onTap: () => setState(() => j.paused = !j.paused),
                  child: SizedBox(width: 42, height: 40, child: Icon(j.paused ? Lu.play : Lu.pause, size: 18, color: p.mute)),
                ),
                Tap(
                  label: 'إلغاء النقل',
                  onTap: () => j.stop = true,
                  child: SizedBox(width: 42, height: 40, child: Icon(Lu.x, size: 19, color: p.mute)),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _bottom(Pal p) {
    final c = _carry, s = _sel;
    final free = _job == null && !_busy;
    return Container(
      padding: EdgeInsets.fromLTRB(20, 11, 20, MediaQuery.paddingOf(context).bottom + 8),
      decoration: BoxDecoration(color: p.card, border: Border(top: BorderSide(color: p.line))),
      child: c != null
          ? Row(
              children: <Widget>[
                Expanded(
                  flex: 2,
                  child: Btn(_cut ? 'انقل هنا' : 'انسخ هنا',
                      icon: Lu.clipboardPaste, height: 48, onTap: free && _dir != null ? () => unawaited(_drop()) : null),
                ),
                const SizedBox(width: 9),
                Expanded(child: Btn('إلغاء', height: 48, bg: p.blueSoft, fg: p.blue, onTap: () => setState(() => _carry = null))),
              ],
            )
          : Row(
              children: <Widget>[
                Expanded(
                  flex: 10,
                  child: Btn('تنزيل',
                      icon: Lu.download, height: 48, size: 14.5, bg: p.blueSoft, fg: p.blue, onTap: free && s != null ? () => unawaited(_download(s)) : null),
                ),
                const SizedBox(width: 9),
                Expanded(
                  flex: 10,
                  child: Btn('المزيد',
                      icon: Lu.ellipsis, height: 48, size: 14.5, bg: p.blueSoft, fg: p.blue, onTap: free && s != null ? () => unawaited(_more(s)) : null),
                ),
                const SizedBox(width: 9),
                Expanded(
                  flex: 15,
                  child: Btn('رفع من الجوال', icon: Lu.upload, height: 48, size: 14.5, onTap: free && _dir != null ? () => unawaited(_pick()) : null),
                ),
              ],
            ),
    );
  }
}

class _Digest implements Sink<Digest> {
  Digest? value;
  @override
  void add(Digest data) => value = data;
  @override
  void close() {}
}
