import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/features/forms/data/models/market_form_submission_model.dart';
import 'package:vthm_dms/features/forms/presentation/screens/market_form_submission_detail_screen.dart';

/// Chi tiết phiếu thị trường (#24605): ô CÔNG THỨC hiện số ĐÃ định dạng theo cấu hình ô trong ảnh chụp schema lúc nộp
/// (`form_schema_snapshot`) — cùng hàm định dạng với form nhập; phiếu cũ không có ảnh chụp giữ số thô.
void main() {
  Map<String, dynamic> congThuc(String code, Map<String, dynamic> config) => {
        'type': 'field',
        'ref': code,
        'resolved': {'code': code, 'label': code, 'input_type': 'formula', 'config': config},
      };

  final snapshot = {
    'blocks': [
      {
        'type': 'field',
        'ref': 'sl',
        'resolved': {'code': 'sl', 'label': 'Số lượng', 'input_type': 'number', 'config': {}},
      },
      congThuc('tong', {'formula': 'sl * gia', 'format': 'currency', 'decimals': 0, 'blank_if_missing': true}),
      congThuc('ty_le', {'formula': 'a / b', 'format': 'number', 'decimals': 2, 'blank_if_missing': true}),
    ],
  };

  MarketFormSubmissionDetailModel chiTiet({bool coAnhChup = true}) => MarketFormSubmissionDetailModel.fromJson({
        'id': 7,
        'config_id': 1,
        'answers': {
          'sl': 1250000,
          'tong': 1250000,
          'ty_le': 0.5,
        },
        if (coAnhChup) 'form_schema_snapshot': snapshot,
      });

  test('model: chữ ô công thức theo cấu hình ảnh chụp; ô khác / phiếu không ảnh chụp ⇒ null', () {
    final d = chiTiet();
    expect(d.formulaTextOf('tong', 1250000), '1.250.000 đ');
    expect(d.formulaTextOf('ty_le', 0.5), '0,50');
    expect(d.formulaTextOf('sl', 1250000), isNull, reason: 'ô số thường giữ hành vi cũ');
    expect(d.formulaTextOf('tong', null), isNull);
    expect(chiTiet(coAnhChup: false).formulaTextOf('tong', 1250000), isNull);
  });

  testWidgets('màn chi tiết in số đã định dạng thay cho số thô', (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: MarketFormSubmissionDetailScreen(submissionId: 7, initialDetail: chiTiet())),
    ));
    await tester.pumpAndSettle();
    expect(find.text('1.250.000 đ'), findsOneWidget);
    expect(find.text('1250000'), findsOneWidget, reason: 'ô số thường (sl) vẫn in như cũ');
    expect(find.text('0,50'), findsOneWidget);
  });

  testWidgets('phiếu cũ không có ảnh chụp schema: giữ số thô', (tester) async {
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(home: MarketFormSubmissionDetailScreen(submissionId: 7, initialDetail: chiTiet(coAnhChup: false))),
    ));
    await tester.pumpAndSettle();
    expect(find.text('1250000'), findsNWidgets(2));
  });
}
