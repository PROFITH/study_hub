import 'dart:async';
import 'dart:typed_data';

/// The text line to and from one Axivity AX3 or AX6 over its USB serial
/// port. The Windows implementation is in `ax_serial_windows.dart`; tests
/// use a simulated device.
abstract class AxLink {
  Future<void> write(String text);

  /// What arrived since the last read, waiting up to [timeout] for
  /// something; empty if nothing came.
  Future<String> read(Duration timeout);
  Future<void> close();
}

/// Lists the Axivity units plugged in and opens their ports.
abstract class AxScanner {
  /// The serial ports of the Axivity units connected now (`COM7`).
  Future<List<String>> ports();
  Future<AxLink> open(String port);
}

class AxError implements Exception {
  final String message;
  const AxError(this.message);

  @override
  String toString() => message;
}

/// What the unit says of itself.
class AxIdentity {
  /// `AX3` or `AX6`.
  final String type;
  final int hardware;
  final int firmware;
  final int deviceId;
  const AxIdentity(this.type, this.hardware, this.firmware, this.deviceId);

  bool get hasGyro => type == 'AX6';
}

class AxBattery {
  final int percent;
  final int millivolts;
  final bool charged;
  const AxBattery(this.percent, this.millivolts, {this.charged = false});
}

/// Sampling rate, accelerometer range and, on an AX6, gyroscope range
/// (0 = accelerometer only).
class AxRate {
  final num hz;
  final int rangeG;
  final int gyroDps;
  const AxRate(this.hz, this.rangeG, {this.gyroDps = 0});

  static final rates = <num, int>{
    6.25: 6,
    12.5: 7,
    25: 8,
    50: 9,
    100: 10,
    200: 11,
    400: 12,
    800: 13,
    1600: 14,
    3200: 15,
  };
  static const ranges = <int, int>{16: 0x00, 8: 0x40, 4: 0x80, 2: 0xC0};
  static const gyroRanges = [250, 500, 1000, 2000];

  /// The rate code of the device's RATE command.
  int get code {
    final r = rates[hz];
    final g = ranges[rangeG];
    if (r == null) throw AxError('$hz Hz is not a rate of the Axivity sensors.');
    if (g == null) throw AxError('±$rangeG g is not a range of the Axivity sensors.');
    return r | g;
  }

  static AxRate fromCode(int code, {int gyroDps = 0}) {
    final hz = 3200 / (1 << (15 - (code & 0x0f)));
    return AxRate(hz == hz.roundToDouble() ? hz.toInt() : hz, 16 >> (code >> 6), gyroDps: gyroDps);
  }

  @override
  bool operator ==(Object other) =>
      other is AxRate && other.hz == hz && other.rangeG == rangeG && other.gyroDps == gyroDps;

  @override
  int get hashCode => Object.hash(hz, rangeG, gyroDps);

  @override
  String toString() => '$hz Hz ±$rangeG g${gyroDps > 0 ? ' gyro ±$gyroDps °/s' : ''}';
}

/// LED colours of the RATE-independent LED command (0bRGB).
class AxLed {
  static const off = 0;
  static const blue = 1;
  static const green = 2;
  static const cyan = 3;
  static const red = 4;
  static const magenta = 5;
  static const yellow = 6;
  static const white = 7;
}

/// A start or stop time of the device: a date and time, or always (0) or
/// never (-1).
sealed class AxWhen {
  const AxWhen();
}

class AxAt extends AxWhen {
  final DateTime time;
  const AxAt(this.time);

  @override
  bool operator ==(Object other) => other is AxAt && other.time == time;

  @override
  int get hashCode => time.hashCode;

  @override
  String toString() => formatAxTime(time);
}

class AxAlways extends AxWhen {
  const AxAlways();

  @override
  bool operator ==(Object other) => other is AxAlways;

  @override
  int get hashCode => 0;

  @override
  String toString() => '0';
}

class AxNever extends AxWhen {
  const AxNever();

  @override
  bool operator ==(Object other) => other is AxNever;

  @override
  int get hashCode => -1;

  @override
  String toString() => '-1';
}

/// `2026/12/30,08:00:00`, the device's own format, in the local time of
/// the computer (the sensor's clock has no time zone).
String formatAxTime(DateTime t) {
  String two(int n) => n.toString().padLeft(2, '0');
  return '${t.year}/${two(t.month)}/${two(t.day)},${two(t.hour)}:${two(t.minute)}:${two(t.second)}';
}

