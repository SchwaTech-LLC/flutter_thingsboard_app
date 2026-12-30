import 'package:flutter/material.dart';
import 'package:flutter_hooks/flutter_hooks.dart';
import 'package:go_router/go_router.dart';
import 'package:hooks_riverpod/hooks_riverpod.dart';

import 'package:thingsboard_app/config/routes/v2/routes_config/routes/ble_terminal_routes.dart';
import 'package:thingsboard_app/config/themes/app_colors.dart';
import 'package:thingsboard_app/core/auth/login/provider/login_provider.dart';
import 'package:thingsboard_app/core/usecases/user_details_usecase.dart';
import 'package:thingsboard_app/generated/l10n.dart';
import 'package:thingsboard_app/locator.dart';
import 'package:thingsboard_app/modules/main/model/main_navigation_item.dart';
import 'package:thingsboard_app/modules/main/providers/navigation_helper.dart';
import 'package:thingsboard_app/modules/main/providers/navigation_provider.dart';
import 'package:thingsboard_app/modules/more/more_menu_item_widget.dart';
import 'package:thingsboard_app/modules/more/profle_widget.dart';
import 'package:thingsboard_app/modules/more/widgets/more_page_footer.dart';
import 'package:thingsboard_app/utils/services/notification_service.dart';

class MorePage extends HookConsumerWidget {
  const MorePage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final login = ref.watch(loginProvider);
    final items = ref.watch(navigationProvider.select((n) => n.morePages));
    final userDetails = getIt<UserDetailsUseCase>()(
      UserDetailsParams(
        firstName: login.user?.firstName ?? '',
        lastName: login.user?.lastName ?? '',
        email: login.user?.email ?? '',
      ),
    );
    useEffect(() {
      getIt<NotificationService>().updateNotificationsCount();
      return null;
    }, []);
    final divider = Divider(
      color: Colors.black.withValues(alpha: .05),
      thickness: 1,
      height: 0,
    );
    // The dock can leave less space than the profile and fixed actions need.
    // Scroll them with the menu while keeping the footer low on tall screens.
    return CustomScrollView(
      slivers: [
        SliverPadding(
          padding: const EdgeInsets.fromLTRB(16, 24, 16, 12),
          sliver: SliverToBoxAdapter(
            child: Column(
              spacing: 20,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ProfileWidget(userDetails: userDetails, user: login.user),
                if (items.isNotEmpty) ...[
                  divider,
                  Column(
                    children: [
                      for (final item in items)
                        MoreMenuItemWidget(
                          TbMainNavigationItem(
                            title: NavigationHelper.getLocalizedTitle(
                              context,
                              item.id,
                              item.path,
                              item.title,
                            ),
                            icon: item.icon,
                            path: item.path,
                            showAdditionalIcon: item.showNotificationBadge,
                          ),
                          onTap: () => context.push(item.path),
                        ),
                    ],
                  ),
                ],
                divider,
                MoreMenuItemWidget(
                  TbMainNavigationItem(
                    title: S.of(context).bleTerminal,
                    icon: Icons.bluetooth,
                    path: BleTerminalRoutes.terminal,
                  ),
                  onTap: () => context.push(BleTerminalRoutes.terminal),
                ),
                MoreMenuItemWidget(
                  TbMainNavigationItem(
                    title: S.of(context).logout,
                    icon: Icons.logout,
                    path: '',
                  ),
                  showTrailing: false,
                  color: AppColors.textError,
                  onTap: () => ref.read(loginProvider.notifier).logout(),
                ),
              ],
            ),
          ),
        ),
        const SliverFillRemaining(
          hasScrollBody: false,
          child: Align(
            alignment: AlignmentDirectional.bottomStart,
            child: Padding(
              padding: EdgeInsets.fromLTRB(16, 0, 16, 24),
              child: MorePageFooter(),
            ),
          ),
        ),
      ],
    );
  }
}
