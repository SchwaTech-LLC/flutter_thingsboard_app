import 'package:go_router/go_router.dart';
import 'package:thingsboard_app/modules/ble_terminal/ble_terminal_dock.dart';

/// Keep the terminal inside each signed-in page, below its dialogs and sheets.
class AppRoute extends GoRoute {
  AppRoute({
    required super.path,
    required GoRouterWidgetBuilder builder,
    super.parentNavigatorKey,
    super.routes,
  }) : super(
         builder:
             (context, state) =>
                 BleTerminalDock(child: builder(context, state)),
       );
}
