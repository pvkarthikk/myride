import 'package:material_ui/material_ui.dart';

import '../services/ride_recorder_controller.dart';
import 'screens/history_screen.dart';
import 'screens/map_screen.dart';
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
  bool _mapVisited = false;
  String? _focusedMapSessionId;

  void _openMapForSession(String? sessionId) {
    setState(() {
      _mapVisited = true;
      _focusedMapSessionId = sessionId;
      _selectedIndex = 1;
    });
  }

  void _onSelectTab(int index) {
    setState(() {
      if (index == 1) _mapVisited = true;
      _selectedIndex = index;
    });
    if (index == 2) {
      widget.controller.refreshHistoryAndStats();
    } else if (index == 1) {
      widget.controller.tileManager.refreshRegionsAndStats();
    }
  }

  @override
  Widget build(BuildContext context) {
    final isLandscape =
        MediaQuery.of(context).orientation == Orientation.landscape;

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final isRecording = widget.controller.telemetry.isRecording;
        final isOfflineMap = widget.controller.settings.offlineMapMode;

        final bodyStack = IndexedStack(
          index: _selectedIndex,
          children: [
            RideScreen(
              controller: widget.controller,
              onOpenSettings: () => _onSelectTab(3),
              onOpenMap: () => _openMapForSession(null),
            ),
            if (_mapVisited)
              MapScreen(
                controller: widget.controller,
                focusedSessionId: _focusedMapSessionId,
              )
            else
              const SizedBox.shrink(),
            HistoryScreen(
              controller: widget.controller,
              onViewOnMap: _openMapForSession,
            ),
            SettingsScreen(controller: widget.controller),
          ],
        );

        if (isLandscape) {
          final scheme = Theme.of(context).colorScheme;
          return Scaffold(
            body: Row(
              children: [
                SafeArea(
                  right: false,
                  child: NavigationRail(
                    selectedIndex: _selectedIndex,
                    onDestinationSelected: _onSelectTab,
                    backgroundColor: scheme.surfaceContainer,
                    indicatorColor: scheme.primaryContainer,
                    labelType: NavigationRailLabelType.all,
                    destinations: [
                      NavigationRailDestination(
                        icon: Badge(
                          isLabelVisible: isRecording,
                          child: const Icon(Icons.speed_outlined),
                        ),
                        selectedIcon: Badge(
                          isLabelVisible: isRecording,
                          child: const Icon(Icons.speed_rounded),
                        ),
                        label: const Text('Ride'),
                      ),
                      NavigationRailDestination(
                        icon: Badge(
                          isLabelVisible: isOfflineMap,
                          label: const Text('OFF'),
                          child: const Icon(Icons.map_outlined),
                        ),
                        selectedIcon: Badge(
                          isLabelVisible: isOfflineMap,
                          label: const Text('OFF'),
                          child: const Icon(Icons.map_rounded),
                        ),
                        label: const Text('Map'),
                      ),
                      const NavigationRailDestination(
                        icon: Icon(Icons.history_outlined),
                        selectedIcon: Icon(Icons.history_rounded),
                        label: Text('History'),
                      ),
                      const NavigationRailDestination(
                        icon: Icon(Icons.tune_outlined),
                        selectedIcon: Icon(Icons.tune_rounded),
                        label: Text('Settings'),
                      ),
                    ],
                  ),
                ),
                VerticalDivider(
                  width: 1,
                  thickness: 1,
                  color: scheme.outlineVariant.withValues(alpha: 0.3),
                ),
                Expanded(child: bodyStack),
              ],
            ),
          );
        }

        return Scaffold(
          body: bodyStack,
          bottomNavigationBar: NavigationBar(
            selectedIndex: _selectedIndex,
            onDestinationSelected: _onSelectTab,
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
              NavigationDestination(
                icon: Badge(
                  isLabelVisible: isOfflineMap,
                  label: const Text('OFF'),
                  child: const Icon(Icons.map_outlined),
                ),
                selectedIcon: Badge(
                  isLabelVisible: isOfflineMap,
                  label: const Text('OFF'),
                  child: const Icon(Icons.map_rounded),
                ),
                label: 'Map',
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
