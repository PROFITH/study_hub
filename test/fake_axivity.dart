import 'dart:typed_data';

import 'package:study_hub/axivity/ax_device.dart';

/// A simulated AX3 or AX6 that answers the firmware commands study_hub
/// sends, with a small FAT16 memory holding CWA-DATA.CWA.
class FakeAx {
  final String type;
  final int deviceId;
  int battery;

  int session = 0;
  int rateCode = 0x4a;
  int gyro = 0;
  int debug = 0;
  String start = '-1';
  String stop = '0';
  final List<String> annotate = List.filled(14, '');
  DateTime? clock;
  int led = 0;

  /// Length of CWA-DATA.CWA: 1024 = header only, more = recorded data.
  int fileLength = 1024;
  Uint8List header = Uint8List(1024);

  /// Commands received, in order.
  final List<String> log = [];

  /// A command that never answers (to test time-outs).
  String? mute;

  FakeAx(this.type, this.deviceId, {this.battery = 98});

  static const _first = 1, _perCluster = 8, _reserved = 1, _perFat = 4, _rootEntries = 512;
  static const _rootSector = _first + _reserved + _perFat; // 6
  static const _fileArea = _rootSector + (32 * _rootEntries) ~/ 512; // 38

  /// Gives it an old recording of [bytes] after the header, of [subject].
  void record({required int bytes, String subject = 'R4H009', int sessionId = 9}) {
    session = sessionId;
    annotate.fillRange(0, 14, '');
    annotate[0] = '_sc=$subject&_p=D0%20left%20ankle';
    start = '2026/12/01,08:00:00';
    stop = '2026/12/01,16:00:00';
    _writeHeader();
    fileLength = 1024 + bytes;
  }

  Uint8List sector(int n) {
    final s = Uint8List(512);
    final v = ByteData.sublistView(s);
    if (n == 0) {
      v.setUint32(454, _first, Endian.little);
      v.setUint32(458, 200000, Endian.little);
      s[510] = 0x55;
      s[511] = 0xAA;
    } else if (n == _first) {
      v.setUint16(11, 512, Endian.little);
      s[13] = _perCluster;
      v.setUint16(14, _reserved, Endian.little);
      s[16] = 1;
      v.setUint16(17, _rootEntries, Endian.little);
      v.setUint16(22, _perFat, Endian.little);
    } else if (n == _rootSector) {
      s.setRange(0, 11, 'CWA-DATACWA'.codeUnits);
      v.setUint16(26, 2, Endian.little);
      v.setUint32(28, fileLength, Endian.little);
    } else if (n == _fileArea || n == _fileArea + 1) {
      s.setRange(0, 512, header, (n - _fileArea) * 512);
    }
    return s;
  }

  static int _pack(String when) {
    if (when == '0') return 0;
    if (when == '-1') return 0xffffffff;
    final t = (parseAxWhen(when) as AxAt).time;
    return ((t.year - 2000) << 26) | (t.month << 22) | (t.day << 17) | (t.hour << 12) | (t.minute << 6) | t.second;
  }

  void _writeHeader() {
    header = Uint8List(1024)..fillRange(0, 1024, 0xff);
    final v = ByteData.sublistView(header);
    header[0] = 0x4D;
    header[1] = 0x44;
    v.setUint16(2, 1020, Endian.little);
    header[4] = type == 'AX6' ? 0x64 : 0x17;
    v.setUint16(5, deviceId & 0xffff, Endian.little);
    v.setUint32(7, session, Endian.little);
    v.setUint16(11, deviceId >> 16, Endian.little);
    v.setUint32(13, _pack(start), Endian.little);
    v.setUint32(17, _pack(stop), Endian.little);
    header[26] = debug == 3 ? 1 : 0;
    header[36] = rateCode;
    final meta = annotate.map((a) => a.padRight(32)).join();
    header.setRange(64, 64 + 448, meta.codeUnits);
  }

  static String _hex(Uint8List s) {
    final out = StringBuffer();
    for (var o = 0; o < 512; o += 16) {
      out.write('${o.toRadixString(16).padLeft(4, '0')}: ');
      for (var i = 0; i < 16; i++) {
        out.write('${s[o + i].toRadixString(16).padLeft(2, '0')} ');
      }
      out.write(' ................\r\n');
    }
    return out.toString();
  }

