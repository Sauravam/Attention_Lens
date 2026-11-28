import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../widgets/bottom_nav_bar.dart';

/// App shell that wraps the 5 bottom-nav destinations.
/// Maintains the persistent bottom navigation bar across tab switches.
class AppShell extends StatelessWidget {
  final Widget child;

  const AppShell({super.key, required this.child});

  static const _routes = [
    '/dashboard',
    '/statement',
    '/timer',
    '/insights',
    '/settings',
  ];

  int _currentIndex(BuildContext context) {
    final location = GoRouterState.of(context).uri.toString();
    for (int i = 0; i < _routes.length; i++) {
      if (location.startsWith(_routes[i])) return i;
    }
    return 0;
  }

  @override
  Widget build(BuildContext context) {
    final index = _currentIndex(context);
    return Scaffold(
      body: child,
      bottomNavigationBar: AppBottomNavBar(
        currentIndex: index,
        onTap: (i) {
          if (i != index) {
            context.go(_routes[i]);
          }
        },
      ),
    );
  }
}
