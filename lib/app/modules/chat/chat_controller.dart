import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../../core/utils/error_reporter.dart';
import '../../core/utils/doc_opener.dart';
import '../../core/utils/ui_helpers.dart';
import '../../data/models/chat_message.dart';
import '../../data/models/document_model.dart';
import '../../data/models/document_text.dart';
import '../../data/repositories/chat_repository.dart';
import '../../data/repositories/document_repository.dart';
import '../../services/ai_consent_service.dart';
import '../../services/document_chat_service.dart';
import '../../services/document_parser_service.dart';
import '../../services/ai_service.dart';
import '../../services/storage_service.dart';
import '../../data/models/language.dart';
import '../../services/ads_service.dart';
import '../../core/config/ads_config.dart';

class ChatController extends GetxController {
  final _repo = Get.find<ChatRepository>();
  final _parser = Get.find<DocumentParserService>();
  final _chat = Get.find<DocumentChatService>();
  final _consent = Get.find<AiConsentService>();

  late DocumentModel doc;
  DocumentText? text;
  final messages = <ChatMessage>[].obs;
  final thinking = false.obs;

  /// The answer received so far while the AI is still writing it.
  final partial = ''.obs;
  StreamSubscription<String>? _reply;
  Completer<Object?>? _replyDone;
  final preparing = true.obs;
  final prepError = RxnString();
  final focus = RxnString(); // selected passage the user is asking about
  final input = TextEditingController();
  final scroll = ScrollController();
  bool _consented = false;

  @override
  void onInit() {
    final a = Get.arguments as Map;
    doc = Get.find<DocumentRepository>().byId(a['id'])!;
    final f = '${a['focus'] ?? ''}'.trim();
    focus.value = f.isEmpty ? null : f;
    super.onInit();
    _prepare();
  }

  @override
  void onClose() {
    // Leaving the screen stops the request instead of paying for an answer
    // nobody will read.
    _reply?.cancel();
    _replyDone?.complete(const _Cancelled());
    input.dispose();
    scroll.dispose();
    super.onClose();
  }

  Future<void> _prepare() async {
    preparing.value = true;
    prepError.value = null;
    try {
      messages.assignAll(await _repo.load(doc.id));
      text = await _parser.extract(doc);
      if (text!.isEmpty) {
        prepError.value =
            'This document has no readable text yet. Open it and use “Extract text” to run OCR.';
      }
    } catch (e) {
      prepError.value = ErrorReporter.friendly(e);
    } finally {
      preparing.value = false;
      _toBottom();
    }
  }

  bool _asking = false; // consent dialog open: ignore repeated sends

  Future<void> send([String? q]) async {
    final question = (q ?? input.text).trim();
    if (question.isEmpty || thinking.value || _asking) return;
    if (text == null || text!.isEmpty) return;
    if (!_consented) {
      _asking = true;
      try {
        if (!await _consent.ensure()) return;
      } finally {
        _asking = false;
      }
      _consented = true;
    }
    input.clear();
    final history = messages.toList();
    messages.add(ChatMessage(role: ChatRole.user, text: question));
    // The answer streams in while a full-screen ad (when due) is up.
    AdsService.to.interstitialAfter(AdPlacement.interstitialChatSend);
    await _answer(question, history);
  }

  Future<void> _answer(String question, List<ChatMessage> history) async {
    thinking.value = true;
    partial.value = '';
    _toBottom();
    final reply = StringBuffer();
    final done = _replyDone = Completer<Object?>();
    _reply = _chat
        .ask(
          docName: doc.name,
          doc: text!,
          history: history,
          question: question,
          focusText: focus.value,
        )
        .listen(
          (piece) {
            reply.write(piece);
            partial.value = reply.toString();
            _toBottom(animate: false);
          },
          onError: (Object e) {
            if (!done.isCompleted) done.complete(e);
          },
          onDone: () {
            if (!done.isCompleted) done.complete(null);
          },
          cancelOnError: true,
        );
    final error = await done.future;
    _reply = null;
    _replyDone = null;
    if (error is _Cancelled) return;
    if (error == null) {
      messages.add(ChatMessage(role: ChatRole.model, text: reply.toString()));
      await _repo.save(doc.id, messages);
    } else {
      messages.add(
        ChatMessage(
          role: ChatRole.model,
          text:
              error is AiException
                  ? error.message
                  : 'Something went wrong: $error',
          isError: true,
        ),
      );
    }
    thinking.value = false;
    partial.value = '';
    _toBottom();
  }

  Future<void> regenerate() async {
    final lastUser = messages.lastIndexWhere((m) => m.role == ChatRole.user);
    if (lastUser < 0 || thinking.value) return;
    final q = messages[lastUser].text;
    final history = messages.sublist(0, lastUser);
    messages.removeRange(lastUser + 1, messages.length);
    await _answer(q, history);
  }

  void copy(ChatMessage m) {
    Clipboard.setData(ClipboardData(text: m.text));
    Ui.toast('Copied');
  }

  Future<void> clear() async {
    if (messages.isEmpty || thinking.value) return;
    if (!await Ui.confirm(
      'Clear conversation?',
      'All questions and answers for this document are deleted. This can\'t '
          'be undone.',
      ok: 'Clear conversation',
      destructive: true,
    )) {
      return;
    }
    messages.clear();
    await _repo.clear(doc.id);
  }

  /// Page numbers cited in an answer, e.g. "(p. 4)", "(pp. 3–5)", "page 7".
  List<int> pagesIn(String s) {
    final out = <int>{};
    for (final m in RegExp(
      r'\b(?:pp?\.|pages?)\s*(\d+)(?:\s*[-–]\s*(\d+))?',
      caseSensitive: false,
    ).allMatches(s)) {
      final a = int.parse(m[1]!);
      out.add(a);
    }
    final max = text?.pages.length ?? 0;
    return out.where((p) => p >= 1 && p <= max).toList()..sort();
  }

  void openPage(int p) => DocOpener.open(doc, page: p);

  /// Suggestion that uses the language chosen in Settings.
  String get translateSuggestion =>
      'Translate the first paragraph into ${Language.byCode(Get.find<StorageService>().targetLang).name}';

  void _toBottom({bool animate = true}) =>
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (isClosed || !scroll.hasClients) return;
        final end = scroll.position.maxScrollExtent;
        if (animate) {
          scroll.animateTo(
            end + 200,
            duration: const Duration(milliseconds: 300),
            curve: Curves.easeOut,
          );
        } else {
          scroll.jumpTo(end);
        }
      });
}

/// Completion marker for an answer stopped because the screen closed.
class _Cancelled {
  const _Cancelled();
}
