import 'package:get/get.dart';

import '../screens/splash_screen.dart';
import '../screens/home_screen.dart';
import '../screens/model_library_screen.dart';
import '../screens/settings_screen.dart';
import '../screens/remote_model_server_screen.dart';
import '../screens/logs_screen.dart';

class AppRoutes {
  static const splash = '/splash';
  static const home = '/home';
  static const modelLibrary = '/models';
  static const settings = '/settings';
  static const remoteModelServer = '/remote-model-server';
  static const logs = '/logs';

  static final pages = [
    GetPage(name: splash, page: () => const SplashScreen()),
    GetPage(name: home, page: () => const HomeScreen()),
    GetPage(
      name: modelLibrary,
      page: () => const ModelLibraryScreen(),
      transition: Transition.rightToLeft,
    ),
    GetPage(
      name: settings,
      page: () => const SettingsScreen(),
      transition: Transition.rightToLeft,
    ),
    GetPage(
      name: remoteModelServer,
      page: () => const RemoteModelServerScreen(),
      transition: Transition.rightToLeft,
    ),
    GetPage(
      name: logs,
      page: () => const LogsScreen(),
      transition: Transition.rightToLeft,
    ),
  ];
}
