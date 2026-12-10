import 'package:flutter/foundation.dart';

import 'flow_widgets.dart';
import 'route_sync.dart';

/// Centralized navigation and tab-history state manager for [CivilTrustHome].
class AppShellController extends ChangeNotifier {
  AppShellController({
    required this.verificationOnly,
    String? initialFragment,
  }) : _currentTab = tabFromFragment(
         initialFragment ?? '',
         verificationOnly: verificationOnly,
       );

  static const homeTab = 0;
  static const joinTab = 1;
  static const recordsTab = 2;
  static const verifyTab = 3;

  final bool verificationOnly;
  int _currentTab;
  final List<int> _history = [];
  final Map<int, TabBackController> _backControllers = {};

  int get currentTab => _currentTab;

  TabBackController backControllerFor(int tab) =>
      _backControllers.putIfAbsent(tab, TabBackController.new);

  static int tabFromFragment(
    String fragment, {
    bool verificationOnly = false,
  }) {
    if (verificationOnly) {
      return fragment == '/verify' ? 1 : 0;
    }
    if (fragment.startsWith('join=') || fragment == '/join') return joinTab;
    return switch (fragment) {
      '/records' => recordsTab,
      '/verify' => verifyTab,
      '/create' || '/home' || _ => homeTab,
    };
  }

  static String fragmentForTab(int tab, {bool verificationOnly = false}) {
    if (verificationOnly) {
      return tab == 1 ? '/verify' : '/home';
    }
    return switch (tab) {
      joinTab => '/join',
      recordsTab => '/records',
      verifyTab => '/verify',
      _ => '/home',
    };
  }

  void goTo(int tab) {
    if (tab == _currentTab) return;
    _history.remove(tab);
    _history.add(_currentTab);
    if (_history.length > 10) {
      _history.removeAt(0);
    }
    _currentTab = tab;
    if (kIsWeb) {
      replaceHashRoute(
        fragmentForTab(tab, verificationOnly: verificationOnly),
      );
    }
    notifyListeners();
  }

  /// Handles system Back: steps back inside the active tab's sub-flow first,
  /// then pops tab history, then returns to [homeTab]. Returns `false` only when
  /// already at [homeTab] with no active sub-step (caller should exit app).
  bool handleBack() {
    final activeBack = _backControllers[_currentTab];
    if (activeBack != null && activeBack.handleBack()) {
      return true;
    }
    if (_history.isNotEmpty) {
      _currentTab = _history.removeLast();
      if (kIsWeb) {
        replaceHashRoute(
          fragmentForTab(_currentTab, verificationOnly: verificationOnly),
        );
      }
      notifyListeners();
      return true;
    }
    if (_currentTab != homeTab) {
      _currentTab = homeTab;
      if (kIsWeb) {
        replaceHashRoute(
          fragmentForTab(homeTab, verificationOnly: verificationOnly),
        );
      }
      notifyListeners();
      return true;
    }
    return false;
  }
}
