import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/in_memory_shared_preferences_async.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';
import 'package:vthm_dms/features/forms/domain/entities/market_form_entity.dart';
import 'package:vthm_dms/features/forms/presentation/screens/market_form_fill_screen.dart';
import '../helpers/fake_inter_fonts.dart';

/// Kho ghi hỏng (đầy bộ nhớ…) sau khi bật [hong].
class _KhoHong extends InMemorySharedPreferencesStore {
  bool hong = false;
  _KhoHong() : super.empty();
  @override
  Future<bool> setValue(String valueType, String key, Object value) {
    if (hong) throw StateError('đầy bộ nhớ');
    return super.setValue(valueType, key, value);
  }
}

const _config = MarketFormConfigEntity(
  configId: 7,
  formId: 70,
  code: 'KS',
  name: 'Khảo sát điểm bán',
  kind: 'survey',
  isRequired: true,
  sortOrder: 1,
  schema: MarketFormSchemaEntity(blocks: [
    MarketFormBlockEntity(
      ref: 'ghi_chu',
      type: 'field',
      required: false,
      colSpan: 12,
      resolved: MarketFormResolvedEntity(code: 'ghi_chu', label: 'Ghi chú', inputType: 'text'),
    ),
  ]),
);

/// #25632: chọn «Lưu nháp» khi rời màn mà lần ghi cuối hỏng ⇒ báo và Ở LẠI màn (trước: ghi ở dispose, hỏng không ai biết).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('«Lưu nháp» rời màn, lần ghi hỏng ⇒ báo, không rời màn', (tester) async {
    fakeInterFonts();
    SharedPreferences.setMockInitialValues({});
    final kho = _KhoHong();
    SharedPreferencesStorePlatform.instance = kho;

    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(ctx).push(MaterialPageRoute<bool>(
                builder: (_) => const MarketFormFillScreen(
                  args: MarketFormFillArgs(config: _config, kind: 'survey', visitClientUuid: 'luot-1', visitId: -1),
                ),
              )),
              child: const Text('mở'),
            ),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('mở'));
    await tester.pumpAndSettle();

    await tester.enterText(find.byType(TextField).first, 'lần 1');
    await tester.pump(const Duration(seconds: 2)); // nhịp tự lưu ghi được
    await tester.pumpAndSettle();

    kho.hong = true;
    await tester.enterText(find.byType(TextField).first, 'lần 2');
    await tester.pump();

    await tester.binding.handlePopRoute(); // nút quay lại của hệ điều hành
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lưu nháp'));
    await tester.pumpAndSettle();

    expect(find.textContaining('Không lưu được nháp'), findsOneWidget);
    expect(find.byType(MarketFormFillScreen), findsOneWidget, reason: 'ở lại màn để người dùng xử lý');
  });
}
