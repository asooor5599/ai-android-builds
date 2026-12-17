import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:app/main.dart';
import 'package:app/api.dart';
import 'package:app/screens/login_screen.dart';

class SettingsTab extends StatefulWidget {
  const SettingsTab({super.key});

  @override
  State<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends State<SettingsTab> {
  final _serverController = TextEditingController();
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _loadServerUrl();
  }

  void _loadServerUrl() async {
    final url = await ApiService.getServerUrl();
    _serverController.text = url;
  }

  void _saveServerUrl() async {
    final url = _serverController.text.trim();
    if (!url.startsWith('https://')) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يجب أن يبدأ الرابط بـ https://')),
      );
      return;
    }
    setState(() => _isSaving = true);
    await ApiService.setServerUrl(url);
    setState(() => _isSaving = false);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('تم حفظ رابط الخادم بنجاح')),
      );
    }
  }

  void _logout() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('builder_key');
    if (mounted) {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(builder: (_) => const LoginScreen()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentTheme = HdfControlApp.of(context).themeMode;

    return Scaffold(
      appBar: AppBar(
        title: const Text('الإعدادات'),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('رابط الخادم (Server URL)', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: _serverController,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ElevatedButton(
                  onPressed: _isSaving ? null : _saveServerUrl,
                  child: const Text('حفظ'),
                ),
              ],
            ),
            const SizedBox(height: 24),
            const Text('المظهر (Theme)', style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            Card(
              child: Column(
                children: [
                  RadioListTile<ThemeMode>(
                    title: const Text('حسب النظام'),
                    value: ThemeMode.system,
                    groupValue: currentTheme,
                    onChanged: (val) => HdfControlApp.of(context).setThemeMode(val!),
                  ),
                  RadioListTile<ThemeMode>(
                    title: const Text('فاتح (Light)'),
                    value: ThemeMode.light,
                    groupValue: currentTheme,
                    onChanged: (val) => HdfControlApp.of(context).setThemeMode(val!),
                  ),
                  RadioListTile<ThemeMode>(
                    title: const Text('داكن (Dark)'),
                    value: ThemeMode.dark,
                    groupValue: currentTheme,
                    onChanged: (val) => HdfControlApp.of(context).setThemeMode(val!),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Card(
              color: Colors.amber.withValues(alpha: 0.1),
              child: const Padding(
                padding: EdgeInsets.all(12.0),
                child: Row(
                  children: [
                    Icon(Icons.info_outline, color: Colors.amber),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'ملاحظة: كلمة المرور تتغير يومياً الساعة ١٢ بالليل وتوصلك على الواتساب',
                        style: TextStyle(fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                icon: const Icon(Icons.logout),
                label: const Text('تسجيل خروج'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.red,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                onPressed: _logout,
              ),
            ),
            const SizedBox(height: 32),
            const Center(
              child: Text(
                'الإصدار 1.0.0 — مركز تحكم الهدف',
                style: TextStyle(color: Colors.grey, fontSize: 12),
              ),
            ),
          ],
        ),
      ),
    );
  }
}