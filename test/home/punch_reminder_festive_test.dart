import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:vthm_dms/core/constants/app_assets.dart';
import 'package:vthm_dms/core/localization/app_strings.dart';
import 'package:vthm_dms/core/localization/app_language.dart';
import 'package:vthm_dms/core/rules/mobile_rules_model.dart';
import 'package:vthm_dms/core/rules/mobile_rules_service.dart';
import 'package:vthm_dms/features/home/presentation/widgets/attendance_punch_reminder.dart';

/// Lớp phủ nhắc chấm công: ngày Tết hiện Thần Tài, ngày thường (hoặc hết khoảng ngày) hiện robot.
void main() {
  setUp(AttendancePunchReminder.reset);
  tearDown(() {
    MobileRulesNotifier.latest = MobileRulesNotifier.preloaded = null;
    AttendancePunchReminder.reset();
  });

  Future<String> shownAsset(WidgetTester tester, FestiveRules festive) async {
    MobileRulesNotifier.latest = MobileRules(festive: festive);
    final target = GlobalKey();
    late BuildContext context;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (c) {
        context = c;
        return Align(alignment: Alignment.topLeft, child: SizedBox(key: target, width: 100, height: 100));
      }),
    ));
    final shown = AttendancePunchReminder.show(
      context: context,
      targetKey: target,
      strings: const AppStrings(AppLanguage.vi),
      userName: 'An',
      onPunchNow: () {},
    );
    expect(shown, isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(tester.takeException(), isNull);
    return (tester.widget<LottieBuilder>(find.byType(LottieBuilder)).lottie as AssetLottie).assetName;
  }

  testWidgets('trong khoảng ngày Tết ⇒ Thần Tài', (tester) async {
    expect(await shownAsset(tester, const FestiveRules(enabled: true, startDate: '2000-01-01', endDate: '2999-12-31')),
        AppAssets.punchReminderFestive);
  });

  testWidgets('hết khoảng ngày ⇒ robot', (tester) async {
    expect(await shownAsset(tester, const FestiveRules(enabled: true, startDate: '2000-01-01', endDate: '2000-01-02')),
        AppAssets.punchReminder);
  });

  testWidgets('tắt giao diện Tết ⇒ robot', (tester) async {
    expect(await shownAsset(tester, const FestiveRules(enabled: false, startDate: '2000-01-01', endDate: '2999-12-31')),
        AppAssets.punchReminder);
  });

  test('file Thần Tài đọc được, cùng khung và thời lượng với robot', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final a = await AssetLottie(AppAssets.punchReminderFestive).load();
    final b = await AssetLottie(AppAssets.punchReminder).load();
    expect(a.warnings, isEmpty);
    expect(a.bounds, b.bounds);
    expect(a.duration, b.duration);
  });
}
