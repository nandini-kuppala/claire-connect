// Signed-in app shell: Home · Chats · Orders · Profile. Connects the Nexconn engine on entry.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../app_services.dart';
import '../i18n/i18n.dart';
import 'home_screen.dart';
import 'inbox_screen.dart';
import 'orders_screen.dart';
import 'profile_screen.dart';

class ShellScreen extends StatefulWidget {
  const ShellScreen({super.key});
  @override
  State<ShellScreen> createState() => _ShellScreenState();
}

/// Android only (MainActivity): sends the app to the background, like the Home button.
const _appChannel = MethodChannel('ai.claireconnect/app');

class _ShellScreenState extends State<ShellScreen> {
  int _tab = 0;
  final _visits = <int>{0};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _boot());
  }

  Future<void> _boot() async {
    final services = AppServices.of(context);
    try {
      // Fresh chat token, language and trust from the server.
      await services.session.refreshMe();
      if (services.i18n.lang != services.session.language) await services.i18n.load(services.session.language);
    } catch (_) {/* offline: cached session still works */}
    unawaited(services.ensureChat().catchError((_) {}));
    // Calls: the web call layer signs in with the same session token (call/call_bridge.dart).
    final token = services.session.token;
    if (token != null && mounted) services.calls.signIn(token);
  }

  void _select(int i) => setState(() {
        _tab = i;
        _visits.add(i);
      });

  @override
  Widget build(BuildContext context) {
    final pages = <Widget>[
      HomeScreen(onOpenChats: () => _select(1)),
      _visits.contains(1) ? const InboxScreen() : const SizedBox.shrink(),
      _visits.contains(2) ? const OrdersScreen() : const SizedBox.shrink(),
      _visits.contains(3) ? const ProfileScreen() : const SizedBox.shrink(),
    ];
    // Back on a tab goes to Home, and on Home sends the app to the background instead of closing it, so the
    // Nexconn connection survives (see MainActivity.kt for why a closed activity breaks the chat engine).
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (AppServices.of(context).calls.onScreen) return; // the call screen is on top
        if (_tab != 0) return _select(0);
        _appChannel.invokeMethod<void>('moveToBack').catchError((_) {});
      },
      child: _scaffold(context, pages),
    );
  }

  Widget _scaffold(BuildContext context, List<Widget> pages) {
    return Scaffold(
      body: IndexedStack(index: _tab, children: pages),
      bottomNavigationBar: DecoratedBox(
        decoration: const BoxDecoration(border: Border(top: BorderSide(color: Color(0xFFE7E9EC)))),
        child: NavigationBar(
          selectedIndex: _tab,
          onDestinationSelected: _select,
          destinations: [
            NavigationDestination(icon: const Icon(Icons.home_outlined), selectedIcon: const Icon(Icons.home_rounded), label: context.t('nav.home')),
            NavigationDestination(icon: const Icon(Icons.chat_bubble_outline_rounded), selectedIcon: const Icon(Icons.chat_bubble_rounded), label: context.t('nav.chats')),
            NavigationDestination(icon: const Icon(Icons.inventory_2_outlined), selectedIcon: const Icon(Icons.inventory_2_rounded), label: context.t('nav.orders')),
            NavigationDestination(icon: const Icon(Icons.person_outline_rounded), selectedIcon: const Icon(Icons.person_rounded), label: context.t('nav.profile')),
          ],
        ),
      ),
    );
  }
}
