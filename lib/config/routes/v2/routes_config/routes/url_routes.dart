import 'package:thingsboard_app/config/routes/v2/routes_config/app_route.dart';
import 'package:thingsboard_app/modules/url/url_page.dart';

class UrlRoutes {
  static const url = '/url';
}

// URL page routes
final urlRoutes = [
  AppRoute(
    path: '${UrlRoutes.url}/:link',

    builder: (context, state) {
      final link = state.pathParameters['link'] ?? '';
      final decodedUrl = Uri.decodeQueryComponent(link);

      return UrlPage(url: decodedUrl);
    },
  ),
];
