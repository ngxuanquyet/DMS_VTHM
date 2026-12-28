import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vthm_dms/core/database/database_provider.dart';
import 'package:vthm_dms/core/network/connectivity_provider.dart';
import 'package:vthm_dms/features/attendance/domain/entities/attendance_entity.dart';
import 'package:vthm_dms/features/attendance/presentation/states/attendance_state.dart';
import 'package:vthm_dms/features/attendance/presentation/viewmodels/attendance_view_model.dart';
import 'package:vthm_dms/features/home/presentation/states/home_state.dart';
import 'package:vthm_dms/features/home/presentation/viewmodels/home_view_model.dart';
import 'package:vthm_dms/features/home/presentation/widgets/attendance_summary_card.dart';
import 'package:vthm_dms/features/home/presentation/widgets/festive_pattern_strip.dart';
import 'package:vthm_dms/features/route/presentation/states/route_state.dart';
import 'package:vthm_dms/features/route/presentation/viewmodels/route_view_model.dart';
import 'package:vthm_dms/features/travel/data/repositories/travel_repository_impl.dart';
import 'package:vthm_dms/features/travel/domain/entities/travel_day_entity.dart';
import 'package:vthm_dms/features/travel/domain/entities/travel_leg_entity.dart';
import 'package:vthm_dms/features/travel/domain/repositories/travel_repository.dart';
import 'package:vthm_dms/features/visit/domain/entities/visit_entity.dart';

/// Bảng «Hôm nay» ở Trang chủ (mockup phương án A duyệt 28/12/2026). `--dart-define=SHOT=true` xuất ảnh vào
/// docs/shots/debug/2026-12-28-dms-bang-hom-nay/ của repo appnew.
const _shot = bool.fromEnvironment('SHOT');
final _boundary = GlobalKey();
final _today = DateFormat('yyyy-MM-dd').format(DateTime.now());

