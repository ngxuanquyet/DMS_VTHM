import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/services/erp_partner_options_service.dart';
import 'package:vthm_dms/features/forms/data/services/form_draft_store.dart';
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
        config: {'multiple': true, 'extra_options': ['Chưa xác định']},
      ),
    ),
  ]),
  prefill: {
    'npp': ['01200001'],
  },
);

/// #26436 review app vòng 3: mở lại NHÁP đã xoá ô điền sẵn (nháp lưu kèm bản gốc) ⇒ biểu mẫu giữ đúng nháp (không điền lại NPP), thoát
/// không đụng gì ⇒ KHÔNG xoá nháp im lặng (việc gỡ NPP là thay đổi cần giữ).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('nháp đã xoá ô điền sẵn ⇒ không điền lại; thoát ⇒ hỏi giữ nháp', (tester) async {
    fakeInterFonts();
    SharedPreferences.setMockInitialValues({});
    await FormDraftStore.save(
      visitId: -1,
      clientUuid: 'luot-nhap',
      configId: 909,
      answers: {marketFormDraftBaseKey: {'npp': ['01200001']}},
      photoMemo: {},
    );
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
                builder: (_) => const MarketFormFillScreen(
                  args: MarketFormFillArgs(config: _config, kind: 'survey', visitClientUuid: 'luot-nhap', visitId: -1),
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

    expect(find.text('NPP Minh Phát (01200001)'), findsNothing, reason: 'nháp thắng — không điền lại NPP đã gỡ');
    expect(find.text('Chưa xác định NPP'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Lưu nháp'), findsOneWidget, reason: 'không xoá nháp im lặng');
  });
}
