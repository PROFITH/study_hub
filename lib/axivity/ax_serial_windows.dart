import 'dart:convert';
import 'dart:io';

import 'package:serial_port_win32/serial_port_win32.dart';

import 'ax_device.dart';

/// The Axivity units on this Windows computer: each one is a USB serial
/// port (COM) with Microchip's vendor and product IDs, besides its drive.
class WindowsAxScanner implements AxScanner {
  /// USB VID_04D8 & PID_0057, the same for the AX3 and the AX6.
  static bool isAxivity(String hardwareId) {
    final h = hardwareId.toUpperCase();
    return h.contains('VID_04D8') && h.contains('PID_0057');
  }

  static AxScanner? create() => Platform.isWindows ? WindowsAxScanner() : null;

  @override
  Future<List<String>> ports() async {
    final out = <String>[];
    for (final info in SerialPort.getPortsWithFullMessages()) {
      if (isAxivity(info.hardwareID) || isAxivity(info.deviceInstanceId)) out.add(info.portName);
    }
    out.sort();
    return out;
  }

  @override
  Future<AxLink> open(String port) async {
    final serial = SerialPort(port, openNow: false, ReadIntervalTimeout: 1, ReadTotalTimeoutConstant: 2);
    try {
      await serial.open();
    } on Exception catch (e) {
      throw AxError('$port is busy (is OmGui open?): $e');
    }
    if (!serial.isOpened) throw AxError('$port could not be opened (is OmGui open?).');
    return _WindowsLink(serial);
  }
}

class _WindowsLink implements AxLink {
  final SerialPort port;
  _WindowsLink(this.port);

  @override
  Future<void> write(String text) async {
    final ok = await port.writeBytesFromString(text, includeZeroTerminator: false, timeout: 2000);
    if (!ok) throw const AxError('Could not write to the sensor.');
  }

  @override
  Future<String> read(Duration timeout) async {
    try {
      final bytes = await port.readBytes(4096, timeout: timeout);
      return latin1.decode(bytes, allowInvalid: true);
    } on Exception catch (e) {
      throw AxError('The sensor was unplugged or stopped answering: $e');
    }
  }

  @override
  Future<void> close() async {
    try {
      port.close();
    } on Exception {
      // Unplugged: nothing left to close.
    }
  }
}
