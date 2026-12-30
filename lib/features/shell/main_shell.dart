import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../shared/widgets/app_background.dart';
import '../../shared/widgets/app_bottom_nav.dart';
import '../export/export_page.dart';
import '../map/map_page.dart';
import '../stations/stations_list_page.dart';

class MainShell extends ConsumerStatefulWidget {
  const MainShell({super.key});

  @override
  ConsumerState<MainShell> createState() => _MainShellState();
}

class _MainShellState extends ConsumerState<MainShell> {
  int _index = 0;

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      const MapPage(),
      const StationsListPage(),
      const ExportPage(),
    ];
    const navItems = AppBottomNav.defaultItems;
    final safeIndex = _index.clamp(0, pages.length - 1);

    return AppBackground(
      child: Scaffold(
        backgroundColor: Colors.transparent,
        body: IndexedStack(index: safeIndex, children: pages),
        bottomNavigationBar: AppBottomNav(
          index: safeIndex,
          items: navItems,
          onChanged: (i) => setState(() => _index = i),
        ),
      ),
    );
  }
}
