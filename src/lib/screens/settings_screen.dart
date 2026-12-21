import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:share_plus/share_plus.dart';
import 'package:app/providers/quran_provider.dart';
import 'package:app/screens/main_navigation_screen.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  Future<void> _launchYoutube() async {
    final Uri url = Uri.parse('https://www.youtube.com/@RELAXin_Quran');
    // Try launching external application first, then fallback to browser
    if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
      if (!await launchUrl(url, mode: LaunchMode.platformDefault)) {
        throw Exception('Could not launch $url');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final provider = Provider.of<QuranProvider>(context);

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppLogoIcon(size: 24),
            SizedBox(width: 8),
            Text('الإعدادات'),
          ],
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const SizedBox(height: 20),
          Center(
            child: Column(
              children: [
                const AppLogoIcon(size: 80),
                const SizedBox(height: 16),
                Text(
                  'القرآن الكريم الشامل',
                  style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: Colors.teal,
                      ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 40),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.play_circle_filled, color: Colors.red),
                  title: const Text('قناة اليوتيوب'),
                  subtitle: const Text('استمع لتلاوات هادئة ومريحة'),
                  trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                  onTap: _launchYoutube,
                ),
                const Divider(height: 1),
                SwitchListTile(
                  secondary: Icon(
                    provider.isDarkMode ? Icons.dark_mode : Icons.light_mode,
                    color: Colors.teal,
                  ),
                  title: const Text('الوضع الليلي'),
                  value: provider.isDarkMode,
                  onChanged: (val) => provider.toggleDarkMode(),
                  activeColor: Colors.teal,
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.share, color: Colors.teal),
                  title: const Text('مشاركة التطبيق'),
                  onTap: () {
                    Share.share('حمل تطبيق القرآن الكريم الشامل واستمع لأفضل القراء ومواقيت الصلاة والأذكار.');
                  },
                ),
                const Divider(height: 1),
                const ListTile(
                  leading: Icon(Icons.info_outline, color: Colors.teal),
                  title: Text('عن التطبيق'),
                  subtitle: Text('تطبيق إسلامي شامل يتيح لك الاستماع للقرآن الكريم بأصوات متعددة، قراءة المصحف الشريف، متابعة مواقيت الصلاة الدقيقة بناءً على موقعك، وقراءة الأذكار والأدعية اليومية.'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