  /// The answer to one line sent by the computer.
  String answer(String line) {
    final cmd = line.trim();
    if (cmd.isEmpty) return '';
    log.add(cmd);
    if (mute != null && cmd.startsWith(mute!)) return '';
    final up = cmd.toUpperCase();
    final arg = cmd.contains(' ') ? cmd.substring(cmd.indexOf(' ') + 1).trim() : '';
    if (up == 'ID') return 'ID=${type == 'AX6' ? 'AX6' : 'CWA'},17,45,$deviceId\r\n';
    if (up == 'SAMPLE 1') return '\$BATT=718,4100,mV,$battery,0\r\n';
    if (up.startsWith('LED')) {
      led = int.parse(arg);
      return 'LED=$led\r\n';
    }
    if (up.startsWith('TIME')) {
      if (arg.isNotEmpty) clock = (parseAxWhen(arg) as AxAt).time;
      return '\$TIME=${formatAxTime(clock ?? DateTime(2026, 1, 1))}\r\n';
    }
    if (up.startsWith('RATE')) {
      if (arg.isNotEmpty) {
        final parts = arg.split(',');
        rateCode = int.parse(parts[0]);
        gyro = parts.length > 1 ? int.parse(parts[1]) : 0;
      }
      final hz = 3200 ~/ (1 << (15 - (rateCode & 0x0f)));
      return 'RATE=$rateCode,$hz${type == 'AX6' ? ',$gyro' : ''}\r\n';
    }
    if (up.startsWith('SESSION')) {
      if (arg.isNotEmpty) session = int.parse(arg);
      return 'SESSION=$session\r\n';
    }
    if (up.startsWith('MAXSAMPLES')) return 'MAXSAMPLES=${arg.isEmpty ? 0 : arg}\r\n';
    if (up.startsWith('DEBUG')) {
      if (arg.isNotEmpty) debug = int.parse(arg);
      return 'DEBUG=$debug\r\n';
    }
    if (up.startsWith('HIBERNATE')) {
      if (arg.isNotEmpty) start = arg;
      return 'HIBERNATE=$start\r\n';
    }
    if (up.startsWith('STOP')) {
      if (arg.isNotEmpty) stop = arg;
      return 'STOP=$stop\r\n';
    }
    final ann = RegExp(r'^ANNOTATE(\d\d)(=(.*))?$', caseSensitive: false).firstMatch(cmd);
    if (ann != null) {
      final i = int.parse(ann[1]!);
      if (ann[2] != null) annotate[i] = ann[3]!;
      return 'ANNOTATE${ann[1]}=${annotate[i]}\r\n';
    }
    if (up.startsWith('FORMAT')) {
      fileLength = 1024;
      _writeHeader();
      return 'COMMIT\r\n';
    }
    if (up.startsWith('READL')) return 'READL=$arg\r\n${_hex(sector(int.parse(arg)))}OK\r\n';
    if (up == 'ECHO') return 'ECHO=\r\n';
    return 'ERROR: unknown command\r\n';
  }

  /// The settings as a recording would store them.
  String get metadata => annotate.join().trim();
}

class _FakeLink implements AxLink {
  final FakeAx unit;
  final StringBuffer _out = StringBuffer();
  String _pending = '';
  bool closed = false;
  _FakeLink(this.unit);

  @override
  Future<void> write(String text) async {
    _pending += text;
    while (true) {
      final eol = _pending.indexOf('\n');
      if (eol < 0) break;
      final line = _pending.substring(0, eol).replaceAll('\r', '');
      _pending = _pending.substring(eol + 1);
      _out.write(unit.answer(line));
    }
  }

  @override
  Future<String> read(Duration timeout) async {
    if (_out.isEmpty) {
      await Future<void>.delayed(const Duration(milliseconds: 1));
      return '';
    }
    final s = _out.toString();
    _out.clear();
    return s;
  }

  @override
  Future<void> close() async => closed = true;
}

/// Units "plugged in" by port; tests add and remove them between scans.
class FakeScanner implements AxScanner {
  final Map<String, FakeAx> plugged = {};

  @override
  Future<List<String>> ports() async => plugged.keys.toList()..sort();

  @override
  Future<AxLink> open(String port) async {
    final u = plugged[port];
    if (u == null) throw AxError('$port is not there');
    return _FakeLink(u);
  }
}
