import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:thingsboard_app/core/auth/login/provider/login_provider.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_session.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_transport.dart';

// The route shell holds this provider while navigating between the dashboard
// and More. Revoke the whole session, including its log, on an identity change.
final bleTerminalSessionProvider = Provider.autoDispose<BleTerminalSession?>(
  createTerminalSession,
);

BleTerminalSession? createTerminalSession(
  Ref ref, {
  BleTerminalTransport? transport,
  String terminalPasskey = BleTerminalSession.configuredPasskey,
}) {
  final identity = ref.watch(
    loginProvider.select(
      (login) =>
          login.isUserLoaded && login.isFullyAuthenticated()
              ? (login.user?.id?.id, login.userScope)
              : null,
    ),
  );
  if (identity == null) return null;

  final session = BleTerminalSession(
    transport ?? ReactiveBleTerminalTransport(),
    terminalPasskey: terminalPasskey,
  );
  final lifecycle = AppLifecycleListener(
    onStateChange: (state) {
      switch (state) {
        case AppLifecycleState.resumed:
          session.setForeground(true);
        case AppLifecycleState.hidden:
        case AppLifecycleState.paused:
          session.setForeground(false);
        case AppLifecycleState.detached:
          session.setForeground(false);
          unawaited(session.disconnect());
        case AppLifecycleState.inactive:
          // The native pairing dialog can temporarily take focus.
          break;
      }
    },
  );
  ref.onDispose(() {
    lifecycle.dispose();
    unawaited(session.close());
  });
  return session;
}
