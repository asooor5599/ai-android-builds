import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class ApiResponse {
  final bool isSuccess;
  final bool isAuthError;
  final String? errorMessage;
  final Map<String, dynamic>? data;

  ApiResponse({
    required this.isSuccess,
    this.isAuthError = false,
    this.errorMessage,
    this.data,
  });
}

class ApiService {
  static Future<String> getServerUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('server_url') ?? 'https://n8-yso.site';
  }

  static Future<void> setServerUrl(String url) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('server_url', url);
  }

  static Future<ApiResponse> post(Map<String, dynamic> body) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final server = await getServerUrl();
      final builderKey = prefs.getString('builder_key') ?? '';

      final uri = Uri.parse('$server/webhook/control-app-api');
      final response = await http.post(
        uri,
        headers: {
          'Content-Type': 'application/json',
          'x-builder-key': builderKey,
        },
        body: jsonEncode(body),
      ).timeout(const Duration(seconds: 30));

      if (response.statusCode == 401) {
        await prefs.remove('builder_key');
        return ApiResponse(
          isSuccess: false,
          isAuthError: true,
          errorMessage: 'كلمة المرور انتهت أو غير صحيحة — كلمة المرور تتغير يومياً',
        );
      }

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      if (data.containsKey('error')) {
        final err = data['error'].toString();
        if (err == 'كلمة المرور غير صحيحة') {
          await prefs.remove('builder_key');
          return ApiResponse(
            isSuccess: false,
            isAuthError: true,
            errorMessage: 'كلمة المرور انتهت أو غير صحيحة — كلمة المرور تتغير يومياً',
          );
        }
        return ApiResponse(
          isSuccess: false,
          errorMessage: err,
        );
      }

      return ApiResponse(isSuccess: true, data: data);
    } catch (e) {
      return ApiResponse(
        isSuccess: false,
        errorMessage: 'فشل الاتصال بالخادم، يرجى التأكد من اتصال الإنترنت',
      );
    }
  }
}