class _Att extends StateNotifier<AttendanceState> implements AttendanceViewModel {
  _Att(super.state);
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Route extends StateNotifier<RouteState> implements RouteViewModel {
  _Route(super.state);
  void put(RouteState s) => state = s;
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Home extends StateNotifier<HomeState> implements HomeViewModel {
  _Home() : super(const HomeState());
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Net extends StateNotifier<ConnectivityState> implements ConnectivityNotifier {
  _Net(bool online) : super(ConnectivityState(isOnline: online));
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _Travel implements TravelRepository {
  final List<TravelDayEntity>? days;
  final calls = <(String?, String?)>[];
  _Travel(this.days);

  @override
  Future<List<TravelDayEntity>> getMyTravel(
      {String? from, String? to, int page = 1, int perPage = 50, String sort = '-work_date', bool forceRefresh = false}) async {
    calls.add((from, to));
    return days ?? (throw Exception('offline'));
  }

  @override
  Future<List<TravelLegEntity>> getTravelLegs({required dynamic userId, required String workDate, bool forceRefresh = false}) async =>
      const [];
}

AttendanceState _att({String? vao, String? ra, String status = 'shift'}) => AttendanceState(
      status: AttendanceStatus.loaded,
      config: AttendanceConfigEntity(
        canPunch: true,
        group: const AttendanceGroupEntity(code: 'G', name: '', enforceGeofence: false),
        photo: const AttendancePhotoConfigEntity(),
        locations: const [],
        today: AttendanceTodayEntity(
          workDate: _today,
          punchCount: vao == null ? 0 : (ra == null ? 1 : 3),
          firstInAt: vao == null ? null : '$_today $vao',
          lastOutAt: ra == null ? null : '$_today $ra',
          shift: AttendanceShiftScheduleEntity(
            workDate: _today,
            status: status,
            shift: status == 'shift'
                ? const AttendanceShiftEntity(id: 1, code: 'HC', name: 'Ca hành chính', startTime: '08:00', endTime: '17:00')
                : null,
          ),
        ),
      ),
    );

VisitEntity _visit(int id, {int? outlet, bool open = false, bool cancelled = false, String? date}) => VisitEntity(
      id: id,
      customerId: outlet ?? id,
      visitDate: date ?? _today,
      checkinAt: DateTime.now(),
      checkoutAt: open ? null : DateTime.now(),
      cancelledAt: cancelled ? DateTime.now() : null,
    );

TravelDayEntity _km(num? km, {int legs = 3, int errors = 0, int missing = 0, String? date}) => TravelDayEntity(
      id: 1,
      userId: 7,
      workDate: date ?? _today,
      roadKm: km,
      legCount: legs,
      legErrorCount: errors,
      legMissingCount: missing,
      isComplete: errors == 0,
      calculatedAt: DateFormat('yyyy-MM-dd 14:20:33').format(DateTime.now()),
    );

late _Route _route;

Future<void> _pump(
  WidgetTester tester, {
  required AttendanceState att,
  List<VisitEntity> visits = const [],
  RouteStatus routeStatus = RouteStatus.loaded,
  _Travel? travel,
  int pending = 0,
  int dead = 0,
  bool online = true,
  Size size = const Size(390, 420),
  double scale = 1,
  bool dark = false,
  bool festive = false,
  String shot = '',
}) async {
  tester.view.physicalSize = size * 2;
  tester.view.devicePixelRatio = 2;
  addTearDown(tester.view.reset);
  _route = _Route(RouteState(status: routeStatus, todayVisits: visits));
  Widget page(String name) => Scaffold(body: Text('MAN $name'));
  final router = GoRouter(routes: [
    GoRoute(
      path: '/',
      builder: (_, __) => Scaffold(
        body: SingleChildScrollView(padding: const EdgeInsets.all(16), child: AttendanceSummaryCard(festive: festive)),
      ),
    ),
    for (final p in ['/attendance', '/routes', '/travel']) GoRoute(path: p, builder: (_, __) => page(p)),
  ]);
  await tester.pumpWidget(ProviderScope(
    overrides: [
      attendanceViewModelProvider.overrideWith((ref) => _Att(att)),
      routeViewModelProvider.overrideWith((ref) => _route),
      homeViewModelProvider.overrideWith((ref) => _Home()),
      travelRepositoryProvider.overrideWithValue(travel ?? _Travel(const [])),
      connectivityProvider.overrideWith((ref) => _Net(online)),
      allPendingQueueEntriesProvider.overrideWith((ref) => Stream.value(const [])),
      pendingSyncCountProvider.overrideWith((ref) => Stream.value(pending)),
      deadSyncCountProvider.overrideWith((ref) => Stream.value(dead)),
    ],
    child: RepaintBoundary(
      key: _boundary,
      child: MaterialApp.router(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(brightness: dark ? Brightness.dark : Brightness.light),
        routerConfig: router,
        builder: (context, c) =>
            MediaQuery(data: MediaQuery.of(context).copyWith(textScaler: TextScaler.linear(scale)), child: c!),
      ),
    ),
  ));
  for (var i = 0; i < 3; i++) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
    await tester.pump(const Duration(milliseconds: 100));
  }
  expect(tester.takeException(), isNull);
  if (!_shot || shot.isEmpty) return;
  await tester.runAsync(() async {
    final img = await (_boundary.currentContext!.findRenderObject()! as RenderRepaintBoundary).toImage(pixelRatio: 2);
    final data = await img.toByteData(format: ui.ImageByteFormat.png);
    File('../docs/shots/debug/2026-12-28-dms-bang-hom-nay/$shot.png')
      ..parent.createSync(recursive: true)
      ..writeAsBytesSync(data!.buffer.asUint8List());
  });
}

Finder _in(String key, String text) =>
    find.descendant(of: find.byKey(ValueKey(key)), matching: find.textContaining(text, findRichText: true));

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    SharedPreferences.setMockInitialValues({});
    GoogleFonts.config.allowRuntimeFetching = false;
    const dejavu = '/usr/share/fonts/truetype/dejavu/DejaVuSans';
    const weights = {'Regular': '', 'Medium': '', 'SemiBold': '-Bold', 'Bold': '-Bold'};
    ByteData bytes(String path) => ByteData.sublistView(File(path).readAsBytesSync());
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMessageHandler('flutter/assets', (message) async {
      final key = Uri.decodeFull(utf8.decode(message!.buffer.asUint8List(message.offsetInBytes, message.lengthInBytes)));
      if (key == 'AssetManifest.bin') {
        return const StandardMessageCodec()
            .encodeMessage(<String, Object>{for (final k in weights.keys) 'google_fonts/Inter-$k.ttf': <Object>[]});
      }
      for (final w in weights.entries) {
        if (key == 'google_fonts/Inter-${w.key}.ttf') return bytes('$dejavu${w.value}.ttf');
      }
      return File(key).existsSync() ? bytes(key) : null;
    });
    const icons = '/opt/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf';
    if (File(icons).existsSync()) await (FontLoader('MaterialIcons')..addFont(Future.value(bytes(icons)))).load();
  });

