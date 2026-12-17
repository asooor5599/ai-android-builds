import 'dart:async';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:app/api.dart';
import 'package:app/models.dart';
import 'package:app/screens/login_screen.dart';
import 'package:app/screens/workflows_tab.dart';
import 'package:app/screens/panel_webview_screen.dart';

class DashboardTab extends StatefulWidget {
  const DashboardTab({super.key});

  @override
  State<DashboardTab> createState() => _DashboardTabState();
}

class _DashboardTabState extends State<DashboardTab> {
  bool _isLoading = true;
  bool _hasError = false;
  String? _errorMessage;
  HealthStatus? _health;
  int _totalWorkflows = 0;
  int _activeWorkflows = 0;
  int _errors24h = 0;
  List<Workflow> _errorWorkflows = [];
  List<Panel> _favoritePanels = [];
  String _lastUpdated = '';
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _fetchData();
    _timer = Timer.periodic(const Duration(seconds: 60), (_) => _fetchData(silent: true));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  Future<void> _fetchData({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _isLoading = true;
        _hasError = false;
        _errorMessage = null;
      });
    }

    bool anySuccess = false;
    ApiResponse? authErrRes;

    // Call Health
    try {
      final healthRes = await ApiService.post({'action': 'health'});
      if (healthRes.isAuthError) {
        authErrRes = healthRes;
      } else if (healthRes.isSuccess && healthRes.data != null) {
        _health = HealthStatus.fromJson(healthRes.data!);
        anySuccess = true;
      }
    } catch (_) {}

    if (authErrRes != null && mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => LoginScreen(initialMessage: authErrRes?.errorMessage)),
      );
      return;
    }

    // Call Workflows
    try {
      final wfRes = await ApiService.post({'action': 'workflows'});
      if (wfRes.isAuthError) {
        if (mounted) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => LoginScreen(initialMessage: wfRes.errorMessage)),
          );
        }
        return;
      } else if (wfRes.isSuccess && wfRes.data != null) {
        _totalWorkflows = wfRes.data!['total'] ?? 0;
        _activeWorkflows = wfRes.data!['active'] ?? 0;
        _errors24h = wfRes.data!['errors24h'] ?? 0;
        final list = (wfRes.data!['workflows'] as List? ?? [])
            .map((e) => Workflow.fromJson(e))
            .toList();
        _errorWorkflows = list.where((w) => w.errors24h > 0).toList();
        anySuccess = true;
      }
    } catch (_) {}

    // Call Panels
    try {
      final panelRes = await ApiService.post({'action': 'panels'});
      if (panelRes.isAuthError) {
        if (mounted) {
          Navigator.of(context).pushReplacement(
            MaterialPageRoute(builder: (_) => LoginScreen(initialMessage: panelRes.errorMessage)),
          );
        }
        return;
      } else if (panelRes.isSuccess && panelRes.data != null) {
        final allPanels = (panelRes.data!['panels'] as List? ?? [])
            .map((e) => Panel.fromJson(e))
            .toList();
        await _loadFavorites(allPanels);
        anySuccess = true;
      }
    } catch (_) {}

    if (mounted) {
      setState(() {
        _isLoading = false;
        if (!anySuccess) {
          _hasError = true;
          _errorMessage = 'تعذر الاتصال بالخادم. يرجى التحقق من الاتصال بالإنترنت أو رابط الخادم.';
        } else {
          _lastUpdated = DateFormat('hh:mm a').format(DateTime.now());
        }
      });
    }
  }

  Future<void> _loadFavorites(List<Panel> allPanels) async {
    final prefs = await SharedPreferences.getInstance();
    final favTitles = prefs.getStringList('favorite_panels') ?? [
      'لوحة القرآن الشاملة',
      'لوحة تتبع الشحنات',
      'إدارة رسائل الواتساب',
      'مصنع التطبيقات'
    ];
    if (mounted) {
      setState(() {
        _favoritePanels = allPanels.where((p) => favTitles.contains(p.title)).toList();
      });
    }
  }

  String _getGreeting() {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'صباح الخير ☀️';
    return 'مساء الخير 🌙';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('مركز تحكم الهدف'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: () => _fetchData(),
          )
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () => _fetchData(),
        child: _isLoading
            ? const Center(child: CircularProgressIndicator())
            : _hasError
                ? SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    child: Container(
                      height: MediaQuery.of(context).size.height * 0.7,
                      alignment: Alignment.center,
                      padding: const EdgeInsets.all(24.0),
                      child: Card(
                        child: Padding(
                          padding: const EdgeInsets.all(24.0),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.cloud_off, size: 64, color: Colors.orange),
                              const SizedBox(height: 16),
                              Text(
                                _errorMessage ?? 'حدث خطأ في جلب البيانات',
                                textAlign: TextAlign.center,
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                              ),
                              const SizedBox(height: 24),
                              ElevatedButton.icon(
                                onPressed: () => _fetchData(),
                                icon: const Icon(Icons.refresh),
                                label: const Text('إعادة المحاولة'),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFF1F6B4F),
                                  foregroundColor: Colors.white,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  )
                : SingleChildScrollView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(16.0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  _getGreeting(),
                                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold),
                                ),
                                Text(
                                  DateFormat('EEEE, d MMMM yyyy', 'ar').format(DateTime.now()),
                                  style: TextStyle(color: Colors.grey[600], fontSize: 13),
                                ),
                              ],
                            ),
                            if (_lastUpdated.isNotEmpty)
                              Chip(
                                avatar: const Icon(Icons.access_time, size: 14),
                                label: Text('تحديث: $_lastUpdated', style: const TextStyle(fontSize: 11)),
                                backgroundColor: Theme.of(context).cardColor,
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: _buildHealthCard(
                                'خادم n8n',
                                _health?.n8nOk ?? false,
                                _health?.n8nStatus ?? '---',
                                Icons.dns,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: _buildHealthCard(
                                'جلسة الواتساب',
                                _health?.waOk ?? false,
                                _health?.waStatus ?? '---',
                                Icons.chat,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Row(
                          children: [
                            Expanded(
                              child: _buildKpiCard('عدد المسارات', '$_totalWorkflows', Colors.blue, Icons.alt_route),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildKpiCard('الشغّالة', '$_activeWorkflows', Colors.green, Icons.check_circle_outline),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: _buildKpiCard(
                                'الأخطاء (٢٤س)',
                                '$_errors24h',
                                _errors24h > 0 ? Colors.red : Colors.grey,
                                Icons.error_outline,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 24),
                        if (_errorWorkflows.isNotEmpty) ...[
                          const Text(
                            'مسارات فيها أخطاء',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.red),
                          ),
                          const SizedBox(height: 8),
                          ListView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: _errorWorkflows.length,
                            itemBuilder: (context, index) {
                              final wf = _errorWorkflows[index];
                              return Card(
                                child: ListTile(
                                  leading: const CircleAvatar(
                                    backgroundColor: Colors.red,
                                    child: Icon(Icons.warning, color: Colors.white, size: 20),
                                  ),
                                  title: Text(wf.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                                  subtitle: Text('آخر خطأ: ${formatRelativeTime(wf.lastError)}'),
                                  trailing: Chip(
                                    label: Text('${wf.errors24h} أخطاء'),
                                    backgroundColor: Colors.red.withValues(alpha: 0.1),
                                    labelStyle: const TextStyle(color: Colors.red, fontWeight: FontWeight.bold),
                                  ),
                                  onTap: () => showErrorDetailsSheet(context, wf),
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 24),
                        ],
                        const Text(
                          'اختصاراتي',
                          style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 12),
                        _favoritePanels.isEmpty
                            ? const Text('لا توجد لوحات مفضلة مضافة', style: TextStyle(color: Colors.grey))
                            : GridView.builder(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                                  crossAxisCount: 2,
                                  crossAxisSpacing: 12,
                                  mainAxisSpacing: 12,
                                  childAspectRatio: 1.3,
                                ),
                                itemCount: _favoritePanels.length,
                                itemBuilder: (context, index) {
                                  final panel = _favoritePanels[index];
                                  return Card(
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(18),
                                      onTap: () => openPanelScreen(context, panel.title, panel.url),
                                      child: Padding(
                                        padding: const EdgeInsets.all(12.0),
                                        child: Column(
                                          mainAxisAlignment: MainAxisAlignment.center,
                                          children: [
                                            CircleAvatar(
                                              backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
                                              child: Icon(panel.iconData, color: Theme.of(context).colorScheme.primary),
                                            ),
                                            const SizedBox(height: 8),
                                            Text(
                                              panel.title,
                                              textAlign: TextAlign.center,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                      ],
                    ),
                  ),
      ),
    );
  }

  Widget _buildHealthCard(String title, bool isOk, String status, IconData icon) {
    final color = isOk ? Colors.green : Colors.red;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Row(
          children: [
            Icon(icon, color: color, size: 28),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: TextStyle(fontSize: 12, color: Colors.grey[600])),
                  const SizedBox(height: 2),
                  Row(
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(shape: BoxShape.circle, color: color),
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          status,
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: color),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKpiCard(String label, String value, Color color, IconData icon) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12.0, horizontal: 8.0),
        child: Column(
          children: [
            Icon(icon, color: color, size: 20),
            const SizedBox(height: 4),
            Text(value, style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: color)),
            const SizedBox(height: 2),
            Text(label, style: TextStyle(fontSize: 10, color: Colors.grey[600]), textAlign: TextAlign.center),
          ],
        ),
      ),
    );
  }
}