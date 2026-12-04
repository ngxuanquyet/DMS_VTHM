import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/widgets/app_refresh_indicator.dart';

/// Màn Tuyến + màn Điểm bán (04/12/2026): kéo xuống làm mới hiện THANH CHẠY ở đầu danh sách trong lúc làm mới, xong thì tắt;
/// mặc định (không bật [AppRefreshIndicator.progressBar]) không có thanh.
void main() {
  Future<Completer<void>> pumpAndPull(WidgetTester tester, {required bool bar}) async {
    final done = Completer<void>();
    await tester.pumpWidget(ProviderScope(
      child: MaterialApp(
        home: Scaffold(
          body: AppRefreshIndicator(
            progressBar: bar,
            onRefresh: () => done.future,
            child: ListView(children: const [SizedBox(height: 2000, child: Text('x'))]),
          ),
        ),
      ),
    ));
    await tester.drag(find.byType(ListView), const Offset(0, 600));
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pump(const Duration(seconds: 1));
    return done;
  }

  testWidgets('bật progressBar ⇒ thanh chạy trong lúc làm mới, xong thì tắt', (tester) async {
    final done = await pumpAndPull(tester, bar: true);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    done.complete();
    await tester.pumpAndSettle();
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('mặc định ⇒ không có thanh chạy', (tester) async {
    final done = await pumpAndPull(tester, bar: false);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    done.complete();
    await tester.pumpAndSettle();
  });
}
