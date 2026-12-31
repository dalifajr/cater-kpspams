import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../data/models/cater_models.dart';
import '../../presentation/providers/cater_providers.dart';
import '../../presentation/screens/cash_payment_screen.dart';
import '../../presentation/screens/cater_home_screen.dart';
import '../../presentation/screens/login_screen.dart';
import '../../presentation/screens/meter_reading_screen.dart';
import '../../presentation/screens/midtrans_qris_screen.dart';
import '../../presentation/screens/printer_settings_screen.dart';
import '../../presentation/screens/setoran_detail_screen.dart';
import '../../presentation/screens/sync_sqlite_screen.dart';

/// Bridge Listenable agar GoRouter TIDAK pernah di-recreate saat authState berubah (Fix Bug #1).
class _RouterRefreshListenable extends ChangeNotifier {
  _RouterRefreshListenable(Ref ref) {
    ref.listen<CaterAuthState>(caterAuthProvider, (previous, next) {
      if (previous?.isAuthenticated != next.isAuthenticated ||
          previous?.isInitialized != next.isInitialized) {
        notifyListeners();
      }
    });
  }
}

/// Transisi Fade + Scale halus untuk perpindahan layar root (/login <-> /home).
CustomTransitionPage<void> _fadeScalePage({
  required GoRouterState state,
  required Widget child,
}) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: const Duration(milliseconds: 260),
    reverseTransitionDuration: const Duration(milliseconds: 200),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.97, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// Transisi Material 3 Shared-Axis Horizontal (Slide lembut + Fade) untuk layar detail (/reading, /payment).
CustomTransitionPage<void> _sharedAxisPage({
  required GoRouterState state,
  required Widget child,
}) {
  return CustomTransitionPage<void>(
    key: state.pageKey,
    child: child,
    transitionDuration: const Duration(milliseconds: 260),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = animation.drive(CurveTween(curve: Curves.easeOutCubic));
      return FadeTransition(
        opacity: curved,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.08, 0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

final routerProvider = Provider<GoRouter>((ref) {
  final refreshListenable = _RouterRefreshListenable(ref);
  ref.onDispose(refreshListenable.dispose);

  return GoRouter(
    initialLocation: '/login',
    refreshListenable: refreshListenable,
    redirect: (context, state) {
      final auth = ref.read(caterAuthProvider);
      if (!auth.isInitialized) return null;

      final loggedIn = auth.isAuthenticated;
      final onLogin = state.matchedLocation == '/login';

      if (!loggedIn && !onLogin) return '/login';
      if (loggedIn && onLogin) return '/home';
      return null;
    },
    routes: [
      GoRoute(
        path: '/login',
        pageBuilder: (context, state) => _fadeScalePage(
          state: state,
          child: const LoginScreen(),
        ),
      ),
      GoRoute(
        path: '/home',
        pageBuilder: (context, state) => _fadeScalePage(
          state: state,
          child: const CaterHomeScreen(),
        ),
      ),
      GoRoute(
        path: '/reading',
        pageBuilder: (context, state) {
          final customer = state.extra as CustomerItem;
          return _sharedAxisPage(
            state: state,
            child: MeterReadingScreen(customer: customer),
          );
        },
      ),
      GoRoute(
        path: '/payment',
        pageBuilder: (context, state) {
          final customer = state.extra as CustomerItem;
          return _sharedAxisPage(
            state: state,
            child: CashPaymentScreen(customer: customer),
          );
        },
      ),
      GoRoute(
        path: '/payment/qris',
        pageBuilder: (context, state) {
          final args = state.extra as MidtransQrisArgs;
          return _sharedAxisPage(
            state: state,
            child: MidtransQrisScreen(args: args),
          );
        },
      ),
      GoRoute(
        path: '/sync',
        pageBuilder: (context, state) => _sharedAxisPage(
          state: state,
          child: const SyncSqliteScreen(),
        ),
      ),
      GoRoute(
        path: '/printer',
        pageBuilder: (context, state) {
          final pendingReceipt = state.extra is String ? state.extra as String : null;
          return _sharedAxisPage(
            state: state,
            child: PrinterSettingsScreen(pendingReceiptText: pendingReceipt),
          );
        },
      ),
      GoRoute(
        path: '/setoran/period',
        pageBuilder: (context, state) {
          final args = state.extra as SetoranPeriodDetailArgs;
          return _sharedAxisPage(
            state: state,
            child: SetoranPeriodDetailScreen(args: args),
          );
        },
      ),
      GoRoute(
        path: '/setoran/history',
        pageBuilder: (context, state) {
          final history = state.extra as SetoranHistoryItem;
          return _sharedAxisPage(
            state: state,
            child: SetoranHistoryDetailScreen(history: history),
          );
        },
      ),
    ],
  );
});
