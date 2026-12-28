import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/rules/mobile_rules_model.dart';
import 'package:vthm_dms/core/rules/mobile_rules_service.dart';
import 'package:vthm_dms/core/widgets/app_loading.dart';
import 'package:vthm_dms/core/widgets/app_refresh_indicator.dart';
import 'package:vthm_dms/core/widgets/festive_blossom_loading.dart';
import 'package:vthm_dms/core/widgets/sync_progress.dart';

/// Hoa ngày Tết ở các lúc chờ hay gặp (28/12/2026): kéo xuống làm mới, thanh đồng bộ; hoa đào / hoa mai theo miền.
/// `--dart-define=SHOT=true` xuất ảnh vào docs/shots/debug/2026-12-28-dms-hoa-cho/ của repo appnew.
const _shot = bool.fromEnvironment('SHOT');
final _boundary = GlobalKey();

Future<void> _save(WidgetTester tester, String name) async {
  if (!_shot) return;
  await tester.runAsync(() async {
    final img = await (_boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    File('../docs/shots/debug/2026-12-28-dms-hoa-cho/$name.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(data!.buffer.asUint8List());
  });
}

void main() {
  void festive(bool on) {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    MobileRulesNotifier.latest = MobileRules(festive: FestiveRules(enabled: on, startDate: today, endDate: today));
  }

  tearDown(() {
    MobileRulesNotifier.latest = null;
    FestiveBlossomLoading.peach.value = false;
  });

  Future<Completer<void>> pull(WidgetTester tester, {bool progressBar = false, double distance = 400}) async {
    final done = Completer<void>();
    await tester.pumpWidget(ProviderScope(
      child: RepaintBoundary(
        key: _boundary,
        child: MaterialApp(
          home: Scaffold(
            body: AppRefreshIndicator(
              progressBar: progressBar,
              onRefresh: () => done.future,
              child: ListView(children: const [SizedBox(height: 2000, child: Text('nội dung'))]),
            ),
          ),
        ),
      ),
    ));
    await tester.drag(find.byType(ListView), Offset(0, distance));
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    return done;
  }

  testWidgets('kéo làm mới ngày Tết: hiện hoa suốt lúc chờ, xong thì ẩn và vẫn báo kết quả', (tester) async {
    festive(true);
    final done = await pull(tester);
    expect(find.byType(FestiveBlossomLoading), findsOneWidget);
    expect(tester.widget<FestiveBlossomLoading>(find.byType(FestiveBlossomLoading)).animate, isTrue);
    expect(find.byType(RefreshProgressIndicator), findsNothing);
    await _save(tester, 'keo-lam-moi');
    done.complete();
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(find.byType(FestiveBlossomLoading), findsNothing);
    expect(find.byType(SnackBar), findsOneWidget);
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('bật ngày Tết lúc màn đang mở ⇒ danh sách giữ nguyên vị trí cuộn', (tester) async {
    festive(false);
    late StateSetter rebuild;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(builder: (_, set) {
            rebuild = set;
            return AppRefreshIndicator(onRefresh: () async {}, child: ListView(children: const [SizedBox(height: 3000)]));
          }),
        ),
      ),
    ));
    await tester.drag(find.byType(ListView), const Offset(0, -500));
    await tester.pump();
    double offset() => tester.state<ScrollableState>(find.byType(Scrollable)).position.pixels;
    final before = offset();
    expect(before, greaterThan(300));
    festive(true);
    rebuild(() {});
    await tester.pump();
    expect(offset(), before);
  });

  testWidgets('kéo gần đủ: hoa mờ đứng yên; thả ra không làm mới thì hoa ẩn', (tester) async {
    festive(true);
    var refreshed = 0;
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: AppRefreshIndicator(onRefresh: () async => refreshed++, child: ListView(children: const [SizedBox(height: 2000)])),
        ),
      ),
    ));
    final gesture = await tester.startGesture(const Offset(200, 100));
    // Kéo từng chút tới khi hoa vừa hiện (Flutter: "armed" ở khoảng 2/3 quãng đủ làm mới).
    for (var i = 0; i < 60 && find.byType(FestiveBlossomLoading).evaluate().isEmpty; i++) {
      await gesture.moveBy(const Offset(0, 5));
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(tester.widget<FestiveBlossomLoading>(find.byType(FestiveBlossomLoading)).animate, isFalse);
    await gesture.up();
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    expect(refreshed, 0);
    expect(find.byType(FestiveBlossomLoading), findsNothing);
  });

  testWidgets('hình chờ chỗ nhỏ: ngày thường là vòng xoay, ngày Tết là hoa', (tester) async {
    for (final on in [false, true]) {
      festive(on);
      await tester.pumpWidget(MaterialApp(home: Center(child: AppLoading(key: UniqueKey(), size: 28, spinner: true))));
      expect(find.byType(CircularProgressIndicator), on ? findsNothing : findsOneWidget);
      expect(find.byType(FestiveBlossomLoading), on ? findsOneWidget : findsNothing);
      expect(tester.getSize(find.byType(AppLoading)), const Size.square(28));
    }
  });

  testWidgets('kéo chưa đủ xa ⇒ không hiện hoa, không làm mới', (tester) async {
    festive(true);
    await pull(tester, distance: 30);
    expect(find.byType(FestiveBlossomLoading), findsNothing);
  });

  testWidgets('ngoài ngày Tết: vòng xoay như cũ; màn dùng thanh chạy thì ngày Tết vẫn là thanh chạy', (tester) async {
    festive(false);
    final a = await pull(tester);
    expect(find.byType(FestiveBlossomLoading), findsNothing);
    expect(find.byType(RefreshProgressIndicator), findsOneWidget);
    a.complete();
    await tester.pump(const Duration(seconds: 10));
    await tester.pumpWidget(const SizedBox());

    festive(true);
    final b = await pull(tester, progressBar: true);
    expect(find.byType(FestiveBlossomLoading), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    b.complete();
    await tester.pump(const Duration(seconds: 10));
  });

  testWidgets('nội dung trong vùng kéo giữ nguyên kích thước khi bật giao diện Tết', (tester) async {
    final sizes = <Size>[];
    for (final on in [false, true]) {
      festive(on);
      await tester.pumpWidget(ProviderScope(
        key: UniqueKey(),
        child: MaterialApp(
          home: Scaffold(
            body: Column(children: [
              Expanded(child: AppRefreshIndicator(onRefresh: () async {}, child: ListView(children: const [Text('a')]))),
              const SizedBox(height: 50),
            ]),
          ),
        ),
      ));
      sizes.add(tester.getSize(find.byType(ListView)));
    }
    expect(sizes[1], sizes[0]);
  });

  testWidgets('thanh đồng bộ và hình chờ: hoa theo miền', (tester) async {
    festive(true);
    for (final peach in [false, true]) {
      FestiveBlossomLoading.peach.value = peach;
      await tester.pumpWidget(RepaintBoundary(
        key: _boundary,
        child: const MaterialApp(
          home: Scaffold(
            body: Column(children: [
              ColoredBox(
                color: Color(0xFF0284C7),
                child: Padding(padding: EdgeInsets.all(14), child: SyncProgressBar(done: 4, total: 9, label: 'Tải biểu mẫu')),
              ),
              AppLoading(size: 220),
              AppLoading(size: 48),
            ]),
          ),
        ),
      ));
      await tester.pump(const Duration(milliseconds: 700));
      expect(find.byType(FestiveBlossomLoading), findsNWidgets(3));
      expect(find.byIcon(Icons.sync_rounded), findsNothing);
      await _save(tester, peach ? 'cho-dao' : 'cho-mai');
    }
    festive(false);
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SyncProgressBar(done: 4, total: 9, label: 'Tải'))));
    expect(find.byIcon(Icons.sync_rounded), findsOneWidget);
  });
}
