import 'dart:async';

import 'package:collection/collection.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_reactive_ble/flutter_reactive_ble.dart';
import 'package:permission_handler/permission_handler.dart';

enum TerminalFailure {
  permissions,
  bluetoothOff,
  unsupported,
  locationDisabled,
  missingUart,
  connection,
  security,
  notifications,
  write,
  invalidInput,
  unlockTimeout,
  pairingFailed,
}

class TerminalException implements Exception {
  const TerminalException(this.failure);
  final TerminalFailure failure;
}

class TerminalBondingInProgress implements Exception {
  const TerminalBondingInProgress();
}

class TerminalDevice {
  const TerminalDevice({
    required this.id,
    required this.name,
    required this.rssi,
  });
  final String id;
  final String name;
  final int rssi;
}

abstract class BleTerminalTransport {
  Future<void> ready({bool requestPermissions = true});
  Stream<TerminalDevice> scan();
  Stream<bool> connect(String id);
  Future<void> discover(String id);
  Stream<List<int>> notifications();
  Future<void> secure();
  Future<void> negotiateMtu();
  int get payloadSize;
  Future<void> write(List<int> bytes);
}

class ReactiveBleTerminalTransport implements BleTerminalTransport {
  ReactiveBleTerminalTransport({FlutterReactiveBle? ble}) : _client = ble;

  static final service = Uuid.parse('6E400001-B5A3-F393-E0A9-E50E24DCCA9E');
  static final rx = Uuid.parse('6E400002-B5A3-F393-E0A9-E50E24DCCA9E');
  static final tx = Uuid.parse('6E400003-B5A3-F393-E0A9-E50E24DCCA9E');
  // Creating the plugin starts watching platform Bluetooth state. A dashboard
  // with a closed terminal must not initialize BLE or trigger an iOS prompt.
  FlutterReactiveBle? _client;
  FlutterReactiveBle get _ble => _client ??= FlutterReactiveBle();
  QualifiedCharacteristic? _rx;
  QualifiedCharacteristic? _tx;
  int _payloadSize = 20;
  int _connectionGeneration = 0;

  @override
  int get payloadSize => _payloadSize;

  @override
  Future<void> ready({bool requestPermissions = true}) async {
    if (kIsWeb ||
        !(defaultTargetPlatform == TargetPlatform.android ||
            defaultTargetPlatform == TargetPlatform.iOS)) {
      throw const TerminalException(TerminalFailure.unsupported);
    }
    List<Permission> permissions;
    if (defaultTargetPlatform == TargetPlatform.android) {
      final info = await DeviceInfoPlugin().androidInfo;
      permissions =
          info.version.sdkInt >= 31
              ? [Permission.bluetoothScan, Permission.bluetoothConnect]
              : [Permission.locationWhenInUse];
    } else {
      permissions = [Permission.bluetooth];
    }
    final granted =
        requestPermissions
            ? (await permissions.request()).values.every((s) => s.isGranted)
            : (await Future.wait(
              permissions.map((p) => p.status),
            )).every((s) => s.isGranted);
    if (!granted) {
      throw const TerminalException(TerminalFailure.permissions);
    }
    await _ble.initialize();
    final status =
        _ble.status == BleStatus.unknown
            ? await _ble.statusStream
                .firstWhere((s) => s != BleStatus.unknown)
                .timeout(const Duration(seconds: 5))
            : _ble.status;
    if (status != BleStatus.ready) {
      throw TerminalException(switch (status) {
        BleStatus.poweredOff => TerminalFailure.bluetoothOff,
        BleStatus.unsupported => TerminalFailure.unsupported,
        BleStatus.locationServicesDisabled => TerminalFailure.locationDisabled,
        _ => TerminalFailure.permissions,
      });
    }
  }

  @override
  Stream<TerminalDevice> scan() {
    // Platform 2.0.0 only puts UART in service *data* (0x21). A native service
    // list filter would discard its advertisements before Dart sees them.
    final scan = _TerminalScan();
    return _ble
        .scanForDevices(withServices: const [], scanMode: ScanMode.lowLatency)
        .transform(StreamTransformer.fromHandlers(handleData: scan.add));
  }

  @override
  Stream<bool> connect(String id) {
    _connectionGeneration++;
    _rx = null;
    _tx = null;
    _payloadSize = 20;
    return _ble
        .connectToDevice(
          id: id,
          servicesWithCharacteristicsToDiscover: {
            service: [rx, tx],
          },
          connectionTimeout: const Duration(seconds: 12),
        )
        .where(
          (s) =>
              s.connectionState == DeviceConnectionState.connected ||
              s.connectionState == DeviceConnectionState.disconnected,
        )
        .map((s) => s.connectionState == DeviceConnectionState.connected);
  }

