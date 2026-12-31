import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../features/attendance/presentation/screens/attendance_detail_screen.dart';
import '../../features/auth/presentation/screens/login_screen.dart';
import '../../features/auth/presentation/screens/splash_screen.dart';
import '../../features/customer/domain/entities/customer_entity.dart';
import '../../features/customer/presentation/screens/add_customer_screen.dart';
import '../../features/customer/presentation/screens/customer_detail_screen.dart';
import '../../features/customer/presentation/screens/customer_screen.dart';
import '../../features/customer/presentation/screens/rejected_customers_screen.dart';
import '../../features/daily_report/presentation/screens/daily_report_screen.dart';
import '../../features/forms/presentation/screens/forms_screen.dart';
import '../../features/forms/presentation/screens/market_form_fill_screen.dart';
import '../../features/home/presentation/screens/home_screen.dart';
import '../../features/notifications/presentation/screens/notifications_screen.dart';
import '../../features/product/presentation/providers/product_providers.dart';
import '../../features/product/presentation/screens/product_detail_screen.dart';
import '../../features/product/presentation/screens/products_screen.dart';
import '../../features/position_declaration/presentation/screens/position_declaration_history_screen.dart';
import '../../features/position_declaration/presentation/screens/position_declaration_screen.dart';
import '../../features/profile/presentation/screens/personal_info_screen.dart';
import '../../features/profile/presentation/screens/profile_screen.dart';
import '../../features/profile/presentation/screens/voice_to_text_screen.dart';
import '../../features/route/domain/entities/route_entity.dart';
import '../../features/route/presentation/screens/check_in_screen.dart';
import '../../features/route/presentation/screens/route_screen.dart';
import '../../features/travel/domain/entities/travel_day_entity.dart';
import '../../features/travel/presentation/screens/my_travel_screen.dart';
import '../../features/travel/presentation/screens/travel_leg_detail_screen.dart';
import '../../features/employee_tracking/presentation/screens/location_access_log_screen.dart';
import '../widgets/bottom_nav_bar.dart';
import '../widgets/top_app_bar.dart';
import '../services/route_restoration_service.dart';
import 'branch_animated_slide_container.dart';
import 'page_transitions.dart';

final rootNavigatorKey = GlobalKey<NavigatorState>();

/// Đường gốc của các tab — chỉ mở bằng `go`: `push` dựng thêm một khung tab trùng khoá với khung đang có, vỡ cây màn hình.
const tabRootPaths = {'/home', '/customers', '/routes', '/products', '/forms', '/profile'};

/// Mở [path] khi người dùng chạm thông báo. Đích là tab mà đang có màn nằm trên khung tab (check-in, điền phiếu…) thì Ở LẠI:
/// chuyển tab là gỡ màn đang làm dở, mất phần chưa lưu.
void openFromNotification(BuildContext context, String path) {
  if (!tabRootPaths.contains(Uri.tryParse(path)?.path)) {
    context.push(path);
  } else if (!(rootNavigatorKey.currentState?.canPop() ?? false)) {
    context.go(path);
  }
}
final rootScaffoldMessengerKey = GlobalKey<ScaffoldMessengerState>();

class MainShellScaffold extends ConsumerWidget {
  final StatefulNavigationShell navigationShell;

  const MainShellScaffold({super.key, required this.navigationShell});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Mất quyền xem Sản phẩm giữa phiên (làm tươi quyền khi mở app, #26951) mà đang đứng ở nhánh đó ⇒ về Trang chủ: nút
    // Sản phẩm đã ẩn khỏi thanh tab, không còn đường ra.
    ref.listen<bool>(productCatalogAccessProvider, (prev, canView) {
      if (!canView && navigationShell.currentIndex == NavBranch.products) {
        navigationShell.goBranch(NavBranch.home);
      }
    });
    return Scaffold(
      extendBody: true,
      // Topbar thuộc KHUNG CHUNG của các tab, không thuộc từng màn: chuyển tab chỉ nội dung trượt, topbar đứng yên, không vẽ
      // lại (avatar không tải lại) — chủ hệ thống yêu cầu 21/10/2026.
      appBar: const VthmTopAppBar(),
      body: navigationShell,
      bottomNavigationBar: VthmBottomNavBar(
        currentIndex: navigationShell.currentIndex,
        onTap: (index) {
          navigationShell.goBranch(
            index,
            initialLocation: index == navigationShell.currentIndex,
          );
        },
      ),
    );
  }
}

