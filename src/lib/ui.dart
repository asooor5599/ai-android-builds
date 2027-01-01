import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:app/icons.dart';

const String kFont = 'IBM Plex Sans Arabic';

class Pal {
  const Pal({
    required this.bg,
    required this.card,
    required this.ink,
    required this.mute,
    required this.line,
    required this.blue,
    required this.blueSoft,
    required this.green,
    required this.greenSoft,
    required this.amber,
    required this.amberSoft,
    required this.red,
    required this.fill,
    required this.onBlue,
    required this.chip,
    required this.onChip,
  });

  final Color bg, card, ink, mute, line, blue, blueSoft, green, greenSoft, amber, amberSoft, red, fill, onBlue, chip, onChip;

  static const Pal light = Pal(
    bg: Color(0xFFEEF2F6),
    card: Color(0xFFFFFFFF),
    ink: Color(0xFF16293C),
    mute: Color(0xFF5D7387),
    line: Color(0xFFDFE7EE),
    blue: Color(0xFF236D9F),
    blueSoft: Color(0xFFE3EFF7),
    green: Color(0xFF18835C),
    greenSoft: Color(0xFFE0F3EA),
    amber: Color(0xFF94620A),
    amberSoft: Color(0xFFFDF0D3),
    red: Color(0xFFB03A3D),
    fill: Color(0xFFE2E9EF),
    onBlue: Color(0xFFFFFFFF),
    chip: Color(0xFF16374D),
    onChip: Color(0xFFFFFFFF),
  );

  static const Pal dark = Pal(
    bg: Color(0xFF0C1A25),
    card: Color(0xFF152836),
    ink: Color(0xFFEAF2F7),
    mute: Color(0xFF92ABBD),
    line: Color(0xFF22394A),
    blue: Color(0xFF4A9FD0),
    blueSoft: Color(0xFF1B3A4F),
    green: Color(0xFF4CC596),
    greenSoft: Color(0xFF16392F),
    amber: Color(0xFFF0BD58),
    amberSoft: Color(0xFF3B2F16),
    red: Color(0xFFF08A8A),
    fill: Color(0xFF1B313F),
    onBlue: Color(0xFF08151E),
    chip: Color(0xFF4A9FD0),
    onChip: Color(0xFF08151E),
  );

  static Pal of(BuildContext c) => Theme.of(c).brightness == Brightness.dark ? dark : light;
}

ThemeData themeOf(Brightness b) {
  final p = b == Brightness.dark ? Pal.dark : Pal.light;
  return ThemeData(
    useMaterial3: true,
    brightness: b,
    fontFamily: kFont,
    scaffoldBackgroundColor: p.bg,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    colorScheme: ColorScheme.fromSeed(seedColor: const Color(0xFF236D9F), brightness: b)
        .copyWith(primary: p.blue, onPrimary: p.onBlue, surface: p.card, onSurface: p.ink, error: p.red),
    textSelectionTheme: TextSelectionThemeData(cursorColor: p.blue, selectionHandleColor: p.blue),
  );
}

TextStyle ts(Color c, double size, [FontWeight w = FontWeight.w400]) =>
    TextStyle(fontFamily: kFont, color: c, fontSize: size, fontWeight: w, height: 1.4);

const FontWeight kBold = FontWeight.w700;

/// Press feedback without ripples.
class Tap extends StatefulWidget {
  const Tap({super.key, required this.child, this.onTap, this.onLongPress, this.label});
  final Widget child;
  final VoidCallback? onTap, onLongPress;
  final String? label;

  @override
  State<Tap> createState() => _TapState();
}

class _TapState extends State<Tap> {
  bool _down = false;
  void _set(bool v) {
    if (mounted && _down != v) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    final off = widget.onTap == null && widget.onLongPress == null;
    return Semantics(
      button: true,
      enabled: !off,
      label: widget.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: off ? null : (_) => _set(true),
        onTapUp: off ? null : (_) => _set(false),
        onTapCancel: off ? null : () => _set(false),
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: AnimatedOpacity(
          duration: const Duration(milliseconds: 90),
          opacity: off ? .45 : (_down ? .6 : 1),
          child: widget.child,
        ),
      ),
    );
  }
}

