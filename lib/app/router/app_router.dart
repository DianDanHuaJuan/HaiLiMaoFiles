import 'package:go_router/go_router.dart';

import '../../../features/backup/presentation/pages/backup_page.dart';
import '../../../features/devices/presentation/pages/device_list_page.dart';
import '../../../features/files/presentation/pages/file_browser_page.dart';
import '../../../features/home/presentation/pages/home_shell_page.dart';
import '../../../features/settings/presentation/pages/settings_page.dart';
import '../../../features/transfer/presentation/pages/transfer_page.dart';
import 'route_paths.dart';

GoRouter buildAppRouter() {
  return GoRouter(
    initialLocation: RoutePaths.devices,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            HomeShellPage(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: RoutePaths.devices,
                builder: (context, state) => const DeviceListPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: RoutePaths.files,
                builder: (context, state) => const FileBrowserPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: RoutePaths.transfer,
                builder: (context, state) => const TransferPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: RoutePaths.backup,
                builder: (context, state) => const BackupPage(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: RoutePaths.settings,
                builder: (context, state) => const SettingsPage(),
              ),
            ],
          ),
        ],
      ),
    ],
  );
}
