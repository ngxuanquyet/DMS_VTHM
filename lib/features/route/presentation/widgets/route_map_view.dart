import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/utils/geo.dart';
import '../../../../core/location/location_provider.dart';
import '../../../../core/map/goong_config.dart';
import '../../../../core/map/goong_models.dart';
import '../../../../core/map/goong_providers.dart';
import '../../../../core/rules/mobile_rules_service.dart';
import '../../../../core/services/location_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/status_badge.dart';
import '../../../customer/domain/entities/customer_entity.dart';
import '../../../customer/presentation/widgets/customer_card.dart';
import '../../../visit/data/repositories/visit_repository_impl.dart';
import '../../../visit/domain/entities/visit_entity.dart';
import '../../domain/entities/route_entity.dart';
import '../viewmodels/route_view_model.dart';
import 'active_visit_blocking_dialog.dart';
import 'checkin_distance_warning_dialog.dart';

/// Chế độ xem bản đồ tuyến bán hàng Goong Maps v2.
///
/// Hiển thị toàn bộ điểm bán theo ghim màu trạng thái:
/// - Chưa ghé: Vàng cam (#F59E0B)
/// - Đang ghé: Xanh dương (#0284C7)
/// - Đã xong: Xanh lá cây (#10B981)
///
/// Vị trí nhân viên hiển thị dạng chấm phát sóng (pulsing radar beacon).
/// Chạm ghim để xem tóm tắt thông tin điểm bán & mở ứng dụng chỉ đường.
/// Tự động gọi Goong Trip v2 API (/v2/trip) để vẽ lộ trình vòng lặp tối ưu tránh quay đầu xe.
class RouteMapView extends ConsumerStatefulWidget {
  final List<DealerEntity> dealers;
  final ValueChanged<DealerEntity?>? onSelectedDealerChanged;

  /// Khoảng thẻ tóm tắt điểm bán chiếm tính từ ĐÁY bản đồ (chiều cao thẻ + lề dưới), báo mỗi khi thẻ bố cục lại với
  /// cỡ khác — để màn chứa đẩy nút nổi lên trên thẻ: chiều cao thẻ đổi theo nội dung (nhãn duyệt, địa chỉ dài, cỡ chữ
  /// máy) nên không đặt cứng được.
  final ValueChanged<double>? onSummaryCardHeightChanged;

  const RouteMapView({
    super.key,
    required this.dealers,
    this.onSelectedDealerChanged,
    this.onSummaryCardHeightChanged,
  });

  @override
  ConsumerState<RouteMapView> createState() => _RouteMapViewState();
}

class _RouteMapViewState extends ConsumerState<RouteMapView> {
  /// Đang chờ GPS mới cho cảnh báo cách xa ⇒ chặn bấm check-in lần hai (mở màn check-in hai lần).
  bool _dangLayViTriMoi = false;

  MapLibreMapController? _controller;
  GoongMapStyle _currentStyle = GoongMapStyle.standard;
  bool _styleLoaded = false;
  bool _isLoadingTrip = false;

  DealerEntity? _selectedDealer;
  GoongTrip? _currentTrip;
  List<LatLng> _tripPoints = [];
  List<DealerEntity> _orderedDealers = [];

  /// Lề dưới của thẻ tóm tắt trong bản đồ.
  static const double _summaryCardBottomMargin = 12;

  List<DealerEntity> get _dealersWithCoords =>
      widget.dealers.where((d) => d.lat != null && d.lng != null).toList();

  List<DealerEntity> get _displayDealers =>
      _orderedDealers.isNotEmpty ? _orderedDealers : _dealersWithCoords;

