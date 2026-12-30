import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:thingsboard_app/generated/l10n.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_page.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_provider.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_session.dart';

enum _Mode { bubble, docked, expanded }

// All signed-in routes share position, panel size and draft. Keep these out
// of the BLE stream so dragging the bubble never rebuilds the transcript.
final _layoutProvider = ChangeNotifierProvider.autoDispose((ref) {
  final session = ref.watch(bleTerminalSessionProvider);
  final layout = _DockLayout();
  final changes = session?.stream
      .map((state) => state.device?.id)
      .distinct()
      .listen((id) {
        if (id == null) layout.draft.clear();
      });
  ref.onDispose(() => unawaited(changes?.cancel()));
  return layout;
});

class _DockLayout extends ChangeNotifier {
  final draft = TextEditingController();
  _Mode mode = _Mode.bubble;
  Alignment alignment = Alignment.bottomRight;
  double heightFraction = 0.53;

  void update({_Mode? mode, Alignment? alignment, double? heightFraction}) {
    this.mode = mode ?? this.mode;
    this.alignment = alignment ?? this.alignment;
    this.heightFraction = heightFraction ?? this.heightFraction;
    notifyListeners();
  }

  @override
  void dispose() {
    draft.dispose();
    super.dispose();
  }
}

/// Lives inside the page route, below menus and dialogs, above bottom navigation.
class BleTerminalDock extends ConsumerWidget {
  const BleTerminalDock({super.key, required this.child});

  final Widget child;

  // PopScope calls every handler on a route, including the underlying page.
  static bool isOpen(BuildContext context) =>
      context.findAncestorWidgetOfExactType<_Dock>()?.open ?? false;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(bleTerminalSessionProvider);
    final layout = ref.watch(_layoutProvider);
    final active = session != null && TickerMode.of(context);
    // The main navigation Scaffold already consumes the keyboard inset.
    // Standalone detail routes still need to account for it here.
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: MediaQuery.removeViewInsets(
        context: context,
        removeBottom: true,
        child: SafeArea(
          child: _Dock(
            session: active ? session : null,
            layout: layout,
            open: active && layout.mode != _Mode.bubble,
            child: child,
          ),
        ),
      ),
    );
  }
}

class _Dock extends StatelessWidget {
  const _Dock({
    required this.session,
    required this.layout,
    required this.open,
    required this.child,
  });

  final BleTerminalSession? session;
  final _DockLayout layout;
  final bool open;
  final Widget child;

  static const _diameter = 52.0;
  static const _minPanel = 280.0;
  static const _minPage = 140.0;
  static const _minSplit = _minPanel + _minPage;