/// Reads `2026/12/30,08:00:00` (also with `-` and a space), `0` and `-1`.
AxWhen parseAxWhen(String text) {
  final t = text.trim();
  if (t == '0') return const AxAlways();
  if (t == '-1') return const AxNever();
  final m = RegExp(r'^(\d{4})[/-](\d{2})[/-](\d{2})[, T](\d{2}):(\d{2}):(\d{2})').firstMatch(t);
  if (m == null) throw AxError('Unexpected date from the sensor: "$t".');
  final d = DateTime(
    int.parse(m[1]!),
    int.parse(m[2]!),
    int.parse(m[3]!),
    int.parse(m[4]!),
    int.parse(m[5]!),
    int.parse(m[6]!),
  );
  if (d.year < 2000) return const AxAlways();
  if (d.year >= 2064) return const AxNever();
  return AxAt(d);
}

/// The commands of the AX3 and AX6 firmware (Open Movement's
/// "ax3-technical.md"), as their own configuration tools send them: the
/// web configurator (openmovement-axconfig) and libomapi, both under the
/// BSD 2-clause licence of Newcastle University.
class AxDevice {
  final AxLink link;

  /// How long to wait for one answer.
  final Duration timeout;
  String _buffer = '';

  AxDevice(this.link, {this.timeout = const Duration(seconds: 3)});

  /// Sends [command] and returns the lines received up to the one that
  /// starts with [answer] (included).
  Future<List<String>> command(String command, String answer, {Duration? wait}) async {
    final limit = DateTime.now().add(wait ?? timeout);
    _buffer = '';
    await link.write('\r\n$command\r\n');
    final lines = <String>[];
    while (true) {
      final left = limit.difference(DateTime.now());
      if (left <= Duration.zero) {
        throw AxError('The sensor did not answer "$command".');
      }
      _buffer += await link.read(left < const Duration(milliseconds: 60) ? left : const Duration(milliseconds: 60));
      while (true) {
        final eol = _buffer.indexOf('\n');
        if (eol < 0) break;
        final line = _buffer.substring(0, eol).trim();
        _buffer = _buffer.substring(eol + 1);
        if (line.isEmpty) continue;
        lines.add(line);
        if (line.toUpperCase().startsWith(answer.toUpperCase())) return lines;
        if (line.startsWith('ERROR')) throw AxError('The sensor refused "$command": $line');
      }
    }
  }

  /// The value after `=` in the last line of [command].
  Future<String> _value(String command, String answer, {Duration? wait}) async {
    final lines = await this.command(command, answer, wait: wait);
    final last = lines.last;
    return last.substring(last.indexOf('=') + 1).trim();
  }

  /// Tries [task] up to [tries] times, as the manufacturer's tools do: a
  /// command now and then gets lost on the USB line.
  static Future<T> retry<T>(Future<T> Function() task, {int tries = 3}) async {
    Object? last;
    for (var i = 0; i < tries; i++) {
      try {
        return await task();
      } on AxError catch (e) {
        last = e;
        await Future<void>.delayed(const Duration(milliseconds: 300));
      }
    }
    throw last!;
  }

  Future<AxIdentity> identity() async {
    // ID=<type>,<hardware>,<firmware>,<deviceId>; type CWA is an AX3.
    final parts = (await _value('ID', 'ID=')).split(',');
    if (parts.length < 4) throw AxError('Unexpected identity: ${parts.join(',')}');
    return AxIdentity(
      parts[0] == 'CWA' ? 'AX3' : parts[0],
      int.tryParse(parts[1]) ?? 0,
      int.tryParse(parts[2]) ?? 0,
      int.parse(parts[3]),
    );
  }

  Future<AxBattery> battery() async {
    // $BATT=718,4207,mV,98,1
    final parts = (await _value('SAMPLE 1', r'$BATT=')).split(',');
    return AxBattery(
      int.tryParse(parts.elementAtOrNull(3) ?? '') ?? 0,
      int.tryParse(parts.elementAtOrNull(1) ?? '') ?? 0,
      charged: parts.elementAtOrNull(4) == '1',
    );
  }

  Future<void> led(int colour) async {
    await _value('LED $colour', 'LED=');
  }

  Future<DateTime> time() async {
    final w = parseAxWhen(await _value('TIME', r'$TIME='));
    if (w is! AxAt) throw AxError('The sensor clock is not set.');
    return w.time;
  }

  /// Sets the sensor clock to [now] (the computer's local time).
  Future<void> setTime(DateTime now) async {
    final back = parseAxWhen(await _value('TIME ${formatAxTime(now)}', r'$TIME='));
    if (back is! AxAt || back.time.difference(now).abs() > const Duration(seconds: 2)) {
      throw AxError('The sensor clock did not take the time ($back).');
    }
  }

  Future<AxRate> rate() async {
    final parts = (await _value('RATE', 'RATE=')).split(',');
    return AxRate.fromCode(int.parse(parts[0]), gyroDps: int.tryParse(parts.elementAtOrNull(2) ?? '') ?? 0);
  }