  testWidgets('chưa chấm công: hai giờ trống, chưa ghé, chưa có chặng, đã gửi hết', (tester) async {
    await _pump(tester, att: _att(), shot: '1-chua-cham');
    expect(find.text('Chưa chấm công'), findsOneWidget);
    expect(find.text('--:--'), findsNWidgets(2));
    expect(find.text('Ca hành chính 08:00 – 17:00'), findsOneWidget);
    expect(_in('today_visits', 'Chưa ghé'), findsOneWidget);
    expect(_in('today_travel', 'Chưa có chặng'), findsOneWidget);
    expect(_in('today_sync', 'Đã gửi hết'), findsOneWidget);
    expect(find.byKey(const ValueKey('today_sync_error')), findsNothing);
  });

  testWidgets('đang làm: đếm ĐIỂM BÁN đã ghé (ghé hai lần tính một, bỏ lượt huỷ / hôm trước), km dấu phẩy kèm giờ tính', (tester) async {
    final travel = _Travel([_km(99, date: '2020-01-01'), _km(42.5)]);
    await _pump(
      tester,
      att: _att(vao: '07:58:00'),
      visits: [
        _visit(1),
        _visit(2),
        _visit(3, outlet: 1),
        _visit(4, cancelled: true),
        _visit(5, date: '2020-01-01'),
        _visit(6, open: true),
      ],
      travel: travel,
      pending: 3,
      shot: '2-dang-lam',
    );
    expect(find.text('Đang làm việc'), findsOneWidget);
    expect(find.text('07:58'), findsOneWidget);
    expect(find.text('--:--'), findsOneWidget);
    expect(_in('today_visits', '2 điểm'), findsOneWidget);
    expect(_in('today_visits', 'Đang ở 1 điểm'), findsOneWidget);
    expect(_in('today_travel', '42,5 km'), findsOneWidget);
    expect(_in('today_travel', 'Lúc 14:20'), findsOneWidget);
    expect(_in('today_sync', '3 mục'), findsOneWidget);
    expect(_in('today_sync', 'Đang gửi'), findsOneWidget);
    // Cùng khoảng «Tháng này» của màn Quãng đường — khoảng khác là đè mất bản lưu ngoại tuyến của màn đó.
    final now = DateTime.now();
    final fmt = DateFormat('yyyy-MM-dd');
    expect(travel.calls.first, (fmt.format(DateTime(now.year, now.month, 1)), fmt.format(DateTime(now.year, now.month + 1, 0))));
  });

  testWidgets('đã chấm ra: hiện lượt Ra gần nhất', (tester) async {
    await _pump(tester, att: _att(vao: '07:58:00', ra: '17:05:00'), visits: [_visit(1)], travel: _Travel([_km(68.2)]), shot: '3-da-ra');
    expect(find.text('Đã chấm ra'), findsOneWidget);
    expect(find.text('17:05'), findsOneWidget);
    expect(_in('today_visits', 'Đã ghé xong'), findsOneWidget);
  });

  testWidgets('mất mạng: chờ có mạng; km không tải được thì nói rõ, không hiện 0', (tester) async {
    await _pump(tester, att: _att(vao: '07:58:00'), travel: _Travel(null), pending: 5, online: false, shot: '4-mat-mang');
    expect(_in('today_sync', 'Chờ có mạng'), findsOneWidget);
    expect(_in('today_travel', '-- km'), findsOneWidget);
    expect(_in('today_travel', 'Chưa tải được'), findsOneWidget);
  });

