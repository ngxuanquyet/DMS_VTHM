import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:vthm_dms/features/route/presentation/screens/route_screen.dart';
import 'package:vthm_dms/features/route/presentation/viewmodels/route_view_model.dart';

/// Màn Tuyến: MỌI lần quay lại (đổi tab, đóng màn phủ lên) ⇒ bỏ lọc + chữ ô tìm kiếm (chủ hệ thống chốt 02/12/2026).
void main() {
  testWidgets('lọc + từ khoá bị xoá khi quay lại /routes từ màn khác', (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final router = GoRouter(
      initialLocation: '/routes',
      routes: [
        GoRoute(path: '/routes', builder: (_, __) => const RouteScreen()),
        GoRoute(path: '/check-in', builder: (_, __) => const Scaffold(body: Text('check-in'))),
      ],
    );
    addTearDown(router.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(container: container, child: MaterialApp.router(routerConfig: router)),
    );
    await tester.pump();

    await tester.enterText(find.byType(TextField), 'hoa');
    container.read(routeViewModelProvider.notifier).applyFilters(visitStatus: 'pending', customerType: 'Đại lý');
    await tester.pump(const Duration(milliseconds: 400)); // qua nhịp chờ gõ của ô tìm kiếm
    expect(container.read(routeViewModelProvider).hasActiveFilter, isTrue);
    expect(container.read(routeViewModelProvider).searchQuery, 'hoa');

    router.push('/check-in');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    // Chưa quay lại ⇒ lọc còn nguyên.
    expect(container.read(routeViewModelProvider).hasActiveFilter, isTrue);

    router.pop();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final state = container.read(routeViewModelProvider);
    expect(state.hasActiveFilter, isFalse);
    expect(state.searchQuery, '');
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text, '');
  });
}
