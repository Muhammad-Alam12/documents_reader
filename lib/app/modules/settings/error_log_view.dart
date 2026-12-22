import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../core/utils/error_reporter.dart';
import '../../core/utils/ui_helpers.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';

/// Shows recent errors so problems can be reported (no document content).
class ErrorLogView extends StatefulWidget {
  const ErrorLogView({super.key});

  static void open() => Get.to(() => const ErrorLogView());

  @override
  State<ErrorLogView> createState() => _ErrorLogViewState();
}

class _ErrorLogViewState extends State<ErrorLogView> {
  @override
  Widget build(BuildContext context) {
    final items = ErrorReporter.recent.reversed.toList();
    return Scaffold(
      appBar: AppBar(
        title: const Text('Error log'),
        actions: [
          AppIconButton(
            tooltip: 'Copy all',
            icon: AppIcons.copy,
            onPressed:
                items.isEmpty
                    ? null
                    : () {
                      Clipboard.setData(ClipboardData(text: items.join('\n')));
                      Ui.toast('Error log copied', success: true);
                    },
          ),
          AppIconButton(
            tooltip: 'Clear log',
            icon: AppIcons.delete,
            onPressed:
                items.isEmpty
                    ? null
                    : () async {
                      if (!await Ui.confirm(
                        'Clear the error log?',
                        'The recorded errors are deleted. This can\'t be '
                            'undone.',
                        ok: 'Clear log',
                        destructive: true,
                      )) {
                        return;
                      }
                      await ErrorReporter.clear();
                      if (mounted) setState(() {});
                    },
          ),
          const SizedBox(width: AppSpace.xs),
        ],
      ),
      body:
          items.isEmpty
              ? const StateView(
                kind: StateKind.success,
                icon: AppIcons.success,
                title: 'No errors recorded',
                message:
                    'Problems the app runs into will be listed here, without '
                    'any document content.',
              )
              : ListView.separated(
                padding: pageInsets(context, top: AppSpace.l),
                itemCount: items.length,
                separatorBuilder:
                    (_, _) => const Padding(
                      padding: EdgeInsets.symmetric(vertical: AppSpace.m),
                      child: Divider(),
                    ),
                itemBuilder:
                    (c, i) => SelectableText(
                      items[i],
                      style: Theme.of(c).textTheme.bodySmall!.copyWith(
                        fontFamily: 'monospace',
                        color: c.tokens.ink,
                      ),
                    ),
              ),
    );
  }
}
