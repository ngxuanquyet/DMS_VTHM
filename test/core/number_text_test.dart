import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/dynamic_form/dynamic_form_builder.dart';
import 'package:vthm_dms/core/dynamic_form/models/dynamic_form_field.dart';
import 'package:vthm_dms/core/utils/number_text.dart';

/// Rà soát 31/12/2026 — ô SỐ: gõ «12,5» từng bị bỏ im lặng, «1.500» thành 1,5. Cùng luật với máy chủ
/// (`FormValidator::normalizeNumberString`).
void main() {
  test('đọc số kiểu Việt / Anh như máy chủ', () {
    const ok = <String, num>{
      '12,5': 12.5, '12.5': 12.5, '1.500': 1500, '1,500': 1500, '1.234.567': 1234567, '1.234,5': 1234.5, '1,234.5': 1234.5,
      '0.500': 0.5, '0,5': 0.5, '-3,2': -3.2, '1500': 1500, '1234.567': 1234.567, '1 500': 1500, '1 500,5': 1500.5, '12,': 12, ' 7 ': 7, ',5': 0.5,
    };
    ok.forEach((text, value) => expect(NumberText.parse(text), value, reason: text));
    for (final bad in ['', '-', 'abc', '1.23.4', '1.2,3,4', '1 500.000', '01.234.567', '0x10', '15 00']) {
      expect(NumberText.parse(bad), isNull, reason: bad);
    }
  });

  test('sai dạng thì GIỮ chữ để báo lỗi; hiện số ra chữ rồi đọc lại phải ra đúng số', () {
    expect(NumberText.toAnswer(''), isNull);
    expect(NumberText.toAnswer('1.23.4'), '1.23.4');
    expect(NumberText.isMalformed('1.23.4'), isTrue);
    expect(NumberText.isMalformed('10.5'), isFalse, reason: 'giá trị đang lưu dạng chuỗi số');
    expect(NumberText.isMalformed('12,5'), isFalse, reason: 'hồ sơ cũ lưu chuỗi kiểu Việt');
    for (final n in <num>[1.302, 10.5, 1500, 1234.567, 0.125, 25.0]) {
      expect(NumberText.parse(NumberText.format(n)), n, reason: '$n');
    }
  });

  testWidgets('form điểm bán: «10,5» ra 10.5; sai dạng thì chặn Lưu', (tester) async {
    final key = GlobalKey<DynamicFormBuilderState>();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: DynamicFormBuilder(
            key: key,
            fields: const [DynamicFormField(code: 'dien_tich', label: 'Diện tích', type: DynamicFormFieldType.number)],
            initialData: const {'dien_tich': 10},
          ),
        ),
      ),
    ));
    await tester.enterText(find.byType(TextField), '10,5');
    await tester.pump();
    expect(find.text('10,5'), findsOneWidget);
    expect(key.currentState!.validate(focusFirstError: false), isTrue);
    expect(key.currentState!.getFormData()['dien_tich'], 10.5);

    await tester.enterText(find.byType(TextField), '1.23.4');
    await tester.pump();
    expect(key.currentState!.validate(focusFirstError: false), isFalse);
    expect(key.currentState!.firstErrorMessage, contains('sai dạng số'));

    await tester.enterText(find.byType(TextField), '');
    await tester.pump();
    expect(key.currentState!.validate(focusFirstError: false), isTrue);
    expect(key.currentState!.getFormData()['dien_tich'], isNull);
  });
}
