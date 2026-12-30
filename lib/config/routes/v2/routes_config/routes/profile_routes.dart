import 'package:go_router/go_router.dart';
import 'package:thingsboard_app/config/routes/v2/routes_config/app_route.dart';
import 'package:thingsboard_app/modules/profile/change_password_page.dart';
import 'package:thingsboard_app/modules/profile/profile_page.dart';
import 'package:thingsboard_app/modules/profile/widget/profile_edit_page.dart';

class ProfileRoutes {
  static const profile = '/profile';
  static const changePassword = '/changePassword';
  static const editeProfile =  '/edit';
}

// Profile routes
final List<GoRoute> profileRoutes = [
  AppRoute(
    path: ProfileRoutes.profile,
    builder: (context, state) {
      final fullscreen = state.uri.queryParameters['fullscreen'] == 'true';
      return ProfilePage(fullscreen: fullscreen);
    },
    routes: [
        AppRoute(path: ProfileRoutes.changePassword,
       builder: (context, state) => const ChangePasswordPage(),),
      AppRoute(path: ProfileRoutes.editeProfile,
       builder: (context, state) => const ProfileEditPage(),)
    ]
  ),
];
