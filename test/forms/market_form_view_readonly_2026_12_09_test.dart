import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/database/app_database.dart';
import 'package:vthm_dms/features/forms/domain/entities/market_form_entity.dart';
import 'package:vthm_dms/features/forms/presentation/screens/market_form_view_screen.dart';
import 'package:vthm_dms/features/forms/presentation/widgets/dynamic_renderer/market_form_renderer.dart';
import 'package:vthm_dms/features/visit/domain/entities/visit_history_entity.dart';

/// «Xem phiếu» đã nộp (chốt 09/12/2026): form như lúc điền, các ô đã điền, KHÔNG sửa được.
void main() {
  MarketFormBlockEntity o(String code, String type, {Map<String, dynamic>? showIf, List<String> opts = const []}) =>
      MarketFormBlockEntity(
        ref: code,
        type: 'field',
        required: false,
        showIf: showIf,
        resolved: MarketFormResolvedEntity(
          code: code,
          label: 'Ô $code',
          inputType: type,
          options: [for (final v in opts) MarketFormOptionEntity(value: v, label: 'Lý do $v')],
        ),
      );

  final blocks = [
    o('ly_do', 'select', opts: const ['A', 'B']),
    o('ghi_chu', 'text'),
    o('co_ke', 'boolean'),
    // Điều kiện hiển thị theo ngữ cảnh lúc xem cho là ẩn — đã có câu trả lời thì vẫn phải hiện ở chế độ xem.
    o('so_ke', 'number', showIf: {
      'any': [
        {'field': 'ly_do', 'op': 'in', 'value': ['B']},
      ],
    }),
    o('anh', 'image'),
  ];
  const answers = {'ly_do': 'A', 'ghi_chu': 'Quầy sạch', 'co_ke': true, 'so_ke': 3};

  Future<void> dung(WidgetTester t, {required bool readOnly, List<Map<String, dynamic>>? changes}) => t.pumpWidget(MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: MarketFormRenderer(
              blocks: blocks,
              initialAnswers: answers,
              readOnly: readOnly,
              onChanged: changes == null ? null : (a) => changes.add(Map.of(a)),
            ),
          ),
        ),
      ));

  testWidgets('chế độ xem: hiện các ô đã điền, ô ẩn theo điều kiện mà có câu trả lời vẫn hiện', (t) async {
    await dung(t, readOnly: true);
    await t.pumpAndSettle();
    expect(find.text('Quầy sạch'), findsOneWidget);
    expect(find.text('Ô so_ke', findRichText: true), findsOneWidget);
    expect(find.byIcon(Icons.check), findsOneWidget, reason: 'ô Đúng/Sai sáng nút Có');

    await dung(t, readOnly: false);
    await t.pumpAndSettle();
    expect(find.text('Ô so_ke', findRichText: true), findsNothing, reason: 'form điền thường vẫn theo điều kiện hiển thị');
  });

  testWidgets('chế độ xem: không gõ, không bấm, không có nút chụp ảnh', (t) async {
    final changes = <Map<String, dynamic>>[];
    await dung(t, readOnly: true, changes: changes);
    await t.pumpAndSettle();

    await t.tap(find.text('Quầy sạch'), warnIfMissed: false);
    await t.pump();
    expect(FocusManager.instance.primaryFocus?.context?.widget, isNot(isA<EditableText>()));

    await t.tap(find.text('Không'), warnIfMissed: false);
    await t.pump();
    expect(changes, isEmpty, reason: 'bấm nút Không không đổi câu trả lời');
    expect(find.byIcon(Icons.camera_alt_rounded), findsNothing);
    expect(find.text('Không có ảnh'), findsOneWidget);
  });

  testWidgets('chế độ xem: không tự điền mặc định, giữ lựa chọn admin đã gỡ, tiêu đề mục của ô có trả lời vẫn hiện', (t) async {
    final key = GlobalKey<MarketFormRendererState>();
    final bl = [
      o('co_ke', 'boolean'),
      MarketFormBlockEntity(
        ref: 'muc_tb',
        type: 'field',
        required: false,
        showIf: const {
          'any': [
            {'field': 'co_ke', 'op': 'eq', 'value': true},
          ],
        },
        resolved: const MarketFormResolvedEntity(code: 'muc_tb', label: 'Mục trưng bày', inputType: 'heading'),
      ),
      o('ly_do', 'select', opts: const ['A', 'B']),
      const MarketFormBlockEntity(
        ref: 'kenh',
        type: 'field',
        required: false,
        resolved: MarketFormResolvedEntity(code: 'kenh', label: 'Kênh', inputType: 'text', config: {'default': 'Kênh mặc định'}),
      ),
    ];
    await t.pumpWidget(MaterialApp(
      home: Scaffold(
        body: SingleChildScrollView(
          child: MarketFormRenderer(key: key, blocks: bl, initialAnswers: const {'co_ke': false, 'ly_do': 'C'}, readOnly: true),
        ),
      ),
    ));
    await t.pumpAndSettle();
    final a = key.currentState!.currentAnswers;
    expect(a['ly_do'], 'C', reason: 'lựa chọn đã gỡ khỏi cấu hình vẫn giữ đúng như đã nộp');
    expect(a.containsKey('kenh'), isFalse, reason: 'không tự điền mặc định vào ô người dùng để trống');
    expect(find.text('Kênh mặc định'), findsNothing);
    expect(find.text('Mục trưng bày', findRichText: true), findsOneWidget, reason: 'ô ly_do có trả lời nằm dưới tiêu đề này');
  });

  test('phiếu chờ gửi: lựa chọn admin đã gỡ sau lúc nộp được thêm lại để ô chọn hiện đúng', () {
    final out = MarketFormViewScreen.withAnsweredOptions(blocks, const {'ly_do': 'C', 'ghi_chu': 'x'});
    expect(out.first.resolved.options.map((e) => e.value), ['A', 'B', 'C']);
    expect(identical(out[1], blocks[1]), isTrue, reason: 'ô không phải ô chọn giữ nguyên');
    expect(identical(MarketFormViewScreen.withAnsweredOptions(blocks, const {'ly_do': 'A'}).first, blocks.first), isTrue);
  });

  test('phiếu chờ gửi: ô cho nhập «Khác…» không biến chữ gõ tay thành lựa chọn', () {
    const khac = MarketFormBlockEntity(
      ref: 'nhom',
      type: 'field',
      required: false,
      resolved: MarketFormResolvedEntity(
        code: 'nhom',
        label: 'Nhóm',
        inputType: 'select',
        config: {'allow_other': true},
        options: [MarketFormOptionEntity(value: 'A', label: 'A')],
      ),
    );
    final out = MarketFormViewScreen.withAnsweredOptions(const [khac], const {'nhom': 'Đại lý cấp 2'});
    expect(identical(out.single, khac), isTrue);
  });

  test('phiếu chờ gửi: lựa chọn đã gỡ của ô chọn con trong nhóm lặp được thêm lại (giá trị từ mọi dòng)', () {
    const nhom = MarketFormBlockEntity(
      ref: 'lien_he',
      type: 'group',
      required: false,
      resolved: MarketFormResolvedEntity(
        code: 'lien_he',
        label: 'Liên hệ',
        inputType: 'group_table',
        groupItems: [
          {
            'ref': 'vai',
            'required': false,
            'resolved': {
              'code': 'vai',
              'label': 'Vai',
              'input_type': 'select',
              'config': {
                'options': [
                  {'value': 'cs', 'label': 'Chủ shop'},
                ],
              },
            },
          },
          {
            'ref': 'ten',
            'required': false,
            'resolved': {'code': 'ten', 'label': 'Tên', 'input_type': 'text', 'config': {}},
          },
        ],
      ),
    );
    final out = MarketFormViewScreen.withAnsweredOptions(const [nhom], const {
      'lien_he': [
        {'vai': 'cs', 'ten': 'A'},
        {'vai': 'nv', 'ten': 'B'},
      ],
    }).single;
    final vai = (out.resolved.groupItems.first as Map)['resolved']['config']['options'] as List;
    expect(vai.map((o) => o['value']), ['cs', 'nv']);
    expect(out.resolved.repeatGroup.columns.first.options.map((o) => o.value), ['cs', 'nv']);
    expect(identical(MarketFormViewScreen.withAnsweredOptions(const [nhom], const {'lien_he': [{'vai': 'cs'}]}).single, nhom), isTrue);
  });

  test('nhóm lặp: ô con cho nhập «Khác…» — chữ gõ tay thêm thành lựa chọn (nhóm khoá không hiện «Khác…»)', () {
    const nhom = MarketFormBlockEntity(
      ref: 'g',
      type: 'group',
      required: false,
      resolved: MarketFormResolvedEntity(code: 'g', label: 'G', inputType: 'group_table', groupItems: [
        {
          'ref': 'vai',
          'required': false,
          'resolved': {
            'code': 'vai',
            'label': 'Vai',
            'input_type': 'select',
            'config': {
              'allow_other': true,
              'options': [
                {'value': 'cs', 'label': 'Chủ shop'},
              ],
            },
          },
        },
      ]),
    );
    final out = MarketFormViewScreen.withAnsweredOptions(const [nhom], const {
      'g': [
        {'vai': 'Quản lý kho'},
      ],
    }).single;
    expect(out.resolved.repeatGroup.columns.first.options.map((o) => o.value), ['cs', 'Quản lý kho']);
  });

  test('chi tiết lượt: đọc outlet_data (hiện trạng lúc nộp)', () {
    final f = VisitHistoryFormEntity.fromJson({
      'id': 1,
      'form_id': 2,
      'outlet_data': {
        'ma_tran': {'counts': {}},
      },
    });
    expect(f.outletData?.keys, ['ma_tran']);
    expect(VisitHistoryFormEntity.fromJson({'id': 1, 'form_id': 2, 'outlet_data': null}).outletData, isNull);
  });

  test('phiếu chờ gửi: tìm đúng dòng theo lượt + cấu hình, ghép ảnh trong máy vào ô ảnh', () {
    SyncQueueEntry dong(int id, String parent, int configId, Map<String, dynamic> extra) => SyncQueueEntry(
          id: id,
          entity: 'form_submission',
          op: 'create',
          clientUuid: 'u$id',
          parentUuid: parent,
          payload: jsonEncode({'config_id': configId, ...extra}),
          state: 'pending',
          createdAt: 0,
          createdElapsed: 0,
          bootId: '',
          attempts: 0,
        );
    final entries = [
      dong(3, 'luot-khac', 7, {'answers': {}}),
      dong(2, 'luot-1', 7, {
        'answers': {'ghi_chu': 'x', 'anh': ['/tmp/tam.jpg']},
        '_local_photo_paths': {
          'anh': ['/data/offline_form_photos/a.jpg'],
        },
      }),
      dong(1, 'luot-1', 8, {'answers': {}}),
    ];
    final e = MarketFormViewScreen.findQueued(entries, 'luot-1', 7);
    expect(e?.id, 2);
    expect(MarketFormViewScreen.findQueued(entries, 'luot-1', 9), isNull);
    final a = MarketFormViewScreen.queuedAnswers(e!);
    expect(a['ghi_chu'], 'x');
    expect(a['anh'], ['/data/offline_form_photos/a.jpg']);
  });
}
