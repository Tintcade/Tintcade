part of '../game_library.dart';

String? formatPlaytime(int minutes) {
  if (minutes <= 0) return null;
  final hours = minutes ~/ 60;
  final rest = minutes % 60;
  if (hours > 0 && rest > 0) return '$hours h $rest m';
  return hours > 0 ? '$hours h' : '$rest m';
}

String? formatLastPlayed(int? seconds) {
  if (seconds == null || seconds == 0) return null;
  final minutes =
      ((DateTime.now().millisecondsSinceEpoch - seconds * 1000) ~/ 60000);
  if (minutes < 1) return 'Just now';
  if (minutes < 60) return '$minutes minute${minutes == 1 ? '' : 's'} ago';
  final hours = minutes ~/ 60;
  if (hours < 24) return '$hours hour${hours == 1 ? '' : 's'} ago';
  final days = hours ~/ 24;
  if (days == 1) return 'Yesterday';
  if (days < 30) return '$days days ago';
  final months = days ~/ 30;
  if (months < 12) return '$months month${months == 1 ? '' : 's'} ago';
  final years = days ~/ 365;
  return '$years year${years == 1 ? '' : 's'} ago';
}

String formatSizeBytes(int bytes) {
  const gb = 1024 * 1024 * 1024;
  const mb = 1024 * 1024;
  if (bytes >= gb) return '${(bytes / gb).toStringAsFixed(1)} GB';
  if (bytes >= mb) return '${(bytes / mb).toStringAsFixed(0)} MB';
  return '${(bytes / 1024).toStringAsFixed(0)} KB';
}

