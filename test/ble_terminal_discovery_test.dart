import 'dart:typed_data';

import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_transport.dart';

final _uart = Uuid.parse('6e400001-b5a3-f393-e0a9-e50e24dcca9e');

DiscoveredDevice _packet(
  String id, {
  String name = '',
  List<int>? data,
  Uuid? service,
  bool legacy = false,
  int rssi = -42,
  Connectable connectable = Connectable.available,
}) => DiscoveredDevice(
  id: id,
  name: name,
  rssi: rssi,
  serviceData: {if (data != null) service ?? _uart: Uint8List.fromList(data)},
  serviceUuids: [if (legacy) _uart],
  manufacturerData: Uint8List(0),
  connectable: connectable,
);

class _Scanner extends Fake implements FlutterReactiveBle {
  final packets = <DiscoveredDevice>[];

  @override
  Stream<DiscoveredDevice> scanForDevices({
    required List<Uuid> withServices,
    ScanMode scanMode = ScanMode.balanced,
    bool requireLocationServicesEnabled = true,
  }) => Stream.fromIterable(
    // Native filters inspect the advertised UUID list, not service data.
    packets.where(
      (p) => withServices.isEmpty || p.serviceUuids.any(withServices.contains),
    ),
  );
}

void main() {
  late _Scanner scanner;
  late ReactiveBleTerminalTransport transport;

  setUp(() {
    scanner = _Scanner();
    transport = ReactiveBleTerminalTransport(ble: scanner);
  });

  test(
    'joins both packet orders per peripheral and retains names on RSSI updates',
    () async {
      scanner.packets.addAll([
        _packet('a', name: 'LightOnOff'),
        _packet('b', data: [0, 0x11, 0x22, 0x33, 0x44, 0x56]),
        _packet('a', data: [0, 0x11, 0x22, 0x33, 0x44, 0x55]),
        _packet('b', name: 'LightOnOff'),
        _packet('a', rssi: -30),
        _packet(
          'ios-uuid',
          name: 'TempHumidityDoorElectric',
          data: [0xab, 0, 1, 0xd, 0xef, 0],
        ),
      ]);

      final devices = await transport.scan().toList();
      expect(devices.map((d) => (d.id, d.name, d.rssi)), [
        ('a', 'LightOnOff-001122334455', -42),
        ('b', 'LightOnOff-001122334456', -42),
        ('a', 'LightOnOff-001122334455', -30),
        ('ios-uuid', 'TempHumidityDoorElectric-ab00010def00', -42),
      ]);
    },
  );

  test(
    'ignores unrelated UART, wrong UUIDs, malformed payloads and fragments from other scans',
    () async {
      const mac = [0, 1, 2, 3, 4, 5];
      scanner.packets.addAll([
        _packet('other', name: 'Keyboard', legacy: true, data: mac),
        _packet('similar', name: 'Thermometer-Indoor', legacy: true),
        _packet('short', name: 'AMRmini', data: [0, 1, 2, 3, 4], legacy: true),
        _packet('long', name: 'AMRmini', data: [...mac, 6]),
        _packet(
          'wrong',
          name: 'AMRmini',
          data: mac,
          service: Uuid.parse('180f'),
        ),
        _packet(
          'beacon',
          name: 'AMRmini',
          data: mac,
          connectable: Connectable.unavailable,
        ),
        _packet('00:11:22:33:44:55', name: 'GeneratorMonitor'),
      ]);
      expect(await transport.scan().toList(), isEmpty);
      scanner.packets
        ..clear()
        ..add(_packet('00:11:22:33:44:55', data: mac));
      expect(await transport.scan().toList(), isEmpty);
    },
  );

  test(
    'keeps deployed names only with a matching legacy UART advertisement',
    () async {
      scanner.packets.addAll([
        _packet('unrelated', name: 'AMRmini-112233445566'),
        _packet('amr', legacy: true),
        _packet('amr', name: 'AMRmini-140-CBCB04-BLE'),
        _packet(
          'shortened',
          name: 'TempHumidityDoorEl-0123456789',
          legacy: true,
        ),
        _packet('gen', name: 'GeneratorMonitor-fcb4679224f0', legacy: true),
      ]);
      final devices = await transport.scan().toList();
      expect(devices.map((d) => d.name), [
        'AMRmini-140-CBCB04-BLE',
        'TempHumidityDoorEl-0123456789',
        'GeneratorMonitor-fcb4679224f0',
      ]);
    },
  );
}
