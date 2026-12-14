import 'package:material_ui/material_ui.dart';

import '../services/ride_recorder_controller.dart';
import 'screens/history_screen.dart';
import 'screens/ride_screen.dart';
import 'screens/settings_screen.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({
    super.key,
    required this.controller,
  });

  final RideRecorderController controller;

  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _selectedIndex = 0;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final isRecording = widget.controller.telemetry.isRecording;
        return Scaffold(
          body: IndexedStack(
            index: _selectedIndex,
            children: [
              RideScreen(
                controller: widget.controller,
                onOpenSettings: () => setState(() => _selectedIndex = 2),
              ),
              HistoryScreen(controller: widget.controller),
              SettingsScreen(controller: widget.controller),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _selectedIndex,
            onDestinationSelected: (index) {
              setState(() => _selectedIndex = index);
              if (index == 1) {
                widget.controller.refreshHistoryAndStats();
              }
            },
            destinations: [
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: isRecording,
                  child: const Icon(Icons.speed_outlined),
                ),
                selectedIcon: Badge(
                  isLabelVisible: isRecording,
                  child: const Icon(Icons.speed_rounded),
                ),
                label: 'Ride',
              ),
              const NavigationDestination(
                icon: Icon(Icons.history_outlined),
                selectedIcon: Icon(Icons.history_rounded),
                label: 'History',
              ),
              const NavigationDestination(
                icon: Icon(Icons.tune_outlined),
                selectedIcon: Icon(Icons.tune_rounded),
                label: 'Settings',
              ),
            ],
          ),
        );
      },
    );
  }
}
