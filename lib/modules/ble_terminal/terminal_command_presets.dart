class TerminalCommandPreset {
  const TerminalCommandPreset(this.input, this.description);

  final String input;
  final String description;
}

typedef TerminalCommandGroup =
    ({String name, List<TerminalCommandPreset> commands});

// Curated shortcuts for ThingsboardESP32 609b88c. The connected firmware's
// help command is the authoritative list, including advanced options.
const commonTerminalCommands = [
  TerminalCommandPreset('devName', 'Device name and label'),
  TerminalCommandPreset('restart', 'Restart device'),
  TerminalCommandPreset('wifiDiag', 'Wi-Fi diagnostics'),
  TerminalCommandPreset('help', 'All firmware commands'),
];

const _deviceInfo = [TerminalCommandPreset('devInfo', 'Hardware status')];
const _modem = TerminalCommandPreset('gsm status', 'Modem and SIM status');

// Keep these in sync with addCommand in the product and transport modules.
// Meter discovery is a CLI command. meterRead is only available over RPC.
const _byProduct = {
  'AMRmini': [
    TerminalCommandPreset('discoverMeter', 'Find connected meter'),
    TerminalCommandPreset('netStatus', 'Ethernet and Wi-Fi'),
    TerminalCommandPreset('telemetry -t', 'Read and send readings'),
    TerminalCommandPreset('tq -s', 'Offline queue status'),
  ],
  'GeneratorMonitor': [
    TerminalCommandPreset('sensors', 'All generator sensors'),
    TerminalCommandPreset('fuel', 'Raw and filtered fuel'),
    TerminalCommandPreset('oil', 'Oil switch and raw ADC'),
    _modem,
  ],
  'GSMTest': [_modem],
  'BasketModule': [
    TerminalCommandPreset('basketStatus', 'Basket module status'),
  ],
  'MonoCoolWiFi': [TerminalCommandPreset('thermostat', 'Thermostat registers')],
  'TendirThermostat': [TerminalCommandPreset('status', 'Thermostat status')],
  'BoilerThermostat': _deviceInfo,
  'KitchenPlus': _deviceInfo,
  'LightButton': _deviceInfo,
  'LightOnOff': _deviceInfo,
  'SmokeAlarm': _deviceInfo,
  'SocketOnOff': _deviceInfo,
  'TempHumidityDoorElectric': _deviceInfo,
  'TempHumidityDoorRoom': _deviceInfo,
  'Thermometer': _deviceInfo,
  'WallThermostat': _deviceInfo,
};

TerminalCommandGroup? projectTerminalCommands(String? advertisedName) {
  final product = advertisedName?.split('-').first;
  final commands = _byProduct[product];
  if (product == null || commands == null) return null;
  return (name: product, commands: commands);
}

// Preserve custom shortcuts and shared commands. Hide known model-specific
// shortcuts when connected to incompatible hardware, without deleting them.
bool supportsSavedCommand(String? advertisedName, String command) {
  final verb = command.trimLeft().split(' ').first;
  // These shared commands are promoted for meters because they trigger a
  // meter read and inspect the queue used for offline readings.
  if (verb == 'telemetry' || verb == 'tq') return true;
  bool matches(TerminalCommandPreset preset) =>
      preset.input.split(' ').first == verb;
  return !_byProduct.values.any((group) => group.any(matches)) ||
      projectTerminalCommands(advertisedName)?.commands.any(matches) == true;
}
