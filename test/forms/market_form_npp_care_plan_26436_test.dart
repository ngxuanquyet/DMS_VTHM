import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/services/erp_partner_options_service.dart';
import 'package:vthm_dms/core/widgets/erp_partner_field_widget.dart';
import 'package:vthm_dms/features/forms/data/models/market_form_model.dart';
import 'package:vthm_dms/features/forms/data/models/market_form_submission_model.dart';
import 'package:vthm_dms/features/forms/domain/entities/market_form_entity.dart';
import 'package:vthm_dms/features/forms/presentation/screens/market_form_fill_screen.dart';
import 'package:vthm_dms/features/forms/presentation/widgets/dynamic_renderer/market_form_renderer.dart';

import 'erp_partner_field_test.dart' show FakeErpPartnerOptionsService;

/// #26436 — ô «Thuộc NPP» của Phiếu chăm sóc điểm bán: điền sẵn NPP đang nối (`prefill`), bản gốc gửi kèm (`target_base`), ô tick
/// «Chưa xác định NPP» thay lựa chọn «Chưa xác định» trong khung chọn (như form Thêm mới điểm bán).
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const partners = [
    ErpPartnerOption(code: ErpPartnerFieldWidget.unknownCode, name: 'Chưa xác định', isExtra: true),
    ErpPartnerOption(code: '01200001', name: 'NPP Minh Phát'),
    ErpPartnerOption(code: '01200002', name: 'NPP Hoàng Long'),
  ];

  Widget wrap(FakeErpPartnerOptionsService fake, GlobalKey<MarketFormRendererState> key, Map<String, dynamic> initial) =>
      ProviderScope(
        overrides: [erpPartnerOptionsServiceProvider.overrideWithValue(fake)],
        child: MaterialApp(
          home: Scaffold(
            body: MarketFormRenderer(
              key: key,
              blocks: const [
                MarketFormBlockEntity(
                  ref: 'npp',
                  type: 'field',
                  required: true,
                  resolved: MarketFormResolvedEntity(
                    code: 'npp',
                    label: 'Thuộc NPP',
                    inputType: 'ref_sales_customer',
                    config: {
                      'multiple': true,
                      'channel_ids': [1, 2],
                      'extra_options': ['Chưa xác định'],
                    },
                  ),
                ),
              ],
              initialAnswers: initial,
            ),
          ),
        ),
      );

  group('Ô tick «Chưa xác định NPP»', () {
    test('chỉ bật khi ô có ngoại lệ «Chưa xác định»', () {
      expect(ErpPartnerFieldWidget.unknownValueOf({'extra_options': ['Khách lẻ', 'Chưa xác định']}), '_:Chưa xác định');
      expect(ErpPartnerFieldWidget.unknownValueOf({'extra_options': ['Khách lẻ']}), isNull);
      expect(ErpPartnerFieldWidget.unknownValueOf(null), isNull);
    });

    testWidgets('chưa chọn ⇒ có ô tick; tick ⇒ lưu «_:Chưa xác định», không hiện thành thẻ; khung chọn không có dòng đó',
        (tester) async {
      final key = GlobalKey<MarketFormRendererState>();
      await tester.pumpWidget(wrap(FakeErpPartnerOptionsService(partners), key, const {}));
      await tester.pumpAndSettle();
      expect(find.text('Chưa xác định NPP'), findsOneWidget);

      await tester.tap(find.text('Chưa xác định NPP'));
      await tester.pumpAndSettle();
      expect(key.currentState?.validateAndGetAnswers()?['npp'], ['_:Chưa xác định']);
      expect(find.text('Chưa xác định'), findsNothing, reason: 'không hiện thành thẻ');
      final box = tester.widget<CheckboxListTile>(find.byType(CheckboxListTile));
      expect(box.value, isTrue);

      // Mở khung chọn: không có dòng «Chưa xác định»; chọn NPP ⇒ thay hẳn ô tick.
      await tester.tap(find.text('Chạm để tìm khách hàng...'));
      await tester.pumpAndSettle();
      expect(find.text('Chưa xác định'), findsNothing);
      await tester.tap(find.text('NPP Minh Phát'));
      await tester.pump();
      await tester.tap(find.text('Xong (đã chọn 1)'));
      await tester.pumpAndSettle();
      expect(key.currentState?.validateAndGetAnswers()?['npp'], ['01200001']);
      expect(find.text('Chưa xác định NPP'), findsNothing, reason: 'đã chọn NPP ⇒ ẩn ô tick');
    });

    testWidgets('đang tick, mở khung chọn rồi «Xong» không chọn ai ⇒ giữ tick', (tester) async {
      final key = GlobalKey<MarketFormRendererState>();
      await tester.pumpWidget(wrap(FakeErpPartnerOptionsService(partners), key, const {
        'npp': ['_:Chưa xác định'],
      }));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Chạm để tìm khách hàng...'));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('Xong'));
      await tester.pumpAndSettle();
      expect(key.currentState?.validateAndGetAnswers()?['npp'], ['_:Chưa xác định']);
    });

    testWidgets('mở phiếu điền sẵn NPP đang nối ⇒ hiện thẻ, không có ô tick; bỏ hết ⇒ ô tick hiện lại', (tester) async {
      final key = GlobalKey<MarketFormRendererState>();
      await tester.pumpWidget(wrap(FakeErpPartnerOptionsService(partners), key, const {
        'npp': ['01200001', '01200002'],
      }));
      await tester.pumpAndSettle();
      expect(find.text('NPP Minh Phát (01200001)'), findsOneWidget);
      expect(find.text('NPP Hoàng Long (01200002)'), findsOneWidget);
      expect(find.text('Chưa xác định NPP'), findsNothing);
      expect(find.byIcon(Icons.clear), findsNothing, reason: 'ô chọn nhiều không có nút xoá TẤT CẢ — gỡ từng thẻ');

      await tester.tap(find.byIcon(Icons.close_rounded).first);
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.close_rounded).first);
      await tester.pumpAndSettle();
      expect(find.text('Chưa xác định NPP'), findsOneWidget);
    });

    testWidgets('đã có NPP đang nối ⇒ nút «Thêm liên kết» mở khung chọn, chọn thêm giữ NPP cũ', (tester) async {
      final key = GlobalKey<MarketFormRendererState>();
      await tester.pumpWidget(wrap(FakeErpPartnerOptionsService(partners), key, const {
        'npp': ['01200001'],
      }));
      await tester.pumpAndSettle();
      expect(find.text('Thêm liên kết'), findsOneWidget);

      await tester.tap(find.text('Thêm liên kết'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('NPP Hoàng Long'));
      await tester.pump();
      await tester.tap(find.textContaining('Xong'));
      await tester.pumpAndSettle();
      expect(key.currentState?.validateAndGetAnswers()?['npp'], ['01200001', '01200002']);
    });

    testWidgets('chưa có NPP ⇒ không hiện nút «Thêm liên kết» (khung trống đã ghi «Chạm để tìm»)', (tester) async {
      final key = GlobalKey<MarketFormRendererState>();
      await tester.pumpWidget(wrap(FakeErpPartnerOptionsService(partners), key, const {}));
      await tester.pumpAndSettle();
      expect(find.text('Thêm liên kết'), findsNothing);
    });

    testWidgets('điểm bán mang cờ «Chưa xác định» ⇒ ô tick đã tick sẵn', (tester) async {
      final key = GlobalKey<MarketFormRendererState>();
      await tester.pumpWidget(wrap(FakeErpPartnerOptionsService(partners), key, const {
        'npp': ['_:Chưa xác định'],
      }));
      await tester.pumpAndSettle();
      expect(tester.widget<CheckboxListTile>(find.byType(CheckboxListTile)).value, isTrue);
    });
  });

  group('Điền sẵn + bản gốc', () {
    test('bản gốc mở mới = bản chép SÂU phần điền sẵn; nháp tách được bản gốc đã lưu kèm', () {
      final prefill = <String, dynamic>{'npp': ['A', 'B'], 'rong': null};
      final base = marketFormTargetBase(prefill);
      expect(base, {'npp': ['A', 'B']});
      (prefill['npp'] as List).remove('B');
      expect(base['npp'], ['A', 'B'], reason: 'chép sâu — biểu mẫu sửa tại chỗ không kéo bản gốc theo');

      final (answers, savedBase) = marketFormSplitDraft({'npp': ['A'], marketFormDraftBaseKey: {'npp': ['A', 'B']}});
      expect(answers, {'npp': ['A']});
      expect(savedBase, {'npp': ['A', 'B']}, reason: 'mở lại nháp ⇒ B người dùng đã bỏ vẫn được gỡ');
      final (old, noBase) = marketFormSplitDraft({'npp': ['A']});
      expect(old, {'npp': ['A']});
      expect(noBase, isNull, reason: 'nháp cũ ⇒ không gửi bản gốc (server chỉ nối bổ sung)');
    });

    test('model đọc / lưu `prefill` (object); `[]` của PHP ⇒ rỗng', () {
      final m = MarketFormConfigModel.fromJson({
        'config_id': 1,
        'form_id': 909,
        'prefill': {'npp': ['01200001']},
      });
      expect(m.toEntity().prefill, {'npp': ['01200001']});
      expect(MarketFormConfigModel.fromJson(m.toJson()).prefill, {'npp': ['01200001']}, reason: 'lưu máy ⇒ ngoại tuyến vẫn điền sẵn');
      expect(MarketFormConfigModel.fromJson({'config_id': 1, 'prefill': []}).prefill, isEmpty);
    });

    test('phiếu nộp gửi `target_base`, hàng đợi đọc lại được', () {
      final s = MarketFormSubmissionModel(configId: 1, answers: const {'npp': ['A']}, targetBase: const {'npp': ['A', 'B']});
      final json = s.toJson(includeInternal: true);
      expect(json['target_base'], {'npp': ['A', 'B']});
      expect(MarketFormSubmissionModel.fromJson(json).targetBase, {'npp': ['A', 'B']});
      expect(MarketFormSubmissionModel(configId: 1, answers: const {}).toJson().containsKey('target_base'), isFalse);
    });
  });
}
