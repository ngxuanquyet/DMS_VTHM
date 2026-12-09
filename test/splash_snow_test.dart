import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:vthm_dms/core/constants/app_assets.dart';
import 'package:vthm_dms/main.dart';

/// Màn splash (09/12/2026): tuyết rơi phủ TOÀN màn, nằm DƯỚI logo + chữ, không chặn chạm.
void main() {
  testWidgets('tuyết phủ toàn màn, vẽ dưới logo + chữ', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: VthmApp()));
    await tester.pump();

    final tuyet = find.byWidgetPredicate(
      (w) => w is LottieBuilder && w.lottie is AssetLottie && (w.lottie as AssetLottie).assetName == AppAssets.splashSnowFall,
    );
    expect(tuyet, findsOneWidget);
    expect(tester.getSize(tuyet), tester.getSize(find.byType(Scaffold).first), reason: 'phủ kín thân màn, không bị SafeArea cắt');
    expect(find.ancestor(of: tuyet, matching: find.byType(IgnorePointer)), findsWidgets);

    // Stack vẽ con theo thứ tự: tuyết là con ĐẦU ⇒ logo + chữ vẽ đè lên tuyết.
    final stack = tester.widget<Stack>(find.ancestor(of: tuyet, matching: find.byType(Stack)).first);
    bool chua(Widget con, Finder f) => find.descendant(of: find.byWidget(con), matching: f).evaluate().isNotEmpty;
    expect(stack.children.indexWhere((c) => chua(c, tuyet)), 0);
    expect(stack.children.indexWhere((c) => chua(c, find.byType(SvgPicture))), greaterThan(0));

    await tester.pump(const Duration(seconds: 3));
  });
}