  @override
  Future<void> discover(String id) async {
    final generation = _connectionGeneration;
    final List<Service> services;
    try {
      await _ble.discoverAllServices(id);
      if (generation != _connectionGeneration) {
        throw StateError('Session ended');
      }
      services = await _ble.getDiscoveredServices(id);
    } on PlatformException catch (error) {
      if (defaultTargetPlatform == TargetPlatform.android &&
          error.code == 'service_discovery_failure' &&
          error.message?.contains('Bonding is in progress') == true) {
        throw const TerminalBondingInProgress();
      }
      rethrow;
    }
    if (generation != _connectionGeneration) throw StateError('Session ended');
    final uart = services.firstWhereOrNull((s) => s.id == service);
    final input = uart?.characteristics.firstWhereOrNull((c) => c.id == rx);
    final output = uart?.characteristics.firstWhereOrNull((c) => c.id == tx);
    if (input == null ||
        output == null ||
        !output.isNotifiable ||
        !output.isReadable ||
        !input.isWritableWithResponse) {
      throw const TerminalException(TerminalFailure.missingUart);
    }
    _rx = QualifiedCharacteristic(
      deviceId: id,
      serviceId: service,
      characteristicId: rx,
    );
    _tx = QualifiedCharacteristic(
      deviceId: id,
      serviceId: service,
      characteristicId: tx,
    );
  }

  @override
  Stream<List<int>> notifications() => _ble.subscribeToCharacteristic(_tx!);

  @override
  Future<void> secure() async {
    // RX requires authenticated access. An acknowledged empty GATT write
    // triggers native pairing without adding any UART characters or commands.
    // On iOS a TX read can be satisfied by an unrelated notification, so it
    // cannot reliably establish authenticated access while subscribed.
    await _ble.writeCharacteristicWithResponse(_rx!, value: const []);
  }

  @override
  Future<void> negotiateMtu() async {
    final generation = _connectionGeneration;
    final mtu = await _ble.requestMtu(deviceId: _rx!.deviceId, mtu: 185);
    if (generation != _connectionGeneration) return;
    _payloadSize = (mtu - 3).clamp(1, 180);
  }

  @override
  Future<void> write(List<int> bytes) =>
      _ble.writeCharacteristicWithResponse(_rx!, value: bytes);
}

// The OS can report the primary advertisement and scan response together or
// separately, in either order. Never combine fields across peripherals or scans.
class _TerminalScan {
  // Networked products in ThingsboardESP32/platformio.ini (platform 2.0.0).
  // Nordic UART alone is also advertised by unrelated BLE peripherals.
  static const _products = {
    'AMRmini',
    'AirConditionerControlIR',
    'AirCurtain',
    'AirQuality',
    'BasketModule',
    'BoilerThermostat',
    'ChillerMonitoring',
    'EnergyQuality',
    'EnergyUPS',
    'GSMTest',
    'GeneratorMonitor',
    'KitchenPlus',
    'LightButton',
    'LightOnOff',
    'MonoCoolWiFi',
    'PeopleCounter',
    'SmokeAlarm',
    'SocketOnOff',
    'TempHumidityDoorElectric',
    'TempHumidityDoorRoom',
    'TendirThermostat',
    'Thermometer',
    'WallThermostat',
  };
  // Early releases used unpadded hexadecimal MAC bytes and an optional -BLE.
  static final _legacyRegistration = RegExp(
    r'^([A-Za-z0-9]+)-(?:[0-9]+-)?[0-9a-fA-F]{6,12}(?:-BLE)?$',
  );

  final _names = <String, String>{};
  final _macs = <String, String>{};
  final _legacyUart = <String>{};

  void add(DiscoveredDevice packet, EventSink<TerminalDevice> results) {
    final id = packet.id;
    if (id.isEmpty || packet.connectable == Connectable.unavailable) return;

    final uart = ReactiveBleTerminalTransport.service;
    final bytes = packet.serviceData[uart];
    if (bytes != null && bytes.length == 6) {
      _macs[id] = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    }
    if (bytes == null && packet.serviceUuids.contains(uart)) {
      _legacyUart.add(id);
    }

    final name = packet.name;
    if (_products.contains(name)) {
      _names[id] = name;
    } else if (!_products.contains(_names[id]) && _legacyName(name)) {
      _names[id] = name;
    }

    final localName = _names[id];
    if (localName == null) return;
    final mac = _macs[id];
    final String displayName;
    if (mac != null && _products.contains(localName)) {
      displayName = '$localName-$mac';
    } else if (_legacyUart.contains(id)) {
      displayName = localName;
    } else {
      return;
    }
    results.add(TerminalDevice(id: id, name: displayName, rssi: packet.rssi));
  }

  bool _legacyName(String name) {
    final product = _legacyRegistration.firstMatch(name)?.group(1);
    if (product == null) return false;
    // Earlier firmware shortened long products to leave room for "-<MAC>"
    // in the 31-byte GAP name. The scan response can truncate the MAC too.
    return _products.contains(product) ||
        (product.length == 18 && _products.any((p) => p.startsWith(product)));
  }
}
