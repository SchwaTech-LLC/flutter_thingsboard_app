import 'package:thingsboard_app/config/routes/v2/routes_config/app_route.dart';
import 'package:thingsboard_app/modules/notification/notification_page.dart';

class NotificationRoutes {
  static const notifications = '/notifications';
}

// Notification routes
final notificationRoutes = [
  AppRoute(
    path: NotificationRoutes.notifications,
    builder: (context, state) {

      return const  NotificationPage();
    },
  ),
];
