import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/dynamic_form/bool_labels.dart';
import 'package:vthm_dms/core/widgets/form_fields/form_field_parts.dart';

/// Ô Đúng/Sai hai nút (chốt 08/12/2026): cặp nhãn theo `bool_labels`, chưa bấm = `null`, bấm nút nào gửi giá trị nút đó.
void main() {
  test('BoolLabels.of: vắng / lạ ⇒ Có/Không; true_false (phẳng hoặc config) ⇒ Đúng/Sai', () {
    expect(BoolLabels.of(null), ('Có', 'Không'));
    expect(BoolLabels.of({'bool_labels': 'yes_no'}), ('Có', 'Không'));
    expect(BoolLabels.of({'bool_labels': 'abc'}), ('Có', 'Không'));
    expect(BoolLabels.of({'bool_labels': 'true_false'}), ('Đúng', 'Sai'));
    expect(BoolLabels.of({'config': {'bool_labels': 'true_false'}}), ('Đúng', 'Sai'));
    expect(BoolLabels.of({'config': <dynamic>[]}), ('Có', 'Không'));
  });

  test('BoolLabels.valueOf: tập đúng như TRUE_VALUES phía server, trống ⇒ null', () {
    for (final v in [true, 1, '1', 'true']) {
      expect(BoolLabels.valueOf(v), isTrue);
    }
    for (final v in [false, 0, '0', 'false']) {
      expect(BoolLabels.valueOf(v), isFalse);
    }
    expect(BoolLabels.valueOf(null), isNull);
    expect(BoolLabels.valueOf(''), isNull);
  });

  testWidgets('FormBoolChoiceTile: hiện đúng nhãn, bấm Không ⇒ false, bấm Đúng ⇒ true; chỉ nút đang chọn có dấu ✓', (t) async {
    bool? got;
    Future<void> pump(bool? value, String yes, String no) => t.pumpWidget(MaterialApp(
          home: Scaffold(
            body: FormBoolChoiceTile(
              title: const Text('Có quầy kệ VTHM'),
              value: value,
              yesLabel: yes,
              noLabel: no,
              onChanged: (v) => got = v,
            ),
          ),
        ));

    await pump(null, 'Có', 'Không');
    expect(find.text('Có'), findsOneWidget);
    expect(find.text('Không'), findsOneWidget);
    expect(find.byIcon(Icons.check), findsNothing, reason: 'chưa chọn ⇒ cả hai nút trắng');

    await t.tap(find.text('Không'));
    expect(got, isFalse);

    await pump(true, 'Đúng', 'Sai');
    expect(find.byIcon(Icons.check), findsOneWidget);
    await t.tap(find.text('Sai'));
    expect(got, isFalse);
    await t.tap(find.text('Đúng'));
    expect(got, isTrue);
  });
}
