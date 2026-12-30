import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:thingsboard_app/generated/l10n.dart';
import 'package:thingsboard_app/locator.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_session.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_transport.dart';
import 'package:thingsboard_app/modules/ble_terminal/saved_terminal_commands.dart';
import 'package:thingsboard_app/modules/ble_terminal/terminal_command_presets.dart';
import 'package:thingsboard_app/modules/ble_terminal/terminal_writer.dart';
import 'package:thingsboard_app/thingsboard_client.dart';

/// The host owns the BLE link and its lifecycle, even while the UI is hidden.
class BleTerminalPage extends StatefulWidget {
  const BleTerminalPage({
    super.key,
    required this.session,
    this.commandStore,
    this.commandController,
    this.compact = false,
    this.onMinimize,
    this.onToggleSize,
  });

  final BleTerminalSession session;
  final SavedTerminalCommands? commandStore;
  final TextEditingController? commandController;
  final bool compact;
  final VoidCallback? onMinimize;
  final VoidCallback? onToggleSize;

  @override
  State<BleTerminalPage> createState() => _BleTerminalPageState();
}

class _BleTerminalPageState extends State<BleTerminalPage>
    with WidgetsBindingObserver {
  late final _command = widget.commandController ?? TextEditingController();
  final _scroll = ScrollController();
  BleTerminalSession get _session => widget.session;
  late final SavedTerminalCommands _store;
  List<SavedTerminalCommand> _saved = [];
  bool _loaded = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _store = widget.commandStore ?? SavedTerminalCommands(getIt<TbStorage>());
    if (_session.state.device == null) _command.clear();
    WidgetsBinding.instance.addObserver(this);
    if (_session.state.transcript.isNotEmpty) _followOutput();
    unawaited(_loadCommands());
  }

  @override
  void didUpdateWidget(BleTerminalPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.session != oldWidget.session) _command.clear();
    if (widget.compact != oldWidget.compact) _followOutput();
  }

  Future<void> _loadCommands() async {
    try {
      final saved = await _store.load();
      if (mounted) {
        setState(() {
          _saved = saved;
          _loaded = true;
          _loadFailed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    }
  }

  Future<bool> _saveCommands(List<SavedTerminalCommand> saved) async {
    try {
      await _store.save(saved);
      if (!mounted) return false;
      setState(() => _saved = saved);
      return true;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(S.of(context).bleCommandsSaveFailed)),
        );
      }
      return false;
    }
  }

  Future<void> _editCommand([int? index]) async {
    if (!_loaded) return;
    await showDialog<void>(
      context: context,
      builder:
          (_) => _CommandDialog(
            previous: index == null ? null : _saved[index],
            initialCommand: _command.text,
            onSave: (command) {
              final next = List<SavedTerminalCommand>.of(_saved);
              if (index == null) {
                next.add(command);
              } else {
                next[index] = command;
              }
              return _saveCommands(next);
            },
            onDelete:
                index == null
                    ? null
                    : () => _saveCommands(List.of(_saved)..removeAt(index)),
          ),
    );
  }

  Future<void> _manageCommands() async {
    final s = S.of(context);
    final visible = _visibleButtons(_session.state.device);
    final index = await showDialog<int>(
      context: context,
      builder:
          (context) => SimpleDialog(
            title: Text(s.bleSavedCommands),
            children: [
              if (visible.isEmpty)
                Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(s.bleNoSavedCommands),
                ),
              for (final (i, saved) in visible)
                ListTile(
                  title: Text(saved.label),
                  subtitle: Text(saved.command),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => Navigator.pop(context, i),
                ),
              SimpleDialogOption(
                onPressed: () => Navigator.pop(context, -1),
                child: Text(s.bleAddCommand),
              ),
            ],
          ),
    );
    if (index != null && mounted) await _editCommand(index < 0 ? null : index);
  }

  Iterable<(int, SavedTerminalCommand)> _visibleButtons(
    TerminalDevice? device,
  ) => _saved.indexed.where(
    (entry) =>
        device == null || supportsSavedCommand(device.name, entry.$2.command),
  );

  @override
  void didChangeMetrics() {
    _followOutput();
  }

  void _followOutput() {
    final follow =
        !_scroll.hasClients ||
        _scroll.position.maxScrollExtent - _scroll.offset < 80;
    if (follow) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _scroll.hasClients) {
          _scroll.jumpTo(_scroll.position.maxScrollExtent);
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (widget.commandController == null) _command.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _send() {
    final command = _command.text;
    try {
      TerminalWriter.commandBytes(command);
      _command.clear();
    } on FormatException {
      /* Preserve invalid pasted input for correction. */
    }
    unawaited(_session.sendCommand(command));
  }

  Widget _firmwareCommandMenu(BuildContext context, BleTerminalState state) {
    final s = S.of(context);
    return PopupMenuButton<TerminalCommandPreset>(
      tooltip: s.bleCommandPicker,
      constraints: const BoxConstraints(minWidth: 320, maxWidth: 360),
      icon: const Icon(Icons.terminal),
      enabled: !state.busy,
      onSelected: (preset) {
        final current = _session.state;
        if (current.phase != TerminalPhase.unlocked ||
            current.device != state.device) {
          return;
        }
        _command.value = TextEditingValue(
          text: preset.input,
          selection: TextSelection.collapsed(offset: preset.input.length),
        );
      },
      itemBuilder: (_) {
        final project = projectTerminalCommands(state.device?.name);
        final groups = [
          if (project != null) project,
          (name: s.bleCommonCommands, commands: commonTerminalCommands),
        ];
        final theme = Theme.of(context);
        return [
          for (final group in groups) ...[
            PopupMenuItem<TerminalCommandPreset>(
              enabled: false,
              height: 36,
              child: Text(
                group.name,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
            for (final preset in group.commands)
              PopupMenuItem<TerminalCommandPreset>(
                value: preset,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                child: Row(
                  children: [
                    Expanded(
                      flex: 5,
                      child: Text(
                        preset.input,
                        style: const TextStyle(
                          fontFamily: 'monospace',
                          fontSize: 14,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      flex: 6,
                      child: Text(
                        preset.description,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ];
      },
    );
  }

  Future<void> _export(String transcript) async {
    try {
      await FilePicker.platform.saveFile(
        dialogTitle: S.of(context).bleExport,
        fileName: 'ble-terminal.txt',
        type: FileType.custom,
        allowedExtensions: ['txt'],
        bytes: Uint8List.fromList(utf8.encode(transcript)),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(S.of(context).bleExportFailed)));
      }
    }
  }

  bool get _embedded => widget.compact || widget.onMinimize != null;

  @override
  Widget build(BuildContext context) => BlocProvider.value(
    value: _session,
    child: BlocConsumer<BleTerminalSession, BleTerminalState>(
      listener: (context, state) {
        if (state.device == null) _command.clear();
        _followOutput();
      },
      builder: (context, state) {
        final s = S.of(context);
        // The dock sizes the panel above system bars and keyboard.
        return Scaffold(
          primary: !_embedded,
          resizeToAvoidBottomInset: !_embedded,
          appBar:
              _embedded
                  ? null
                  : AppBar(
                    title: Text(s.bleTerminal),
                    actions: _actions(s, state),
                  ),
          body: SafeArea(
            top: false,
            bottom: !_embedded,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 8),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final height = constraints.maxHeight;
                  final unlocked = state.phase == TerminalPhase.unlocked;
                  final shortcuts =
                      unlocked &&
                      height >= 220 &&
                      (!widget.compact ||
                          _visibleButtons(state.device).isNotEmpty ||
                          _loadFailed);
                  // Keep the command field and part of the transcript in view
                  // when the keyboard opens or the dashboard panel shrinks.
                  final inputHeight =
                      unlocked ? math.min(76.0, height / 3) : 0.0;
                  final remaining = height - inputHeight - (shortcuts ? 48 : 0);
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: math.min(
                            remaining,
                            math.max(48, remaining - 52),
                          ),
                        ),
                        child: SingleChildScrollView(
                          child: _connection(s, state),
                        ),
                      ),
                      Expanded(child: _output(s, state)),
                      if (unlocked && height >= 180) const SizedBox(height: 4),
                      if (shortcuts) _shortcuts(s, state),
                      if (unlocked)
                        ConstrainedBox(
                          constraints: BoxConstraints(maxHeight: inputHeight),
                          child: _commandRow(s, state),
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        );
      },
    ),
  );

  List<Widget> _actions(S s, BleTerminalState state) => [
    if (!_embedded)
      TextButton(onPressed: _session.clearDisplay, child: Text(s.bleClear)),
    if (widget.onMinimize != null)
      IconButton(
        tooltip: s.bleMinimize,
        icon: const Icon(Icons.keyboard_arrow_down),
        onPressed: widget.onMinimize,
      ),
    if (widget.onToggleSize != null)
      IconButton(
        tooltip: widget.compact ? s.bleExpand : s.bleCollapse,
        icon: Icon(widget.compact ? Icons.fullscreen : Icons.fullscreen_exit),
        onPressed: widget.onToggleSize,
      ),
    PopupMenuButton<String>(
      onSelected: (action) {
        switch (action) {
          case 'clear':
            _session.clearDisplay();
          case 'copy':
            unawaited(Clipboard.setData(ClipboardData(text: state.transcript)));
          case 'export':
            unawaited(_export(state.transcript));
          case 'saved':
            unawaited(_manageCommands());
          case 'help':
            showDialog<void>(
              context: context,
              builder:
                  (context) => AlertDialog(
                    title: Text(s.bleHelp),
                    content: SingleChildScrollView(
                      child: Text(
                        '${s.blePairingGuidance}\n\n${s.bleCommandGuidance}',
                      ),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: Text(s.done),
                      ),
                    ],
                  ),
            );
        }
      },
      itemBuilder:
          (_) => [
            if (_embedded)
              PopupMenuItem(
                value: 'clear',
                enabled: state.transcript.isNotEmpty,
                child: Text(s.bleClear),
              ),
            PopupMenuItem(
              value: 'copy',
              enabled: state.transcript.isNotEmpty,
              child: Text(s.bleCopy),
            ),
            PopupMenuItem(
              value: 'export',
              enabled: state.transcript.isNotEmpty,
              child: Text(s.bleExport),
            ),
            PopupMenuItem(
              value: 'saved',
              enabled: _loaded,
              child: Text(s.bleSavedCommands),
            ),
            PopupMenuItem(value: 'help', child: Text(s.bleHelp)),
          ],
    ),
  ];

  Widget _connection(S s, BleTerminalState state) {
    final device = state.device;
    final scanning = state.phase == TerminalPhase.scanning;
    final lastDevice = device == null && !scanning ? state.lastDevice : null;
    final phase = _phase(s, state.phase);
    final reconnecting = state.phase == TerminalPhase.reconnecting;
    final restartUnconfirmed =
        state.failure == TerminalFailure.write &&
        state.history.isNotEmpty &&
        const {'restart', 'reboot'}.contains(state.history.last.trim());
    final theme = Theme.of(context);
    final error = TextStyle(color: theme.colorScheme.error);
    final dark = theme.brightness == Brightness.dark;
    final statusColor = switch (state.phase) {
      TerminalPhase.unlocked =>
        dark ? Colors.tealAccent : const Color(0xff087d59),
      TerminalPhase.reconnecting =>
        dark ? Colors.amberAccent : const Color(0xff995300),
      _ => null,
    };
    final statusStyle =
        widget.compact ? theme.textTheme.bodySmall : theme.textTheme.bodyMedium;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            if (!_embedded || device == null) ...[
              Icon(
                state.phase == TerminalPhase.unlocked
                    ? Icons.bluetooth_connected
                    : Icons.bluetooth,
                size: 20,
              ),
              const SizedBox(width: 8),
            ],
            Expanded(
              child: Semantics(
                liveRegion: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_embedded && device == null)
                      Text(
                        s.bleTerminal,
                        style: theme.textTheme.titleSmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    Text(
                      reconnecting
                          ? '${state.reconnectAttempt}/${BleTerminalSession.maxReconnectAttempts} · $phase'
                          : phase,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style:
                          device == null
                              ? statusStyle
                              : statusStyle?.copyWith(
                                color: statusColor,
                                fontWeight: FontWeight.w500,
                              ),
                    ),
                    if (device != null) _deviceName(s, device),
                  ],
                ),
              ),
            ),
            if (device != null)
              IconButton(
                tooltip: s.bleDisconnect,
                onPressed: () => _session.disconnect(),
                icon: const Icon(Icons.bluetooth_disabled),
              ),
            if (_embedded) ..._actions(s, state),
            if (device == null && !_embedded)
              Expanded(
                child: Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: _scanButton(s, scanning),
                ),
              ),
          ],
        ),
        if (lastDevice != null)
          Row(
            children: [
              Expanded(
                flex: 2,
                child: OutlinedButton.icon(
                  onPressed: () => _session.connect(lastDevice),
                  icon: const Icon(Icons.refresh),
                  label: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.bleReconnect,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      _deviceName(s, lastDevice),
                    ],
                  ),
                ),
              ),
              if (_embedded)
                Expanded(
                  child: TextButton(
                    onPressed: _session.scan,
                    child: Text(s.bleScanAction),
                  ),
                ),
            ],
          )
        else if (_embedded &&
            device == null &&
            (scanning || state.devices.isNotEmpty))
          _scanButton(s, scanning),
        if (state.phase == TerminalPhase.connecting ||
            reconnecting ||
            state.phase == TerminalPhase.securing ||
            scanning)
          const LinearProgressIndicator(),
        if (state.failure != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(
              restartUnconfirmed
                  ? s.bleRestartUnconfirmed
                  : _failure(s, state.failure!),
              style:
                  restartUnconfirmed
                      ? TextStyle(
                        color:
                            dark ? Colors.amberAccent : const Color(0xff995300),
                      )
                      : error,
            ),
          ),
        if (state.failure == TerminalFailure.permissions)
          TextButton(onPressed: openAppSettings, child: Text(s.bleSettings)),
        if (state.phase == TerminalPhase.locked) ...[
          if (state.invalidPasskey) Text(s.bleInvalidPasskey, style: error),
          if (state.busy) Text(s.bleAwaitUnlock),
        ],
      ],
    );
  }

  Widget _scanButton(S s, bool scanning) => FilledButton.icon(
    onPressed: scanning ? _session.stopScan : _session.scan,
    icon: Icon(scanning ? Icons.stop : Icons.bluetooth_searching),
    label: Text(
      scanning ? s.bleStopScan : s.bleScanAction,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    ),
  );

  // Ellipsize only the product. The MAC distinguishes neighboring units.
  Widget _deviceName(S s, TerminalDevice device) {
    final name = device.name.isEmpty ? s.bleUnnamed : device.name;
    final split = name.lastIndexOf('-');
    final hasMac = split > 0 && name.length - split == 13;
    final style = Theme.of(context).textTheme.bodySmall;
    final product = Text(
      hasMac ? name.substring(0, split) : name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );
    return Tooltip(
      message: name,
      child:
          !hasMac
              ? product
              : LayoutBuilder(
                builder: (context, constraints) {
                  final stacked =
                      constraints.maxWidth <
                      MediaQuery.textScalerOf(context).scale(170);
                  final suffix = Text(
                    name.substring(stacked ? split + 1 : split),
                    style: style,
                    maxLines: 1,
                  );
                  return stacked
                      ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          product,
                          FittedBox(fit: BoxFit.scaleDown, child: suffix),
                        ],
                      )
                      : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [Flexible(child: product), suffix],
                      );
                },
              ),
    );
  }

  Widget _output(S s, BleTerminalState state) {
    if (state.transcript.isEmpty &&
        state.devices.isEmpty &&
        state.lastDevice != null &&
        (state.phase == TerminalPhase.securing ||
            state.failure == TerminalFailure.security ||
            state.failure == TerminalFailure.pairingFailed)) {
      return Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(widget.compact ? 12 : 24),
          child: Text(s.blePairingPrompt, textAlign: TextAlign.center),
        ),
      );
    }
    if (state.device == null &&
        (state.phase == TerminalPhase.scanning ||
            state.devices.isNotEmpty ||
            state.transcript.isEmpty)) {
      if (state.devices.isEmpty) {
        final scanning = state.phase == TerminalPhase.scanning;
        return Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.all(widget.compact ? 12 : 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  scanning ? s.bleScanningGuidance : s.bleScanGuidance,
                  textAlign: TextAlign.center,
                ),
                if (_embedded && !scanning && state.lastDevice == null) ...[
                  const SizedBox(height: 12),
                  _scanButton(s, false),
                ],
              ],
            ),
          ),
        );
      }
      final showLog =
          state.transcript.isNotEmpty && state.phase != TerminalPhase.scanning;
      return ListView.separated(
        separatorBuilder: (_, _) => const Divider(height: 1),
        itemCount: state.devices.length + (showLog ? 1 : 0),
        itemBuilder: (context, index) {
          if (showLog && index == 0) {
            return TextButton.icon(
              onPressed: _session.dismissScanResults,
              icon: const Icon(Icons.terminal),
              label: Text(s.bleShowLog),
            );
          }
          final device = state.devices[showLog ? index - 1 : index];
          return ListTile(
            dense: false,
            minTileHeight: 64,
            minVerticalPadding: 8,
            minLeadingWidth: 24,
            horizontalTitleGap: 8,
            contentPadding: const EdgeInsets.symmetric(horizontal: 8),
            leading: const Icon(Icons.bluetooth),
            title: Text(device.name.isEmpty ? s.bleUnnamed : device.name),
            subtitle: Tooltip(
              message: device.id,
              child: Text(
                '${device.rssi} dBm · ${device.id}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => _session.connect(device),
          );
        },
      );
    }
    return DecoratedBox(
      key: const ValueKey('terminal-output'),
      decoration: BoxDecoration(
        color: const Color(0xff111827),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Scrollbar(
        controller: _scroll,
        child: SingleChildScrollView(
          controller: _scroll,
          padding: EdgeInsets.all(widget.compact ? 8 : 12),
          child: SelectableText.rich(
            TextSpan(
              children: [
                for (final run in state.textRuns)
                  TextSpan(
                    text: run.text,
                    style: TextStyle(
                      color:
                          run.style.foreground == null
                              ? null
                              : Color(run.style.foreground!),
                      backgroundColor:
                          run.style.background == null
                              ? null
                              : Color(run.style.background!),
                      fontWeight:
                          run.style.bold ? FontWeight.bold : FontWeight.normal,
                    ),
                  ),
              ],
            ),
            style: TextStyle(
              fontFamily: 'monospace',
              fontSize: widget.compact ? 14 : 15,
              height: 1.35,
              color: const Color(0xfff3f4f6),
            ),
          ),
        ),
      ),
    );
  }

  Widget _shortcuts(S s, BleTerminalState state) => SizedBox(
    height: 48,
    child:
        _loadFailed
            ? TextButton(
              onPressed: _loadCommands,
              child: Text(s.bleCommandsLoadFailed),
            )
            : Row(
              children: [
                Expanded(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: [
                        for (final (_, saved) in _visibleButtons(state.device))
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: Tooltip(
                              message: saved.command,
                              child: OutlinedButton(
                                onPressed:
                                    state.busy
                                        ? null
                                        : () =>
                                            _session.sendCommand(saved.command),
                                child: Text(saved.label),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (widget.compact)
                  IconButton(
                    tooltip: s.bleAddCommand,
                    onPressed: _loaded ? _editCommand : null,
                    icon: const Icon(Icons.add),
                  )
                else
                  TextButton.icon(
                    onPressed: _loaded ? _editCommand : null,
                    icon: const Icon(Icons.add, size: 18),
                    label: Text(s.bleAddCommand),
                  ),
              ],
            ),
  );

  Widget _commandRow(S s, BleTerminalState state) => Row(
    children: [
      Expanded(
        child: TextField(
          controller: _command,
          enabled: !state.busy,
          // Keep multiline input so pasted newlines reach validation.
          minLines: 1,
          maxLines: 2,
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.send,
          autocorrect: false,
          enableSuggestions: false,
          decoration: InputDecoration(
            hintText: s.bleCommand,
            hintMaxLines: 1,
            isDense: true,
            contentPadding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 12,
            ),
            border: const OutlineInputBorder(),
          ),
          onSubmitted: (_) {
            if (!state.busy) _send();
          },
        ),
      ),
      _firmwareCommandMenu(context, state),
      PopupMenuButton<String>(
        tooltip: s.bleHistory,
        enabled: !state.busy && state.history.isNotEmpty,
        onSelected: (command) => _command.text = command,
        itemBuilder:
            (_) =>
                state.history.reversed
                    .map(
                      (command) =>
                          PopupMenuItem(value: command, child: Text(command)),
                    )
                    .toList(),
        icon: const Icon(Icons.history),
      ),
      IconButton(
        tooltip: s.bleSend,
        onPressed: state.busy ? null : _send,
        icon: const Icon(Icons.send),
      ),
    ],
  );

  String _phase(S s, TerminalPhase phase) => switch (phase) {
    TerminalPhase.disconnected => s.bleDisconnected,
    TerminalPhase.scanning => s.bleScanning,
    TerminalPhase.connecting => s.bleConnecting,
    TerminalPhase.reconnecting => s.bleReconnecting,
    TerminalPhase.securing => s.bleSecuring,
    TerminalPhase.locked => s.bleLocked,
    TerminalPhase.unlocked => s.bleUnlocked,
    TerminalPhase.error => s.bleError,
  };
  String _failure(S s, TerminalFailure failure) => switch (failure) {
    TerminalFailure.permissions => s.blePermissionError,
    TerminalFailure.bluetoothOff => s.bleBluetoothOff,
    TerminalFailure.unsupported => s.bleUnsupported,
    TerminalFailure.locationDisabled => s.bleLocationDisabled,
    TerminalFailure.missingUart => s.bleMissingUart,
    TerminalFailure.connection => s.bleConnectionError,
    TerminalFailure.security ||
    TerminalFailure.pairingFailed => s.bleSecurityError,
    TerminalFailure.notifications => s.bleNotificationError,
    TerminalFailure.write => s.bleWriteError,
    TerminalFailure.invalidInput => s.bleInputError,
    TerminalFailure.unlockTimeout => s.bleUnlockTimeout,
  };
}

class _CommandDialog extends StatefulWidget {
  const _CommandDialog({
    this.previous,
    required this.initialCommand,
    required this.onSave,
    this.onDelete,
  });
  final SavedTerminalCommand? previous;
  final String initialCommand;
  final Future<bool> Function(SavedTerminalCommand) onSave;
  final Future<bool> Function()? onDelete;
  @override
  State<_CommandDialog> createState() => _CommandDialogState();
}

class _CommandDialogState extends State<_CommandDialog> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.previous?.label);
  late final _command = TextEditingController(
    text: widget.previous?.command ?? widget.initialCommand,
  );
  bool _saving = false;
  @override
  void dispose() {
    _name.dispose();
    _command.dispose();
    super.dispose();
  }

  Future<void> _persist(Future<bool> Function() operation) async {
    setState(() => _saving = true);
    final success = await operation();
    if (!mounted) return;
    if (success) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = S.of(context);
    return PopScope(
      canPop: !_saving,
      child: AlertDialog(
        title: Text(
          widget.previous == null ? s.bleAddCommand : s.bleEditCommand,
        ),
        content: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextFormField(
                  controller: _name,
                  autofocus: true,
                  maxLength: 40,
                  enabled: !_saving,
                  decoration: InputDecoration(labelText: s.bleButtonLabel),
                  validator:
                      (value) =>
                          value == null || value.trim().isEmpty
                              ? s.bleLabelRequired
                              : null,
                ),
                TextFormField(
                  controller: _command,
                  minLines: 1,
                  maxLines: 3,
                  enabled: !_saving,
                  autocorrect: false,
                  enableSuggestions: false,
                  keyboardType: TextInputType.text,
                  decoration: InputDecoration(
                    labelText: s.bleCommand,
                    helperText: s.bleCommandGuidance,
                    helperMaxLines: 4,
                  ),
                  validator: (value) {
                    try {
                      TerminalWriter.commandBytes(value ?? '');
                      return null;
                    } on FormatException {
                      return s.bleInputError;
                    }
                  },
                ),
              ],
            ),
          ),
        ),
        actions: [
          if (widget.onDelete != null)
            TextButton(
              onPressed: _saving ? null : () => _persist(widget.onDelete!),
              child: Text(s.delete),
            ),
          TextButton(
            onPressed: _saving ? null : () => Navigator.pop(context),
            child: Text(s.cancel),
          ),
          FilledButton(
            onPressed:
                _saving
                    ? null
                    : () {
                      if (_form.currentState!.validate()) {
                        _persist(
                          () => widget.onSave(
                            SavedTerminalCommand(
                              label: _name.text.trim(),
                              command: _command.text,
                            ),
                          ),
                        );
                      }
                    },
            child: Text(s.bleSaveCommand),
          ),
        ],
      ),
    );
  }
}
