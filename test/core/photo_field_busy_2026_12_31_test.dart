import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:vthm_dms/core/dynamic_form/dynamic_form_builder.dart';
import 'package:vthm_dms/core/dynamic_form/models/dynamic_form_field.dart';
import 'package:vthm_dms/core/network/connectivity_provider.dart';

import '../helpers/fake_inter_fonts.dart';

class _Picker extends ImagePickerPlatform with MockPlatformInterfaceMixin {
  final shots = <Completer<XFile?>>[];

  @override
  Future<XFile?> getImageFromSource({required ImageSource source, ImagePickerOptions options = const ImagePickerOptions()}) {
    final c = Completer<XFile?>();
    shots.add(c);
    return c.future;
  }
}

class _Online extends ConnectivityNotifier {
  _Online() {
    state = const ConnectivityState(isOnline: true);
  }

  @override
  Future<bool> checkConnectivity() async => true;
}

/// Rà soát 31/12/2026 — ảnh điểm bán: đang đóng dấu ảnh thì không cho chụp chồng và chặn Lưu; ảnh ghép vào danh sách MỚI NHẤT.
void main() {
  setUp(() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(const MethodChannel('dev.fluttercommunity.plus/connectivity_status'), (_) async => null);
  });

  testWidgets('chụp ảnh đang xử lý ⇒ khoá nút thêm + chặn Lưu; xoá ảnh khác trong lúc đó thì ảnh đã xoá không hiện lại', (tester) async {
    fakeInterFonts();
    final picker = _Picker();
    ImagePickerPlatform.instance = picker;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (_) async => 1, // đã cấp
    );
    final key = GlobalKey<DynamicFormBuilderState>();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: DynamicFormBuilder(
            key: key,
            fields: const [DynamicFormField(code: 'anh', label: 'Ảnh', type: DynamicFormFieldType.photo, maxPhotos: 5, allowGallery: false)],
            initialData: const {'anh': ['cu.jpg']},
          ),
        ),
      ),
    ));

    await tester.tap(find.text('Thêm ảnh'));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    if (picker.shots.isEmpty) {
      await tester.tap(find.text('Chụp ảnh từ Camera'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
    }
    expect(picker.shots, hasLength(1));
    expect(find.text('Thêm ảnh'), findsNothing, reason: 'chụp chồng là mất ảnh đầu');
    expect(key.currentState!.validate(focusFirstError: false), isFalse);
    expect(key.currentState!.firstErrorMessage, contains('ảnh đang xử lý'));

    await tester.tap(find.byIcon(Icons.close));
    await tester.pump();
    // Tệp không tồn tại ⇒ đóng dấu trả ảnh gốc ngay.
    await tester.runAsync(() async {
      picker.shots.single.complete(XFile('moi.jpg'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();

    expect(key.currentState!.getFormData()['anh'], ['moi.jpg'], reason: 'lỗi cũ: ảnh vừa xoá hiện lại');
    expect(key.currentState!.validate(focusFirstError: false), isTrue);
    expect(find.text('Thêm ảnh'), findsOneWidget);
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('ma trận: gõ số ở loại đứng trước trong lúc đang đóng dấu ⇒ ảnh vẫn vào đúng loại, không kẹt Lưu', (tester) async {
    fakeInterFonts();
    final picker = _Picker();
    ImagePickerPlatform.instance = picker;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('flutter.baseflow.com/permissions/methods'),
      (_) async => 1,
    );
    tester.view.physicalSize = const Size(1200, 4000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final key = GlobalKey<DynamicFormBuilderState>();
    await tester.pumpWidget(ProviderScope(
      overrides: [connectivityProvider.overrideWith((ref) => _Online())],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: DynamicFormBuilder(
              key: key,
              fields: const [
                DynamicFormField(code: 'sos', label: 'Trưng bày', type: DynamicFormFieldType.displayMatrix, matrix: {
                  'own_skus': true,
                  'brands': [
                    {'code': 'vthm', 'name': 'VTHM', 'is_own': true},
                  ],
                  'types': [
                    {'code': 'ke', 'name': 'Kệ', 'max_photos': 3, 'min_photos': 0},
                    {'code': 'tu', 'name': 'Tủ', 'max_photos': 3, 'min_photos': 0},
                  ],
                }),
              ],
            ),
          ),
        ),
      ),
    ));
    await tester.enterText(find.byKey(const ValueKey('matrix_vthm_tu')), '2');
    await tester.pump();
    await tester.tap(find.text('Thêm ảnh'));
    await tester.pump(const Duration(seconds: 1));
    if (picker.shots.isEmpty) {
      await tester.tap(find.text('Chụp ảnh từ Camera'));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(picker.shots, hasLength(1));

    await tester.enterText(find.byKey(const ValueKey('matrix_vthm_ke')), '1');
    await tester.pump();
    await tester.runAsync(() async {
      picker.shots.single.complete(XFile('tu.jpg'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pump();

    final sos = key.currentState!.getFormData()['sos'] as Map;
    expect(sos['photos'], {'tu': ['tu.jpg']}, reason: 'lỗi: ảnh Tủ ghi sang Kệ');
    key.currentState!.validate(focusFirstError: false);
    expect(key.currentState!.firstErrorMessage ?? '', isNot(contains('ảnh đang xử lý')));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}