  Future<void> setRate(AxRate rate, {required bool hasGyro}) async {
    if (rate.gyroDps > 0) {
      if (!hasGyro) throw const AxError('An AX3 has no gyroscope.');
      if (!AxRate.gyroRanges.contains(rate.gyroDps)) throw AxError('±${rate.gyroDps} °/s is not a gyroscope range.');
      if (rate.hz < 25) throw const AxError('With the gyroscope the rate must be at least 25 Hz.');
    }
    if (hasGyro && rate.hz > 1600) throw const AxError('The AX6 records up to 1600 Hz.');
    final code = rate.code;
    final parts = (await _value(rate.gyroDps > 0 ? 'RATE $code,${rate.gyroDps}' : 'RATE $code', 'RATE=')).split(',');
    if (int.tryParse(parts[0]) != code) throw AxError('The sensor did not take the rate (${parts.join(',')}).');
    if (rate.gyroDps > 0 && int.tryParse(parts.elementAtOrNull(2) ?? '') != rate.gyroDps) {
      throw AxError('The sensor did not take the gyroscope range (${parts.join(',')}).');
    }
  }

  Future<int> session() async => int.parse((await _value('SESSION', 'SESSION=')).split(',').first);

  Future<void> setSession(int id) async {
    if (id < 0 || id > 2147483647) throw AxError('$id is not a valid session ID.');
    final back = int.tryParse((await _value('SESSION $id', 'SESSION=')).split(',').first);
    if (back != id) throw AxError('The sensor did not take session ID $id.');
  }

  Future<void> setMaxSamples(int n) async {
    final back = int.tryParse((await _value('MAXSAMPLES $n', 'MAXSAMPLES=')).split(',').first);
    if (back != n) throw const AxError('The sensor did not take MAXSAMPLES.');
  }

  /// Flash the LED in green while recording (DEBUG 3) or not (DEBUG 0).
  Future<void> setFlash(bool flash) async {
    final value = flash ? 3 : 0;
    final back = int.tryParse((await _value('DEBUG $value', 'DEBUG=')).split(',').first);
    if (back != value) throw const AxError('The sensor did not take the LED setting.');
  }

  Future<AxWhen> start() async => parseAxWhen(await _value('HIBERNATE', 'HIBERNATE='));
  Future<AxWhen> stop() async => parseAxWhen(await _value('STOP', 'STOP='));

  Future<void> setStart(AxWhen when) async {
    final back = parseAxWhen(await _value('HIBERNATE $when', 'HIBERNATE='));
    if (back != when) throw AxError('The sensor did not take the start ($back, not $when).');
  }

  Future<void> setStop(AxWhen when) async {
    final back = parseAxWhen(await _value('STOP $when', 'STOP='));
    if (back != when) throw AxError('The sensor did not take the stop ($back, not $when).');
  }

  static const metadataChunks = 14;
  static const metadataChunkSize = 32;
  static const metadataSize = metadataChunks * metadataChunkSize;

  /// Writes the metadata (`_c=UGR&_s=RUN4HEALTH&_sc=R4H001…`) in the 14
  /// pieces of 32 characters of the ANNOTATE commands.
  Future<void> setMetadata(String metadata) async {
    if (metadata.length > metadataSize) {
      throw AxError('The metadata has ${metadata.length} characters; the sensor keeps $metadataSize.');
    }
    for (var i = 0; i < metadataChunks; i++) {
      final from = i * metadataChunkSize;
      final piece = from < metadata.length
          ? metadata.substring(from, (from + metadataChunkSize).clamp(0, metadata.length))
          : '';
      final n = i.toString().padLeft(2, '0');
      await retry(() async {
        final back = await _value('Annotate$n=$piece', 'ANNOTATE$n=');
        if (back.trim() != piece.trim()) throw AxError('The sensor did not take the metadata ($n).');
      });
    }
  }

  /// Writes the settings to the data file header after recreating the
  /// file system: everything recorded before is lost.
  Future<void> eraseAndCommit() async {
    await command('FORMAT QC', 'COMMIT', wait: const Duration(seconds: 30));
  }

  /// One 512-byte sector of the sensor's memory (READL hex dump).
  Future<Uint8List> readSector(int sector) async {
    final lines = await command('READL $sector\r\nECHO', 'ECHO=', wait: const Duration(seconds: 10));
    final out = Uint8List(512);
    var offset = 0;
    for (final raw in lines) {
      if (raw.startsWith('READL=') || raw.startsWith('OK') || raw.startsWith('ECHO=')) continue;
      final colon = raw.indexOf(':');
      if (colon < 0) continue;
      final at = int.tryParse(raw.substring(0, colon).trim(), radix: 16);
      if (at != offset) throw AxError('Unexpected sector offset in READL $sector.');
      final hex = raw.substring(colon + 1).replaceAll(' ', '');
      if (hex.length < 32) throw AxError('Short line in READL $sector.');
      for (var i = 0; i < 16; i++) {
        out[offset++] = int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16);
      }
      if (offset >= 512) break;
    }
    if (offset != 512) throw AxError('READL $sector returned $offset bytes, not 512.');
    return out;
  }
}
