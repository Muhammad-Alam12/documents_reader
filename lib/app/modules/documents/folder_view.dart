import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../core/utils/doc_opener.dart';
import '../../data/repositories/document_repository.dart';
import '../../widgets/common.dart';
import '../../core/theme/app_icons.dart';
import '../../core/theme/app_tokens.dart';
import '../../widgets/document_row.dart';
import 'doc_actions.dart';

/// Simple list for "See all" sections (recent / favorites).
class FolderView extends StatelessWidget {
  const FolderView({super.key});

  @override
  Widget build(BuildContext context) {
    final mode = Get.arguments as String? ?? 'recent';
    final repo = Get.find<DocumentRepository>();
    return Scaffold(
      appBar: AppBar(
        title: Text(mode == 'favorites' ? 'Favorites' : 'Reading history'),
      ),
      body: Obx(() {
        final docs = mode == 'favorites' ? repo.favorites : repo.recent;
        if (docs.isEmpty) {
          return mode == 'favorites'
              ? const StateView(
                icon: AppIcons.favorite,
                title: 'No favorites yet',
                message:
                    'Open a document\'s actions menu and choose Add to favorites.',
              )
              : const StateView(
                icon: AppIcons.history,
                title: 'Nothing opened yet',
                message: 'Documents you open will be listed here.',
              );
        }
        return ListView.builder(
          padding: pageInsets(context, top: AppSpace.s, gutter: AppSpace.s),
          itemCount: docs.length,
          itemBuilder:
              (_, i) => DocumentRow(
                doc: docs[i],
                onTap: () => DocOpener.open(docs[i]),
                onMore: () => DocActions.show(docs[i]),
              ),
        );
      }),
    );
  }
}
