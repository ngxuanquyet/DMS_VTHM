import 'package:dio/dio.dart';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/constants/app_constants.dart';
import 'package:vthm_dms/core/network/api_client.dart';
import 'package:vthm_dms/core/utils/pop_own_route.dart';
import 'package:vthm_dms/core/widgets/offline_dialog.dart';

/// Rà soát 31/12/2026 — hai lỗi lúc mạng chập chờn.
void main() {
  testWidgets('có mạng lại khi một hộp thoại nằm trên hộp «Mất mạng» ⇒ chỉ gỡ hộp «Mất mạng»', (tester) async {
    late BuildContext ctx;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (c) {
        ctx = c;
        return const SizedBox();
      }),
    ));
    var dismissed = 0;
    OfflineDisconnectDialog.show(ctx, onDismiss: () => dismissed++);
    await tester.pumpAndSettle();
    showDialog<void>(context: ctx, builder: (_) => const Dialog(child: Text('CHECK-OUT THÀNH CÔNG')));
    await tester.pumpAndSettle();

    OfflineDisconnectDialog.dismiss();
    await tester.pumpAndSettle();
    expect(find.text('CHECK-OUT THÀNH CÔNG'), findsOneWidget, reason: 'lỗi cũ: đóng nhầm hộp này');
    expect(find.byType(OfflineDisconnectDialog, skipOffstage: false), findsNothing);
    expect(OfflineDisconnectDialog.isShowing, isFalse);
    expect(dismissed, 1);
  });

  testWidgets('đóng màn check-in khi hộp «Mất mạng» còn nằm trên ⇒ màn đóng hẳn', (tester) async {
    late BuildContext home;
    late BuildContext screen;
    await tester.pumpWidget(MaterialApp(
      home: Builder(builder: (c) {
        home = c;
        return const Text('TUYẾN');
      }),
    ));
    Navigator.of(home).push(MaterialPageRoute<void>(builder: (c) {
      screen = c;
      return const Scaffold(body: Text('CHECK-IN'));
    }));
    await tester.pumpAndSettle();
    OfflineDisconnectDialog.show(screen);
    await tester.pumpAndSettle();
    popOwnRoute(screen);
    await tester.pumpAndSettle();
    expect(find.text('CHECK-IN'), findsNothing);
    expect(find.text('TUYẾN'), findsOneWidget);
    expect(OfflineDisconnectDialog.isShowing, isFalse);
  });

  test('401 lúc tải ảnh ⇒ làm mới phiên rồi gửi lại được gói ảnh', () async {
    SharedPreferences.setMockInitialValues({AppConstants.keyAccessToken: 'old', AppConstants.keyRefreshToken: 'r'});
    final dir = Directory.systemTemp.createTempSync('dms401');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/a.jpg')..writeAsBytesSync(List.filled(64, 7));
    final bodies = <int>[];
    final dio = Dio(BaseOptions(baseUrl: 'https://api-app.vthmgroup.vn'));
    dio.httpClientAdapter = _Adapter((o, bytes) {
      bodies.add(bytes);
      return o.headers['Authorization'] == 'Bearer new' ? (200, {'success': true, 'data': {'token': 'ok'}}) : (401, {'success': false});
    });
    dio.interceptors.add(AuthInterceptor(dio,
        refreshDio: () => Dio()
          ..httpClientAdapter = _Adapter((_, __) => (
                200,
                {
                  'success': true,
                  'data': {'access_token': 'new', 'refresh_token': 'r2', 'accessToken': 'new', 'refreshToken': 'r2'},
                }
              ))));

    final res = await ApiClient(dio).postMultipart('/dms/position-photos', formData: FormData.fromMap({'file': await MultipartFile.fromFile(file.path)}));
    expect((res as Map)['data']['token'], 'ok');
    expect(bodies, hasLength(2));
    expect(bodies.last, greaterThan(64), reason: 'gói gửi lại phải còn nguyên ảnh');
  });
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handler);

  final (int, Map<String, dynamic>) Function(RequestOptions o, int bodyBytes) handler;

  @override
  Future<ResponseBody> fetch(RequestOptions o, Stream<List<int>>? s, Future<void>? c) async {
    var n = 0;
    if (s != null) await for (final chunk in s) n += chunk.length;
    final (status, body) = handler(o, n);
    return ResponseBody.fromString(jsonEncode(body), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType]
    });
  }

  @override
  void close({bool force = false}) {}
}