final appRouterProvider = Provider<GoRouter>((ref) {
  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/splash',
    routes: [
      GoRoute(
        path: '/splash',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) =>
            const NoTransitionPage(child: SplashScreen()),
      ),
      GoRoute(
        path: '/login',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) =>
            const NoTransitionPage(child: LoginScreen()),
      ),
      StatefulShellRoute(
        navigatorContainerBuilder: (context, navigationShell, children) =>
            BranchAnimatedSlideContainer(
              navigationShell: navigationShell,
              children: children,
            ),
        builder: (context, state, navigationShell) =>
            MainShellScaffold(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/home',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: HomeScreen()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/customers',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: CustomerScreen()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/routes',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: RouteScreen()),
              ),
            ],
          ),
          // Nhánh 3 = Sản phẩm (#26951) — LUÔN có trong cây để chỉ số nhánh cố định ([NavBranch]); người không có quyền
          // không thấy nút, vào thẳng đường (deep link / khôi phục route) thì về Trang chủ.
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/products',
                redirect: (context, state) => ref.read(productCatalogAccessProvider) ? null : '/home',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: ProductsScreen()),
                routes: [
                  GoRoute(
                    path: ':id',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) => ZoomPageTransition(
                      key: state.pageKey,
                      child: ProductDetailScreen(
                        productId: int.tryParse(state.pathParameters['id'] ?? '') ?? 0,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/forms',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: FormsScreen()),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/profile',
                pageBuilder: (context, state) =>
                    const NoTransitionPage(child: ProfileScreen()),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/route',
        redirect: (context, state) => '/routes',
      ),
      GoRoute(
        path: '/route/check-in',
        redirect: (context, state) => '/routes',
      ),
      GoRoute(
        path: '/attendance',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => ZoomPageTransition(
          key: state.pageKey,
          child: const AttendanceDetailScreen(),
        ),
      ),
      GoRoute(
        path: '/check-in',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => ZoomPageTransition(
          key: state.pageKey,
          child: CheckInScreen(
            dealer: state.extra is DealerEntity
                ? state.extra as DealerEntity
                : null,
          ),
        ),
      ),
      GoRoute(
        path: '/daily-report',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => ZoomPageTransition(
          key: state.pageKey,
          child: const DailyReportScreen(),
        ),
      ),
      GoRoute(
        path: '/position-declaration',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => ZoomPageTransition(
          key: state.pageKey,
          child: const PositionDeclarationScreen(),
        ),
      ),
      GoRoute(
        path: '/position-declaration/history',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => ZoomPageTransition(
          key: state.pageKey,
          child: const PositionDeclarationHistoryScreen(),
        ),
      ),
      GoRoute(
        path: '/position-declaration-history',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => ZoomPageTransition(
          key: state.pageKey,
          child: const PositionDeclarationHistoryScreen(),
        ),
      ),
      GoRoute(
        path: '/customers/add',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => ZoomPageTransition(
          key: state.pageKey,
          child: const AddCustomerScreen(),
        ),
      ),
      GoRoute(
        path: '/customers/rejected',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => ZoomPageTransition(
          key: state.pageKey,
          child: const RejectedCustomersScreen(),
        ),
      ),
      // Deep link web One / FCM Push Notification (§6 API-DUYET-DIEM-BAN-THAY-DOI-CHO-MOBILE-2026-10-15 & cập nhật 19/10/2026)
      GoRoute(
        path: '/crm/customers',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) {
          final openIdStr = state.uri.queryParameters['open'] ?? state.uri.queryParameters['id'];
          final openId = int.tryParse(openIdStr ?? '');
          if (openId != null && openId > 0) {
            return ZoomPageTransition(
              key: state.pageKey,
              child: CustomerDetailScreen(
                customer: CustomerEntity(
                  id: openId,
                  code: '',
                  name: 'Đang tải thông tin...',
                  type: 'Đang tải...',
                  route: 'Tuyến mặc định',
                  address: 'Đang tải địa chỉ...',
                  contactPerson: '',
                  phone: '',
                ),
              ),
            );
          }
          return const NoTransitionPage(child: CustomerScreen());
        },
      ),
      GoRoute(
        path: '/crm/my-customers',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) {
          final openIdStr = state.uri.queryParameters['open'] ?? state.uri.queryParameters['id'];
          final openId = int.tryParse(openIdStr ?? '');
          if (openId != null && openId > 0) {
            return ZoomPageTransition(
              key: state.pageKey,
              child: CustomerDetailScreen(
                customer: CustomerEntity(
                  id: openId,
                  code: '',
                  name: 'Đang tải thông tin...',
                  type: 'Đang tải...',
                  route: 'Tuyến mặc định',
                  address: 'Đang tải địa chỉ...',
                  contactPerson: '',
                  phone: '',
                ),
              ),
            );
          }
          return const NoTransitionPage(child: CustomerScreen());
        },
      ),
      GoRoute(
        path: '/customers/detail',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) {
          CustomerEntity? customer = state.extra is CustomerEntity
              ? state.extra as CustomerEntity
              : null;
          if (customer == null) {
            final openIdStr = state.uri.queryParameters['open'] ?? state.uri.queryParameters['id'];
            final openId = int.tryParse(openIdStr ?? '');
            if (openId != null && openId > 0) {
              customer = CustomerEntity(
                id: openId,
                code: '',
                name: 'Đang tải thông tin...',
                type: 'Đang tải...',
                route: 'Tuyến mặc định',
                address: 'Đang tải địa chỉ...',
                contactPerson: '',
                phone: '',
              );
            }
          }
          if (customer == null) {
            return ZoomPageTransition(
              key: state.pageKey,
              child: Scaffold(
                appBar: AppBar(title: const Text('Chi tiết điểm bán')),
                body: const Center(
                  child: Text('Không tìm thấy thông tin điểm bán'),
                ),
              ),
            );
          }
          return ZoomPageTransition(
            key: state.pageKey,
            child: CustomerDetailScreen(customer: customer),
          );
        },
      ),
      GoRoute(
        path: '/notifications',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => ZoomPageTransition(
          key: state.pageKey,
          child: const NotificationsScreen(),
        ),
      ),
      GoRoute(
        path: '/profile/personal-info',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => ZoomPageTransition(
          key: state.pageKey,
          child: const PersonalInfoScreen(),
        ),
      ),
      GoRoute(
        path: '/voice-to-text',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => ZoomPageTransition(
          key: state.pageKey,
          child: const VoiceToTextScreen(),
        ),
      ),
      GoRoute(
        path: '/forms/fill',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) {
          final args = state.extra is MarketFormFillArgs
              ? state.extra as MarketFormFillArgs
              : null;
          if (args == null) {
            return ZoomPageTransition(
              key: state.pageKey,
              child: Scaffold(
                appBar: AppBar(title: const Text('Biểu mẫu')),
                body: const Center(
                  child: Text('Không tìm thấy thông tin biểu mẫu'),
                ),
              ),
            );
          }
          return ZoomPageTransition(
            key: state.pageKey,
            child: MarketFormFillScreen(args: args),
          );
        },
      ),
      GoRoute(
        path: '/travel',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => ZoomPageTransition(
          key: state.pageKey,
          child: const MyTravelScreen(),
        ),
      ),
      GoRoute(
        path: '/travel/legs',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) {
          final day = state.extra is TravelDayEntity
              ? state.extra as TravelDayEntity
              : null;
          if (day == null) {
            return ZoomPageTransition(
              key: state.pageKey,
              child: Scaffold(
                appBar: AppBar(title: const Text('Chi tiết chặng')),
                body: const Center(
                  child: Text('Không tìm thấy thông tin ngày công'),
                ),
              ),
            );
          }
          return ZoomPageTransition(
            key: state.pageKey,
            child: TravelLegDetailScreen(day: day),
          );
        },
      ),
      GoRoute(
        path: '/location-access-log',
        parentNavigatorKey: rootNavigatorKey,
        pageBuilder: (context, state) => ZoomPageTransition(
          key: state.pageKey,
          child: const LocationAccessLogScreen(),
        ),
      ),
    ],
    errorBuilder: (context, state) => Scaffold(
      body: Center(child: Text('Không tìm thấy trang: ${state.uri}')),
    ),
  );

  router.routerDelegate.addListener(() {
    try {
      final uri = router.routerDelegate.currentConfiguration.uri.toString();
      if (uri.isNotEmpty && uri != '/splash' && uri != '/login') {
        RouteRestorationService.saveLastActiveRoute(uri);
      }
    } catch (_) {}
  });

  return router;
});
