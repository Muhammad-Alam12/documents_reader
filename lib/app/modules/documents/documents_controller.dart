import 'package:flutter/widgets.dart';
import 'package:get/get.dart';

import '../../core/utils/ui_helpers.dart';
import '../../data/models/document_model.dart';
import '../../data/repositories/document_repository.dart';
import '../../services/file_manager_service.dart';
import '../../services/storage_service.dart';
import 'doc_actions.dart';

enum SortBy { modified, name, size }

class DocumentsController extends GetxController {
  final repo = Get.find<DocumentRepository>();
  final _files = Get.find<FileManagerService>();
  final _s = Get.find<StorageService>();

  final query = ''.obs;
  final search = TextEditingController();
  final filter = Rxn<DocKind>();
  final sortBy = SortBy.modified.obs;
  final ascending = false.obs;
  final grid = false.obs;
  final selected = <String>{}.obs;
  final folder = RxnString(); // null = all, '' = root only

  @override
  void onInit() {
    grid.value = _s.gridView;
    super.onInit();
  }

  @override
  void onClose() {
    search.dispose();
    super.onClose();
  }

  bool get selecting => selected.isNotEmpty;

  List<DocumentModel> get visible {
    var l =
        repo.docs.where((d) {
          if (folder.value != null && d.folder != folder.value) return false;
          if (filter.value != null && d.kind != filter.value) {
            // group plain text formats together with html/ebook
            if (!(filter.value == DocKind.text &&
                (d.kind == DocKind.html || d.kind == DocKind.ebook))) {
              return false;
            }
          }
          if (query.value.isNotEmpty &&
              !d.name.toLowerCase().contains(query.value.toLowerCase())) {
            return false;
          }
          return true;
        }).toList();
    int cmp(DocumentModel a, DocumentModel b) => switch (sortBy.value) {
      SortBy.name => a.name.toLowerCase().compareTo(b.name.toLowerCase()),
      SortBy.size => a.sizeBytes.compareTo(b.sizeBytes),
      SortBy.modified => a.modifiedAt.compareTo(b.modifiedAt),
    };
    l.sort((a, b) => ascending.value ? cmp(a, b) : cmp(b, a));
    return l;
  }

  /// Clears the search, type and folder filters.
  void resetFilters() {
    search.clear();
    query.value = '';
    filter.value = null;
    folder.value = null;
  }

  void toggleGrid() {
    grid.toggle();
    _s.gridView = grid.value;
  }

  void toggleSelect(DocumentModel d) =>
      selected.contains(d.id) ? selected.remove(d.id) : selected.add(d.id);
  void clearSelection() => selected.clear();
  List<DocumentModel> get selectedDocs =>
      repo.docs.where((d) => selected.contains(d.id)).toList();

  bool _importing = false;
  Future<void> import() async {
    if (_importing) return;
    _importing = true;
    try {
      final added = await _files.importFiles();
      final msg =
          _files.importSummary(added.length) ??
          (added.length == 1 ? 'Imported ${added.first.name}' : null);
      if (msg != null) Ui.toast(msg, error: added.isEmpty);
    } catch (e) {
      Ui.toast('Import failed: $e', error: true);
    } finally {
      _importing = false;
    }
  }

  Future<void> shareSelected() async {
    try {
      await _files.share(selectedDocs);
      clearSelection();
    } catch (e) {
      Ui.toast('Could not share: $e', error: true);
    }
  }

  Future<void> deleteSelected() async {
    if (await DocActions.delete(selectedDocs)) clearSelection();
  }

  Future<void> moveSelected() async {
    if (await DocActions.moveTo(selectedDocs)) clearSelection();
  }

  Future<void> favoriteSelected() async {
    for (final d in selectedDocs) {
      if (!d.isFavorite) await _files.toggleFavorite(d);
    }
    clearSelection();
  }

  Future<void> copySelected() async {
    final docs = selectedDocs;
    final ok = await Ui.busy(() async {
      for (final d in docs) {
        await _files.duplicate(d);
      }
      return true;
    }, label: 'Copying…');
    if (ok == true) {
      clearSelection();
      Ui.toast('${docs.length} cop${docs.length == 1 ? 'y' : 'ies'} created');
    }
  }

  Future<void> newFolder() async {
    final n = await Ui.prompt(
      'New folder',
      hint: 'Folder name',
      ok: 'Create folder',
      validate: folderNameError,
    );
    if (n != null && n.isNotEmpty) await repo.addFolder(n);
  }

  Future<void> renameFolder(String from) async {
    final n = await Ui.prompt(
      'Rename folder',
      initial: from,
      ok: 'Rename',
      validate: (v) => v == from ? null : folderNameError(v),
    );
    if (n == null || n == from) return;
    await repo.renameFolder(from, n);
    if (folder.value == from) folder.value = n;
  }

  Future<void> deleteFolder(String f) async {
    if (folder.value == f) folder.value = null;
    await repo.removeFolder(f);
  }

  String? folderNameError(String v) {
    if (v.isEmpty) return 'Enter a name';
    if (repo.folders.contains(v)) return 'A folder with this name exists';
    if (v.length > 60) return 'Name is too long';
    return null;
  }
}
