import 'package:flutter/widgets.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_page.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_provider.dart';

class BleTerminalRoutes {
  static const terminal = '/bleTerminal';
}

final bleTerminalRoutes = [
  GoRoute(
    path: BleTerminalRoutes.terminal,
    builder:
        (context, state) => Consumer(
          builder: (context, ref, _) {
            final session = ref.watch(bleTerminalSessionProvider);
            return session == null
                ? const SizedBox.shrink()
                : BleTerminalPage(key: ObjectKey(session), session: session);
          },
        ),
  ),
];
