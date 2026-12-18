import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/widgets/erp_partner_field_widget.dart';
import 'package:vthm_dms/core/services/erp_partner_options_service.dart';
import 'package:vthm_dms/features/forms/domain/entities/market_form_entity.dart';
import 'package:vthm_dms/features/forms/presentation/screens/market_form_fill_screen.dart';

import '../helpers/fake_inter_fonts.dart';
import 'erp_partner_field_test.dart' show FakeErpPartnerOptionsService;

const _config = MarketFormConfigEntity(
  configId: 909,
  formId: 909,
  code: 'form_tong_hop',
  name: 'Phiếu chăm sóc điểm bán',
  kind: 'survey',
  isRequired: true,
  sortOrder: 1,
  schema: MarketFormSchemaEntity(blocks: [
    MarketFormBlockEntity(
      ref: 'npp',
      type: 'field',
      required: true,
      colSpan: 12,
      resolved: MarketFormResolvedEntity(
        code: 'npp',
        label: 'Thuộc NPP',
        inputType: 'ref_sales_customer',
        config: {
          'multiple': true,
          'extra_options': ['Chưa xác định'],
        },
      ),
    ),
  ]),
  prefill: {
    'npp': ['01200001'],
  },
);

/// #26436 màn điền phiếu: mở mới ⇒ ô «Thuộc NPP» hiện NPP đang nối của điểm bán; không đụng gì mà thoát ⇒ không hỏi lưu nháp; xoá ô
/// điền sẵn rồi thoát ⇒ có hỏi (là thay đổi của người dùng).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Future<void> open(WidgetTester tester, String luot) async {
    fakeInterFonts();
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(ProviderScope(
      overrides: [
        erpPartnerOptionsServiceProvider.overrideWithValue(FakeErpPartnerOptionsService(const [
          ErpPartnerOption(code: '01200001', name: 'NPP Minh Phát'),
        ])),
      ],
      child: MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(ctx).push(MaterialPageRoute<bool>(
                builder: (_) => MarketFormFillScreen(
                  args: MarketFormFillArgs(config: _config, kind: 'survey', visitClientUuid: luot, visitId: -1),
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
  }

  testWidgets('mở mới hiện NPP đang nối, thoát không đụng gì ⇒ không hỏi; xoá ô điền sẵn rồi thoát ⇒ có hỏi', (tester) async {
    await open(tester, 'luot-26436');
    expect(find.text('NPP Minh Phát (01200001)'), findsOneWidget);
    expect(find.text('Chưa xác định NPP'), findsNothing);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Lưu nháp'), findsNothing);
    expect(find.byType(MarketFormFillScreen), findsNothing, reason: 'không đụng gì ⇒ thoát thẳng');

    await tester.tap(find.text('mở'));
    await tester.pumpAndSettle();
    expect(find.text('NPP Minh Phát (01200001)'), findsOneWidget);
    // Ô chọn nhiều không còn nút xoá TẤT CẢ (0b436bf) — gỡ thẻ bằng nút X của thẻ.
    await tester.tap(find.descendant(of: find.byType(ErpPartnerFieldWidget), matching: find.byIcon(Icons.close_rounded)));
    await tester.pumpAndSettle();
    expect(find.text('Chưa xác định NPP'), findsOneWidget, reason: 'bỏ hết NPP ⇒ ô tick hiện lại');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Lưu nháp'), findsOneWidget, reason: 'xoá ô điền sẵn là thay đổi của người dùng');
  });
}