  @override
  void initState() {
    super.initState();
    if (_dealersWithCoords.isNotEmpty) {
      _selectedDealer = _dealersWithCoords.first;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          widget.onSelectedDealerChanged?.call(_selectedDealer);
        }
      });
    }
  }

  @override
  void dispose() {
    _controller?.onCircleTapped.remove(_handleCircleTapped);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant RouteMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.dealers, widget.dealers)) return;

    // Tập điểm có toạ độ đổi THÀNH VIÊN (kể cả khi tổng số giữ nguyên) ⇒ thứ tự lộ trình cũ hết đúng: bỏ, hiện theo danh
    // sách mới và gọi lại API lộ trình. Không đổi thành viên thì thay bản chụp bằng bản mới theo id — không thì ghim và
    // thẻ tóm tắt giữ mãi trạng thái cũ (điểm vừa ghé xong vẫn màu "chưa ghé").
    final membershipChanged = _coordIds(oldWidget.dealers) != _coordIds(widget.dealers);
    if (membershipChanged) {
      _orderedDealers = [];
    } else if (_orderedDealers.isNotEmpty) {
      final byId = {for (final d in widget.dealers) d.id: d};
      _orderedDealers = [for (final d in _orderedDealers) byId[d.id] ?? d];
    }

    final selected = _selectedDealer;
    if (selected != null) {
      final fresh = _dealersWithCoords.where((d) => d.id == selected.id).firstOrNull;
      if (fresh == null) {
        // Điểm đang chọn bị gỡ hoặc mất toạ độ ⇒ không còn ghim trên bản đồ: chuyển sang điểm đầu.
        _selectedDealer = _displayDealers.isNotEmpty
            ? _displayDealers.first
            : null;
        // Báo sau khung hình: didUpdateWidget chạy giữa lúc màn cha đang dựng, gọi setState của nó ngay là lỗi.
        final next = _selectedDealer;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onSelectedDealerChanged?.call(next);
        });
      } else {
        _selectedDealer = fresh;
      }
    }

    if (!_styleLoaded) return;
    if (membershipChanged) {
      _drawOverlays();
      _fetchAndDrawTrip();
    } else if (_pinSignature(oldWidget.dealers) != _pinSignature(widget.dealers)) {
      _drawOverlays();
    }
  }

  /// Tập id điểm bán có toạ độ (đã sắp) — đổi là phải tính lại lộ trình.
  static String _coordIds(List<DealerEntity> dealers) =>
      ([for (final d in dealers) if (d.lat != null && d.lng != null) d.id]..sort()).join(';');

  /// Thứ quyết định ghim vẽ ra (id, trạng thái, toạ độ) — đổi thì vẽ lại ghim, không gọi lại API lộ trình.
  static String _pinSignature(List<DealerEntity> dealers) => [
        for (final d in dealers)
          if (d.lat != null && d.lng != null) '${d.id}|${d.status.name}|${d.lat}|${d.lng}',
      ].join(';');

  Future<void> _fetchAndDrawTrip() async {
    final dealersWithCoords = _dealersWithCoords;
    if (dealersWithCoords.isEmpty) return;

    final goongApi = ref.read(goongApiServiceProvider);
    final livePoint = ref.read(currentPointProvider).value;

    final origin = livePoint != null
        ? GoongLatLng(livePoint.lat, livePoint.lng)
        : GoongLatLng(
            dealersWithCoords.first.lat!,
            dealersWithCoords.first.lng!,
          );

    final waypoints = dealersWithCoords
        .map((d) => GoongLatLng(d.lat!, d.lng!))
        .toList();

    setState(() => _isLoadingTrip = true);
    try {
      final trip = await goongApi.getTripRoute(
        origin: origin,
        waypoints: waypoints,
        vehicle: 'bike',
        roundtrip: true,
      );

      if (!mounted) return;
      if (trip != null) {
        _currentTrip = trip;
        if (trip.polyline.isNotEmpty) {
          _tripPoints = _decodePolyline(trip.polyline);
          await _drawTripPolyline();
        }
        if (trip.waypointOrder.isNotEmpty) {
          _orderedDealers = _buildSortedDealers(
            dealersWithCoords,
            trip.waypointOrder,
          );
          if (_selectedDealer != null) {
            final found = _orderedDealers
                .where((d) => d.id == _selectedDealer!.id)
                .firstOrNull;
            if (found != null) {
              _selectedDealer = found;
            }
          }
          await _drawOverlays();
        }
      }
    } catch (_) {
      // Bỏ qua lỗi mạng, bản đồ vẫn vẽ ghim bình thường
    } finally {
      if (mounted) {
        setState(() => _isLoadingTrip = false);
      }
    }
  }

  List<DealerEntity> _buildSortedDealers(
    List<DealerEntity> original,
    List<int> order,
  ) {
    if (order.isEmpty || original.isEmpty) return original;

    final hasOriginShift =
        order.contains(original.length) ||
        (order.length == original.length + 1 && order.first == 0);

    final List<DealerEntity> sorted = [];
    final used = <int>{};

    for (final rawIdx in order) {
      final idx = hasOriginShift ? rawIdx - 1 : rawIdx;
      if (idx >= 0 && idx < original.length && !used.contains(idx)) {
        sorted.add(original[idx]);
        used.add(idx);
      }
    }

    for (int i = 0; i < original.length; i++) {
      if (!used.contains(i)) {
        sorted.add(original[i]);
      }
    }

    return sorted;
  }

  List<LatLng> _decodePolyline(String encoded) {
    final List<LatLng> points = [];
    int index = 0;
    final int len = encoded.length;
    int lat = 0;
    int lng = 0;

    while (index < len) {
      int b;
      int shift = 0;
      int result = 0;
      do {
        if (index >= len) break;
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      final int dlat = ((result & 1) != 0 ? ~(result >> 1) : (result >> 1));
      lat += dlat;

      shift = 0;
      result = 0;
      do {
        if (index >= len) break;
        b = encoded.codeUnitAt(index++) - 63;
        result |= (b & 0x1f) << shift;
        shift += 5;
      } while (b >= 0x20);
      final int dlng = ((result & 1) != 0 ? ~(result >> 1) : (result >> 1));
      lng += dlng;

      points.add(LatLng(lat / 1E5, lng / 1E5));
    }
    return points;
  }

  Future<void> _drawTripPolyline() async {
    final controller = _controller;
    if (controller == null || _tripPoints.isEmpty) return;

    try {
      await controller.clearLines();
      await controller.addLine(
        LineOptions(
          geometry: _tripPoints,
          lineColor: '#0284C7',
          lineWidth: 4.5,
          lineOpacity: 0.85,
          lineJoin: 'round',
        ),
      );
    } catch (_) {}
  }

  int _drawGen = 0;

  Future<void> _drawOverlays() async {
    final controller = _controller;
    if (controller == null) return;

    // Lượt vẽ chồng nhau (GPS đổi + chạm chọn cùng lúc): chỉ lượt MỚI NHẤT được thêm chấm, không thì hai bộ chấm đè nhau.
    final gen = ++_drawGen;
    try {
      await controller.clearCircles();

      // Gom MỌI chấm rồi thêm MỘT lượt: mỗi `addCircle` gửi lại cả GeoJSON của mọi chấm đã có xuống native,
      // tuyến 2.000 điểm bán × 2 chấm gọi lần lượt là ~4.000 lượt với khối dữ liệu lớn dần — bản đồ đứng hình.
      final options = <CircleOptions>[];
      final data = <Map<String, dynamic>>[];
      void add(CircleOptions o, [Map<String, dynamic> d = const {}]) {
        options.add(o);
        data.add(d);
      }

      // 1. Chấm phát sóng vị trí nhân viên (Broadcasting Beacon)
      final livePoint = ref.read(currentPointProvider).value;
      if (livePoint != null) {
        final empLatLng = LatLng(livePoint.lat, livePoint.lng);

        // Vòng sóng radar mở rộng ngoài cùng
        add(
          CircleOptions(
            geometry: empLatLng,
            circleRadius: 26,
            circleColor: '#0284C7',
            circleOpacity: 0.16,
            circleStrokeWidth: 1.5,
            circleStrokeColor: '#0284C7',
            circleStrokeOpacity: 0.45,
          ),
        );

        // Vòng sóng giữa
        add(
          CircleOptions(
            geometry: empLatLng,
            circleRadius: 15,
            circleColor: '#0284C7',
            circleOpacity: 0.30,
            circleStrokeWidth: 1.0,
            circleStrokeColor: '#FFFFFF',
            circleStrokeOpacity: 0.7,
          ),
        );

        // Chấm beacon chính
        add(
          CircleOptions(
            geometry: empLatLng,
            circleRadius: 8.5,
            circleColor: '#0284C7',
            circleOpacity: 1.0,
            circleStrokeWidth: 2.5,
            circleStrokeColor: '#FFFFFF',
          ),
        );

        // Điểm sáng trắng trung tâm
        add(
          CircleOptions(
            geometry: empLatLng,
            circleRadius: 3.5,
            circleColor: '#FFFFFF',
            circleOpacity: 1.0,
          ),
        );
      }

      // 2. Toàn bộ điểm bán theo màu sắc trạng thái
      for (final dealer in _displayDealers) {
        final dealerLatLng = LatLng(dealer.lat!, dealer.lng!);
        final isSelected = _selectedDealer?.id == dealer.id;
        final circleData = <String, dynamic>{'dealerId': dealer.id};

        final String pinColorHex;
        switch (dealer.status) {
          case DealerVisitStatus.completed:
            pinColorHex = '#10B981'; // Đã xong (Xanh lá)
            break;
          case DealerVisitStatus.inProgress:
            pinColorHex = '#0284C7'; // Đang ghé (Xanh dương)
            break;
          case DealerVisitStatus.pending:
            pinColorHex = '#F59E0B'; // Chưa ghé (Cam hổ phách)
            break;
        }

        // Vòng highlight nếu đang chọn
        if (isSelected) {
          add(
            CircleOptions(
              geometry: dealerLatLng,
              circleRadius: 17,
              circleColor: pinColorHex,
              circleOpacity: 0.32,
              circleStrokeWidth: 2.0,
              circleStrokeColor: pinColorHex,
              circleStrokeOpacity: 0.9,
            ),
            circleData,
          );
        }

        // Ghim điểm bán
        add(
          CircleOptions(
            geometry: dealerLatLng,
            circleRadius: isSelected ? 11 : 9,
            circleColor: pinColorHex,
            circleOpacity: 1.0,
            circleStrokeWidth: 2.2,
            circleStrokeColor: '#FFFFFF',
            circleStrokeOpacity: 1.0,
          ),
          circleData,
        );

        // Tâm ghim
        add(
          CircleOptions(
            geometry: dealerLatLng,
            circleRadius: isSelected ? 4.5 : 3.5,
            circleColor: '#FFFFFF',
            circleOpacity: 1.0,
          ),
          circleData,
        );
      }
      if (gen != _drawGen) return;
      await controller.addCircles(options, data);
    } catch (_) {}
  }

  void _selectDealer(DealerEntity dealer) {
    setState(() => _selectedDealer = dealer);
    widget.onSelectedDealerChanged?.call(dealer);
    _drawOverlays();
    _controller?.animateCamera(
      CameraUpdate.newLatLng(LatLng(dealer.lat!, dealer.lng!)),
    );
  }

  void _handleCircleTapped(Circle circle) {
    final dealerId = circle.data?['dealerId'] as String?;
    if (dealerId != null) {
      final found = _displayDealers.where((d) => d.id == dealerId).firstOrNull;
      if (found != null) {
        _selectDealer(found);
        return;
      }
    }
    final geom = circle.options.geometry;
    if (geom != null) {
      _handleMapClick(geom);
    }
  }

  void _handleMapClick(LatLng tappedPoint) {
    DealerEntity? closest;
    double minDistance = 500; // ngưỡng chạm trong bán kính 500 mét

    for (final dealer in _displayDealers) {
      final dist = Geolocator.distanceBetween(
        tappedPoint.latitude,
        tappedPoint.longitude,
        dealer.lat!,
        dealer.lng!,
      );
      if (dist < minDistance) {
        minDistance = dist;
        closest = dealer;
      }
    }

    if (closest != null) {
      _selectDealer(closest);
    }
  }

  void _fitAllStops() {
    final controller = _controller;
    if (controller == null) return;

    final points = <LatLng>[];
    final livePoint = ref.read(currentPointProvider).value;
    if (livePoint != null) {
      points.add(LatLng(livePoint.lat, livePoint.lng));
    }
    for (final d in _dealersWithCoords) {
      points.add(LatLng(d.lat!, d.lng!));
    }

    if (points.isEmpty) return;
    if (points.length == 1) {
      controller.animateCamera(CameraUpdate.newLatLngZoom(points.first, 15.5));
      return;
    }

    double minLat = points.first.latitude;
    double maxLat = points.first.latitude;
    double minLng = points.first.longitude;
    double maxLng = points.first.longitude;

    for (final p in points) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }

    controller.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLng),
          northeast: LatLng(maxLat, maxLng),
        ),
        left: 40,
        top: 60,
        right: 40,
        bottom: 220,
      ),
    );
  }

  void _flyToMyLocation() {
    final livePoint = ref.read(currentPointProvider).value;
    if (livePoint != null) {
      _controller?.animateCamera(
        CameraUpdate.newLatLngZoom(LatLng(livePoint.lat, livePoint.lng), 16.0),
      );
    } else {
      ref.read(locationServiceProvider).checkAndGetLocation(context);
    }
  }

  Future<void> _openDirections(
    BuildContext context,
    DealerEntity dealer,
  ) async {
    Map<String, dynamic>? dynFields;
    double? lat = (dealer.lat != null && dealer.lat != 0.0) ? dealer.lat : null;
    double? lng = (dealer.lng != null && dealer.lng != 0.0) ? dealer.lng : null;
    String address = dealer.address;

    if (dealer.customer is CustomerEntity) {
      final cust = dealer.customer as CustomerEntity;
      dynFields = cust.dynamicFields;
      lat ??= (cust.lat != null && cust.lat != 0.0) ? cust.lat : null;
      lng ??= (cust.lng != null && cust.lng != 0.0) ? cust.lng : null;
      if (address.isEmpty || address == 'Chưa cập nhật') {
        address = cust.address;
      }
    } else if (dealer.customer is Map<String, dynamic>) {
      final map = dealer.customer as Map<String, dynamic>;
      dynFields = map;
      final cLat = (map['lat'] as num?)?.toDouble();
      final cLng = (map['lng'] as num?)?.toDouble();
      lat ??= (cLat != null && cLat != 0.0) ? cLat : null;
      lng ??= (cLng != null && cLng != 0.0) ? cLng : null;
      if (address.isEmpty || address == 'Chưa cập nhật') {
        address = map['address']?.toString() ?? '';
      }
    }

    await CustomerCard.defaultOpenDirections(
      context,
      lat: lat,
      lng: lng,
      address: address,
      dynamicFields: dynFields,
    );
  }

  String _formatDistance(double? distanceMeters) {
    if (distanceMeters == null) return '_';
    if (distanceMeters < 1000) {
      return '${distanceMeters.round()} m';
    }
    return '${(distanceMeters / 1000).toStringAsFixed(1)} km';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final livePoint = ref.watch(currentPointProvider).value;

    final dealersWithCoords = _dealersWithCoords;

    // Tính tâm bản đồ
    LatLng center;
    if (_selectedDealer?.lat != null && _selectedDealer?.lng != null) {
      center = LatLng(_selectedDealer!.lat!, _selectedDealer!.lng!);
    } else if (livePoint != null) {
      center = LatLng(livePoint.lat, livePoint.lng);
    } else if (dealersWithCoords.isNotEmpty) {
      center = LatLng(
        dealersWithCoords.first.lat!,
        dealersWithCoords.first.lng!,
      );
    } else {
      center = const LatLng(21.028511, 105.804817);
    }

    // Khoảng cách tới điểm bán đang chọn
    double? selectedDistance;
    if (livePoint != null &&
        _selectedDealer?.lat != null &&
        _selectedDealer?.lng != null) {
      selectedDistance = Geolocator.distanceBetween(
        livePoint.lat,
        livePoint.lng,
        _selectedDealer!.lat!,
        _selectedDealer!.lng!,
      );
    }

    final pendingCount = widget.dealers
        .where((d) => d.status == DealerVisitStatus.pending)
        .length;
    final inProgressCount = widget.dealers
        .where((d) => d.status == DealerVisitStatus.inProgress)
        .length;
    final completedCount = widget.dealers
        .where((d) => d.status == DealerVisitStatus.completed)
        .length;

    return Stack(
      children: [
        // 1. Bản đồ Goong Vector MapLibre
        MapLibreMap(
          key: ValueKey('maplibre_route_${_currentStyle.styleName}'),
          styleString: _currentStyle.url,
          initialCameraPosition: CameraPosition(target: center, zoom: 14.5),
          onMapCreated: (controller) {
            _controller?.onCircleTapped.remove(_handleCircleTapped);
            _controller = controller;
            controller.onCircleTapped.add(_handleCircleTapped);
          },
          onStyleLoadedCallback: () {
            _styleLoaded = true;
            _drawOverlays();
            _fetchAndDrawTrip();
          },
          onMapClick: (_, latLng) => _handleMapClick(latLng),
          gestureRecognizers: const <Factory<OneSequenceGestureRecognizer>>{
            Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new),
          },
          myLocationEnabled: false,
          trackCameraPosition: true,
          compassEnabled: true,
          rotateGesturesEnabled: true,
          scrollGesturesEnabled: true,
          zoomGesturesEnabled: true,
          attributionButtonMargins: const math.Point(-1000, -1000),
          logoViewMargins: const math.Point(-1000, -1000),
        ),

        // 2. Thanh điều khiển lớp bản đồ & thông tin lộ trình ở trên cùng
        Positioned(
          top: 10,
          left: 12,
          right: 12,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Nút chuyển lớp bản đồ (Chuẩn / Vệ tinh / Giao thông)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: isDark
                          ? AppColors.darkSurface.withValues(alpha: 0.95)
                          : Colors.white.withValues(alpha: 0.95),
                      borderRadius: BorderRadius.circular(20),
                      boxShadow: AppShadows.level2,
                      border: Border.all(
                        color: isDark
                            ? AppColors.darkOutlineVariant
                            : AppColors.outlineVariant,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _layerButton(
                          title: 'Chuẩn',
                          isSelected: _currentStyle == GoongMapStyle.standard,
                          onTap: () => setState(
                            () => _currentStyle = GoongMapStyle.standard,
                          ),
                        ),
                        _layerButton(
                          title: 'Vệ tinh',
                          isSelected: _currentStyle == GoongMapStyle.satellite,
                          onTap: () => setState(
                            () => _currentStyle = GoongMapStyle.satellite,
                          ),
                        ),
                        _layerButton(
                          title: 'Giao thông',
                          isSelected: _currentStyle == GoongMapStyle.navigation,
                          onTap: () => setState(
                            () => _currentStyle = GoongMapStyle.navigation,
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Nút tiện ích: Xem toàn cảnh & Bay về vị trí GPS
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _actionCircleButton(
                        icon: Icons.fullscreen_rounded,
                        tooltip: 'Toàn cảnh lộ trình',
                        onTap: _fitAllStops,
                        isDark: isDark,
                      ),
                      const SizedBox(width: 8),
                      _actionCircleButton(
                        icon: Icons.my_location_rounded,
                        tooltip: 'Vị trí của tôi',
                        onTap: _flyToMyLocation,
                        isDark: isDark,
                        iconColor: const Color(0xFF0284C7),
                      ),
                    ],
                  ),
                ],
              ),

              const SizedBox(height: 8),

              // Chip hiển thị Lộ trình tối ưu Goong Trip v2
              if (_currentTrip != null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: isDark
                        ? AppColors.darkSurface.withValues(alpha: 0.92)
                        : Colors.white.withValues(alpha: 0.92),
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: AppShadows.level2,
                    border: Border.all(
                      color: const Color(0xFF0284C7).withValues(alpha: 0.35),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.alt_route_rounded,
                        size: 15,
                        color: Color(0xFF0284C7),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _orderedDealers.isNotEmpty
                            ? 'Lộ trình tối ưu: ${(_currentTrip!.distanceMeters / 1000).toStringAsFixed(1)} km • ${(_currentTrip!.durationSeconds / 60).round()}p'
                            : 'Lộ trình tối ưu: ${(_currentTrip!.distanceMeters / 1000).toStringAsFixed(1)} km • ${(_currentTrip!.durationSeconds / 60).round()}p',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: isDark
                              ? AppColors.darkOnSurface
                              : AppColors.onSurface,
                        ),
                      ),
                      const SizedBox(width: 6),
                      InkWell(
                        onTap: _fetchAndDrawTrip,
                        child: _isLoadingTrip
                            ? const SizedBox(
                                width: 12,
                                height: 12,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(
                                Icons.refresh_rounded,
                                size: 14,
                                color: Color(0xFF0284C7),
                              ),
                      ),
                    ],
                  ),
                ),

              const SizedBox(height: 6),

              // Chip chú thích màu sắc ghim (Status Legend)
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: isDark
                      ? AppColors.darkSurface.withValues(alpha: 0.90)
                      : Colors.white.withValues(alpha: 0.90),
                  borderRadius: BorderRadius.circular(14),
                  boxShadow: AppShadows.level1,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _legendItem(
                      color: const Color(0xFFF59E0B),
                      label: 'Chưa ghé ($pendingCount)',
                    ),
                    const SizedBox(width: 8),
                    _legendItem(
                      color: const Color(0xFF0284C7),
                      label: 'Đang ghé ($inProgressCount)',
                    ),
                    const SizedBox(width: 8),
                    _legendItem(
                      color: const Color(0xFF10B981),
                      label: 'Đã xong ($completedCount)',
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // 3. Card tóm tắt điểm bán được chọn ở dưới cùng
        if (_selectedDealer != null)
          Positioned(
            left: 12,
            right: 12,
            bottom: _summaryCardBottomMargin,
            child: _SizeReporter(
              onHeightChanged: (h) => widget.onSummaryCardHeightChanged?.call(h + _summaryCardBottomMargin),
              child: _buildDealerSummaryCard(
              context,
              _selectedDealer!,
              selectedDistance,
              _displayDealers,
              isDark,
            ),
            ),
          )
        else
          Positioned(
            left: 16,
            right: 16,
            bottom: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkSurface : Colors.white,
                borderRadius: BorderRadius.circular(14),
                boxShadow: AppShadows.level2,
              ),
              child: Row(
                children: [
                  const Icon(
                    Icons.touch_app_rounded,
                    color: AppColors.primary,
                    size: 18,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Chạm vào một ghim để xem tóm tắt điểm bán & mở chỉ đường',
                      style: AppTypography.bodySmall(
                        color: isDark
                            ? AppColors.darkOnSurfaceVariant
                            : AppColors.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildDealerSummaryCard(
    BuildContext context,
    DealerEntity dealer,
    double? selectedDistance,
    List<DealerEntity> dealersWithCoords,
    bool isDark,
  ) {
    final currentIndex = dealersWithCoords.indexWhere((d) => d.id == dealer.id);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: const [
          BoxShadow(
            color: Color(0x1F000000),
            blurRadius: 16,
            offset: Offset(0, 4),
          ),
        ],
        border: Border.all(
          color: isDark
              ? AppColors.darkOutlineVariant
              : AppColors.outlineVariant,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header: Số thứ tự + Mã KH + Trạng thái + Nút đóng
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      '#${currentIndex >= 0 ? (currentIndex + 1).toString().padLeft(2, '0') : dealer.order} • ${dealer.code ?? "KH"}',
                      style: AppTypography.labelSmall(
                        color: isDark
                            ? AppColors.primaryFixedDim
                            : AppColors.primary,
                      ).copyWith(fontWeight: FontWeight.w700),
                    ),
                  ),
                  const SizedBox(width: 8),
                  StatusBadge(
                    label: dealer.statusLabel,
                    type: dealer.status == DealerVisitStatus.completed
                        ? StatusBadgeType.success
                        : (dealer.status == DealerVisitStatus.inProgress
                              ? StatusBadgeType.warning
                              : StatusBadgeType.neutral),
                  ),
                  if (dealer.customer is CustomerEntity) ...[
                    () {
                      final cust = dealer.customer as CustomerEntity;
                      if (cust.approvalStatus == 'approved') return const SizedBox.shrink();
                      final isRejected = cust.isRejectedApproval;
                      final badgeBg = isRejected
                          ? (isDark ? const Color(0x33DC2626) : const Color(0xFFFEE2E2))
                          : (isDark ? const Color(0x33D97706) : const Color(0xFFFEF3C7));
                      final badgeBorder = isRejected ? const Color(0xFFEF4444) : const Color(0xFFF59E0B);
                      final badgeText = isRejected
                          ? (isDark ? const Color(0xFFFCA5A5) : const Color(0xFFB91C1C))
                          : (isDark ? const Color(0xFFFDE68A) : const Color(0xFFB45309));
                      return Padding(
                        padding: const EdgeInsets.only(left: 6),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: badgeBg,
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: badgeBorder, width: 1),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                isRejected ? Icons.cancel_outlined : Icons.hourglass_top_rounded,
                                size: 11,
                                color: badgeText,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                cust.displayApprovalLabel,
                                style: AppTypography.labelSmall(
                                  color: badgeText,
                                ).copyWith(fontWeight: FontWeight.w600, fontSize: 10),
                              ),
                            ],
                          ),
                        ),
                      );
                    }(),
                  ],
                ],
              ),
              InkWell(
                onTap: () {
                  setState(() => _selectedDealer = null);
                  widget.onSelectedDealerChanged?.call(null);
                  _drawOverlays();
                },
                borderRadius: BorderRadius.circular(20),
                child: Padding(
                  padding: const EdgeInsets.all(4.0),
                  child: Icon(
                    Icons.close_rounded,
                    size: 18,
                    color: isDark
                        ? AppColors.darkOnSurfaceVariant
                        : AppColors.onSurfaceVariant,
                  ),
                ),
              ),
            ],
          ),

          const SizedBox(height: 6),

          // Tên điểm bán
          Text(
            dealer.name,
            style: AppTypography.titleMedium(
              color: isDark ? AppColors.darkOnSurface : AppColors.onSurface,
            ).copyWith(fontWeight: FontWeight.w700),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),

          const SizedBox(height: 4),

          // Địa chỉ
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Icon(
                Icons.place_outlined,
                size: 14,
                color: AppColors.outline,
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  dealer.address,
                  style: AppTypography.bodySmall(
                    color: isDark
                        ? AppColors.darkOnSurfaceVariant
                        : AppColors.onSurfaceVariant,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),

          const SizedBox(height: 4),

          // Khoảng cách từ vị trí nhân viên
          Row(
            children: [
              const Icon(
                Icons.near_me_rounded,
                size: 13,
                color: Color(0xFF0284C7),
              ),
              const SizedBox(width: 4),
              Text(
                'Cách bạn ${_formatDistance(selectedDistance)}',
                style: AppTypography.labelSmall(
                  color: isDark
                      ? const Color(0xFF38BDF8)
                      : const Color(0xFF0284C7),
                ).copyWith(fontWeight: FontWeight.w600),
              ),
              if (dealer.phone != null && dealer.phone!.isNotEmpty) ...[
                const SizedBox(width: 12),
                InkWell(
                  onTap: () => launchUrl(Uri.parse('tel:${dealer.phone}')),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.phone_rounded,
                        size: 12,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 3),
                      Text(
                        dealer.phone!,
                        style: AppTypography.labelSmall(
                          color: AppColors.primary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),

          const SizedBox(height: 10),

          // Action buttons: Điều hướng vòng lặp (Next/Prev) + Chỉ đường + Check-in
          Row(
            children: [
              // Nút lùi điểm bán
              IconButton(
                onPressed: currentIndex > 0
                    ? () => _selectDealer(dealersWithCoords[currentIndex - 1])
                    : null,
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 15),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              ),
              Text(
                '${currentIndex >= 0 ? currentIndex + 1 : 1}/${dealersWithCoords.length}',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: isDark
                      ? AppColors.darkOnSurfaceVariant
                      : AppColors.onSurfaceVariant,
                ),
              ),
              // Nút tiến điểm bán
              IconButton(
                onPressed:
                    currentIndex >= 0 &&
                        currentIndex < dealersWithCoords.length - 1
                    ? () => _selectDealer(dealersWithCoords[currentIndex + 1])
                    : null,
                icon: const Icon(Icons.arrow_forward_ios_rounded, size: 15),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              ),

              const Spacer(),

              // Nút Mở Chỉ đường
              OutlinedButton.icon(
                onPressed: () => _openDirections(context, dealer),
                icon: const Icon(Icons.directions_rounded, size: 16),
                label: const Text('Chỉ đường'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: const Color(0xFF0284C7),
                  side: const BorderSide(color: Color(0xFF0284C7)),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),

              const SizedBox(width: 8),

              // Nút Vào viếng thăm / Check-in
              ElevatedButton.icon(
                onPressed: () => _handleCheckin(context, dealer),
                icon: const Icon(Icons.login_rounded, size: 16),
                label: Text(
                  dealer.status == DealerVisitStatus.inProgress
                      ? 'Tiếp tục'
                      : (dealer.status == DealerVisitStatus.completed
                          ? 'Ghé lại'
                          : 'Check-in'),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  textStyle: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _handleCheckin(BuildContext context, DealerEntity dealer) async {
    final checkInState = ref.read(checkInViewModelProvider);
    final routeState = ref.read(routeViewModelProvider);
    // Lượt ngày cũ đã có mã server không tính (#24894).
    bool dangMo(VisitEntity? v) => v != null && v.isOpen && !v.isPastDayServerVisit;
    VisitEntity? activeVisit =
        checkInState.visitId != 0 && dangMo(checkInState.visitEntity)
        ? checkInState.visitEntity
        : (dangMo(routeState.activeVisit)
              ? routeState.activeVisit
              : null);

    if (activeVisit == null) {
      try {
        final saved = await ref.read(visitRepositoryProvider).getActiveVisit();
        if (dangMo(saved)) {
          activeVisit = saved;
        }
      } catch (_) {}
    }

    final targetCustomerId = dealer.customer is CustomerEntity
        ? (dealer.customer as CustomerEntity).id
        : int.tryParse(dealer.id.replaceAll(RegExp(r'[^\d]'), ''));
    // Điểm bán tạo ngoại tuyến (id 0) nhận diện bằng client_uuid — so id 0 = 0 là gộp mọi điểm chưa đồng bộ.
    final targetCustomerUuid = customerClientUuidOf(dealer.customer);

    if (activeVisit != null &&
        targetCustomerId != null &&
        activeVisit.isAtCustomer(targetCustomerId, targetCustomerUuid)) {
      final dealerWithVisit = dealer.visit != null
          ? dealer
          : dealer.copyWith(
              visit: activeVisit,
              status: DealerVisitStatus.inProgress,
            );
      ref
          .read(checkInViewModelProvider.notifier)
          .initCheckinWithDealer(dealerWithVisit);
      if (context.mounted) {
        await context.push('/check-in', extra: dealerWithVisit);
        if (context.mounted) {
          ref.read(routeViewModelProvider.notifier).loadRouteDetail();
        }
      }
      return;
    }

    if (dealer.status == DealerVisitStatus.inProgress) {
      final dealerWithVisit = dealer.visit != null
          ? dealer
          : (activeVisit != null
                ? dealer.copyWith(visit: activeVisit)
                : dealer);
      ref
          .read(checkInViewModelProvider.notifier)
          .initCheckinWithDealer(dealerWithVisit);
      if (context.mounted) {
        await context.push('/check-in', extra: dealerWithVisit);
        if (context.mounted) {
          ref.read(routeViewModelProvider.notifier).loadRouteDetail();
        }
      }
      return;
    }

    if (activeVisit != null &&
        targetCustomerId != null &&
        !activeVisit.isAtCustomer(targetCustomerId, targetCustomerUuid)) {
      final activeDealerName = activeVisit.customerName.isNotEmpty
          ? activeVisit.customerName
          : (checkInState.checkinData?.dealer.name ?? 'Điểm bán khác');
      if (context.mounted) {
        final chosenDealer = await showActiveVisitBlockingDialog(
          context: context,
          ref: ref,
          activeVisit: activeVisit,
          activeDealerName: activeDealerName,
          targetDealerName: dealer.name,
        );
        if (chosenDealer != null && context.mounted) {
          ref
              .read(checkInViewModelProvider.notifier)
              .initCheckinWithDealer(chosenDealer);
          await context.push('/check-in', extra: chosenDealer);
          if (context.mounted) {
            ref.read(routeViewModelProvider.notifier).loadRouteDetail();
          }
        }
      }
      return;
    }

    final locState = ref.read(locationProvider);
    if (!locState.isReady) {
      if (!context.mounted) return;
      await ref.read(locationServiceProvider).checkAndGetLocation(context);
      return;
    }

    if (dealer.lat != null && dealer.lng != null) {
      double actualDistance;
      final livePoint = ref.read(currentPointProvider).value;
      if (livePoint != null) {
        actualDistance = haversineMeters(
          livePoint.lat,
          livePoint.lng,
          dealer.lat!,
          dealer.lng!,
        );
      } else {
        final cachedPos = LocationService.currentCachedPosition;
        if (cachedPos != null) {
          actualDistance = haversineMeters(
            cachedPos.latitude,
            cachedPos.longitude,
            dealer.lat!,
            dealer.lng!,
          );
        } else {
          final lastKnown = await Geolocator.getLastKnownPosition();
          actualDistance = lastKnown != null
              ? haversineMeters(
                  lastKnown.latitude,
                  lastKnown.longitude,
                  dealer.lat!,
                  dealer.lng!,
                )
              : 0;
        }
      }

      final mobileRules = ref.read(mobileRulesProvider);
      final allowedRadius =
          dealer.geofenceRadiusM ??
          (dealer.customer is CustomerEntity
              ? (dealer.customer as CustomerEntity).geofenceRadiusM
              : null) ??
          mobileRules.visit.defaultRadiusM;

      if (mobileRules.visit.requireGeofence && actualDistance > allowedRadius) {
        final locationService = ref.read(locationServiceProvider);
        // Máy chỉ cấp vị trí GẦN ĐÚNG ⇒ "cách xa" là do làm mờ toạ độ (GPS mới cũng không cứu): dẫn bật vị trí chính xác
        // ngay — kiểm TRƯỚC khi chờ GPS để khỏi bắt người dùng chờ tới 8 giây rồi mới thấy hộp thoại.
        if (!context.mounted) return;
        // Chỉ khi khoảng lệch còn trong tầm làm mờ (≤ 5 km): xa thật hàng chục km thì vẫn báo khoảng cách thật.
        if (actualDistance <= 5000 && await locationService.warnIfReducedAccuracy(context)) return;
        // Vị trí trên có thể đã cũ (vị trí ở điểm bán trước) ⇒ lấy vị trí MỚI tính lại; không lấy được thì cho vào màn
        // check-in (màn đó tự kiểm lại). Đang chờ GPS mà bấm lần nữa ⇒ bỏ qua, không mở màn check-in hai lần.
        if (!context.mounted || _dangLayViTriMoi) return;
        _dangLayViTriMoi = true;
        // Chờ GPS tới 8 giây ⇒ báo cho người dùng biết app đang làm gì (bấm thêm trong lúc này bị bỏ qua).
        ScaffoldMessenger.maybeOf(context)
          ?..hideCurrentSnackBar()
          ..showSnackBar(const SnackBar(content: Text('Đang lấy vị trí GPS…'), duration: Duration(seconds: 8)));
        final Position? fresh;
        try {
          fresh = await locationService.getFreshPosition();
        } finally {
          _dangLayViTriMoi = false;
        }
        if (context.mounted) ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
        if (!mounted || !context.mounted) return;
        // Trong lúc chờ đã đóng thẻ / chọn điểm bán khác ⇒ không mở màn check-in của điểm bán cũ.
        if (_selectedDealer?.id != dealer.id) return;
        actualDistance = fresh == null
            ? 0
            : haversineMeters(fresh.latitude, fresh.longitude, dealer.lat!, dealer.lng!);
        if (actualDistance > allowedRadius) {
          showCheckinDistanceWarningDialog(
            context,
            dealerName: dealer.name,
            distanceMeters: actualDistance,
            allowedRadiusMeters: allowedRadius,
            lat: dealer.lat,
            lng: dealer.lng,
            address: dealer.address,
          );
          return;
        }
      }
    }

    if (!mounted || !context.mounted) return;

    ref.read(checkInViewModelProvider.notifier).initCheckinWithDealer(dealer);
    if (context.mounted) {
      await context.push('/check-in', extra: dealer);
      if (context.mounted) {
        ref.read(routeViewModelProvider.notifier).loadRouteDetail();
      }
    }
  }

  Widget _layerButton({
    required String title,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: isSelected ? AppColors.primaryContainer : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Text(
          title,
          style: TextStyle(
            fontSize: 11,
            fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
            color: isSelected ? Colors.white : AppColors.onSurface,
          ),
        ),
      ),
    );
  }

  Widget _actionCircleButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    required bool isDark,
    Color? iconColor,
  }) {
    return Material(
      color: isDark
          ? AppColors.darkSurface.withValues(alpha: 0.95)
          : Colors.white.withValues(alpha: 0.95),
      shape: const CircleBorder(),
      elevation: 2,
      child: Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: onTap,
          customBorder: const CircleBorder(),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Icon(
              icon,
              size: 20,
              color:
                  iconColor ??
                  (isDark ? AppColors.darkOnSurface : AppColors.onSurface),
            ),
          ),
        ),
      ),
    );
  }

  Widget _legendItem({required Color color, required String label}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

/// Báo chiều cao con mỗi khi nó BỐ CỤC LẠI với cỡ khác (đổi nội dung, cỡ chữ, ảnh tải xong…) — không phụ thuộc lượt
/// dựng của widget cha. Báo sau khung hình để nơi nhận được phép `setState`.
class _SizeReporter extends SingleChildRenderObjectWidget {
  final ValueChanged<double> onHeightChanged;

  const _SizeReporter({required this.onHeightChanged, required Widget super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderSizeReporter(onHeightChanged);

  @override
  void updateRenderObject(BuildContext context, _RenderSizeReporter renderObject) {
    renderObject.onHeightChanged = onHeightChanged;
  }
}

class _RenderSizeReporter extends RenderProxyBox {
  _RenderSizeReporter(this.onHeightChanged);

  ValueChanged<double> onHeightChanged;
  double? _reported;

  @override
  void performLayout() {
    super.performLayout();
    final height = size.height;
    if (_reported != null && (height - _reported!).abs() < 1) return;
    _reported = height;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (attached) onHeightChanged(height);
    });
  }
}
