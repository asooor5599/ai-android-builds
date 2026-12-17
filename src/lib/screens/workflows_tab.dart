import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:app/api.dart';
import 'package:app/models.dart';
import 'package:app/screens/login_screen.dart';

class WorkflowsTab extends StatefulWidget {
  const WorkflowsTab({super.key});

  @override
  State<WorkflowsTab> createState() => _WorkflowsTabState();
}

class _WorkflowsTabState extends State<WorkflowsTab> {
  bool _isLoading = true;
  List<Workflow> _allWorkflows = [];
  List<Workflow> _filteredWorkflows = [];
  String _searchQuery = '';
  String _selectedFilter = 'الكل';

  final List<String> _filters = [
    'الكل',
    'الشغّالة',
    'الموقوفة',
    'فيها أخطاء',
    'القرآن',
    'النشر',
    'المتجر',
    'النظام',
    'أخرى',
  ];

  @override
  void initState() {
    super.initState();
    _fetchWorkflows();
  }

  Future<void> _fetchWorkflows() async {
    setState(() => _isLoading = true);
    final res = await ApiService.post({'action': 'workflows'});
    if (res.isAuthError && mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => LoginScreen(initialMessage: res.errorMessage)),
      );
      return;
    }
    if (mounted) {
      if (res.isSuccess && res.data != null) {
        final list = (res.data!['workflows'] as List? ?? [])
            .map((e) => Workflow.fromJson(e))
            .toList();
        setState(() {
          _allWorkflows = list;
          _applyFilter();
          _isLoading = false;
        });
      } else {
        setState(() => _isLoading = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.errorMessage ?? 'فشل تحميل المسارات')),
        );
      }
    }
  }

  void _applyFilter() {
    List<Workflow> result = _allWorkflows;

    if (_searchQuery.isNotEmpty) {
      result = result.where((w) => w.name.toLowerCase().contains(_searchQuery.toLowerCase())).toList();
    }

    switch (_selectedFilter) {
      case 'الشغّالة':
        result = result.where((w) => w.active).toList();
        break;
      case 'الموقوفة':
        result = result.where((w) => !w.active).toList();
        break;
      case 'فيها أخطاء':
        result = result.where((w) => w.errors24h > 0).toList();
        break;
      case 'الكل':
        break;
      default:
        result = result.where((w) => w.cat == _selectedFilter).toList();
        break;
    }

    _filteredWorkflows = result;
  }

  Future<void> _toggleWorkflow(Workflow wf, bool newValue) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(newValue ? 'تشغيل المسار؟' : 'إيقاف المسار؟'),
        content: Text(
          'هل أنت تأكد من ${newValue ? "تشغيل" : "إيقاف"} المسار "${wf.name}"؟\n'
          '${!newValue ? "إيقاف المسار سيوقف جميع المواعيد والـ Webhooks الخاصة به." : ""}',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('إلغاء')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: newValue ? Colors.green : Colors.red,
              foregroundColor: Colors.white,
            ),
            child: const Text('تأكيد'),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    final res = await ApiService.post({
      'action': 'toggle',
      'id': wf.id,
      'active': newValue,
    });

    if (mounted) {
      if (res.isSuccess) {
        setState(() {
          wf.active = newValue;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تم ${newValue ? "تشغيل" : "إيقاف"} المسار بنجاح')),
        );
      } else {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(res.errorMessage ?? 'حدث خطأ أثناء التغيير')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('المسارات (Workflows)'),
      ),
      body: RefreshIndicator(
        onRefresh: _fetchWorkflows,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.all(12.0),
              child: TextField(
                decoration: InputDecoration(
                  hintText: 'بحث في المسارات...',
                  prefixIcon: const Icon(Icons.search),
                  contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 16),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onChanged: (val) {
                  setState(() {
                    _searchQuery = val;
                    _applyFilter();
                  });
                },
              ),
            ),
            SizedBox(
              height: 40,
              child: ListView.builder(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                itemCount: _filters.length,
                itemBuilder: (context, index) {
                  final f = _filters[index];
                  final isSelected = f == _selectedFilter;
                  return Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: ChoiceChip(
                      label: Text(f),
                      selected: isSelected,
                      onSelected: (selected) {
                        if (selected) {
                          setState(() {
                            _selectedFilter = f;
                            _applyFilter();
                          });
                        }
                      },
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator())
                  : _filteredWorkflows.isEmpty
                      ? const Center(child: Text('لا توجد مسارات مطابقة'))
                      : ListView.builder(
                          padding: const EdgeInsets.all(12),
                          itemCount: _filteredWorkflows.length,
                          itemBuilder: (context, index) {
                            final wf = _filteredWorkflows[index];
                            return Card(
                              child: ListTile(
                                onTap: () => showErrorDetailsSheet(context, wf),
                                title: Text(
                                  wf.name,
                                  style: const TextStyle(fontWeight: FontWeight.bold),
                                ),
                                subtitle: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const SizedBox(height: 4),
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
                                            borderRadius: BorderRadius.circular(6),
                                          ),
                                          child: Text(
                                            wf.cat,
                                            style: TextStyle(
                                              fontSize: 10,
                                              color: Theme.of(context).colorScheme.primary,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        if (wf.lastError != null)
                                          Text(
                                            'آخر خطأ: ${formatRelativeTime(wf.lastError)}',
                                            style: const TextStyle(fontSize: 11, color: Colors.grey),
                                          ),
                                      ],
                                    ),
                                  ],
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    if (wf.errors24h > 0)
                                      Container(
                                        margin: const EdgeInsets.only(left: 8),
                                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: Colors.red,
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: Text(
                                          '${wf.errors24h}',
                                          style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold),
                                        ),
                                      ),
                                    Tooltip(
                                      message: wf.locked ? 'ما ينوقف من التطبيق' : '',
                                      child: Switch(
                                        value: wf.active,
                                        onChanged: wf.locked ? null : (val) => _toggleWorkflow(wf, val),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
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

void showErrorDetailsSheet(BuildContext context, Workflow wf) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
    ),
    builder: (ctx) {
      return DraggableScrollableSheet(
        initialChildSize: 0.6,
        maxChildSize: 0.9,
        minChildSize: 0.4,
        expand: false,
        builder: (context, scrollController) {
          return ErrorDetailsWidget(wf: wf, scrollController: scrollController);
        },
      );
    },
  );
}

class ErrorDetailsWidget extends StatefulWidget {
  final Workflow wf;
  final ScrollController scrollController;
  const ErrorDetailsWidget({super.key, required this.wf, required this.scrollController});

  @override
  State<ErrorDetailsWidget> createState() => _ErrorDetailsWidgetState();
}

class _ErrorDetailsWidgetState extends State<ErrorDetailsWidget> {
  bool _isLoading = true;
  List<WorkflowErrorItem> _errors = [];

  @override
  void initState() {
    super.initState();
    _fetchErrors();
  }

  void _fetchErrors() async {
    final res = await ApiService.post({'action': 'errors', 'id': widget.wf.id});
    if (mounted) {
      if (res.isSuccess && res.data != null) {
        final list = (res.data!['errors'] as List? ?? [])
            .map((e) => WorkflowErrorItem.fromJson(e))
            .toList();
        setState(() {
          _errors = list;
          _isLoading = false;
        });
      } else {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              margin: const EdgeInsets.only(bottom: 12),
              decoration: BoxDecoration(color: Colors.grey[300], borderRadius: BorderRadius.circular(2)),
            ),
          ),
          Text(widget.wf.name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Row(
            children: [
              Chip(label: Text('المعرف: ${widget.wf.id}')),
              const SizedBox(width: 8),
              Chip(label: Text('التصنيف: ${widget.wf.cat}')),
            ],
          ),
          const Divider(),
          const Text('سجل الأخطاء', style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Expanded(
            child: _isLoading
                ? const Center(child: CircularProgressIndicator())
                : _errors.isEmpty
                    ? const Center(child: Text('لا توجد أخطاء مسجلة'))
                    : ListView.builder(
                        controller: widget.scrollController,
                        itemCount: _errors.length,
                        itemBuilder: (context, index) {
                          final err = _errors[index];
                          return Card(
                            color: Colors.red.withValues(alpha: 0.05),
                            margin: const EdgeInsets.symmetric(vertical: 4),
                            child: ListTile(
                              title: Text('العقدة: ${err.node}', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
                              subtitle: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(err.message, style: const TextStyle(color: Colors.red, fontSize: 12)),
                                  const SizedBox(height: 4),
                                  Text(formatRelativeTime(err.at), style: const TextStyle(fontSize: 10, color: Colors.grey)),
                                ],
                              ),
                              trailing: IconButton(
                                icon: const Icon(Icons.copy, size: 18),
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: err.message));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('تم نسخ نص الخطأ')),
                                  );
                                },
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}