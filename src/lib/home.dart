import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:app/files.dart';
import 'package:app/hub.dart';
import 'package:app/icons.dart';
import 'package:app/main.dart';
import 'package:app/push.dart';
import 'package:app/session.dart';
import 'package:app/ui.dart';

void openScreen(BuildContext context, Device d) =>
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(fullscreenDialog: true, builder: (_) => SessionScreen(device: d))));

void openFiles(BuildContext context, Device d) =>
    unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => FilesScreen(device: d))));

Future<void> blockDevice(BuildContext context, Device d) async {
  if (!await confirm(context, title: 'حظر الجهاز؟', text: 'تنتهي أي جلسة نشطة على «${d.title}» ولا يقدر يتصل إلا إذا اعتمدته من جديد.', ok: 'حظر')) return;
  final e = await Hub.I.deviceAction(d.id, 'block');
  if (context.mounted) toast(context, e ?? 'تم حظر الجهاز', bad: e != null);
}

Future<bool> removeDevice(BuildContext context, Device d) async {
  if (!await confirm(context, title: 'إزالة الجهاز؟', text: 'يختفي «${d.title}» من القائمة ويحتاج تسجيل واعتماد من جديد.', ok: 'إزالة')) return false;
  final e = await Hub.I.deviceAction(d.id, 'remove');
  if (context.mounted) toast(context, e ?? 'تمت إزالة الجهاز', bad: e != null);
  return e == null;
}

class Home extends StatefulWidget {
  const Home({super.key});

  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> with WidgetsBindingObserver {
  int _tab = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_opened());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    if (s == AppLifecycleState.resumed) unawaited(_opened());
  }

  /// A tapped notification opens its device, or the approvals tab.
  Future<void> _opened() async {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    final o = await Push.I.opened();
    if (o == null || !mounted || Prefs.sessionOpen) return;
    for (var i = 0; i < 20 && !Hub.I.online; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 400));
    }
    if (!mounted || Prefs.sessionOpen) return;
    Navigator.of(context).popUntil((Route<dynamic> r) => r.isFirst);
    if (o.$1 == 'ask') {
      setState(() => _tab = 1);
    } else if (o.$2.isNotEmpty) {
      unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DeviceScreen(id: o.$2))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return AnimatedBuilder(
      animation: Hub.I,
      builder: (BuildContext context, Widget? _) {
        final pending = Hub.I.devices.where((Device d) => d.pending).length;
        return Scaffold(
          body: SafeArea(
            bottom: false,
            child: IndexedStack(
              index: _tab,
              children: <Widget>[
                _Devices(onReview: () => setState(() => _tab = 1)),
                const _Approvals(),
                const _Settings(),
              ],
            ),
          ),
          bottomNavigationBar: Container(
            decoration: BoxDecoration(color: p.card, border: Border(top: BorderSide(color: p.line))),
            padding: EdgeInsets.only(top: 9, bottom: MediaQuery.paddingOf(context).bottom + 4),
            child: Row(
              children: <Widget>[
                _tabItem(p, 0, Lu.monitor, 'الأجهزة', 0),
                _tabItem(p, 1, Lu.shieldCheck, 'الاعتماد', pending),
                _tabItem(p, 2, Lu.settings, 'الإعدادات', 0),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _tabItem(Pal p, int i, IconData icon, String label, int badge) {
    final on = _tab == i;
    final c = on ? p.blue : p.mute;
    return Expanded(
      child: Tap(
        label: label,
        onTap: () {
          if (!on) HapticFeedback.selectionClick();
          setState(() => _tab = i);
        },
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Stack(
              clipBehavior: Clip.none,
              children: <Widget>[
                Icon(icon, size: 23, color: c),
                if (badge > 0)
                  Positioned(
                    top: -6,
                    right: -12,
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 18),
                      height: 18,
                      padding: const EdgeInsets.symmetric(horizontal: 4),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: const Color(0xFFC8403F), borderRadius: BorderRadius.circular(9)),
                      child: Text('$badge', style: ts(Colors.white, 11.5, kBold).copyWith(height: 1.1)),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 3),
            Text(label, style: ts(c, 12, on ? kBold : FontWeight.w500)),
          ],
        ),
      ),
    );
  }
}

class _Head extends StatelessWidget {
  const _Head(this.title, {required this.sub, this.action});
  final String title;
  final Widget sub;
  final Widget? action;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 14),
        child: Row(
          children: <Widget>[
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: <Widget>[Text(title, style: ts(Pal.of(context).ink, 31, kBold).copyWith(height: 1.3)), sub],
              ),
            ),
            if (action != null) action!,
          ],
        ),
      );
}

