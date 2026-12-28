import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:lottie/lottie.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/constants/app_assets.dart';
import 'package:vthm_dms/core/rules/mobile_rules_model.dart';
import 'package:vthm_dms/core/rules/mobile_rules_service.dart';
import 'package:vthm_dms/core/theme/app_spacing.dart';
import 'package:vthm_dms/core/widgets/festive_animation.dart';
import 'package:vthm_dms/features/auth/presentation/screens/splash_screen.dart';
import 'package:vthm_dms/features/home/domain/entities/dashboard_entity.dart';
import 'package:vthm_dms/features/home/presentation/widgets/attendance_summary_card.dart';
import 'package:vthm_dms/features/home/presentation/widgets/festive_greeting.dart';
import 'package:vthm_dms/features/home/presentation/widgets/greeting_header.dart';
import 'package:vthm_dms/features/home/presentation/widgets/home_quick_actions.dart';

/// Giao diện Tết (28/12/2026, demo đã duyệt ở docs/mockups/dms-tet-2027-2026-12-28). `--dart-define=SHOT=true` xuất ảnh vào
/// docs/shots/debug/2026-12-28-dms-tet-2027/.
const _shot = bool.fromEnvironment('SHOT');
final _boundary = GlobalKey();

/// Tài sản đọc thẳng từ thư mục dự án; phông Inter thay bằng DejaVu Sans (không tải mạng).
Future<void> _setUpAssets() async {
  GoogleFonts.config.allowRuntimeFetching = false;
  const dejavu = '/usr/share/fonts/truetype/dejavu/DejaVuSans';
  const weights = {'Regular': '', 'Medium': '', 'SemiBold': '-Bold', 'Bold': '-Bold', 'Black': '-Bold', 'MediumItalic': ''};
  ByteData bytes(String path) => ByteData.sublistView(File(path).readAsBytesSync());
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (message) async {
    final key = Uri.decodeFull(utf8.decode(message!.buffer.asUint8List(message.offsetInBytes, message.lengthInBytes)));
    if (key == 'AssetManifest.bin') {
      return const StandardMessageCodec()
          .encodeMessage(<String, Object>{for (final k in weights.keys) 'google_fonts/Inter-$k.ttf': <Object>[]});
    }
    for (final w in weights.entries) {
      if (key == 'google_fonts/Inter-${w.key}.ttf') return bytes('$dejavu${w.value}.ttf');
    }
    return File(key).existsSync() ? bytes(key) : null;
  });
  Future<void> load(String family, String path) async {
    if (File(path).existsSync()) await (FontLoader(family)..addFont(Future.value(bytes(path)))).load();
  }

  await load('Roboto', '$dejavu.ttf');
  await load('MaterialIcons', '/opt/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf');
}

/// Bảng phóng 200% của Android 14+: chữ ≤ 12 gấp đôi, từ 30 trở lên gần như giữ nguyên.
class _NonLinearScaler extends TextScaler {
  const _NonLinearScaler();

  @override
  double scale(double fontSize) => fontSize <= 12 ? fontSize * 2 : 24 + (fontSize - 12) * (fontSize < 30 ? 14 / 18 : 33 / 40);

  @override
  double get textScaleFactor => 2;
}

FestiveRules _todayRules({bool enabled = true}) {
  final d = DateTime.now().toIso8601String().substring(0, 10);
  return FestiveRules(enabled: enabled, startDate: d, endDate: d);
}

