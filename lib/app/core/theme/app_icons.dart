import 'package:flutter/material.dart';

/// One coherent rounded icon set: outlined glyphs for idle navigation and
/// most actions, rounded filled glyphs for the selected tab, features and
/// active states.
class AppIcons {
  AppIcons._();

  // Navigation (outlined / selected filled).
  static const home = Icons.space_dashboard_outlined;
  static const homeSelected = Icons.space_dashboard_rounded;
  static const documents = Icons.folder_copy_outlined;
  static const documentsSelected = Icons.folder_copy_rounded;
  static const scan = Icons.document_scanner_outlined;
  static const scanSelected = Icons.document_scanner_rounded;
  static const ai = Icons.auto_awesome_outlined;
  static const aiSelected = Icons.auto_awesome_rounded;
  static const settings = Icons.tune_outlined;
  static const settingsSelected = Icons.tune_rounded;

  // Actions.
  static const import = Icons.upload_file_rounded;
  static const add = Icons.add_rounded;
  static const search = Icons.search_rounded;
  static const more = Icons.more_horiz_rounded;
  static const close = Icons.close_rounded;
  static const back = Icons.arrow_back;
  static const chevron = Icons.chevron_right_rounded;
  static const expand = Icons.expand_more_rounded;
  static const sort = Icons.sort_rounded;
  static const gridView = Icons.grid_view_rounded;
  static const listView = Icons.view_list_rounded;
  static const newFolder = Icons.create_new_folder_outlined;
  static const folder = Icons.folder_rounded;
  static const allFiles = Icons.all_inbox_rounded;
  static const favorite = Icons.star_outline_rounded;
  static const favoriteActive = Icons.star_rounded;
  static const bookmark = Icons.bookmark_outline;
  static const bookmarkActive = Icons.bookmark_rounded;
  static const move = Icons.drive_file_move_outline;
  static const copy = Icons.copy_rounded;
  static const share = Icons.ios_share_rounded;
  static const delete = Icons.delete_outline_rounded;
  static const rename = Icons.drive_file_rename_outline;
  static const open = Icons.open_in_new_rounded;
  static const info = Icons.info_outline_rounded;
  static const save = Icons.save_outlined;
  static const export = Icons.file_download_outlined;
  static const undo = Icons.undo_rounded;
  static const refresh = Icons.refresh_rounded;
  static const send = Icons.arrow_upward_rounded;
  static const swap = Icons.swap_horiz_rounded;
  static const history = Icons.history_rounded;
  static const textSize = Icons.format_size;
  static const check = Icons.check_rounded;
  static const checkboxOn = Icons.check_circle_rounded;
  static const checkboxOff = Icons.circle_outlined;

  // Features.
  static const translate = Icons.translate_rounded;
  static const summary = Icons.notes_rounded;
  static const chat = Icons.forum_rounded;
  static const ocr = Icons.text_snippet_rounded;
  static const tools = Icons.handyman_outlined;
  static const camera = Icons.photo_camera_outlined;
  static const photos = Icons.photo_library_outlined;
  static const pdf = Icons.picture_as_pdf_rounded;
  static const image = Icons.image_rounded;
  static const rotate = Icons.rotate_90_degrees_cw_outlined;
  static const crop = Icons.crop;
  static const addPage = Icons.add_photo_alternate_outlined;
  static const pages = Icons.auto_stories_outlined;
  static const contents = Icons.toc;
  static const annotate = Icons.edit_outlined;
  static const view = Icons.chrome_reader_mode_outlined;
  static const zoomIn = Icons.zoom_in;
  static const zoomOut = Icons.zoom_out;
  static const signature = Icons.draw_outlined;
  static const print = Icons.print_outlined;
  static const goToPage = Icons.low_priority;

  // Status.
  static const error = Icons.error_outline_rounded;
  static const warning = Icons.warning_amber_rounded;
  static const success = Icons.check_circle_outline_rounded;
  static const offline = Icons.cloud_off_rounded;
  static const quota = Icons.hourglass_empty;
  static const missingFile = Icons.link_off;
  static const lock = Icons.lock_outline;
  static const privacy = Icons.shield_outlined;
}
