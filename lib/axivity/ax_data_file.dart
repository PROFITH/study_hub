import 'dart:typed_data';

import 'ax_device.dart';

/// What the sensor's data file (`CWA-DATA.CWA`) holds: its length and its
/// 1024-byte header, read over the serial port so the Windows drive letter
/// is not needed. Same steps as the manufacturer's web configurator: the
/// MBR, the FAT boot sector, the root folder and the first sectors of the
/// file.
class AxDataFile {
  final int length;

  /// The first 1024 bytes (header), or fewer if the file is shorter.
  final Uint8List header;

  const AxDataFile(this.length, this.header);

  /// The header and nothing recorded yet: a cleared or just programmed unit.
  static const headerSize = 1024;

  /// Bytes of recorded data after the header.
  int get dataBytes => length > headerSize ? length - headerSize : 0;

  /// More than the header: there is a recording on it.
  bool get hasData => dataBytes > 0;

  AxHeader? get parsed => AxHeader.tryParse(header);

  static Future<AxDataFile> read(AxDevice device) async {
    final mbr = await device.readSector(0);
    final mbrView = ByteData.sublistView(mbr);
    if (mbr[510] != 0x55 || mbr[511] != 0xAA) throw const AxError('The sensor memory has no valid MBR.');
    final first = mbrView.getUint32(454, Endian.little);
    final sectorCount = mbrView.getUint32(458, Endian.little);

    final boot = ByteData.sublistView(await device.readSector(first));
    final sectorSize = boot.getUint16(11, Endian.little);
    if (sectorSize != 512) throw AxError('Unexpected sector size $sectorSize.');
    final perCluster = boot.getUint8(13);
    final reserved = boot.getUint16(14, Endian.little);
    final fats = boot.getUint8(16);
    final rootEntries = boot.getUint16(17, Endian.little);
    final perFat = boot.getUint16(22, Endian.little);
    if (perCluster == 0 || fats < 1 || fats > 2 || rootEntries == 0) {
      throw const AxError('The sensor file system is not the expected one.');
    }
    var rootSector = first + reserved + fats * perFat;
    final fileArea = rootSector + (32 * rootEntries) ~/ 512;
    final clusters = ((sectorCount - first) / perCluster).ceil();
    if (clusters >= 65525) rootSector = fileArea; // FAT32, as the web configurator does

    // The data file is among the first 16 entries of the root folder.
    final root = await device.readSector(rootSector);
    const name =
        'CWA-DATA'
        'CWA';
    for (var i = 0; i < 16; i++) {
      final o = 32 * i;
      if (String.fromCharCodes(root.sublist(o, o + 11)) != name) continue;
      final entry = ByteData.sublistView(root, o, o + 32);
      final cluster = entry.getUint16(26, Endian.little);
      final length = entry.getUint32(28, Endian.little);
      // The header fits in the first cluster (16 or 32 kB).
      final start = fileArea + (cluster - 2) * perCluster;
      final take = length < headerSize ? (length + 511) ~/ 512 : 2;
      final bytes = BytesBuilder();
      for (var s = 0; s < take; s++) {
        bytes.add(await device.readSector(start + s));
      }
      final all = bytes.takeBytes();
      return AxDataFile(length, Uint8List.sublistView(all, 0, length < headerSize ? length : headerSize));
    }
    return AxDataFile(0, Uint8List(0));
  }
}

/// The fields of a CWA header (Open Movement's `cwa_header_t`) that tell
/// whose recording it is.
class AxHeader {
  final int deviceId;
  final int sessionId;
  final AxWhen start;
  final AxWhen stop;
  final String metadata;

  const AxHeader({
    required this.deviceId,
    required this.sessionId,
    required this.start,
    required this.stop,
    required this.metadata,
  });

  static AxHeader? tryParse(Uint8List bytes) {
    if (bytes.length < 512 || bytes[0] != 0x4D || bytes[1] != 0x44) return null; // "MD"
    final v = ByteData.sublistView(bytes);
    var upper = v.getUint16(11, Endian.little);
    if (upper == 0xffff) upper = 0;
    final meta = String.fromCharCodes(bytes.sublist(64, 512).where((b) => b != 0x00 && b != 0xff)).trimRight();
    return AxHeader(
      deviceId: (upper << 16) | v.getUint16(5, Endian.little),
      sessionId: v.getUint32(7, Endian.little),
      start: _timestamp(v.getUint32(13, Endian.little)),
      stop: _timestamp(v.getUint32(17, Endian.little)),
      metadata: meta,
    );
  }

  /// One metadata value (`_sc` → `R4H001`), URL-decoded.
  String? value(String key) => parseAxMetadata(metadata)[key];

  /// CWA timestamps pack the local date and time in 32 bits
  /// (YYYYYYMM MMDDDDDh hhhhmmmm mmssssss, year since 2000).
  static AxWhen _timestamp(int t) {
    if (t == 0) return const AxAlways();
    if (t == 0xffffffff) return const AxNever();
    final year = ((t >> 26) & 0x3f) + 2000;
    final month = (t >> 22) & 0x0f;
    final day = (t >> 17) & 0x1f;
    final hour = (t >> 12) & 0x1f;
    final minute = (t >> 6) & 0x3f;
    final second = t & 0x3f;
    return AxAt(DateTime(year, month, day, hour, minute, second));
  }
}

/// `_c=UGR&_sc=R4H001` → {_c: UGR, _sc: R4H001}.
Map<String, String> parseAxMetadata(String text) {
  var t = text.trim();
  if (t.startsWith('?')) t = t.substring(1);
  final out = <String, String>{};
  for (final pair in t.split('&')) {
    if (pair.isEmpty) continue;
    final eq = pair.indexOf('=');
    String dec(String s) {
      try {
        return Uri.decodeQueryComponent(s);
      } on ArgumentError {
        return s;
      }
    }

    if (eq < 0) {
      out[dec(pair)] = '';
    } else {
      out[dec(pair.substring(0, eq))] = dec(pair.substring(eq + 1));
    }
  }
  return out;
}

/// {_c: UGR, _p: left ankle} → `_c=UGR&_p=left%20ankle` (empty values
/// left out).
String formatAxMetadata(Map<String, String> values) => [
  for (final e in values.entries)
    if (e.value.trim().isNotEmpty) '${Uri.encodeComponent(e.key)}=${Uri.encodeComponent(e.value.trim())}',
].join('&');
