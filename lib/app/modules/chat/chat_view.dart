import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../data/models/chat_message.dart';
import '../../data/models/document_model.dart';
import '../../services/document_chat_service.dart';
import '../../widgets/app_button.dart';
import '../../widgets/common.dart';
import '../../widgets/file_icon.dart';
import 'chat_controller.dart';

class ChatView extends GetView<ChatController> {
  const ChatView(this.routeTag, {super.key});

  /// Tag of this route's own controller (see ScopedPage).
  final String routeTag;
  @override
  String? get tag => routeTag;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: Row(
          children: [
            FileIcon(ext: controller.doc.ext, size: 36),
            const SizedBox(width: AppSpace.m),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    controller.doc.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.titleSmall!.copyWith(fontWeight: FontWeight.w600),
                  ),
                  Text(
                    'Answers from this document only',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodySmall,
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          Obx(
            () => AppIconButton(
              tooltip: 'Clear conversation',
              onPressed:
                  controller.messages.isEmpty || controller.thinking.value
                      ? null
                      : controller.clear,
              icon: Icons.delete_sweep_outlined,
            ),
          ),
          const SizedBox(width: AppSpace.xs),
        ],
      ),
      body: Obx(() {
        if (controller.preparing.value) {
          return const StateView.loading(
            title: 'Reading the document',
            message: 'Getting its text ready for questions.',
          );
        }
        if (controller.prepError.value != null) {
          return StateView(
            kind: StateKind.error,
            icon: AppIcons.ocr,
            title: 'Can\'t chat yet',
            message: controller.prepError.value!,
          );
        }
        final msgs = controller.messages;
        return Column(
          children: [
            Expanded(
              child:
                  msgs.isEmpty
                      ? _intro(context)
                      : ListView.builder(
                        controller: controller.scroll,
                        padding: pageInsets(
                          context,
                          top: AppSpace.s,
                          bottom: AppSpace.l,
                          gutter: AppSpace.l,
                        ),
                        itemCount:
                            msgs.length + (controller.thinking.value ? 1 : 0),
                        itemBuilder:
                            (_, i) =>
                                i == msgs.length
                                    ? Obx(() => _streaming(context))
                                    : _message(
                                      context,
                                      msgs[i],
                                      i == msgs.length - 1,
                                    ),
                      ),
            ),
            if (controller.focus.value != null) _focusChip(context),
            _composer(context),
          ],
        );
      }),
    );
  }

  Widget _intro(BuildContext context) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    return ListView(
      padding: pageInsets(context, top: AppSpace.xxl),
      children: [
        Text('Ask about this document', style: tt.headlineSmall),
        const SizedBox(height: AppSpace.s),
        Text(
          'Answers cite page numbers. If the document doesn\'t say, the '
          'answer will tell you.',
          style: tt.bodyMedium!.copyWith(color: t.secondary),
        ),
        const SizedBox(height: AppSpace.xxl),
        Text('Suggestions', style: tt.labelSmall),
        const SizedBox(height: AppSpace.s),
        Wrap(
          spacing: AppSpace.s,
          runSpacing: AppSpace.s,
          children: [
            ...DocumentChatService.suggestions.map(
              (s) => ActionChip(
                label: Text(s),
                onPressed: () => controller.send(s),
              ),
            ),
            ActionChip(
              label: Text(controller.translateSuggestion),
              onPressed: () => controller.send(controller.translateSuggestion),
            ),
          ],
        ),
      ],
    );
  }

  Widget _message(BuildContext context, ChatMessage m, bool last) {
    final t = context.tokens;
    final tt = Theme.of(context).textTheme;
    if (m.role == ChatRole.user) {
      return Align(
        alignment: Alignment.centerRight,
        child: Container(
          margin: const EdgeInsets.only(
            top: AppSpace.m,
            bottom: AppSpace.s,
            left: AppSpace.x4,
          ),
          padding: const EdgeInsets.symmetric(
            horizontal: AppSpace.l,
            vertical: AppSpace.m,
          ),
          decoration: BoxDecoration(
            color: t.signal,
            borderRadius: AppRadius.lgAll,
          ),
          child: SelectableText(
            m.text,
            style: tt.bodyLarge!.copyWith(color: t.onSignal),
          ),
        ),
      );
    }
    if (m.isError) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
        child: StatusBanner(
          message: m.text,
          actionLabel: 'Retry',
          onAction: controller.thinking.value ? null : controller.regenerate,
        ),
      );
    }
    final pages = controller.pagesIn(m.text);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpace.s, bottom: AppSpace.s),
      child: Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.m,
            AppSpace.m,
            AppSpace.m,
            AppSpace.xs,
          ),
          child: GeneratedBlock(
            showLabel: false,
            footer: Padding(
              padding: const EdgeInsets.only(top: AppSpace.s),
              child: Wrap(
                spacing: AppSpace.s,
                runSpacing: AppSpace.xs,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  for (final p in pages.take(6))
                    ActionChip(
                      avatar: const Icon(Icons.find_in_page_outlined),
                      label: Text(
                        controller.doc.kind == DocKind.pdf
                            ? 'Page $p'
                            : 'Section $p',
                      ),
                      tooltip: 'Open at this location',
                      onPressed: () => controller.openPage(p),
                    ),
                  AppIconButton(
                    tooltip: 'Copy',
                    onPressed: () => controller.copy(m),
                    icon: AppIcons.copy,
                    size: 20,
                    color: t.secondary,
                  ),
                  if (last)
                    AppIconButton(
                      tooltip: 'Regenerate',
                      onPressed:
                          controller.thinking.value
                              ? null
                              : controller.regenerate,
                      icon: AppIcons.refresh,
                      size: 20,
                      color: t.secondary,
                    ),
                  Text('Generated by AI', style: tt.labelSmall),
                ],
              ),
            ),
            child: Md(m.text),
          ),
        ),
      ),
    );
  }

  /// The answer as it streams in (real text), with a plain status line
  /// until the first words arrive.
  Widget _streaming(BuildContext context) {
    final text = controller.partial.value;
    final tt = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.s),
      child: GeneratedBlock(
        child:
            text.isEmpty
                ? Row(
                  children: [
                    const SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                    const SizedBox(width: AppSpace.m),
                    Flexible(
                      child: Text(
                        'Waiting for the AI…',
                        style: tt.bodyMedium!.copyWith(
                          color: context.tokens.secondary,
                        ),
                      ),
                    ),
                  ],
                )
                : Md(text),
      ),
    );
  }

  Widget _focusChip(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(
      AppSpace.l,
      AppSpace.xs,
      AppSpace.l,
      AppSpace.xs,
    ),
    child: Align(
      alignment: Alignment.centerLeft,
      child: InputChip(
        avatar: const Icon(Icons.format_quote_outlined),
        label: Text(
          controller.focus.value!,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        deleteButtonTooltipMessage: 'Remove quoted text',
        onDeleted: () => controller.focus.value = null,
      ),
    ),
  );

  Widget _composer(BuildContext context) {
    final t = context.tokens;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: t.paper,
        border: Border(top: BorderSide(color: t.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(
            AppSpace.m,
            AppSpace.s,
            AppSpace.s,
            AppSpace.s,
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: TextField(
                  controller: controller.input,
                  minLines: 1,
                  maxLines: 5,
                  textInputAction: TextInputAction.send,
                  onSubmitted: (_) => controller.send(),
                  decoration: InputDecoration(
                    hintText: 'Ask about this document…',
                    fillColor: t.surface,
                  ),
                ),
              ),
              const SizedBox(width: AppSpace.s),
              Obx(
                () => AppIconButton(
                  tooltip: 'Send',
                  filled: true,
                  onPressed: controller.thinking.value ? null : controller.send,
                  icon: AppIcons.send,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
