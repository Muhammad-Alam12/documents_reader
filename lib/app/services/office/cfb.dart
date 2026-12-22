import 'dart:typed_data';

/// Minimal reader for OLE2 / Compound File Binary containers, the wrapper
/// around legacy Office files (.xls, .ppt, .doc). Pure Dart, read only.
///
/// Only what the legacy viewers need: list the streams and read one by
/// name. Handles 512- and 4096-byte sectors, DIFAT chains and the mini
/// stream. Throws [FormatException] for anything that is not a CFB file.
class CfbFile {
  CfbFile._(this._b, this._sectorSize, this._miniSectorSize, this._cutoff);

  static const _magic = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1];
  static const _endOfChain = 0xFFFFFFFE;
  static const _free = 0xFFFFFFFF;

  final Uint8List _b;
  final int _sectorSize;
  final int _miniSectorSize;
  final int _cutoff;
  late final List<int> _fat;
  late final List<int> _miniFat;
  late final List<CfbEntry> entries;
  Uint8List? _miniStream;

  static bool isCfb(List<int> bytes) {
    if (bytes.length < 512) return false;
    for (var i = 0; i < 8; i++) {
      if (bytes[i] != _magic[i]) return false;
    }
    return true;
  }

  factory CfbFile.parse(List<int> input) {
    final b = input is Uint8List ? input : Uint8List.fromList(input);
    if (!isCfb(b)) throw const FormatException('Not an OLE2 compound file');
    final bd = ByteData.sublistView(b);
    final sectorShift = bd.getUint16(30, Endian.little);
    final miniShift = bd.getUint16(32, Endian.little);
    if (sectorShift < 7 || sectorShift > 16 || miniShift > sectorShift) {
      throw const FormatException('Bad compound file header');
    }
    final f = CfbFile._(
      b,
      1 << sectorShift,
      1 << miniShift,
      bd.getUint32(56, Endian.little),
    );
    f._load(bd);
    return f;
  }

  int _offset(int sector) => (sector + 1) * _sectorSize;

  int _u32(int off) =>
      off + 4 > _b.length
          ? _free
          : ByteData.sublistView(_b).getUint32(off, Endian.little);

  void _load(ByteData bd) {
    final numFatSectors = bd.getUint32(44, Endian.little);
    final firstDir = bd.getUint32(48, Endian.little);
    final firstMiniFat = bd.getUint32(60, Endian.little);
    final numMiniFat = bd.getUint32(64, Endian.little);
    var difatSector = bd.getUint32(68, Endian.little);
    final numDifat = bd.getUint32(72, Endian.little);

    // DIFAT: 109 entries in the header, then a chain of DIFAT sectors.
    final fatSectors = <int>[];
    for (var i = 0; i < 109 && fatSectors.length < numFatSectors; i++) {
      final s = bd.getUint32(76 + i * 4, Endian.little);
      if (s == _free || s == _endOfChain) continue;
      fatSectors.add(s);
    }
    final perSector = _sectorSize ~/ 4;
    var guard = 0;
    while (difatSector != _endOfChain &&
        difatSector != _free &&
        guard++ < numDifat + 1 &&
        fatSectors.length < numFatSectors) {
      final base = _offset(difatSector);
      for (var i = 0; i < perSector - 1; i++) {
        final s = _u32(base + i * 4);
        if (s != _free && s != _endOfChain) fatSectors.add(s);
      }
      difatSector = _u32(base + (perSector - 1) * 4);
    }

    _fat = <int>[];
    for (final s in fatSectors) {
      final base = _offset(s);
      for (var i = 0; i < perSector; i++) {
        _fat.add(_u32(base + i * 4));
      }
    }

    final dir = _readChain(firstDir, _fat, _sectorSize, null);
    entries = <CfbEntry>[];
    final dd = ByteData.sublistView(dir);
    for (var off = 0; off + 128 <= dir.length; off += 128) {
      final nameLen = dd.getUint16(off + 64, Endian.little);
      final type = dir[off + 66];
      final chars = <int>[];
      for (var i = 0; i + 1 < nameLen - 2 && i < 64; i += 2) {
        chars.add(dd.getUint16(off + i, Endian.little));
      }
      entries.add(
        CfbEntry(
          String.fromCharCodes(chars),
          type,
          dd.getUint32(off + 116, Endian.little),
          // Version 3 files only use the low 32 bits of the size.
          dd.getUint32(off + 120, Endian.little),
        ),
      );
    }

    _miniFat =
        numMiniFat == 0 || firstMiniFat == _endOfChain
            ? const []
            : () {
              final raw = _readChain(firstMiniFat, _fat, _sectorSize, null);
              final rd = ByteData.sublistView(raw);
              return [
                for (var i = 0; i + 4 <= raw.length; i += 4)
                  rd.getUint32(i, Endian.little),
              ];
            }();
  }

  Uint8List _readChain(int start, List<int> fat, int size, int? limit) {
    final out = BytesBuilder(copy: false);
    var s = start;
    var guard = 0;
    final maxSectors = fat.length + 1;
    while (s != _endOfChain && s != _free && s < fat.length + 1) {
      if (guard++ > maxSectors) break; // cycle in a broken file
      final off = _offset(s);
      if (off >= _b.length) break;
      final end = (off + size).clamp(0, _b.length);
      out.add(Uint8List.sublistView(_b, off, end));
      if (limit != null && out.length >= limit) break;
      if (s >= fat.length) break;
      s = fat[s];
    }
    final bytes = out.takeBytes();
    return limit != null && bytes.length > limit
        ? Uint8List.sublistView(bytes, 0, limit)
        : bytes;
  }

  Uint8List _readMini(int start, int size) {
    final root = entries.isEmpty ? null : entries.first;
    _miniStream ??=
        root == null
            ? Uint8List(0)
            : _readChain(root.start, _fat, _sectorSize, root.size);
    final ms = _miniStream!;
    final out = BytesBuilder(copy: false);
    var s = start;
    var guard = 0;
    while (s != _endOfChain && s != _free && s < _miniFat.length + 1) {
      if (guard++ > _miniFat.length + 1) break;
      final off = s * _miniSectorSize;
      if (off >= ms.length) break;
      out.add(
        Uint8List.sublistView(
          ms,
          off,
          (off + _miniSectorSize).clamp(0, ms.length),
        ),
      );
      if (out.length >= size || s >= _miniFat.length) break;
      s = _miniFat[s];
    }
    final b = out.takeBytes();
    return b.length > size ? Uint8List.sublistView(b, 0, size) : b;
  }

  /// The stream named [name] (case-insensitive), or null.
  Uint8List? stream(String name) {
    final lower = name.toLowerCase();
    for (final e in entries) {
      if (e.type != 2 || e.name.toLowerCase() != lower) continue;
      if (e.size < _cutoff) return _readMini(e.start, e.size);
      return _readChain(e.start, _fat, _sectorSize, e.size);
    }
    return null;
  }

  List<String> get streamNames => [
    for (final e in entries)
      if (e.type == 2) e.name,
  ];
}

class CfbEntry {
  final String name;

  /// 1 storage, 2 stream, 5 root.
  final int type;
  final int start;
  final int size;
  const CfbEntry(this.name, this.type, this.start, this.size);
}
