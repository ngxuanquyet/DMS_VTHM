import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:vthm_dms/core/constants/app_assets.dart';
import 'package:vthm_dms/core/widgets/christmas_overlay.dart';

/// «Merry Christmas» ở Trang chủ (09/12/2026): mở app KHÔNG phát (thanh đồng bộ đang hiện); phát 1 lượt ngay trên bottom bar
/// mỗi lần quay lại tab Trang chủ, hết lượt tự ẩn, rời tab tắt ngay, không làm khung tab dựng lại.
class _Dem extends StatefulWidget {
  const _Dem();
  static int lanTao = 0;
  @override
  State<_Dem> createState() => _DemState();
}

class _DemState extends State<_Dem> {
  @override
  void initState() {
    super.initState();
    _Dem.lanTao++;
  }

  @override
  Widget build(BuildContext context) => const ColoredBox(color: Colors.white);
}

void main() {
  const thanhDuoi = 80.0;
  final noel = find.byType(LottieBuilder);

  Widget app(bool active) => MaterialApp(
        home: MediaQuery(
          data: const MediaQueryData(size: Size(400, 800), padding: EdgeInsets.only(bottom: thanhDuoi)),
          child: ChristmasOverlay(active: active, child: const _Dem()),
        ),
      );

  // Gồm cả tuyết của splash: test splash dựng VthmApp, sau đó runAsync nạp file bị treo ⇒ kiểm nạp file ở đây (file riêng).
  testWidgets('file Lottie mùa lễ nạp được', (tester) async {
    for (final a in [AppAssets.homeMerryChristmas, AppAssets.splashSnowFall]) {
      final c = await tester.runAsync(() => AssetLottie(a).load());
      expect(c!.duration, greaterThan(Duration.zero), reason: a);
    }
  });

  testWidgets('quay lại Trang chủ ⇒ hiện ngay trên bottom bar, hết lượt tự ẩn', (tester) async {
    await tester.pumpWidget(app(false));
    await tester.pumpWidget(app(true));
    expect(noel, findsOneWidget);
    expect(tester.getBottomLeft(find.ancestor(of: noel, matching: find.byType(ClipRect)).first).dy, tester.getSize(find.byType(ChristmasOverlay)).height - thanhDuoi, reason: 'đáy cảnh = mép trên bottom bar');
    expect(find.ancestor(of: noel, matching: find.byType(IgnorePointer)), findsWidgets);

    // Asset Lottie chỉ nạp xong ngoài fake-async: nạp trước vào cache, rồi chờ thật tới khi onLoaded đặt duration.
    await tester.runAsync(() => AssetLottie(AppAssets.homeMerryChristmas).load());
    final lottieCtrl = tester.widget<LottieBuilder>(noel).controller! as AnimationController;
    for (var i = 0; i < 100 && lottieCtrl.duration == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    }
    expect(lottieCtrl.duration, isNotNull, reason: 'onLoaded phải chạy');
    await tester.pump();
    await tester.pump(const Duration(seconds: 7));
    expect(noel, findsNothing, reason: 'phát xong 1 lượt thì gỡ khỏi cây');
  });

  testWidgets('rời tab tắt ngay; quay lại Trang chủ hiện lại; khung tab KHÔNG dựng lại', (tester) async {
    _Dem.lanTao = 0;
    await tester.pumpWidget(app(false));
    await tester.pumpWidget(app(true));
    expect(noel, findsOneWidget);
    await tester.pumpWidget(app(false));
    expect(noel, findsNothing);
    await tester.pumpWidget(app(true));
    expect(noel, findsOneWidget);
    expect(_Dem.lanTao, 1, reason: 'bật/tắt cảnh không được đổi cha của khung tab');
  });

  testWidgets('mở app vào Trang chủ ⇒ KHÔNG hiện (thanh đồng bộ đang hiện); mở ở tab khác cũng không', (tester) async {
    await tester.pumpWidget(app(true));
    await tester.pump(const Duration(seconds: 1));
    expect(noel, findsNothing);
    await tester.pumpWidget(Container());
    await tester.pumpWidget(app(false));
    expect(noel, findsNothing);
  });
}
