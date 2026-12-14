import 'package:material_ui/material_ui.dart';

import 'models/ride_settings.dart';
import 'services/ride_recorder_controller.dart';
import 'theme/expressive_theme.dart';
import 'ui/home_shell.dart';

class MyRideApp extends StatefulWidget {
  const MyRideApp({
    super.key,
    this.controller,
  });

  final RideRecorderController? controller;

  @override
  State<MyRideApp> createState() => _MyRideAppState();
}

class _MyRideAppState extends State<MyRideApp> {
  late final RideRecorderController _controller;
  late final bool _ownsController;

  @override
  void initState() {
    super.initState();
    _ownsController = widget.controller == null;
    _controller = widget.controller ?? RideRecorderController();
    _controller.initialize();
  }

  @override
  void dispose() {
    if (_ownsController) {
      _controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _controller,
      builder: (context, _) {
        final themeMode = switch (_controller.settings.themePreference) {
          AppThemePreference.system => ThemeMode.system,
          AppThemePreference.light => ThemeMode.light,
          AppThemePreference.dark => ThemeMode.dark,
        };

        return MaterialApp(
          title: 'MyRide',
          debugShowCheckedModeBanner: false,
          theme: ExpressiveTheme.light(),
          darkTheme: ExpressiveTheme.dark(),
          themeMode: themeMode,
          home: HomeShell(controller: _controller),
        );
      },
    );
  }
}
