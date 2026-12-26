import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/map/app_map_location_card.dart';
import 'package:vthm_dms/core/widgets/app_button.dart';
import 'package:vthm_dms/core/widgets/location_field_widget.dart';

/// Nút lấy vị trí ở MỌI màn dùng nền chuyển màu như nút «LƯU ĐIỂM BÁN» (chủ hệ thống yêu cầu 26/12/2026).
void main() {
  setUp(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity_status'), (_) async => null));

  Future<void> pump(WidgetTester tester, Widget child) => tester.pumpWidget(ProviderScope(
        child: MaterialApp(home: Scaffold(body: SingleChildScrollView(child: child))),
      ));

  AppButton button(WidgetTester tester) => tester.widget<AppButton>(find.byType(AppButton));

  testWidgets('thẻ bản đồ: chưa có và đã có vị trí đều là nút gradient', (tester) async {
    await pump(tester, const AppMapLocationCard(lat: null, lng: null));
    expect(button(tester).variant, AppButtonVariant.gradient);
    expect(find.text('LẤY VỊ TRÍ HIỆN TẠI'), findsOneWidget);

    await pump(tester, const AppMapLocationCard(lat: 10.7, lng: 106.6, initialAddress: 'Quận 1'));
    expect(button(tester).variant, AppButtonVariant.gradient);
    expect(find.text('CẬP NHẬT LẠI VỊ TRÍ HIỆN TẠI'), findsOneWidget);
    await tester.pump(const Duration(seconds: 10)); // hẹn giờ kiểm mạng lúc khởi động
  });

  testWidgets('màn chứa đang tự lấy vị trí ⇒ nút báo đang lấy, bấm không chạy chồng', (tester) async {
    var calls = 0;
    await pump(tester, AppMapLocationCard(lat: null, lng: null, isLocating: true, onLocate: () async => calls++));
    expect(find.text('Đang lấy vị trí GPS...'), findsOneWidget);
    await tester.tap(find.byType(AppButton));
    await tester.pump();
    expect(calls, 0);

    await pump(tester, AppMapLocationCard(lat: null, lng: null, onLocate: () async => calls++));
    await tester.tap(find.byType(AppButton));
    await tester.pump();
    expect(calls, 1);
  });

  testWidgets('ô vị trí trong biểu mẫu là nút gradient', (tester) async {
    await pump(tester, LocationFieldWidget(label: 'Vị trí', value: null, onChanged: (_) {}));
    expect(button(tester).variant, AppButtonVariant.gradient);
    expect(find.text('Lấy vị trí'), findsOneWidget);
  });
}
