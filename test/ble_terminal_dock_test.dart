import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';
import 'package:thingsboard_app/config/routes/v2/routes_config/app_route.dart';
import 'package:thingsboard_app/config/routes/v2/routes_config/routes/ble_terminal_routes.dart';
import 'package:thingsboard_app/core/auth/login/models/login_state.dart';
import 'package:thingsboard_app/core/auth/login/provider/login_provider.dart';
import 'package:thingsboard_app/generated/l10n.dart';
import 'package:thingsboard_app/locator.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_dock.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_page.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_provider.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_transport.dart';
import 'package:thingsboard_app/thingsboard_client.dart';

import 'ble_terminal_auth_test.dart' show TestLogin;
import 'ble_terminal_test.dart'
    show FakeTransport, MemoryStorage, testTerminalPasskey;

const _user = LoginState(
  isUserLoaded: true,
  userScope: Authority.CUSTOMER_USER,
);
const _unit = TerminalDevice(
  id: 'peripheral',
  name: 'GeneratorMonitor-00112233aa55',
  rssi: -43,
);

void main() {
  late FakeTransport transport;
  late ProviderContainer container;
  late TestLogin login;
  late GoRouter router;
  // Count hidden routes too. Only the active page should host a terminal.
  final bubble = find.byTooltip('BLE Terminal', skipOffstage: false);
  final panel = find.byType(BleTerminalPage, skipOffstage: false);

  Future<void> openDashboard(WidgetTester tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    getIt.registerSingleton<TbStorage>(MemoryStorage());
    addTearDown(() => getIt.unregister<TbStorage>());
    transport = FakeTransport();
    addTearDown(transport.dispose);
    container = ProviderContainer(
      overrides: [
        loginProvider.overrideWith(TestLogin.new),
        bleTerminalSessionProvider.overrideWith(
          (ref) => createTerminalSession(
            ref,
            transport: transport,
            terminalPasskey: testTerminalPasskey,
          ),
        ),
      ],
    );
    addTearDown(container.dispose);
    router = GoRouter(
      routes: [
        AppRoute(
          path: '/',
          builder:
              (context, _) => Scaffold(
                appBar: AppBar(title: const Text('Dashboard')),
                body: Align(
                  key: const ValueKey('dashboard-content'),
                  alignment: Alignment.topLeft,
                  child: TextButton(
                    onPressed: () => context.push('/device'),
                    child: const Text('Configure'),
                  ),
                ),
              ),
        ),
        AppRoute(
          path: '/device',
          builder: (_, _) => const Scaffold(body: Text('Device settings')),
        ),
        ...bleTerminalRoutes,
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp.router(
          routerConfig: router,
          theme: ThemeData(useMaterial3: false),
          supportedLocales: S.delegate.supportedLocales,
          localizationsDelegates: const [
            S.delegate,
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
        ),
      ),
    );
    await tester.pumpAndSettle();
    login = container.read(loginProvider.notifier) as TestLogin;
  }

  // Broadcast BLE stream cancellations can complete outside the test clock.
  Future<void> finishTeardown(WidgetTester tester) async {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(Duration.zero));
    await tester.pump();
  }

  Future<void> openAndConnect(WidgetTester tester) async {
    login.setLogin(_user);
    await tester.pumpAndSettle();
    await tester.tap(bubble);
    await tester.pumpAndSettle();
    expect(transport.scans.hasListener, isFalse);
    await tester.tap(find.text('Scan'));
    await tester.pump();
    transport.scans.add(_unit);
    await tester.pump();
    await tester.tap(find.text(_unit.name));
    await finishTeardown(tester);
    expect(transport.connectionIds, [_unit.id]);
    transport.connections.add(true);
    await tester.pump();
    expect(transport.writes, hasLength(1));
    transport.notify('BLE terminal unlocked\r\napp> connected\r\n');
    await tester.pumpAndSettle();
  }

  testWidgets('signed-in pages share the dock, draft and active link', (
    tester,
  ) async {
    await openDashboard(tester);
    final dashboard = find.byKey(const ValueKey('dashboard-content'));
    final dashboardElement = tester.element(dashboard);
    await openAndConnect(tester);
    final initialHeight = tester.getSize(panel).height;
    expect(
      tester.getBottomLeft(dashboard).dy,
      lessThan(tester.getTopLeft(panel).dy),
    );
    await tester.drag(
      find.bySemanticsLabel('Resize terminal'),
      const Offset(0, -90),
    );
    await tester.pumpAndSettle();
    final resizedHeight = tester.getSize(panel).height;
    expect(resizedHeight, greaterThan(initialHeight));
    await tester.tap(find.byTooltip('Expand terminal'));
    await tester.pumpAndSettle();
    expect(
      tester.getSize(panel).height,
      tester.getSize(find.byType(BleTerminalDock)).height,
    );
    await tester.tap(find.byTooltip('Dock terminal'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'label ');
    tester.view.viewInsets = const FakeViewPadding(bottom: 340);
    await tester.pumpAndSettle();
    expect(
      tester.getBottomLeft(find.byTooltip('Send command')).dy,
      lessThanOrEqualTo(504),
    );
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.tap(find.byTooltip('Minimize terminal'));
    await tester.pumpAndSettle();
    expect(panel, findsNothing);
    expect(tester.element(dashboard), same(dashboardElement));
    transport.notify('while minimized\r\n');
    final original = tester.getCenter(bubble);
    await tester.drag(bubble, const Offset(-190, -200));
    await tester.pumpAndSettle();
    final moved = tester.getCenter(bubble);
    expect(moved.dx, lessThan(original.dx));
    await tester.tap(bubble);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Configure'));
    await tester.pumpAndSettle();
    expect(find.text('Device settings'), findsOneWidget);
    expect(panel, findsOneWidget);
    expect(bubble, findsNothing);
    expect(tester.getSize(panel).height, resizedHeight);
    expect(
      tester.widget<TextField>(find.byType(TextField)).controller!.text,
      'label ',
    );
    expect(transport.writes, hasLength(1));
    transport.notify('device settings open\r\n');
    await tester.pumpAndSettle();
    expect(
      find.textContaining('device settings open', findRichText: true),
      findsOneWidget,
    );
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Device settings'), findsOneWidget);
    expect(panel, findsNothing);
    expect(bubble, findsOneWidget);
    expect(tester.getCenter(bubble), moved);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(tester.element(dashboard), same(dashboardElement));
    expect(tester.getCenter(bubble), moved);
    router.push(BleTerminalRoutes.terminal);
    await tester.pumpAndSettle();
    expect(bubble, findsNothing);
    expect(panel, findsOneWidget);
    expect(
      find.textContaining('while minimized', findRichText: true),
      findsOneWidget,
    );
    transport.notify('in More\r\n');
    router.pop();
    await tester.pumpAndSettle();
    await tester.tap(bubble);
    await tester.pumpAndSettle();
    expect(find.textContaining('in More', findRichText: true), findsOneWidget);
    tester.view.physicalSize = const Size(844, 390);
    await tester.pumpAndSettle();
    expect(
      tester.getTopRight(dashboard).dx,
      lessThanOrEqualTo(tester.getTopLeft(panel).dx),
    );
    expect(tester.element(dashboard), same(dashboardElement));
    expect(transport.connectionIds, [_unit.id]);
    expect(transport.notificationSubscriptions, 1);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(bubble, findsOneWidget);
    expect(transport.output.hasListener, isTrue);
  });

  testWidgets('cancel recovery, inspect the log after a scan and reconnect', (
    tester,
  ) async {
    await openDashboard(tester);
    await openAndConnect(tester);
    await tester.tap(find.byTooltip('Minimize terminal'));
    await tester.pumpAndSettle();
    transport.connections.add(false);
    await finishTeardown(tester);
    await tester.tap(bubble);
    await tester.pump();
    expect(find.textContaining('Reconnecting'), findsOneWidget);
    expect(find.byTooltip('Send command'), findsNothing);
    await tester.tap(find.byTooltip('Disconnect'));
    await finishTeardown(tester);
    await tester.tap(find.text('Scan'));
    await tester.pump();
    transport.scans.add(_unit);
    await tester.pump();
    await tester.tap(find.text('Stop scan'));
    await finishTeardown(tester);
    await tester.tap(find.text('Show log'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('app> connected', findRichText: true),
      findsOneWidget,
    );
    expect(transport.connectionIds, [_unit.id]);
    await tester.tap(find.text('Reconnect'));
    await tester.pump();
    transport.connections.add(true);
    await tester.pump();
    transport.notify('BLE terminal unlocked\r\napp> restored');
    await tester.pumpAndSettle();
    expect(transport.connectionIds, [_unit.id, _unit.id]);
    expect(
      find.textContaining('connected\napp> restored', findRichText: true),
      findsOneWidget,
    );
    expect(find.byTooltip('Send command'), findsOneWidget);
  });

  testWidgets('MFA and logout revoke dashboard access and discard the log', (
    tester,
  ) async {
    await openDashboard(tester);
    expect(bubble, findsNothing);
    login.setLogin(
      const LoginState(
        isUserLoaded: true,
        userScope: Authority.PRE_VERIFICATION_TOKEN,
      ),
    );
    await tester.pumpAndSettle();
    expect(bubble, findsNothing);
    await openAndConnect(tester);
    final session = container.read(bleTerminalSessionProvider)!;
    expect(session.state.transcript, contains('connected'));
    await tester.tap(find.byTooltip('Minimize terminal'));
    await tester.pumpAndSettle();
    login.setLogin(const LoginState(isUserLoaded: false));
    await finishTeardown(tester);
    await tester.pumpAndSettle();
    expect(bubble, findsNothing);
    expect(transport.connections.hasListener, isFalse);
    expect(transport.output.hasListener, isFalse);
    expect(session.isClosed, isTrue);
    expect(session.state.transcript, isEmpty);
    await session.sendCommand('help');
    expect(transport.writes, hasLength(1));
    login.setLogin(_user);
    await tester.pumpAndSettle();
    final fresh = container.read(bleTerminalSessionProvider)!;
    expect(fresh.state.transcript, isEmpty);
    expect(fresh.state.lastDevice, isNull);
  });
}
