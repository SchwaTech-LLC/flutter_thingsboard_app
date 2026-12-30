import 'package:thingsboard_app/config/routes/v2/router_2.dart';
import 'package:thingsboard_app/config/routes/v2/routes_config/app_route.dart';
import 'package:thingsboard_app/modules/asset/asset_details_page.dart';
import 'package:thingsboard_app/modules/asset/assets_page.dart';

class AssetRoutes {
  static const assets = '/assets';
  static const asset = '/asset';
}

// Asset management routes
final assetRoutes = [
  AppRoute(
    path: AssetRoutes.assets,
    builder: (context, state) {
      final searchMode = state.uri.queryParameters['search'] == 'true';
      return AssetsPage( searchMode: searchMode);
    },
    routes: [
 AppRoute(
     parentNavigatorKey: globalNavigatorKey,
    path: '${AssetRoutes.asset}/:id',
    builder: (context, state) {
      final id = state.pathParameters['id']!;

      return AssetDetailsPage( id);
    },
  ),
    ]
  ),
  
 
];
