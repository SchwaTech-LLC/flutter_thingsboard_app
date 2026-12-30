import 'package:go_router/go_router.dart';
import 'package:thingsboard_app/config/routes/v2/routes_config/app_route.dart';
import 'package:thingsboard_app/modules/more/more_page.dart';

class MoreRoutes {
  static const more = '/more';
}

// More routes
final List<GoRoute> moreRoutes = [
  AppRoute(
    path: MoreRoutes.more,
    builder: (context, state) {
      return const MorePage();
    },
    
  ),
];
