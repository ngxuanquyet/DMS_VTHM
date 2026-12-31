import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:geolocator/geolocator.dart';
import 'package:geolocator_platform_interface/geolocator_platform_interface.dart';
import 'package:plugin_platform_interface/plugin_platform_interface.dart';
import 'package:vthm_dms/core/dynamic_form/dynamic_form_builder.dart';
import 'package:vthm_dms/core/dynamic_form/models/dynamic_form_field.dart';
import 'package:vthm_dms/core/map/goong_api_service.dart';
import 'package:vthm_dms/core/map/goong_models.dart';
import 'package:vthm_dms/core/map/goong_providers.dart';
import 'package:vthm_dms/core/network/connectivity_provider.dart';
import 'package:vthm_dms/core/widgets/location_field_widget.dart';

class _Online extends ConnectivityNotifier {
  _Online() {
    state = const ConnectivityState(isOnline: true);
  }

  @override
  Future<bool> checkConnectivity() async => true;
}

Position _pos(double lat) => Position(
    latitude: lat, longitude: 105.8, timestamp: DateTime(2026), accuracy: 10, altitude: 0, altitudeAccuracy: 0, heading: 0,
    headingAccuracy: 0, speed: 0, speedAccuracy: 0);

/// Vị trí nhớ sẵn (chỗ cũ) có ngay, GPS thật về sau 300 ms.
class _Geo extends GeolocatorPlatform with MockPlatformInterfaceMixin {
  @override
  Future<bool> isLocationServiceEnabled() async => true;

  @override
  Future<LocationPermission> checkPermission() async => LocationPermission.whileInUse;

  @override
  Future<Position?> getLastKnownPosition({bool forceLocationManager = false}) async => _pos(21.0);

  @override
  Future<Position> getCurrentPosition({LocationSettings? locationSettings}) =>
      Future.delayed(const Duration(milliseconds: 300), () => _pos(21.05));
}

class _Goong extends GoongApiService {
  @override
  Future<List<GoongPrediction>> autocomplete(String input, {GoongLatLng? near, int limit = 5}) async =>
      [GoongPrediction.fromJson(const {'place_id': 'p1', 'description': '12 Trần Phú, Hà Đông'})];

  @override
  Future<GoongPlace?> placeDetail(String placeId) async => GoongPlace.fromJson(const {
        'formatted_address': '12 Trần Phú, Hà Đông',
        'place_id': 'p1',
        'geometry': {'location': {'lat': 21.01, 'lng': 105.8}},
      });

  _Goong([this.delay = const Duration(milliseconds: 500)]);

  final Duration delay;
  int calls = 0;

  @override
  Future<GoongPlace?> reverseGeocode(double lat, double lng) async {
    calls++;
    await Future<void>.delayed(delay);
    return GoongPlace.fromJson({
      'formatted_address': 'Địa chỉ $lat',
      'place_id': 'x',
      'geometry': {'location': {'lat': lat, 'lng': lng}},
    });
  }
}