Future<void> _pump(WidgetTester tester, Widget child, Size size, String shot, {double bottom = 0, TextScaler textScaler = TextScaler.noScaling}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(ProviderScope(
    child: RepaintBoundary(
      key: _boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        builder: (context, c) => MediaQuery(
          data: MediaQuery.of(context).copyWith(
              padding: EdgeInsets.only(top: 24, bottom: bottom), textScaler: textScaler),
          child: c!,
        ),
        home: child,
      ),
    ),
  ));
  // Lottie + SVG nạp bằng việc bất đồng bộ thật.
  for (var i = 0; i < 5; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pump(const Duration(milliseconds: 200));
  }
  if (!_shot) return;
  await tester.runAsync(() async {
    final img = await (_boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    File('../docs/shots/debug/2026-12-28-dms-tet-2027/$shot.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(data!.buffer.asUint8List());
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await _setUpAssets();
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockStreamHandler(
        const EventChannel('dev.fluttercommunity.plus/connectivity_status'), MockStreamHandler.inline(onListen: (_, _) {}));
    messenger.setMockMethodCallHandler(
        const MethodChannel('dev.fluttercommunity.plus/connectivity'), (_) async => <String>['none']);
    messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), (_) async => Directory.systemTemp.path);
  });
  tearDown(() => MobileRulesNotifier.preloaded = null);

  test('khoảng ngày tính cả hai đầu; tắt / thiếu ngày / ngày ngược / server cũ ⇒ không hiện', () {
    const r = FestiveRules(enabled: true, startDate: '2027-01-01', endDate: '2027-02-21');
    expect(r.isActive(DateTime(2026, 12, 31, 23, 59)), isFalse);
    expect(r.isActive(DateTime(2027, 1, 1)), isTrue);
    expect(r.isActive(DateTime(2027, 2, 21, 23, 59)), isTrue);
    expect(r.isActive(DateTime(2027, 2, 22)), isFalse);
    final now = DateTime(2027, 1, 15);
    expect(const FestiveRules(startDate: '2027-01-01', endDate: '2027-02-21').isActive(now), isFalse);
    expect(const FestiveRules(enabled: true, startDate: '2027-01-01').isActive(now), isFalse);
    expect(const FestiveRules(enabled: true, startDate: '2027-02-21', endDate: '2027-01-01').isActive(now), isFalse);
    expect(MobileRules.fromJson(const {}).festive.isActive(now), isFalse);
    final saved = jsonDecode(jsonEncode(const MobileRules(festive: r).toJson())) as Map<String, dynamic>;
    expect(MobileRules.fromJson(saved).festive.isActive(now), isTrue, reason: 'giữ được qua bản lưu trong máy');
  });

  for (final (name, size) in [('thuong', const Size(390, 844)), ('nho', const Size(360, 640))]) {
    testWidgets('màn mở đầu máy $name: hiệu ứng trên cùng, không đè logo, không tràn', (tester) async {
      MobileRulesNotifier.preloaded = MobileRules(festive: _todayRules());
      await _pump(tester, const SplashScreen(), size, 'splash-$name');
      expect(tester.takeException(), isNull);
      expect(find.byType(LottieBuilder), findsOneWidget);
      final ani = tester.getRect(find.byType(FestiveAnimation));
      expect(ani.top, 24, reason: 'ngay dưới thanh trạng thái');
      expect(ani.bottom, lessThanOrEqualTo(tester.getTopLeft(find.byKey(const ValueKey('splash_logo'))).dy));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });

    testWidgets('trang chủ máy $name, tên + chức danh dài: không đè lời chào và thẻ chấm công', (tester) async {
      await _pump(
        tester,
        Scaffold(
          appBar: AppBar(title: const Text('VTHM Đồng hành')),
          body: const SingleChildScrollView(
            padding: EdgeInsets.symmetric(horizontal: AppSpacing.marginMobile, vertical: AppSpacing.stackMd),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              FestiveGreeting(
                branch: AppAssets.lunarBranch,
                child: GreetingHeader(
                  greeting: DashboardGreetingEntity(
                      userName: 'Nguyễn Hoàng Phương Khánh', role: 'Giám sát bán hàng khu vực miền Bắc', currentDate: ''),
                ),
              ),
              SizedBox(height: AppSpacing.stackLg),
              AttendanceSummaryCard(festive: true),
              SizedBox(height: AppSpacing.stackMd),
              HomeQuickActions(),
            ]),
          ),
        ),
        size,
        'home-$name',
      );
      expect(tester.takeException(), isNull);
      final ani = tester.getRect(find.byType(FestiveAnimation));
      expect(ani.top, 24 + kToolbarHeight);
      expect(tester.getRect(find.byType(GreetingHeader)).right, lessThanOrEqualTo(ani.left + 5));
      expect(tester.getRect(find.byType(AttendanceSummaryCard)).top, greaterThanOrEqualTo(ani.top + ani.height * 0.73));
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  }

  for (final (name, size, bottom, scale, shown) in [
    ('dọc thấp, 3 nút, chữ 1.3', const Size(360, 640), 48.0, TextScaler.linear(1.3), true),
    ('chữ 200% kiểu Android 14 (chữ nhỏ phóng nhiều hơn)', const Size(390, 844), 48.0, _NonLinearScaler(), true),
    ('nằm ngang', const Size(640, 360), 0.0, TextScaler.noScaling, false),
  ]) {
    testWidgets('màn mở đầu $name: không tràn, thiếu chỗ thì bỏ hiệu ứng', (tester) async {
      MobileRulesNotifier.preloaded = MobileRules(festive: _todayRules());
      await _pump(tester, const SplashScreen(), size, 'splash-${name.split(' ').first}', bottom: bottom, textScaler: scale);
      expect(tester.takeException(), isNull);
      expect(find.byType(FestiveAnimation), shown ? findsOneWidget : findsNothing);
      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 30));
    });
  }

  testWidgets('lời chào ngắn: thẻ chấm công vẫn nằm dưới đèn lồng', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Column(children: [SizedBox(height: AppSpacing.stackMd), FestiveGreeting(branch: AppAssets.lunarBranch, child: SizedBox(height: 40, width: 100)), SizedBox(key: ValueKey('duoi'), height: AppSpacing.stackLg)]),
    ));
    final ani = tester.getRect(find.byType(FestiveAnimation));
    expect(tester.getRect(find.byKey(const ValueKey('duoi'))).bottom, greaterThanOrEqualTo(ani.top + ani.height * 0.73));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('tắt giao diện Tết: màn mở đầu như cũ', (tester) async {
    MobileRulesNotifier.preloaded = MobileRules(festive: _todayRules(enabled: false));
    await _pump(tester, const SplashScreen(), const Size(390, 844), 'splash-tat');
    expect(find.byType(FestiveAnimation), findsNothing);
    expect(tester.getSize(find.byKey(const ValueKey('splash_logo'))).height, 120);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 30));
  });
}