class Btn extends StatelessWidget {
  const Btn(this.text, {super.key, this.icon, this.onTap, this.bg, this.fg, this.height = 44, this.size = 15, this.radius = 12});
  final String text;
  final IconData? icon;
  final VoidCallback? onTap;
  final Color? bg, fg;
  final double height, size, radius;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    final f = fg ?? p.onBlue;
    return Tap(
      onTap: onTap,
      child: Container(
        height: height,
        alignment: Alignment.center,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(color: bg ?? p.blue, borderRadius: BorderRadius.circular(radius)),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: <Widget>[
              if (icon != null) ...<Widget>[Icon(icon, size: size + 4, color: f), const SizedBox(width: 8)],
              Text(text, style: ts(f, size, kBold)),
            ],
          ),
        ),
      ),
    );
  }
}

class RoundBtn extends StatelessWidget {
  const RoundBtn(this.icon, {super.key, required this.label, this.onTap, this.bg, this.fg, this.size = 44});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final Color? bg, fg;
  final double size;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return Tap(
      onTap: onTap,
      label: label,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: bg ?? p.card, shape: BoxShape.circle),
        child: Icon(icon, size: 20, color: fg ?? p.blue),
      ),
    );
  }
}

class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.size = 46, this.bg, this.fg});
  final IconData icon;
  final double size;
  final Color? bg, fg;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg ?? p.blueSoft, borderRadius: BorderRadius.circular(size * .3)),
      child: Icon(icon, size: size * .47, color: fg ?? p.blue),
    );
  }
}

class CardBox extends StatelessWidget {
  const CardBox({super.key, required this.child, this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 3)});
  final Widget child;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Container(
        width: double.infinity,
        padding: padding,
        decoration: BoxDecoration(color: Pal.of(context).card, borderRadius: BorderRadius.circular(19)),
        child: child,
      );
}

/// Rows separated by thin lines inside one card.
class Rows extends StatelessWidget {
  const Rows(this.children, {super.key});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => CardBox(
        child: Column(
          children: <Widget>[
            for (var i = 0; i < children.length; i++) ...<Widget>[
              if (i > 0) Container(height: 1, color: Pal.of(context).line),
              children[i],
            ],
          ],
        ),
      );
}

class InfoRow extends StatelessWidget {
  const InfoRow(this.label, this.value, {super.key});
  final String label, value;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 45),
      child: Row(
        children: <Widget>[
          Text(label, style: ts(p.mute, 15)),
          const SizedBox(width: 18),
          Expanded(
            child: Text(
              value.isEmpty ? '—' : value,
              textAlign: TextAlign.left,
              textDirection: dirOf(value),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: ts(p.ink, 15, FontWeight.w500),
            ),
          ),
        ],
      ),
    );
  }
}

class LiveDot extends StatelessWidget {
  const LiveDot(this.text, {super.key, this.color});
  final String text;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = color ?? Pal.of(context).green;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: <Widget>[
        Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
        const SizedBox(width: 7),
        Flexible(child: Text(text, maxLines: 1, overflow: TextOverflow.ellipsis, style: ts(c, 14, FontWeight.w500))),
      ],
    );
  }
}

class SearchBox extends StatelessWidget {
  const SearchBox({super.key, required this.hint, required this.onChanged, this.controller});
  final String hint;
  final ValueChanged<String> onChanged;
  final TextEditingController? controller;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(color: p.fill, borderRadius: BorderRadius.circular(13)),
      child: Row(
        children: <Widget>[
          Icon(Lu.search, size: 19, color: p.mute),
          const SizedBox(width: 10),
          Expanded(
            child: TextField(
              controller: controller,
              onChanged: onChanged,
              style: ts(p.ink, 15),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration.collapsed(hintText: hint, hintStyle: ts(p.mute, 15)),
            ),
          ),
        ],
      ),
    );
  }
}

