import 'package:thingsboard_app/config/routes/v2/routes_config/app_route.dart';
import 'package:thingsboard_app/modules/home/home_page.dart';

class HomeRoutes {
  static const home = '/home';
}

// Root and home routes
final homeRoutes = [

      AppRoute(path: HomeRoutes.home,
 
       builder: (context, state) => const HomePage()),
 
];
