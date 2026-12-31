import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:vthm_dms/core/dynamic_form/dynamic_form_builder.dart';
import 'package:vthm_dms/core/dynamic_form/models/dynamic_form_field.dart';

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

/// Rà soát 31/12/2026 — ảnh điểm bán: đang đóng dấu ảnh thì không cho chụp chồng và chặn Lưu; ảnh ghép vào danh sách MỚI NHẤT.
void main() {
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
}
