import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

class Panel {
  final String cat;
  final String title;
  final String url;
  final String icon;
  final String desc;

  Panel({
    required this.cat,
    required this.title,
    required this.url,
    required this.icon,
    required this.desc,
  });

  factory Panel.fromJson(Map<String, dynamic> json) {
    return Panel(
      cat: json['cat'] ?? 'عام',
      title: json['title'] ?? '',
      url: json['url'] ?? '',
      icon: json['icon'] ?? 'dashboard',
      desc: json['desc'] ?? '',
    );
  }

  IconData get iconData {
    switch (icon) {
      case 'menu_book': return Icons.menu_book;
      case 'movie': return Icons.movie;
      case 'upload': return Icons.upload;
      case 'auto_stories': return Icons.auto_stories;
      case 'photo_camera': return Icons.photo_camera;
      case 'send': return Icons.send;
      case 'music_note': return Icons.music_note;
      case 'smart_display': return Icons.smart_display;
      case 'child_care': return Icons.child_care;
      case 'local_shipping': return Icons.local_shipping;
      case 'qr_code_2': return Icons.qr_code_2;
      case 'campaign': return Icons.campaign;
      case 'smart_toy': return Icons.smart_toy;
      case 'apps': return Icons.apps;
      case 'compress': return Icons.compress;
      case 'picture_as_pdf': return Icons.picture_as_pdf;
      case 'video_settings': return Icons.video_settings;
      case 'web': return Icons.web;
      case 'forum': return Icons.forum;
      case 'build': return Icons.build;
      case 'notifications_active': return Icons.notifications_active;
      case 'backup': return Icons.backup;
      default: return Icons.dashboard;
    }
  }
}

class Workflow {
  final String id;
  final String name;
  bool active;
  final String cat;
  final String? updatedAt;
  final int errors24h;
  final String? lastError;
  final bool locked;

  Workflow({
    required this.id,
    required this.name,
    required this.active,
    required this.cat,
    this.updatedAt,
    required this.errors24h,
    this.lastError,
    required this.locked,
  });

  factory Workflow.fromJson(Map<String, dynamic> json) {
    return Workflow(
      id: json['id'] ?? '',
      name: json['name'] ?? '',
      active: json['active'] ?? false,
      cat: json['cat'] ?? 'أخرى',
      updatedAt: json['updatedAt'],
      errors24h: json['errors24h'] ?? 0,
      lastError: json['lastError'],
      locked: json['locked'] ?? false,
    );
  }
}

class WorkflowErrorItem {
  final String id;
  final String at;
  final String node;
  final String message;
  final String status;

  WorkflowErrorItem({
    required this.id,
    required this.at,
    required this.node,
    required this.message,
    required this.status,
  });

  factory WorkflowErrorItem.fromJson(Map<String, dynamic> json) {
    return WorkflowErrorItem(
      id: json['id'] ?? '',
      at: json['at'] ?? '',
      node: json['node'] ?? 'عام',
      message: json['message'] ?? '',
      status: json['status'] ?? 'error',
    );
  }
}

class HealthStatus {
  final bool n8nOk;
  final String n8nStatus;
  final bool waOk;
  final String waStatus;

  HealthStatus({
    required this.n8nOk,
    required this.n8nStatus,
    required this.waOk,
    required this.waStatus,
  });

  factory HealthStatus.fromJson(Map<String, dynamic> json) {
    final n8n = json['n8n'] ?? {};
    final wa = json['whatsapp'] ?? {};
    return HealthStatus(
      n8nOk: n8n['ok'] ?? false,
      n8nStatus: n8n['status'] ?? 'غير معروف',
      waOk: wa['ok'] ?? false,
      waStatus: wa['status'] ?? 'غير معروف',
    );
  }
}

String formatRelativeTime(String? isoString) {
  if (isoString == null || isoString.isEmpty) return 'لا يوجد';
  try {
    final date = DateTime.parse(isoString);
    final now = DateTime.now();
    final diff = now.difference(date);

    if (diff.inSeconds < 60) return 'قبل لحظات';
    if (diff.inMinutes < 60) return 'قبل ${diff.inMinutes} دقيقة';
    if (diff.inHours < 24) return 'قبل ${diff.inHours} ساعة';
    if (diff.inDays == 1) return 'أمس';
    if (diff.inDays < 30) return 'قبل ${diff.inDays} يوم';
    return DateFormat('yyyy/MM/dd').format(date);
  } catch (e) {
    return isoString;
  }
}