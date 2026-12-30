import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_transport.dart';
import 'package:thingsboard_app/modules/ble_terminal/terminal_parser.dart';
import 'package:thingsboard_app/modules/ble_terminal/terminal_writer.dart';

enum TerminalPhase {
  disconnected,
  scanning,
  connecting,
  reconnecting,
  securing,
  locked,
  unlocked,
  error,
}

class BleTerminalState {
  const BleTerminalState({
    this.phase = TerminalPhase.disconnected,
    this.devices = const [],
    this.lastDevice,
    this.reconnectAttempt = 0,
    this.transcript = '',
    this.textRuns = const [],
    this.history = const [],
    this.failure,
    this.busy = false,
    this.invalidPasskey = false,
  });

  final TerminalPhase phase;
  final List<TerminalDevice> devices;
  final TerminalDevice? lastDevice;
  final int reconnectAttempt;
  final String transcript;
  final List<TerminalTextRun> textRuns;
  final List<String> history;
  final TerminalFailure? failure;
  final bool busy;
  final bool invalidPasskey;

  TerminalDevice? get device => switch (phase) {
    TerminalPhase.disconnected ||
    TerminalPhase.scanning ||
    TerminalPhase.error => null,
    _ => lastDevice,
  };

  BleTerminalState copyWith({
    TerminalPhase? phase,
    List<TerminalDevice>? devices,
    TerminalDevice? device,
    int? reconnectAttempt,
    String? transcript,
    List<TerminalTextRun>? textRuns,
    List<String>? history,
    TerminalFailure? failure,
    bool? busy,
    bool? invalidPasskey,
    bool clearFailure = false,
  }) => BleTerminalState(
    phase: phase ?? this.phase,
    devices: devices ?? this.devices,
    lastDevice: device ?? lastDevice,
    reconnectAttempt: reconnectAttempt ?? this.reconnectAttempt,
    transcript: transcript ?? this.transcript,
    textRuns: textRuns ?? this.textRuns,
    history: history ?? this.history,
    failure: clearFailure ? null : failure ?? this.failure,
    busy: busy ?? this.busy,
    invalidPasskey: invalidPasskey ?? this.invalidPasskey,
  );
}

class BleTerminalSession extends Cubit<BleTerminalState> {
  BleTerminalSession(
    this.transport, {
    String terminalPasskey = configuredPasskey,
    Duration securityTimeout = const Duration(seconds: 28),
    Duration unlockTimeout = const Duration(seconds: 10),
  }) : _terminalPasskey = terminalPasskey,
       _securityTimeout = securityTimeout,
       _unlockTimeout = unlockTimeout,
       super(const BleTerminalState()) {
    _writer = TerminalWriter(
      write: transport.write,
      payloadSize: () => transport.payloadSize,
    );
  }

  static const configuredPasskey = String.fromEnvironment('bleTerminalPasskey');
  static final _sixDigits = RegExp(r'^[0-9]{6}$');
  // Give native GATT teardown time to finish, then cover a peripheral reboot
  // even when the OS immediately rejects connections to an offline device.
  static const _reconnectDelays = [
    Duration(milliseconds: 500),
    Duration(seconds: 1),
    Duration(seconds: 2),
    Duration(seconds: 4),
    Duration(seconds: 8),
  ];
  static int get maxReconnectAttempts => _reconnectDelays.length;

  final BleTerminalTransport transport;
  final String _terminalPasskey;
  final Duration _securityTimeout;
  final Duration _unlockTimeout;
  final TerminalParser _parser = TerminalParser();
  late final TerminalWriter _writer;
  // Cancelled via captured subscriptions in stopScan/disconnect/close.
  // ignore: cancel_subscriptions
  StreamSubscription<TerminalDevice>? _scan;
  // ignore: cancel_subscriptions
  StreamSubscription<bool>? _connection;
  StreamSubscription<String>? _notifications;
  Timer? _deadline;
  Timer? _reconnectTimer;
  bool _reconnectPending = false;
  bool _foreground = true;
  int _epoch = 0;
  bool _notificationFailed = false;
  bool _closing = false;
  Future<bool>? _linkCleanup;

  bool _current(int epoch) => !_closing && !isClosed && epoch == _epoch;

  void setForeground(bool foreground) {
    if (_closing || _foreground == foreground) return;
    _foreground = foreground;
    if (foreground) {
      _scheduleReconnect();
    } else {
      _reconnectTimer?.cancel();
      _reconnectTimer = null;
      unawaited(stopScan());
    }
  }