class _Devices extends StatefulWidget {
  const _Devices({required this.onReview});
  final VoidCallback onReview;

  @override
  State<_Devices> createState() => _DevicesState();
}

class _DevicesState extends State<_Devices> {
  String _q = '', _f = 'all';

  @override
  void initState() {
    super.initState();
    Prefs.pins.addListener(_paint);
  }

  @override
  void dispose() {
    Prefs.pins.removeListener(_paint);
    super.dispose();
  }

  void _paint() {
    if (mounted) setState(() {});
  }

  Widget _state(Pal p) {
    switch (Hub.I.link) {
      case Link.online:
        return const LiveDot('متصل بالخادم');
      case Link.connecting:
        return LiveDot('جاري الاتصال…', color: p.amber);
      case Link.idle:
      case Link.offline:
        return LiveDot(Hub.I.error.isEmpty ? 'غير متصل بالخادم' : Hub.I.error, color: p.red);
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    final all = Hub.I.devices;
    bool inFilter(Device d, String f) =>
        f == 'all' || (f == 'online' && d.ready) || (f == 'pending' && d.pending) || (f == 'blocked' && d.blocked);
    final q = _q.trim().toLowerCase();
    final list = all
        .where((Device d) => inFilter(d, _f) && (q.isEmpty || '${d.title} ${d.name} ${d.host} ${d.code}'.toLowerCase().contains(q)))
        .toList();
    final pins = Prefs.pins.value;
    final top = list.where((Device d) => pins.contains(d.id)).toList(), rest = list.where((Device d) => !pins.contains(d.id)).toList();
    list
      ..clear()
      ..addAll(top)
      ..addAll(rest);
    const filters = <String, String>{'all': 'الكل', 'online': 'متصل', 'pending': 'بانتظار', 'blocked': 'محظور'};
    return Column(
      children: <Widget>[
        _Head('الأجهزة', sub: _state(p), action: RoundBtn(Lu.refreshCw, label: 'تحديث', onTap: Hub.I.refresh)),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: SearchBox(hint: 'ابحث باسم الموظف أو الجهاز', onChanged: (String v) => setState(() => _q = v)),
        ),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(20, 13, 20, 13),
          child: Row(
            children: <Widget>[
              for (final e in filters.entries)
                Padding(
                  padding: const EdgeInsets.only(left: 7),
                  child: Tap(
                    onTap: () {
                      HapticFeedback.selectionClick();
                      setState(() => _f = e.key);
                    },
                    child: Container(
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(color: _f == e.key ? p.chip : p.card, borderRadius: BorderRadius.circular(18)),
                      child: Row(
                        children: <Widget>[
                          Text(e.value, style: ts(_f == e.key ? p.onChip : p.mute, 14, FontWeight.w500)),
                          const SizedBox(width: 6),
                          Text(
                            '${all.where((Device d) => inFilter(d, e.key)).length}',
                            style: ts(_f == e.key ? p.onChip : (e.key == 'pending' ? p.amber : p.ink), 14, kBold),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          child: RefreshIndicator(
            color: p.blue,
            backgroundColor: p.card,
            onRefresh: () async {
              Hub.I.refresh();
              await Future<void>.delayed(const Duration(milliseconds: 600));
            },
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              children: <Widget>[
                if (list.isEmpty)
                  all.isEmpty && !Hub.I.online
                      ? const EmptyNote(Lu.wifiOff, 'لا يوجد اتصال', 'تأكد من الإنترنت ثم اضغط تحديث.')
                      : const EmptyNote(Lu.monitor, 'لا توجد أجهزة', 'لا يوجد جهاز يطابق البحث أو التصفية.'),
                for (final d in list) Padding(padding: const EdgeInsets.only(bottom: 11), child: _DeviceCard(d, onReview: widget.onReview)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _DeviceCard extends StatelessWidget {
  const _DeviceCard(this.d, {required this.onReview});
  final Device d;
  final VoidCallback onReview;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    final off = !d.ready && !d.pending;
    final state = d.blocked ? 'محظور' : (d.online ? 'متصل' : 'غير متصل');
    final sub = d.pending ? 'جهاز جديد بانتظار اعتمادك' : (d.online ? d.subtitle : d.seenText);
    return Tap(
      onTap: d.pending
          ? onReview
          : () => unawaited(Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => DeviceScreen(id: d.id)))),
      child: CardBox(
        padding: const EdgeInsets.all(15),
        child: Column(
          children: <Widget>[
            Row(
              children: <Widget>[
                IconTile(
                  d.pending ? Lu.shieldQuestionMark : (d.isServer ? Lu.server : Lu.monitor),
                  bg: d.pending ? p.amberSoft : (off ? p.fill : null),
                  fg: d.pending ? p.amber : (off ? p.mute : null),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Row(
                        children: <Widget>[
                          if (Prefs.pins.value.contains(d.id)) ...<Widget>[Icon(Lu.pin, size: 15, color: p.blue), const SizedBox(width: 5)],
                          Flexible(child: Text(d.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(p.ink, 16.5, kBold))),
                        ],
                      ),
                      Text(sub, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(p.mute, 13)),
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                if (d.pending)
                  Container(
                    height: 38,
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(horizontal: 15),
                    decoration: BoxDecoration(color: p.amberSoft, borderRadius: BorderRadius.circular(12)),
                    child: Text('مراجعة', style: ts(p.amber, 15, kBold)),
                  )
                else
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: <Widget>[
                      Text(state, style: ts(d.blocked ? p.red : (d.online ? p.green : p.mute), 13.5, kBold)),
                      Text(d.shortVersion, textDirection: TextDirection.ltr, style: ts(p.mute, 13)),
                    ],
                  ),
              ],
            ),
            if (d.ready)
              Padding(
                padding: const EdgeInsets.only(top: 13),
                child: Row(
                  children: <Widget>[
                    Expanded(child: Btn('الشاشة', icon: Lu.screenShare, onTap: () => openScreen(context, d))),
                    const SizedBox(width: 9),
                    Expanded(child: Btn('الملفات', icon: Lu.folder, bg: p.blueSoft, fg: p.blue, onTap: () => openFiles(context, d))),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class DeviceScreen extends StatelessWidget {
  const DeviceScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return AnimatedBuilder(
      animation: Listenable.merge(<Listenable>[Hub.I, Prefs.pins, Push.I]),
      builder: (BuildContext context, Widget? _) {
        final d = Hub.I.byId(id);
        final pinned = Prefs.pins.value.contains(id), quiet = Push.I.mute.contains(id);
        return Scaffold(
          body: SafeArea(
            bottom: false,
            child: Column(
              children: <Widget>[
                const NavBar('الأجهزة'),
                Expanded(
                  child: d == null
                      ? const EmptyNote(Lu.monitor, 'الجهاز غير موجود', 'أُزيل من القائمة أو انقطع الاتصال بالخادم.')
                      : ListView(
                          padding: EdgeInsets.fromLTRB(20, 2, 20, MediaQuery.paddingOf(context).bottom + 20),
                          children: <Widget>[
                            Center(
                              child: IconTile(d.isServer ? Lu.server : Lu.monitor,
                                  size: 78, bg: d.ready ? null : p.fill, fg: d.ready ? null : p.mute),
                            ),
                            const SizedBox(height: 11),
                            Text(d.title, textAlign: TextAlign.center, style: ts(p.ink, 26, kBold)),
                            Center(
                              child: LiveDot(
                                d.blocked ? 'محظور' : (d.online ? 'متصل الآن' : d.seenText),
                                color: d.blocked ? p.red : (d.online ? p.green : p.mute),
                              ),
                            ),
                            const SizedBox(height: 20),
                            Row(
                              children: <Widget>[
                                Expanded(child: _big(p, Lu.screenShare, 'الشاشة والتحكم', true, d.ready ? () => openScreen(context, d) : null)),
                                const SizedBox(width: 11),
                                Expanded(child: _big(p, Lu.folder, 'الملفات', false, d.ready ? () => openFiles(context, d) : null)),
                              ],
                            ),
                            const SizedBox(height: 17),
                            Rows(<Widget>[
                              InfoRow('اسم الجهاز', d.subtitle),
                              InfoRow('النظام', d.os),
                              InfoRow('المعالج', d.cpu),
                              InfoRow('الذاكرة', d.ram.isEmpty ? '' : '${d.ram} GB'),
                              InfoRow('إصدار التطبيق', d.version),
                              InfoRow('رمز الجهاز', d.code),
                            ]),
                            const SizedBox(height: 15),
                            Rows(<Widget>[
                              ActRow(pinned ? Lu.pinOff : Lu.pin, pinned ? 'إلغاء التثبيت' : 'تثبيت أعلى القائمة', onTap: () {
                                unawaited(HapticFeedback.selectionClick());
                                Prefs.togglePin(id);
                              }),
                              ActRow(
                                quiet ? Lu.bellOff : Lu.bell,
                                'إشعارات هذا الجهاز',
                                trailing: Switch.adaptive(value: !quiet, activeTrackColor: const Color(0xFF18835C), onChanged: (bool _) => Push.I.toggle(id)),
                              ),
                            ]),
                            const SizedBox(height: 15),
                            Rows(<Widget>[
                              if (d.blocked)
                                ActRow(Lu.check, 'إلغاء الحظر واعتماد الجهاز', color: p.green, onTap: () async {
                                  final e = await Hub.I.deviceAction(d.id, 'approve');
                                  if (context.mounted) toast(context, e ?? 'تم اعتماد الجهاز', bad: e != null);
                                })
                              else
                                ActRow(Lu.ban, 'حظر الجهاز', color: p.red, onTap: () => unawaited(blockDevice(context, d))),
                              ActRow(Lu.trash2, 'إزالة من القائمة', color: p.red, onTap: () async {
                                final ok = await removeDevice(context, d);
                                if (ok && context.mounted) Navigator.of(context).pop();
                              }),
                            ]),
                          ],
                        ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _big(Pal p, IconData icon, String text, bool main, VoidCallback? onTap) => Tap(
        onTap: onTap,
        child: Container(
          height: 92,
          decoration: BoxDecoration(color: main ? p.blue : p.card, borderRadius: BorderRadius.circular(19)),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: <Widget>[
              Icon(icon, size: 26, color: main ? p.onBlue : p.blue),
              const SizedBox(height: 7),
              Text(text, style: ts(main ? p.onBlue : p.blue, 15.5, kBold)),
            ],
          ),
        ),
      );
}

class NavBar extends StatelessWidget {
  const NavBar(this.back, {super.key, this.trailing, this.onBack});
  final String back;
  final Widget? trailing;
  final VoidCallback? onBack;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 2),
      child: Row(
        children: <Widget>[
          Expanded(
            child: Align(
              alignment: Alignment.centerRight,
              child: Tap(
                label: 'رجوع',
                onTap: onBack ?? () => Navigator.of(context).maybePop(),
                child: SizedBox(
                  height: 44,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: <Widget>[
                      Icon(Lu.chevronRight, size: 26, color: p.blue),
                      Flexible(child: Text(back, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(p.blue, 16.5, FontWeight.w500))),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

class ActRow extends StatelessWidget {
  const ActRow(this.icon, this.text, {super.key, this.color, this.onTap, this.trailing});
  final IconData icon;
  final String text;
  final Color? color;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    final row = SizedBox(
      height: 50,
      child: Row(
        children: <Widget>[
          Icon(icon, size: 20, color: color ?? p.blue),
          const SizedBox(width: 11),
          Expanded(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(color ?? p.ink, 15.5, FontWeight.w500))),
          if (trailing != null) trailing!,
        ],
      ),
    );
    return onTap == null ? row : Tap(onTap: onTap, child: row);
  }
}

class _Approvals extends StatelessWidget {
  const _Approvals();

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    final list = Hub.I.devices.where((Device d) => d.pending).toList();
    final n = list.length;
    final sub = n == 0
        ? 'لا توجد طلبات'
        : n == 1
            ? 'جهاز واحد ينتظر موافقتك'
            : n == 2
                ? 'جهازان ينتظران موافقتك'
                : '$n أجهزة تنتظر موافقتك';
    return Column(
      children: <Widget>[
        _Head('الاعتماد', sub: Text(sub, style: ts(p.mute, 14))),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 24),
            children: <Widget>[
              if (n == 0) const EmptyNote(Lu.shieldCheck, 'كل الأجهزة معتمدة', 'أي جهاز جديد يسجّل يظهر هنا لتراجعه.'),
              for (final d in list) ...<Widget>[_PendingCard(d), const SizedBox(height: 15)],
            ],
          ),
        ),
      ],
    );
  }
}

class _PendingCard extends StatelessWidget {
  const _PendingCard(this.d);
  final Device d;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return Column(
      children: <Widget>[
        CardBox(
          padding: const EdgeInsets.fromLTRB(20, 25, 20, 10),
          child: Column(
            children: <Widget>[
              IconTile(Lu.monitor, size: 78, bg: p.amberSoft, fg: p.amber),
              const SizedBox(height: 12),
              Text(d.title, textAlign: TextAlign.center, style: ts(p.ink, 22, kBold)),
              Text(d.subtitle, textDirection: dirOf(d.subtitle), style: ts(p.mute, 14)),
              const SizedBox(height: 15),
              Text('تأكد إن هذا الرمز نفسه\nظاهر على شاشة الموظف', textAlign: TextAlign.center, style: ts(p.mute, 15)),
              const SizedBox(height: 13),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Row(
                  textDirection: TextDirection.ltr,
                  mainAxisSize: MainAxisSize.min,
                  children: <Widget>[
                    for (var i = 0; i < d.code.length; i++)
                      Container(
                        width: 42,
                        height: 56,
                        alignment: Alignment.center,
                        margin: EdgeInsets.only(left: i == 0 ? 0 : (i == 3 ? 21 : 7)),
                        decoration: BoxDecoration(color: p.bg, borderRadius: BorderRadius.circular(12)),
                        child: Text(d.code[i], style: ts(p.ink, 29, kBold)),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              Btn('الرمز مطابق، اعتمد الجهاز',
                  icon: Lu.check, height: 54, size: 17, radius: 15, bg: const Color(0xFF18835C), fg: Colors.white, onTap: () async {
                unawaited(HapticFeedback.mediumImpact());
                final e = await Hub.I.deviceAction(d.id, 'approve');
                if (context.mounted) toast(context, e ?? 'تم اعتماد ${d.title}', bad: e != null);
              }),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: <Widget>[
                  Tap(
                    onTap: () => unawaited(blockDevice(context, d)),
                    child: SizedBox(height: 46, width: 120, child: Center(child: Text('حظر الجهاز', style: ts(p.red, 15, FontWeight.w500)))),
                  ),
                  Tap(
                    onTap: () => unawaited(removeDevice(context, d)),
                    child: SizedBox(height: 46, width: 90, child: Center(child: Text('إزالة', style: ts(p.mute, 15, FontWeight.w500)))),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 15),
        Rows(<Widget>[
          InfoRow('النظام', d.os),
          InfoRow('المعالج', d.cpu),
          InfoRow('الذاكرة', d.ram.isEmpty ? '' : '${d.ram} GB'),
        ]),
      ],
    );
  }
}

class _Settings extends StatelessWidget {
  const _Settings();

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    Widget label(String t) => Padding(padding: const EdgeInsets.fromLTRB(4, 14, 4, 7), child: Text(t, style: ts(p.mute, 14, FontWeight.w500)));
    return Column(
      children: <Widget>[
        _Head('الإعدادات', sub: Text(Hub.I.user, style: ts(p.mute, 14))),
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
            children: <Widget>[
              label('المظهر'),
              ValueListenableBuilder<ThemeMode>(
                valueListenable: Prefs.theme,
                builder: (BuildContext _, ThemeMode m, Widget? __) => Segments(
                  items: const <String, String>{'0': 'حسب الجوال', '1': 'فاتح', '2': 'داكن'},
                  value: '${m.index}',
                  onChanged: (String v) => Prefs.setTheme(ThemeMode.values[int.parse(v)]),
                ),
              ),
              label('الإشعارات'),
              AnimatedBuilder(
                animation: Push.I,
                builder: (BuildContext context, Widget? _) {
                  final n = Push.I;
                  Widget sw(IconData i, String t, bool v, ValueChanged<bool> f) =>
                      ActRow(i, t, trailing: Switch.adaptive(value: v, activeTrackColor: const Color(0xFF18835C), onChanged: f));
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      Rows(<Widget>[
                        sw(Lu.wifi, 'جهاز اتصل', n.on, (bool v) => n.change(on: v)),
                        sw(Lu.wifiOff, 'جهاز انقطع', n.off, (bool v) => n.change(off: v)),
                        sw(Lu.shieldQuestionMark, 'جهاز جديد ينتظر اعتمادك', n.ask, (bool v) => n.change(ask: v)),
                        ActRow(Lu.bell, 'جرّب إشعار', trailing: Text(n.text, style: ts(n.ready ? p.green : p.amber, 13, FontWeight.w500)), onTap: () async {
                          await n.sync();
                          final e = n.ready ? await n.test() : n.text;
                          if (context.mounted) toast(context, e ?? 'انرسل، يوصلك خلال ثواني', bad: e != null);
                        }),
                      ]),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(4, 7, 4, 0),
                        child: Text('لإيقاف إشعارات جهاز معيّن، افتح صفحته. والانقطاع يُبلّغ بعد دقيقتين.', style: ts(p.mute, 13)),
                      ),
                    ],
                  );
                },
              ),
              label('الحماية'),
              Rows(<Widget>[
                ValueListenableBuilder<bool>(
                  valueListenable: Prefs.lock,
                  builder: (BuildContext _, bool v, Widget? __) => ActRow(
                    Lu.scanFace,
                    'القفل ببصمة الوجه',
                    trailing: Switch.adaptive(value: v, activeTrackColor: const Color(0xFF18835C), onChanged: Prefs.setLock),
                  ),
                ),
              ]),
              label('الاتصال'),
              Rows(<Widget>[
                InfoRow('الخادم', Uri.tryParse(Hub.I.url)?.host ?? ''),
                InfoRow('الحالة', Hub.I.online ? 'متصل' : 'غير متصل'),
                const InfoRow('إصدار الجوال', '1.0.2'),
              ]),
              const SizedBox(height: 18),
              Rows(<Widget>[
                ActRow(Lu.logOut, 'تسجيل الخروج', color: p.red, onTap: () async {
                  if (await confirm(context, title: 'تسجيل الخروج؟', text: 'تحتاج كلمة المرور ورمز التحقق للدخول من جديد.', ok: 'خروج')) {
                    await Push.I.forget();
                    await Hub.I.logout();
                  }
                }),
              ]),
            ],
          ),
        ),
      ],
    );
  }
}
