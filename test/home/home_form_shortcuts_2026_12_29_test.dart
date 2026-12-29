import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/rules/mobile_rules_model.dart';
import 'package:vthm_dms/features/forms/data/models/market_form_model.dart';
import 'package:vthm_dms/features/forms/domain/entities/market_form_entity.dart';
import 'package:vthm_dms/features/home/presentation/widgets/home_form_shortcuts.dart';
import 'package:vthm_dms/features/home/presentation/widgets/home_quick_actions.dart';

/// Lối tắt biểu mẫu ở Trang chủ (#27819). `--dart-define=SHOT=<thư mục>` xuất ảnh để xem.
const _shot = String.fromEnvironment('SHOT');

Map<String, dynamic> _json(int id, {bool shortcut = true, String? title, String? icon, String kind = 'collect'}) => {
      'config_id': id,
      'form_id': id,
      'code': 'f$id',
      'name': 'Biểu mẫu $id',
      'kind': kind,
      'schema': {'blocks': []},
      'home_shortcut': shortcut,
      if (title != null) 'home_title': title,
      if (icon != null) 'home_icon': icon,
    };

MarketFormConfigEntity _form(int id, {bool shortcut = true, String? title, String? icon, String kind = 'collect'}) =>
    MarketFormConfigModel.fromJson(_json(id, shortcut: shortcut, title: title, icon: icon, kind: kind)).toEntity();

void main() {
  setUpAll(() async {
    for (final (family, path) in [
      ('Roboto', '/usr/share/fonts/truetype/dejavu/DejaVuSans-Bold.ttf'),
      ('MaterialIcons', '/opt/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf'),
    ]) {
      if (!File(path).existsSync()) continue;
      await (FontLoader(family)..addFont(Future.value(ByteData.sublistView(File(path).readAsBytesSync())))).load();
    }
  });

  test('bản lưu trong máy giữ nguyên lối tắt (mất mạng vẫn hiện)', () {
    final m = MarketFormConfigModel.fromJson(_json(1, title: 'Góp ý tưởng', icon: 'lightbulb'));
    final e = MarketFormConfigModel.fromJson(jsonDecode(jsonEncode(m.toJson())) as Map<String, dynamic>).toEntity();
    expect((e.homeShortcut, e.homeTitle, e.homeIcon), (true, 'Góp ý tưởng', 'lightbulb'));
  });

  test('máy chủ cũ không gửi ⇒ không có lối tắt; tên trống ⇒ tên biểu mẫu', () {
    final old = MarketFormConfigModel.fromJson({'config_id': 1, 'form_id': 1, 'name': 'Khảo sát'}).toEntity();
    expect((old.homeShortcut, old.homeTitle), (false, 'Khảo sát'));
    expect(_form(2, title: '  ').homeTitle, 'Biểu mẫu 2');
  });

  test('chỉ lấy biểu mẫu thu thập được bật, giữ thứ tự, cắt theo số tối đa', () {
    final forms = [_form(1), _form(2, shortcut: false), _form(3, kind: 'survey'), _form(4), _form(5)];
    expect(homeShortcutForms(forms, 2).map((f) => f.configId), [1, 4]);
    expect(homeShortcutForms(forms, 8).map((f) => f.configId), [1, 4, 5]);
  });

  test('mobile-rules: số lối tắt tối đa, mặc định 4, kẹp 1..8, còn sau khi lưu máy', () {
    expect(FormsRules.fromJson({}).homeShortcutMax, 4);
    expect(FormsRules.fromJson({'home_shortcut_max': 99}).homeShortcutMax, 8);
    expect(FormsRules.fromJson({'home_shortcut_max': '3'}).homeShortcutMax, 3, reason: 'chuỗi số không được làm hỏng cả bộ luật');
    expect(FormsRules.fromJson(FormsRules.fromJson({'home_shortcut_max': 2}).toJson()).homeShortcutMax, 2);
  });

  Future<MarketFormConfigEntity?> pump(WidgetTester tester, List<MarketFormConfigEntity> forms, {String? shot, String? tap}) async {
    tester.view.physicalSize = const Size(400 * 2, 620 * 2);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    MarketFormConfigEntity? opened;
    final boundary = GlobalKey();
    await tester.pumpWidget(MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Scaffold(
        body: RepaintBoundary(
          key: boundary,
          child: Container(
            color: Colors.white,
            padding: const EdgeInsets.all(16),
            child: Column(children: [
              const HomeQuickActions(),
              HomeFormShortcuts(forms: forms, onOpen: (f) => opened = f),
            ]),
          ),
        ),
      ),
    ));
    if (_shot.isNotEmpty && shot != null) {
      await tester.runAsync(() async {
        final img = await (boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
        final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
        File('$_shot/$shot.png')
          ..parent.createSync(recursive: true)
          ..writeAsBytesSync(bytes!.buffer.asUint8List());
      });
    }
    if (tap != null) await tester.tap(find.text(tap));
    return opened;
  }

  testWidgets('một lối tắt trải hết hàng, bấm mở đúng biểu mẫu', (tester) async {
    final opened = await pump(tester, [_form(7, title: 'Góp ý tưởng', icon: 'lightbulb')], shot: 'mot-loi-tat', tap: 'Góp ý tưởng');
    expect(opened?.configId, 7);
    expect(tester.getSize(find.byKey(const ValueKey('home_form_7'))).width, 368);
    expect(find.byIcon(Icons.lightbulb_rounded), findsOneWidget);
  });

  testWidgets('ba lối tắt: hai ô một hàng, ô lẻ trải hết; tên dài không tràn; mã biểu tượng lạ dùng tờ khai', (tester) async {
    await pump(tester, [
      _form(1, title: 'Góp ý tưởng', icon: 'lightbulb'),
      _form(2, title: 'Khảo sát giá đối thủ khu vực miền Bắc 1', icon: 'price'),
      _form(3, title: 'Biểu mẫu mới', icon: 'ma_la'),
    ], shot: 'ba-loi-tat');
    double w(int id) => tester.getSize(find.byKey(ValueKey('home_form_$id'))).width;
    expect((w(1), w(2), w(3)), (177, 177, 368));
    expect(find.descendant(of: find.byKey(const ValueKey('home_form_3')), matching: find.byIcon(Icons.assignment_rounded)), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('không có lối tắt ⇒ không chiếm chỗ', (tester) async {
    await pump(tester, []);
    expect(tester.getSize(find.byType(HomeFormShortcuts)).height, 0);
  });
}