  Future<void> scan() async {
    if (_closing || state.device != null) return;
    final cleanup = disconnect();
    final epoch = _epoch;
    await cleanup;
    if (!_current(epoch) ||
        !_foreground ||
        state.phase == TerminalPhase.error) {
      return;
    }
    emit(
      state.copyWith(
        phase: TerminalPhase.scanning,
        devices: [],
        clearFailure: true,
      ),
    );
    try {
      await transport.ready();
      if (!_current(epoch)) return;
      final devices = <String, TerminalDevice>{};
      _scan = transport.scan().listen(
        (device) {
          if (!_current(epoch)) return;
          devices[device.id] = device;
          // Bound the discovery list too; keep the closest visible devices.
          final sorted =
              devices.values.toList()..sort((a, b) => b.rssi.compareTo(a.rssi));
          if (sorted.length > 100) devices.remove(sorted.last.id);
          emit(state.copyWith(devices: List.unmodifiable(sorted.take(100))));
        },
        onError: (Object _) {
          if (_current(epoch)) {
            unawaited(disconnect(failure: TerminalFailure.connection));
          }
        },
      );
      _deadline = Timer(
        const Duration(seconds: 12),
        () => unawaited(stopScan()),
      );
    } catch (error) {
      if (_current(epoch)) {
        await disconnect(failure: _failure(error, TerminalFailure.connection));
      }
    }
  }

  Future<void> stopScan() async {
    if (state.phase == TerminalPhase.scanning) await disconnect();
  }

  void dismissScanResults() {
    if (_closing ||
        state.device != null ||
        state.phase == TerminalPhase.scanning) {
      return;
    }
    emit(state.copyWith(devices: const []));
  }

  Future<void> connect(TerminalDevice device) async {
    if (_closing || state.device != null) return;
    // A user can tap Reconnect as soon as the disconnected state is shown.
    // Join any in-flight teardown before opening another GATT link.
    final cleanup = disconnect();
    final epoch = _epoch;
    await cleanup;
    if (!_current(epoch) ||
        !_foreground ||
        state.phase == TerminalPhase.error) {
      return;
    }
    // Keep a single in-memory transcript per session, including rescans and
    // manual retries. Never mix output from different peripherals.
    if (device.id != state.lastDevice?.id) _parser.clear();
    emit(
      state.copyWith(
        phase: TerminalPhase.connecting,
        device: device,
        devices: [],
        transcript: _parser.text,
        textRuns: _parser.runs,
        history: [],
        busy: false,
        invalidPasskey: false,
        clearFailure: true,
      ),
    );
    await _startConnection(epoch, device.id);
  }

  Future<void> _startConnection(int epoch, String id) async {
    try {
      if (state.reconnectAttempt == 0) {
        await transport.ready();
      } else {
        await transport
            .ready(requestPermissions: false)
            .timeout(const Duration(seconds: 8));
      }
      if (!_current(epoch)) return;
      if (!_foreground && state.reconnectAttempt > 0) {
        // The app moved to the background while checking BLE availability.
        _reconnectPending = true;
        return;
      }
      _deadline = Timer(const Duration(seconds: 15), () {
        if (_current(epoch)) {
          unawaited(_connectionLost(TerminalFailure.connection));
        }
      });
      _connection = transport
          .connect(id)
          .listen(
            (connected) {
              if (!_current(epoch)) return;
              if (!connected) {
                unawaited(_connectionLost(TerminalFailure.connection));
              } else if (state.phase == TerminalPhase.connecting ||
                  state.phase == TerminalPhase.reconnecting) {
                unawaited(_prepare(epoch, id));
              }
            },
            onError: (Object _) {
              if (_current(epoch)) {
                unawaited(_connectionLost(TerminalFailure.connection));
              }
            },
            onDone: () {
              if (_current(epoch)) {
                unawaited(_connectionLost(TerminalFailure.connection));
              }
            },
          );
    } catch (error) {
      if (_current(epoch)) {
        final failure = _failure(error, TerminalFailure.connection);
        if (failure == TerminalFailure.connection) {
          await _connectionLost(failure);
        } else {
          await disconnect(failure: failure);
        }
      }
    }
  }

  Future<void> _connectionLost(TerminalFailure failure) async {
    final canReconnect =
        state.phase == TerminalPhase.unlocked || state.reconnectAttempt > 0;
    if (!canReconnect || state.reconnectAttempt >= maxReconnectAttempts) {
      await disconnect(failure: failure);
      return;
    }

    final interruptedWrite =
        state.failure == TerminalFailure.write ||
        (state.phase == TerminalPhase.unlocked && state.busy);
    _reconnectPending = true;
    final cleanup = _resetLink();
    final epoch = _epoch;
    _logReconnect('BLE link lost (${failure.name})');
    emit(
      state.copyWith(
        phase: TerminalPhase.reconnecting,
        reconnectAttempt: state.reconnectAttempt + 1,
        busy: false,
        invalidPasskey: false,
        failure: interruptedWrite ? TerminalFailure.write : null,
        clearFailure: !interruptedWrite,
      ),
    );
    final cancelled = await cleanup;
    if (!_current(epoch)) return;
    if (cancelled) {
      _scheduleReconnect();
    } else {
      await disconnect(failure: TerminalFailure.connection);
    }
  }

