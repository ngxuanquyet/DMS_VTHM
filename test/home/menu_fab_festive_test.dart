import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:vthm_dms/core/constants/app_assets.dart';
import 'package:vthm_dms/core/rules/mobile_rules_model.dart';
import 'package:vthm_dms/core/rules/mobile_rules_service.dart';
import 'package:vthm_dms/core/widgets/menu_fab_face.dart';
import 'package:vthm_dms/core/widgets/scroll_to_top_button.dart';
import 'package:vthm_dms/features/customer/presentation/viewmodels/rejected_read_status_notifier.dart';
import 'package:vthm_dms/features/customer/presentation/widgets/customer_circular_menu.dart';
import 'package:vthm_dms/features/route/presentation/widgets/route_circular_menu.dart';

/// Nút menu nổi ngày Tết: Thần Tài ló đầu trên nút, thụt xuống khi mở menu, không cản chạm, tự đứng yên.
void main() {
  tearDown(() => MobileRulesNotifier.latest = MobileRulesNotifier.preloaded = null);

  void festive(bool on) => MobileRulesNotifier.latest =
      MobileRules(festive: FestiveRules(enabled: on, startDate: '2000-01-01', endDate: '2999-12-31'));

  final head = find.byWidgetPredicate(
      (w) => w is LottieBuilder && (w.lottie as AssetLottie).assetName == AppAssets.festiveFabHead);

  final menus = <String, Widget>{
    'Khách hàng': CustomerCircularMenu(
        onSync: () {}, onSendOfflineData: () {}, onAddCustomer: () {}, onRefreshGps: () {}, pendingOfflineCount: 3),
    'Tuyến': RouteCircularMenu(
        onSync: () {}, onSendOfflineData: () {}, onAddCustomer: () {}, onRefreshGps: () {}, pendingOfflineCount: 3),
  };

  Future<void> pump(WidgetTester tester, Widget menu) async {
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    await tester.runAsync(() => AssetLottie(AppAssets.festiveFabHead).load());
    await tester.pumpWidget(ProviderScope(
      overrides: [hasUnreadRejectedProvider.overrideWithValue(false), unreadRejectedCountProvider.overrideWithValue(0)],
      child: MaterialApp(
        home: Scaffold(
            body: Stack(children: [
              ListView.builder(controller: scroll, itemExtent: 60, itemCount: 100, itemBuilder: (_, i) => Text('$i')),
              Positioned(
                right: 22,
                bottom: 88 + 56 + 12 + MenuFabFace.headRoom,
                child: ScrollToTopButton(controller: scroll, label: 'Lên đầu'),
              ),
              Positioned.fill(child: menu),
            ]),
        ),
      ),
    ));
    scroll.jumpTo(1000);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
  }

  for (final MapEntry(key: name, value: menu) in menus.entries) {
    testWidgets('$name: ngày thường không có Thần Tài, nút lên đầu giữ chỗ cũ', (tester) async {
      festive(false);
      await pump(tester, menu);
      expect(head, findsNothing);
      expect(MenuFabFace.headRoom, 0);
    });

    testWidgets('$name: ngày Tết ló đầu, không đè nút lên đầu, mở menu thì ẩn, xong 6 giây thì đứng yên', (tester) async {
      festive(true);
      await pump(tester, menu);
      expect(head, findsOneWidget);

      // Chóp mũ thấp hơn mép khung hình khoảng 5 px.
      final hatTop = tester.getRect(head).top + 4;
      expect(tester.getRect(find.byType(ScrollToTopButton)).bottom, lessThanOrEqualTo(hatTop));

      await tester.pump(const Duration(seconds: 6));
      await tester.pump(const Duration(seconds: 1));
      expect(tester.hasRunningAnimations, isFalse);

      AnimatedOpacity fade() => tester.widget(find.ancestor(of: head, matching: find.byType(AnimatedOpacity)).first);
      await tester.tap(find.byIcon(Icons.widgets_rounded));
      await tester.pump(const Duration(milliseconds: 400));
      await tester.pump(const Duration(milliseconds: 400));
      expect(fade().opacity, 0);
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pump(const Duration(milliseconds: 400));
      expect(fade().opacity, 1);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    });
  }
}
