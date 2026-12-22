import 'package:flutter/widgets.dart';
import 'package:get/get.dart';

/// Gives every pushed route its own controller instance.
///
/// With plain `GetPage(binding: lazyPut(...))` a second copy of the same
/// route (for example a reader opened from a text result that was opened from
/// a reader) silently reused the first route's controller: it showed the wrong
/// document and crashed with a duplicate GlobalKey. Each route now registers
/// its controller under a unique tag and deletes it when the route is gone.
class ScopedPage<C extends GetxController> extends StatefulWidget {
  final C Function() create;
  final Widget Function(String tag) view;
  const ScopedPage({super.key, required this.create, required this.view});

  @override
  State<ScopedPage<C>> createState() => _ScopedPageState<C>();
}

class _ScopedPageState<C extends GetxController> extends State<ScopedPage<C>> {
  static int _seq = 0;
  late final String tag = '$C#${++_seq}';

  @override
  void initState() {
    super.initState();
    Get.put<C>(widget.create(), tag: tag);
  }

  @override
  void dispose() {
    Get.delete<C>(tag: tag, force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.view(tag);
}
