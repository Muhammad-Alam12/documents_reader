import 'package:intl/intl.dart';

class Fmt {
  Fmt._();
  static String size(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const u = ['KB', 'MB', 'GB', 'TB'];
    var v = bytes / 1024;
    var i = 0;
    while (v >= 1024 && i < u.length - 1) {
      v /= 1024;
      i++;
    }
    return '${v.toStringAsFixed(v < 10 ? 1 : 0)} ${u[i]}';
  }

  static String date(DateTime d) {
    final now = DateTime.now();
    final diff = now.difference(d);
    if (diff.inMinutes < 1) return 'Just now';
    if (diff.inHours < 1) return '${diff.inMinutes} min ago';
    if (diff.inDays < 1 && now.day == d.day) {
      return 'Today, ${DateFormat.jm().format(d)}';
    }
    if (diff.inDays < 7) return DateFormat('EEE, h:mm a').format(d);
    return DateFormat.yMMMd().format(d);
  }

  static String greeting() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good morning';
    if (h < 17) return 'Good afternoon';
    return 'Good evening';
  }
}
