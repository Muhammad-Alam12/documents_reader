import 'package:archive/archive.dart';

/// Opens the zip of an OOXML / ODF / EPUB file, tolerating what some
/// writers produce: Windows separators ("xl\worksheets\sheet1.xml"), a
/// leading "/", and part names in another letter case than the spec's
/// ("xl/sharedstrings.xml"). Look-ups by name are exact first, then
/// case-insensitive.
class OfficeArchive extends Archive {
  final _lower = <String, ArchiveFile>{};

  OfficeArchive._();

  factory OfficeArchive.decode(List<int> bytes) {
    final src = ZipDecoder().decodeBytes(bytes);
    final out = OfficeArchive._();
    for (final f in src.files) {
      var n = f.name.replaceAll('\\', '/');
      while (n.startsWith('/')) {
        n = n.substring(1);
      }
      f.name = n;
      out.add(f);
      out._lower.putIfAbsent(n.toLowerCase(), () => f);
    }
    return out;
  }

  @override
  ArchiveFile? find(String name) =>
      super.find(name) ?? _lower[name.toLowerCase()];
}
