import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:app/api.dart';
import 'package:app/models.dart';
import 'package:app/screens/login_screen.dart';

class PanelsTab extends StatefulWidget {
  const PanelsTab({super.key});

  @override
  State<PanelsTab> createState() => _PanelsTabState();
}

class _PanelsTabState extends State<PanelsTab> {
  bool _isLoading = true;
  List<Panel> _allPanels = [];
  List<Panel> _filteredPanels = [];
  List<String> _favoriteTitles = [];
  String _searchQuery = '';

  @override
  void initState() {
    super.initState();
    _fetchPanels();
  }

  Future<void> _fetchPanels() async {
    setState(() => _isLoading = true);
    final prefs = await SharedPreferences.getInstance();
    _favoriteTitles = prefs.getStringList('favorite_panels') ?? [
      'لوحة القرآن الشاملة',
      'لوحة تتبع الشحنات',
      'إدارة رسائل الواتساب',
      'مصنع التطبيقات'
    ];

    final res = await ApiService.post({'action': 'panels'});
    if (res.isAuthError && mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => LoginScreen(initialMessage: res.errorMessage)),
      );
      return;
    }

    if (mounted) {
      if (res.isSuccess && res.data != null) {
        final list = (res.data!['panels'] as List? ?? [])
            .map((e) => Panel.fromJson(e))
            .toList();
        setState(() {
          _allPanels = list;
          _applySearch();
          _isLoading = false;
        });
      } else {
        setState(() => _isLoading = false);
      }
    }
  }

  void _applySearch() {
    if (_searchQuery.isEmpty) {
      _filteredPanels = _allPanels;
    } else {
      _filteredPanels = _allPanels
          .where((p) => p.title.toLowerCase().contains(_searchQuery.toLowerCase()) ||
                        p.desc.toLowerCase().contains(_searchQuery.toLowerCase()))
          .toList();
    }
  }

  void _toggleFavorite(String title) async {
    final prefs = await SharedPreferences.getInstance();
    setState(() {
      if (_favoriteTitles.contains(title)) {
        _favoriteTitles.remove(title);
      } else {
        _favoriteTitles.add(title);
      }
    });
    await prefs.setStringList('favorite_panels', _favoriteTitles);
  }

  void _openUrl(String url) async {
    if (url.isEmpty) return;
    final uri = Uri.parse(url);
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri, mode: LaunchMode.inAppBrowserView);
    }
  }

  @override
  Widget build(BuildContext context) {
    final Map<String, List<Panel>> grouped = {};
    for (var p in _filteredPanels) {
      grouped.putIfAbsent(p.cat, () => []).add(p);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('لوحات التحكم'),
      ),
      body: RefreshIndicator(
        onRefresh: _fetchPanels,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12.0),
              child: TextField(
                decoration: InputDecoration(
                  hintText: 'بحث في لوحات التحكم...',
                  prefixIcon: const Icon(Icons.search),
                  contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onChanged: (val) {
                  setState(() {
                    _searchQuery = val;
                    _applySearch();
                  });
                },
              ),
            ),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : grouped.isEmpty
                      ? const Center(child: Text('لا توجد لوحات تحكم مطابقة'))
                      : ListView.builder(
                          padding: const EdgeInsets.all(12),
                          itemCount: grouped.keys.length,
                          itemBuilder: (context, index) {
                            final cat = grouped.keys.elementAt(index);
                            final panels = grouped[cat]!;
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                                  child: Text(
                                    cat,
                                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: Color(0xFF1F6B4F)),
                                  ),
                                ),
                                ...panels.map((panel) {
                                  final isFav = _favoriteTitles.contains(panel.title);
                                  return Card(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    child: ListTile(
                                      onTap: () => _openUrl(panel.url),
                                      onLongPress: () => _toggleFavorite(panel.title),
                                      leading: CircleAvatar(
                                        backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
                                        child: Icon(panel.iconData, color: Theme.of(context).colorScheme.primary),
                                      ),
                                      title: Text(panel.title, style: const TextStyle(fontWeight: FontWeight.bold)),
                                      subtitle: Text(panel.desc, style: const TextStyle(fontSize: 12)),
                                      trailing: IconButton(
                                        icon: Icon(
                                          isFav ? Icons.star : Icons.star_border,
                                          color: isFav ? Colors.amber : Colors.grey,
                                        ),
                                        onPressed: () => _toggleFavorite(panel.title),
                                      ),
                                    ),
                                  );
                                }),
                              ],
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}