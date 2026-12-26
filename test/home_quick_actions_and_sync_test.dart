import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:vthm_dms/features/home/presentation/widgets/home_quick_actions.dart';

void main() {
  group('HomeQuickActions Widget Tests', () {
    testWidgets(
      'Renders Chấm công, Viếng thăm, and Báo cáo cards with proper styling and layout',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: HomeQuickActions())),
        );

        // 1. Verify "Chấm công" card
        expect(find.text('Chấm công'), findsOneWidget);
        expect(find.byIcon(Icons.access_time_filled_rounded), findsOneWidget);

        // 2. Verify "Viếng thăm" card
        expect(find.text('Viếng thăm'), findsOneWidget);
        expect(find.byIcon(Icons.storefront_rounded), findsOneWidget);

        // 3. Verify "Báo cáo" card
        expect(find.text('Báo cáo'), findsOneWidget);
        expect(find.byIcon(Icons.bar_chart_rounded), findsOneWidget);

        // 4. Verify background colors (pastel nhạt thanh lịch)
        final containerWidgets = tester
            .widgetList<Container>(find.byType(Container))
            .toList();
        final hasAmberCard = containerWidgets.any((c) {
          final decoration = c.decoration;
          return decoration is BoxDecoration &&
              decoration.color == const Color(0xFFFEF3C7);
        });
        final hasTealCard = containerWidgets.any((c) {
          final decoration = c.decoration;
          return decoration is BoxDecoration &&
              decoration.color == const Color(0xFFCCFBF1);
        });
        final hasIndigoCard = containerWidgets.any((c) {
          final decoration = c.decoration;
          return decoration is BoxDecoration &&
              decoration.color == const Color(0xFFEEF2FF);
        });

        expect(
          hasAmberCard,
          isTrue,
          reason: 'Chấm công card must have soft amber pastel color (0xFFFEF3C7)',
        );
        expect(
          hasTealCard,
          isTrue,
          reason: 'Viếng thăm card must have soft teal pastel color (0xFFCCFBF1)',
        );
        expect(
          hasIndigoCard,
          isTrue,
          reason: 'Báo cáo card must have soft indigo pastel color (0xFFEEF2FF)',
        );

        // 5. Verify layout: Báo cáo is below Chấm công (higher Y position)
        final chamCongCard = find.ancestor(of: find.text('Chấm công'), matching: find.byType(InkWell));
        final baoCaoCard = find.ancestor(of: find.text('Báo cáo'), matching: find.byType(InkWell));
        final viengThamCard = find.ancestor(of: find.text('Viếng thăm'), matching: find.byType(InkWell));
        final khaiBaoCard = find.ancestor(of: find.text('Khai báo vị trí'), matching: find.byType(InkWell));

        final chamCongOffset = tester.getTopLeft(chamCongCard);
        final baoCaoOffset = tester.getTopLeft(baoCaoCard);
        final viengThamOffset = tester.getTopLeft(viengThamCard);
        final khaiBaoOffset = tester.getTopLeft(khaiBaoCard);

        expect(baoCaoOffset.dy > chamCongOffset.dy, isTrue,
            reason: 'Báo cáo must be positioned vertically below Chấm công');
        expect((baoCaoOffset.dx - chamCongOffset.dx).abs() < 5, isTrue,
            reason: 'Báo cáo and Chấm công must be in the same left column');
        expect(viengThamOffset.dx > chamCongOffset.dx, isTrue,
            reason: 'Viếng thăm must be on the right column');

        // 6. Verify "Khai báo vị trí" card layout
        expect(find.text('Khai báo vị trí'), findsOneWidget);
        expect(find.byIcon(Icons.location_on_rounded), findsOneWidget);

        expect(khaiBaoOffset.dy > viengThamOffset.dy, isTrue,
            reason: 'Khai báo vị trí must be positioned vertically below Viếng thăm');
        expect((khaiBaoOffset.dx - viengThamOffset.dx).abs() < 5, isTrue,
            reason: 'Khai báo vị trí and Viếng thăm must be in the same right column');
      },
    );

    testWidgets('Bấm Khai báo vị trí mở màn khai báo; không còn nút Đồng bộ', (tester) async {
      final router = GoRouter(routes: [
        GoRoute(path: '/', builder: (_, __) => const Scaffold(body: HomeQuickActions())),
        GoRoute(path: '/position-declaration', builder: (_, __) => const Text('MAN_KHAI_BAO')),
      ]);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));

      expect(find.text('Đồng bộ'), findsNothing);
      await tester.tap(find.text('Khai báo vị trí'));
      await tester.pumpAndSettle();

      expect(find.text('MAN_KHAI_BAO'), findsOneWidget);
    });

    testWidgets(
      'Tapping Báo cáo card opens modal bottom sheet with report items',
      (tester) async {
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: HomeQuickActions())),
        );

        // Tap "Báo cáo"
        await tester.tap(find.text('Báo cáo'));
        await tester.pumpAndSettle();

        // Verify bottom sheet title
        expect(find.text('Báo cáo & Lịch sử'), findsOneWidget);

        // Verify report items
        expect(find.text('Báo cáo viếng thăm'), findsOneWidget);
        expect(find.text('Lịch sử chấm công'), findsOneWidget);
        expect(find.text('Quãng đường di chuyển'), findsOneWidget);
        expect(find.text('Lịch sử khai báo vị trí'), findsOneWidget);
        expect(find.text('Nghi vấn gian lận'), findsNothing);
      },
    );

    testWidgets('Máy xoay ngang: menu Báo cáo cuộn tới được mục cuối', (tester) async {
      tester.view.physicalSize = const Size(800, 360);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SingleChildScrollView(child: HomeQuickActions()))),
      );
      await tester.ensureVisible(find.text('Báo cáo'));
      await tester.tap(find.text('Báo cáo'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('Báo cáo gửi dữ liệu'));
      await tester.pumpAndSettle();
      expect(find.text('Báo cáo gửi dữ liệu').hitTestable(), findsOneWidget);
    });
  });
}