  void _minimize(BuildContext context) {
    FocusScope.of(context).unfocus();
    layout.update(mode: _Mode.bubble);
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !open,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop && open) _minimize(context);
    },
    child: LayoutBuilder(
      builder: (context, constraints) {
        final size = constraints.biggest;
        final session = this.session;
        final expanded = layout.mode == _Mode.expanded;
        final side = size.width >= 680;
        final height = side ? size.height : _dockHeight(size.height);
        final width = side ? math.min(500.0, size.width * 0.52) : size.width;
        return Stack(
          fit: StackFit.expand,
          children: [
            // Reserve room for the entire scrollable page. On very short
            // screens (keyboard open) avoid shrinking it to a sliver.
            Padding(
              padding: EdgeInsets.only(
                right: open && side ? width : 0,
                bottom: open && !side && size.height >= _minSplit ? height : 0,
              ),
              child: child,
            ),
            if (session != null && !open) _bubble(size),
            if (session != null && open)
              Align(
                alignment: Alignment.bottomRight,
                child: SizedBox(
                  height: expanded ? size.height : height,
                  width: expanded ? size.width : width,
                  child: Material(
                    elevation: 12,
                    clipBehavior: Clip.antiAlias,
                    borderRadius:
                        expanded
                            ? BorderRadius.zero
                            : side
                            ? const BorderRadius.horizontal(
                              left: Radius.circular(16),
                            )
                            : const BorderRadius.vertical(
                              top: Radius.circular(16),
                            ),
                    child: Column(
                      children: [
                        if (!expanded && !side && size.height > _minSplit)
                          _resizeHandle(context, size.height),
                        Expanded(
                          child: BleTerminalPage(
                            session: session,
                            commandController: layout.draft,
                            compact: !expanded,
                            onMinimize: () => _minimize(context),
                            onToggleSize:
                                () => layout.update(
                                  mode:
                                      expanded ? _Mode.docked : _Mode.expanded,
                                ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );

  double _dockHeight(double available) {
    if (available < _minSplit) return math.min(available, _minPanel);
    return (available * layout.heightFraction).clamp(
      _minPanel,
      available - _minPage,
    );
  }

  Widget _resizeHandle(BuildContext context, double available) {
    void resize(double change) => layout.update(
      heightFraction:
          (_dockHeight(available) + change).clamp(
            _minPanel,
            available - _minPage,
          ) /
          available,
    );

    return Semantics(
      container: true,
      label: S.of(context).bleResize,
      onIncrease: () => resize(48),
      onDecrease: () => resize(-48),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        onVerticalDragUpdate: (event) => resize(-event.delta.dy),
        child: SizedBox(
          height: 24,
          width: double.infinity,
          child: Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.outlineVariant,
                borderRadius: BorderRadius.circular(4),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _bubble(Size size) {
    const inset = 12.0;
    // Store a relative position so rotation and the keyboard cannot leave the
    // button off-screen. Keep the page outside this widget's rebuilds.
    final dx = math.max(1.0, size.width - _diameter - 2 * inset);
    final dy = math.max(1.0, size.height - _diameter - 2 * inset);
    return Padding(
      padding: const EdgeInsets.all(inset),
      child: Align(
        alignment: layout.alignment,
        child: GestureDetector(
          dragStartBehavior: DragStartBehavior.down,
          onPanUpdate:
              (event) => layout.update(
                alignment: Alignment(
                  (layout.alignment.x + 2 * event.delta.dx / dx).clamp(
                    -1.0,
                    1.0,
                  ),
                  (layout.alignment.y + 2 * event.delta.dy / dy).clamp(
                    -1.0,
                    1.0,
                  ),
                ),
              ),
          child:
              BlocSelector<BleTerminalSession, BleTerminalState, TerminalPhase>(
                bloc: session,
                selector: (state) => state.phase,
                builder: _statusButton,
              ),
        ),
      ),
    );
  }

  Widget _statusButton(BuildContext context, TerminalPhase phase) {
    final colors = Theme.of(context).colorScheme;
    final s = S.of(context);
    final (icon, color, label) = switch (phase) {
      TerminalPhase.unlocked => (
        Icons.check,
        const Color(0xff087d59),
        s.bleUnlocked,
      ),
      TerminalPhase.error => (Icons.priority_high, colors.error, s.bleError),
      TerminalPhase.disconnected => (
        Icons.bluetooth,
        colors.secondary,
        s.bleDisconnected,
      ),
      TerminalPhase.locked => (
        Icons.lock_outline,
        colors.secondary,
        s.bleLocked,
      ),
      TerminalPhase.reconnecting => (
        Icons.sync,
        const Color(0xff995300),
        s.bleReconnecting,
      ),
      TerminalPhase.scanning => (
        Icons.bluetooth_searching,
        colors.secondary,
        s.bleScanning,
      ),
      TerminalPhase.securing => (
        Icons.lock_outline,
        colors.secondary,
        s.bleSecuring,
      ),
      TerminalPhase.connecting => (
        Icons.sync,
        colors.secondary,
        s.bleConnecting,
      ),
    };
    return Semantics(
      value: label,
      child: SizedBox.square(
        dimension: _diameter,
        child: FloatingActionButton(
          heroTag: null,
          tooltip: s.bleTerminal,
          backgroundColor: colors.primary,
          foregroundColor: colors.onPrimary,
          shape: const CircleBorder(),
          onPressed: () => layout.update(mode: _Mode.docked),
          child: Badge(
            backgroundColor: color,
            alignment: Alignment.bottomRight,
            offset: const Offset(14, -4),
            largeSize: 20,
            padding: EdgeInsets.zero,
            label: Icon(icon, size: 14, color: Colors.white),
            child: const Icon(Icons.terminal_rounded, size: 26),
          ),
        ),
      ),
    );
  }
}
