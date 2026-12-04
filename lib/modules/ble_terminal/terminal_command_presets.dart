class TerminalCommandPreset {
  const TerminalCommandPreset(this.input, this.description);

  final String input;
  final String description;
}

typedef TerminalCommandGroup =
    ({String name, List<TerminalCommandPreset> commands});

// ThingsboardESP32 main (b4c444c). Use the CLI registrations in src/ rather
// than the older AMRmini command guide, which includes RPC-only and stale names.
const commonTerminalCommands = [
  TerminalCommandPreset('help', 'List commands on this firmware'),
  TerminalCommandPreset('devName', 'Show device name and label'),
  TerminalCommandPreset('mac', 'Show device MAC address'),
  TerminalCommandPreset('ip', 'Show active IP address'),
  TerminalCommandPreset('timeInfo', 'Show clock and telemetry timestamps'),
  TerminalCommandPreset('heap', 'Show heap usage'),
  TerminalCommandPreset('stack', 'Show stack usage'),
  TerminalCommandPreset('scheduler -s', 'Show scheduler status'),
  TerminalCommandPreset('appState -g', 'Show application state'),
  TerminalCommandPreset('telemetry -t', 'Request a telemetry send'),
  TerminalCommandPreset('logSource -e', 'Show source locations in logs'),
  TerminalCommandPreset('logSource -d', 'Hide source locations in logs'),
  TerminalCommandPreset('runtimeStat -e', 'Enable runtime statistics'),
  TerminalCommandPreset('runtimeStat -d', 'Disable runtime statistics'),
  TerminalCommandPreset('label ', 'Set the device label. Enter a label.'),
  TerminalCommandPreset('appState -s active', 'Activate the application'),
  TerminalCommandPreset('appState -s deactive', 'Deactivate the application'),
  TerminalCommandPreset('restart', 'Restart the device'),
  TerminalCommandPreset('reboot', 'Reboot the ESP32 directly'),
];

const _offlineQueueCommands = [
  TerminalCommandPreset('tq -s', 'Show offline telemetry queue status'),
  TerminalCommandPreset('tq -p', 'Preview the next queued payload'),
];

const _amrMiniCommands = [
  TerminalCommandPreset('discoverMeter', 'Discover the connected meter'),
  TerminalCommandPreset('telemetry -t', 'Read the configured meter values'),
  TerminalCommandPreset('netStatus', 'Show Ethernet and Wi-Fi status'),
  TerminalCommandPreset('ctRatio ', 'Set CT ratio. Enter an integer above 1.'),
  TerminalCommandPreset('branchCode ', 'Set branch code. Enter a code.'),
  TerminalCommandPreset('customerName ', 'Assign customer. Enter a name.'),
  ..._offlineQueueCommands,
];

const _generatorMonitorCommands = [
  TerminalCommandPreset('sensors', 'Read all generator sensors'),
  TerminalCommandPreset('fuel', 'Read raw and filtered fuel level'),
  TerminalCommandPreset('oil', 'Read oil pressure and raw ADC'),
  TerminalCommandPreset('gsm status', 'Show modem and GSM diagnostics'),
  TerminalCommandPreset('wifiScan', 'Scan for nearby Wi-Fi networks'),
  TerminalCommandPreset('wifiExtra -g', 'Show backup Wi-Fi configuration'),
  ..._offlineQueueCommands,
];

TerminalCommandGroup? projectTerminalCommands(String? advertisedName) {
  final project = advertisedName?.trim().toLowerCase().split('-').first;
  return switch (project) {
    'amrmini' => (name: 'AMRmini', commands: _amrMiniCommands),
    'generatormonitor' => (
      name: 'GeneratorMonitor',
      commands: _generatorMonitorCommands,
    ),
    _ => null,
  };
}