  void _scheduleReconnect() {
    if (!_foreground ||
        !_reconnectPending ||
        _linkCleanup != null ||
        _reconnectTimer != null) {
      return;
    }
    final delay = _reconnectDelays[state.reconnectAttempt - 1];
    _reconnectTimer = Timer(delay, () {
      _reconnectTimer = null;
      _reconnectPending = false;
      _logReconnect('Starting BLE reconnect attempt ${state.reconnectAttempt}');
      unawaited(_startConnection(_epoch, state.device!.id));
    });
  }

  Future<void> _discoverAfterBonding(int epoch, String id) async {
    while (_current(epoch)) {
      try {
        await transport.discover(id);
        return;
      } on TerminalBondingInProgress {
        // Android refuses discovery during a peripheral-initiated bond.
        // Leave GATT connected so the native pairing dialog can complete.
        await Future<void>.delayed(const Duration(milliseconds: 500));
      }
    }
  }

  Future<void> _prepare(int epoch, String id) async {
    _deadline?.cancel();
    emit(state.copyWith(phase: TerminalPhase.securing));
    _deadline = Timer(_securityTimeout, () {
      if (_current(epoch)) {
        unawaited(disconnect(failure: TerminalFailure.security));
      }
    });
    try {
      await _discoverAfterBonding(
        epoch,
        id,
      ).timeout(const Duration(seconds: 25));
      if (!_current(epoch)) return;
      _subscribe(epoch);
      // Do not wait for banners: an authenticated GATT write establishes security
      // even if initial notifications were emitted before subscription.
      var secure = false;
      for (var attempt = 0; attempt < 4 && _current(epoch); attempt++) {
        try {
          await transport.secure().timeout(const Duration(seconds: 25));
          secure = true;
          break;
        } on TimeoutException {
          // An in-flight native GATT operation cannot safely be retried.
          rethrow;
        } catch (_) {
          if (attempt == 3) rethrow;
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
      if (!_current(epoch) || !secure) return;
      _deadline?.cancel();
      if (_notificationFailed) {
        await _notifications?.cancel();
        if (!_current(epoch)) return;
        _subscribe(epoch);
      }
      // Default 23-byte MTU remains safe if negotiation is unsupported/fails.
      try {
        await transport.negotiateMtu().timeout(const Duration(seconds: 3));
      } catch (_) {}
      if (!_current(epoch)) return;
      if (_notificationFailed) {
        throw const TerminalException(TerminalFailure.notifications);
      }
      _deadline?.cancel();
      emit(state.copyWith(phase: TerminalPhase.locked));
      await _unlock();
    } catch (error) {
      if (_current(epoch)) {
        final failure = _failure(error, TerminalFailure.security);
        if (failure == TerminalFailure.notifications) {
          await _connectionLost(failure);
        } else {
          await disconnect(failure: failure);
        }
      }
    }
  }

  void _subscribe(int epoch) {
    _notificationFailed = false;
    _notifications = transport
        .notifications()
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(
          (text) {
            if (!_current(epoch)) return;
            _parser.add(text);
            if (_parser.pairingFailed) {
              unawaited(disconnect(failure: TerminalFailure.pairingFailed));
            } else if (_parser.pairingUnauthenticated) {
              unawaited(disconnect(failure: TerminalFailure.security));
            } else if (_parser.invalidPasskey) {
              _deadline?.cancel();
              if (state.reconnectAttempt > 0) {
                _logReconnect(
                  'BLE reconnect stopped: terminal unlock rejected',
                );
              }
              emit(
                state.copyWith(
                  phase: TerminalPhase.locked,
                  reconnectAttempt: 0,
                  invalidPasskey: true,
                  busy: false,
                ),
              );
            } else if (_parser.unlocked &&
                state.phase == TerminalPhase.locked) {
              _deadline?.cancel();
              if (state.reconnectAttempt > 0) {
                _logReconnect('BLE terminal session restored');
              }
              emit(
                state.copyWith(
                  phase: TerminalPhase.unlocked,
                  reconnectAttempt: 0,
                  transcript: _parser.text,
                  textRuns: _parser.runs,
                  invalidPasskey: false,
                  busy: false,
                ),
              );
            } else if (state.phase == TerminalPhase.unlocked) {
              emit(
                state.copyWith(
                  transcript: _parser.text,
                  textRuns: _parser.runs,
                ),
              );
            }
          },
          onError: (Object _) {
            if (!_current(epoch)) return;
            if (state.phase == TerminalPhase.securing) {
              _notificationFailed = true;
            } else {
              unawaited(_connectionLost(TerminalFailure.notifications));
            }
          },
          onDone: () {
            if (!_current(epoch)) return;
            if (state.phase == TerminalPhase.securing) {
              _notificationFailed = true;
            } else {
              unawaited(_connectionLost(TerminalFailure.notifications));
            }
          },
        );
  }

  Future<void> _unlock() async {
    if (state.phase != TerminalPhase.locked || state.busy) return;
    if (_terminalPasskey.length != 6 ||
        !_sixDigits.hasMatch(_terminalPasskey)) {
      emit(state.copyWith(invalidPasskey: true));
      return;
    }
    final epoch = _epoch;
    _parser.beginUnlock();
    emit(state.copyWith(busy: true, invalidPasskey: false));
    _deadline = Timer(_unlockTimeout, () {
      if (_current(epoch)) {
        unawaited(disconnect(failure: TerminalFailure.unlockTimeout));
      }
    });
    try {
      // Keep as text: leading zeros are meaningful. Never add this to history.
      await _writer.send(ascii.encode('$_terminalPasskey\n'));
    } catch (_) {
      if (_current(epoch)) await disconnect(failure: TerminalFailure.write);
    }
  }

  Future<void> sendCommand(String command) async {
    if (_closing || state.phase != TerminalPhase.unlocked || state.busy) return;
    List<int> bytes;
    try {
      bytes = TerminalWriter.commandBytes(command);
    } on FormatException {
      emit(state.copyWith(failure: TerminalFailure.invalidInput));
      return;
    }
    final epoch = _epoch;
    final history = [...state.history.where((c) => c != command), command];
    if (history.length > 30) history.removeAt(0);
    emit(
      state.copyWith(
        busy: true,
        history: List.unmodifiable(history),
        clearFailure: true,
      ),
    );
    try {
      // Firmware echoes commands. Adding a local echo would duplicate output.
      await _writer.send(bytes);
    } catch (_) {
      // Reboot can drop the link before the final write acknowledgement.
      // Restore only the connection. Never retransmit a command or chunk.
      if (_current(epoch)) await _connectionLost(TerminalFailure.write);
    } finally {
      if (_current(epoch)) emit(state.copyWith(busy: false));
    }
  }

  void clearDisplay() {
    if (state.transcript.isEmpty) return;
    _parser.clear();
    emit(state.copyWith(transcript: '', textRuns: const []));
  }

  Future<void> disconnect({TerminalFailure? failure}) async {
    if (state.reconnectAttempt > 0) {
      _logReconnect(
        failure == null
            ? 'BLE reconnect cancelled'
            : 'BLE reconnect stopped (${failure.name})',
      );
    }
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _reconnectPending = false;
    final cleanup = _resetLink();
    final epoch = _epoch;
    if (!_closing && !isClosed) {
      emit(
        state.copyWith(
          phase:
              failure == null
                  ? TerminalPhase.disconnected
                  : TerminalPhase.error,
          failure: failure,
          reconnectAttempt: 0,
          clearFailure: failure == null,
          busy: false,
          invalidPasskey: false,
          history: [],
        ),
      );
    }
    final cancelled = await cleanup;
    if (!cancelled && failure == null && _current(epoch)) {
      emit(
        state.copyWith(
          phase: TerminalPhase.error,
          failure: TerminalFailure.connection,
        ),
      );
    }
  }

  Future<bool> _resetLink() {
    _epoch++;
    _deadline?.cancel();
    _deadline = null;
    _writer.reset();
    _parser.reset(preserveDisplay: !_closing);
    final subscriptions = [_scan, _notifications, _connection];
    _scan = null;
    _notifications = null;
    _connection = null;
    return _linkCleanup ??= _cancelSubscriptions(
      subscriptions,
    ).whenComplete(() => _linkCleanup = null);
  }

  Future<bool> _cancelSubscriptions(
    List<StreamSubscription<dynamic>?> subscriptions,
  ) async {
    var cancelled = true;
    // Cancelling reactive BLE's connection subscription disconnects GATT.
    for (final subscription in subscriptions) {
      try {
        await subscription?.cancel();
      } catch (_) {
        cancelled = false;
      }
    }
    return cancelled;
  }

  void _logReconnect(String message) =>
      developer.log(message, name: 'ble_terminal');

  TerminalFailure _failure(Object error, TerminalFailure fallback) =>
      error is TerminalException ? error.failure : fallback;

  @override
  Future<void> close() async {
    _closing = true;
    // Revoke stale views synchronously, including any previous user's log.
    if (!isClosed) emit(const BleTerminalState());
    await disconnect();
    return super.close();
  }
}