/// Equal-width segmented choice.
class Segments extends StatelessWidget {
  const Segments({super.key, required this.items, required this.value, required this.onChanged});
  final Map<String, String> items;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(color: p.fill, borderRadius: BorderRadius.circular(13)),
      child: Row(
        children: <Widget>[
          for (final e in items.entries)
            Expanded(
              child: Tap(
                onTap: () {
                  HapticFeedback.selectionClick();
                  onChanged(e.key);
                },
                child: Container(
                  height: 37,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: e.key == value ? p.card : Colors.transparent,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(e.value, style: ts(e.key == value ? p.ink : p.mute, 14, e.key == value ? kBold : FontWeight.w500)),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class EmptyNote extends StatelessWidget {
  const EmptyNote(this.icon, this.title, this.text, {super.key});
  final IconData icon;
  final String title, text;

  @override
  Widget build(BuildContext context) {
    final p = Pal.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 56, horizontal: 30),
      child: Column(
        children: <Widget>[
          IconTile(icon, size: 66, bg: p.fill, fg: p.mute),
          const SizedBox(height: 14),
          Text(title, textAlign: TextAlign.center, style: ts(p.ink, 17, kBold)),
          const SizedBox(height: 4),
          Text(text, textAlign: TextAlign.center, style: ts(p.mute, 14.5)),
        ],
      ),
    );
  }
}

TextDirection dirOf(String s) {
  for (final r in s.runes) {
    if (r >= 0x0590 && r <= 0x08FF) return TextDirection.rtl;
    if ((r >= 65 && r <= 90) || (r >= 97 && r <= 122)) return TextDirection.ltr;
  }
  return TextDirection.ltr;
}

void toast(BuildContext context, String text, {bool bad = false}) {
  final p = Pal.of(context);
  final m = ScaffoldMessenger.maybeOf(context);
  if (m == null) return;
  m.clearSnackBars();
  m.showSnackBar(SnackBar(
    behavior: SnackBarBehavior.floating,
    backgroundColor: bad ? const Color(0xFFA9383C) : const Color(0xFF16374D),
    elevation: 0,
    duration: const Duration(milliseconds: 2600),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14), side: BorderSide(color: p.line.withValues(alpha: .25))),
    content: Text(text, style: ts(Colors.white, 15, FontWeight.w500)),
  ));
}

Future<bool> confirm(BuildContext context, {required String title, required String text, required String ok, bool danger = true}) async {
  final p = Pal.of(context);
  final r = await showDialog<bool>(
    context: context,
    builder: (BuildContext c) => AlertDialog(
      backgroundColor: p.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(title, style: ts(p.ink, 19, kBold)),
      content: Text(text, style: ts(p.mute, 15)),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(c, false), child: Text('إلغاء', style: ts(p.mute, 16, FontWeight.w500))),
        TextButton(onPressed: () => Navigator.pop(c, true), child: Text(ok, style: ts(danger ? p.red : p.blue, 16, kBold))),
      ],
    ),
  );
  return r == true;
}

Future<String?> askText(BuildContext context,
    {required String title, String initial = '', String hint = '', String ok = 'موافق', int lines = 1}) async {
  final p = Pal.of(context);
  final c = TextEditingController(text: initial);
  final r = await showDialog<String>(
    context: context,
    builder: (BuildContext d) => AlertDialog(
      backgroundColor: p.card,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
      title: Text(title, style: ts(p.ink, 19, kBold)),
      content: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(color: p.bg, borderRadius: BorderRadius.circular(13)),
        child: TextField(
          controller: c,
          autofocus: true,
          minLines: lines,
          maxLines: lines == 1 ? 1 : 5,
          maxLength: 500,
          style: ts(p.ink, 16),
          onSubmitted: lines == 1 ? (String v) => Navigator.pop(d, v) : null,
          decoration: InputDecoration(
            isCollapsed: true,
            border: InputBorder.none,
            counterText: '',
            hintText: hint,
            hintStyle: ts(p.mute, 16),
          ),
        ),
      ),
      actions: <Widget>[
        TextButton(onPressed: () => Navigator.pop(d), child: Text('إلغاء', style: ts(p.mute, 16, FontWeight.w500))),
        TextButton(onPressed: () => Navigator.pop(d, c.text), child: Text(ok, style: ts(p.blue, 16, kBold))),
      ],
    ),
  );
  final t = r?.trim() ?? '';
  return t.isEmpty ? null : t;
}