/// Rà soát 31/12/2026 — địa chỉ của vị trí CŨ về muộn ghi đè toạ độ mới, form nhảy qua lại A ↔ B không dừng.
void main() {
  Future<void> run(WidgetTester tester, Widget Function(void Function(double)) build, String button,
      {Duration geocode = const Duration(milliseconds: 500)}) async {
    GeolocatorPlatform.instance = _Geo();
    final goong = _Goong(geocode); // mặc định chậm hơn GPS
    final log = <double>[];
    await tester.pumpWidget(ProviderScope(
      overrides: [connectivityProvider.overrideWith((ref) => _Online()), goongApiServiceProvider.overrideWithValue(goong)],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: build((lat) {
              if (log.isEmpty || log.last != lat) log.add(lat);
            }),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.tap(find.text(button));
    for (var i = 0; i < 100; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(log.last, 21.05);
    expect(log.length, lessThanOrEqualTo(2), reason: 'chỗ cũ → chỗ mới rồi dừng: $log');
    expect(goong.calls, lessThanOrEqualTo(4));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  }

  testWidgets('ô vị trí của biểu mẫu', (tester) async {
    Map<String, dynamic>? value;
    await run(
      tester,
      (onLat) => StatefulBuilder(
        builder: (_, set) => LocationFieldWidget(
          label: 'Vị trí',
          value: value,
          showAddressInput: true,
          showBorderContainer: true,
          onChanged: (v) {
            set(() => value = v);
            if (v?['lat'] != null) onLat(v!['lat'] as double);
          },
        ),
      ),
      'Lấy vị trí',
    );
    expect(value!['address'], contains('21.05'));
  });

  testWidgets('ô vị trí: địa chỉ chỗ cũ về SỚM hơn GPS ⇒ vẫn đổi sang địa chỉ của chỗ mới', (tester) async {
    Map<String, dynamic>? value;
    await run(
      tester,
      (onLat) => StatefulBuilder(
        builder: (_, set) => LocationFieldWidget(
          label: 'Vị trí',
          value: value,
          showAddressInput: true,
          showBorderContainer: true,
          onChanged: (v) {
            set(() => value = v);
            if (v?['lat'] != null) onLat(v!['lat'] as double);
          },
        ),
      ),
      'Lấy vị trí',
      geocode: const Duration(milliseconds: 100),
    );
    expect(value!['address'], contains('21.05'));
  });

  testWidgets('ô toạ độ của form điểm bán', (tester) async {
    await run(
      tester,
      (onLat) => DynamicFormBuilder(
        fields: const [
          DynamicFormField(code: 'coords', label: 'Toạ độ', type: DynamicFormFieldType.location),
          DynamicFormField(code: 'address', label: 'Địa chỉ', type: DynamicFormFieldType.longText),
        ],
        onChanged: (d) {
          final c = d['coords'];
          if (c is Map && c['lat'] != null) onLat(c['lat'] as double);
        },
      ),
      'LẤY VỊ TRÍ HIỆN TẠI',
    );
  });

  testWidgets('địa chỉ người dùng CHỌN từ gợi ý: lấy lại vị trí chỉ đổi toạ độ, không thay địa chỉ', (tester) async {
    GeolocatorPlatform.instance = _Geo();
    Map<String, dynamic>? value;
    await tester.pumpWidget(ProviderScope(
      overrides: [connectivityProvider.overrideWith((ref) => _Online()), goongApiServiceProvider.overrideWithValue(_Goong())],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (_, set) => LocationFieldWidget(
                  label: 'Vị trí', value: value, showAddressInput: true, showBorderContainer: true, onChanged: (v) => set(() => value = v)),
            ),
          ),
        ),
      ),
    ));
    await tester.enterText(find.byType(TextField).first, '12 Trần');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pump();
    await tester.tap(find.textContaining('12 Trần Phú').last);
    await tester.pump(const Duration(seconds: 1));
    expect(value?['lat'], 21.01);
    expect(value?['address'], '12 Trần Phú, Hà Đông');

    final again = find.textContaining(RegExp('ấy (lại )?vị trí'));
    await tester.ensureVisible(again.first);
    await tester.tap(again.first);
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(value?['lat'], 21.05);
    expect(value?['address'], '12 Trần Phú, Hà Đông');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('nút ✕ xoá được toạ độ, giữ địa chỉ', (tester) async {
    Map<String, dynamic>? value = {'address': '1 Lê Lợi', 'lat': 21.0, 'lng': 105.8, 'accuracy': 5.0, 'mock': true};
    await tester.pumpWidget(ProviderScope(
      overrides: [connectivityProvider.overrideWith((ref) => _Online()), goongApiServiceProvider.overrideWithValue(_Goong())],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (_, set) => LocationFieldWidget(
                  label: 'Vị trí', value: value, showAddressInput: true, showBorderContainer: true, onChanged: (v) => set(() => value = v)),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    final clear = find.byWidgetPredicate((w) => (w is IconButton && w.icon is Icon && _isClear((w.icon as Icon).icon)) || (w is Icon && _isClear(w.icon)));
    await tester.ensureVisible(clear.last);
    await tester.tap(clear.last, warnIfMissed: false);
    await tester.pump(const Duration(seconds: 1));
    expect(value?['lat'], isNull);
    expect(value?['address'], '1 Lê Lợi');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });

  testWidgets('nút ✕: địa chỉ do app tự điền thì xoá cùng toạ độ, ô về trống', (tester) async {
    Map<String, dynamic>? value = {'address': null, 'lat': 21.0, 'lng': 105.8, 'accuracy': 5.0, 'mock': false};
    await tester.pumpWidget(ProviderScope(
      overrides: [connectivityProvider.overrideWith((ref) => _Online()), goongApiServiceProvider.overrideWithValue(_Goong())],
      child: MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: StatefulBuilder(
              builder: (_, set) => LocationFieldWidget(
                  label: 'Vị trí', value: value, showAddressInput: true, showBorderContainer: true, onChanged: (v) => set(() => value = v)),
            ),
          ),
        ),
      ),
    ));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1)); // địa chỉ tra về
    expect(value?['address'], 'Địa chỉ 21.0');
    final clear = find.byWidgetPredicate((w) => (w is IconButton && w.icon is Icon && _isClear((w.icon as Icon).icon)) || (w is Icon && _isClear(w.icon)));
    await tester.ensureVisible(clear.last);
    await tester.tap(clear.last, warnIfMissed: false);
    await tester.pump(const Duration(seconds: 1));
    expect(value, isNull, reason: 'còn địa chỉ mà thiếu toạ độ thì ô không bắt buộc cũng bị chặn Lưu');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5));
  });
}

bool _isClear(IconData? i) => i == Icons.close || i == Icons.close_rounded || i == Icons.clear || i == Icons.clear_rounded || i == Icons.cancel_rounded;