  for (final (name, size, scale, dark) in [
    ('sáng', const Size(390, 420), 1.0, false),
    ('tối', const Size(390, 420), 1.0, true),
    ('máy nhỏ chữ 1.3', const Size(320, 520), 1.3, false),
  ]) {
    testWidgets('gửi lỗi ($name): số lỗi + dải cảnh báo, không tràn', (tester) async {
      await _pump(
        tester,
        att: _att(vao: '07:58:00', ra: '17:05:00', status: 'no_schedule'),
        travel: _Travel([_km(142.5, errors: 1)]),
        pending: 1,
        dead: 2,
        size: size,
        scale: scale,
        dark: dark,
        shot: '5-loi-${size.width.toInt()}${dark ? '-toi' : ''}',
      );
      expect(find.text('Hôm nay không xếp ca'), findsOneWidget);
      expect(_in('today_sync', '2 lỗi'), findsOneWidget);
      expect(_in('today_sync', '1 đang chờ'), findsOneWidget);
      expect(_in('today_travel', 'Chưa tính đủ'), findsOneWidget);
      expect(find.text('2 mục gửi lỗi, cần xem lại'), findsOneWidget);
    });
  }

  testWidgets('tuyến đang tải / tải lỗi: không báo «0 điểm, chưa ghé» như số thật', (tester) async {
    await _pump(tester, att: _att(), routeStatus: RouteStatus.loading);
    expect(_in('today_visits', '-- điểm'), findsOneWidget);
    expect(_in('today_visits', 'Chưa ghé'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await _pump(tester, att: _att(), routeStatus: RouteStatus.error);
    expect(_in('today_visits', 'Chưa tải được'), findsOneWidget);
  });

  testWidgets('có chặng thiếu mốc: nói rõ bên cạnh số km', (tester) async {
    await _pump(tester, att: _att(vao: '07:58:00'), travel: _Travel([_km(12, missing: 2)]));
    expect(_in('today_travel', '12,0 km'), findsOneWidget);
    expect(_in('today_travel', '2 chặng thiếu mốc'), findsOneWidget);
  });

  for (final dark in [false, true]) {
    testWidgets('ngày Tết: dải hoa văn ở mép trên, đủ bề ngang, không che nội dung${dark ? ' (tối)' : ''}', (tester) async {
      await _pump(tester, att: _att(vao: '07:58:00'), dark: dark, festive: true, shot: '6-tet${dark ? '-toi' : ''}');
      final strip = tester.getRect(find.byType(FestivePatternStrip));
      final card = tester.getRect(find.byType(AttendanceSummaryCard));
      expect(strip.width, closeTo(card.width, 3));
      expect(strip.bottom, lessThanOrEqualTo(tester.getRect(find.byKey(const ValueKey('today_attendance'))).top));
    });
  }

  testWidgets('bấm từng phần mở đúng màn', (tester) async {
    for (final (key, path) in [('today_attendance', '/attendance'), ('today_visits', '/routes'), ('today_travel', '/travel')]) {
      await tester.pumpWidget(const SizedBox());
      await _pump(tester, att: _att());
      await tester.tap(find.byKey(ValueKey(key)));
      await tester.pumpAndSettle();
      expect(find.text('MAN $path'), findsOneWidget);
    }
  });

  testWidgets('vừa check-out: chờ máy chủ tính rồi tự hỏi lại km', (tester) async {
    final travel = _Travel([_km(10)]);
    await _pump(tester, att: _att(vao: '07:58:00'), visits: [_visit(1, open: true)], travel: travel);
    final before = travel.calls.length;
    _route.put(RouteState(todayVisits: [_visit(1)]));
    await tester.pump();
    expect(travel.calls.length, before);
    await tester.pump(const Duration(seconds: 7));
    await tester.pump();
    expect(travel.calls.length, before + 1);
    expect(_in('today_visits', '1 điểm'), findsOneWidget);
  });
}
