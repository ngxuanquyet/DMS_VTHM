import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../core/database/database_provider.dart';
import '../../../../core/localization/app_strings.dart';
import '../../../../core/localization/language_provider.dart';
import '../../../../core/network/connectivity_provider.dart';
import '../../../../core/screens/sync_report_screen.dart';
import '../../../../core/sync/sync_entity_group.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_card.dart';
import '../../../attendance/domain/entities/attendance_entity.dart';
import '../../../attendance/presentation/viewmodels/attendance_view_model.dart';
import '../../../route/presentation/states/route_state.dart';
import '../../../route/presentation/viewmodels/route_view_model.dart';
import '../../../travel/domain/entities/travel_day_entity.dart';
import '../../../travel/presentation/viewmodels/today_travel_provider.dart';
import '../../../travel/presentation/viewmodels/travel_view_model.dart';
import '../../../visit/domain/entities/visit_entity.dart';
import '../../domain/entities/dashboard_entity.dart';
import '../viewmodels/home_view_model.dart';
import 'festive_pattern_strip.dart';

/// Bảng «Hôm nay» ở Trang chủ: giờ vào / giờ ra gần nhất, ca, số điểm đã ghé, km di chuyển, dữ liệu chờ gửi — mỗi phần bấm
/// vào mở màn tương ứng. Mockup đã duyệt 28/12/2026: `docs/mockups/dms-home-dashboard-2026-12-28` (repo appnew), phương án A.
class AttendanceSummaryCard extends ConsumerStatefulWidget {
  /// Chấm công theo bộ đệm của Trang chủ — chỉ dùng khi màn Chấm công chưa tải xong lần đầu.
  final DashboardAttendanceEntity? attendance;

  /// Ngày Tết: dải hoa văn ở mép trên + viền vàng.
  final bool festive;

  const AttendanceSummaryCard({super.key, this.attendance, this.festive = false});

  @override
  ConsumerState<AttendanceSummaryCard> createState() => _AttendanceSummaryCardState();
}

class _AttendanceSummaryCardState extends ConsumerState<AttendanceSummaryCard> {
  /// Máy chủ tính km SAU khi trả lời lượt check-out ⇒ chờ một nhịp rồi mới hỏi lại số.
  static const _travelCalcDelay = Duration(seconds: 6);

  late final AppLifecycleListener _lifecycle;
  Timer? _travelTimer;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => ref.invalidate(monthTravelProvider));
  }

  @override
  void dispose() {
    _travelTimer?.cancel();
    _lifecycle.dispose();
    super.dispose();
  }

  void _refreshTravelSoon() {
    _travelTimer?.cancel();
    _travelTimer = Timer(_travelCalcDelay, () {
      if (mounted) ref.invalidate(monthTravelProvider);
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(stringsProvider);
    final c = _Colors(Theme.of(context).brightness == Brightness.dark);
    final now = DateTime.now();
    final todayStr = DateFormat('yyyy-MM-dd').format(now);

    // Trang chủ tải lại (kéo xuống, đồng bộ) ⇒ hỏi lại km.
    ref.listen(homeViewModelProvider.select((s) => s.dashboard), (prev, next) {
      if (prev != null && !identical(prev, next)) ref.invalidate(monthTravelProvider);
    });

    final att = ref.watch(attendanceViewModelProvider);
    final today = att.todaySummary;
    final cached = att.config == null && today == null ? widget.attendance : null;
    final inTime = today?.firstInTimeFormatted ?? (cached?.isCheckedIn ?? false ? cached!.checkInTime : null);
    final outTime = today?.lastOutTimeFormatted;
    final shift = att.config?.currentToday?.shift ?? att.shifts.where((s) => s.workDate == todayStr).firstOrNull;

    final (visited, open) = ref.watch(routeViewModelProvider.select((s) => _countVisits(s.todayVisits, s.activeVisit, todayStr)));
    ref.listen(
      routeViewModelProvider.select((s) => _countVisits(s.todayVisits, s.activeVisit, todayStr)),
      (prev, next) => _refreshTravelSoon(),
    );

    // Tuyến chưa nạp xong thì 0 lượt chưa phải là «chưa ghé».
    final routeStatus = ref.watch(routeViewModelProvider.select((s) => s.status));
    final visitsUnknown = visited == 0 && open == 0 && routeStatus != RouteStatus.loaded;

    final (km, kmNote) = _travel(ref.watch(monthTravelProvider), todayStr, strings);

    final entries = ref.watch(allPendingQueueEntriesProvider).valueOrNull ?? const [];
    // Đếm như huy hiệu đồng bộ trên thanh tiêu đề (một phiếu + ảnh của nó = một mục) — hai chỗ không được ra hai số.
    final pending = entries.isNotEmpty
        ? SyncEntityGroupHelper.groupEntries(entries).length
        : (ref.watch(pendingSyncCountProvider).valueOrNull ?? 0);
    final dead = ref.watch(deadSyncCountProvider).valueOrNull ?? 0;
    final isOnline = ref.watch(connectivityProvider.select((s) => s.isOnline));
    // Hàng đợi vừa vơi (check-out, khai báo vị trí gửi bù) ⇒ km có thể vừa đổi.
    ref.listen(pendingSyncCountProvider.select((v) => v.valueOrNull ?? 0), (prev, next) {
      if (next < (prev ?? 0)) _refreshTravelSoon();
    });

    void openSync() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SyncReportScreen()));

    final punched = inTime != null || outTime != null;
    final badge = outTime != null
        ? strings.punchedOut
        : punched
        ? strings.workingStatus
        : strings.notPunchedYet;

    final (syncIcon, syncColor, syncNote) = dead > 0
        ? (Icons.error_outline_rounded, c.error, pending > 0 ? strings.alsoWaiting(pending) : strings.needsReview)
        : pending > 0
        ? (isOnline
              ? (Icons.cloud_upload_rounded, c.warning, strings.sendingNow)
              : (Icons.cloud_off_rounded, c.warning, strings.waitingNetwork))
        : (Icons.cloud_done_rounded, c.primary, strings.allSent);

    // Ba cột hẹp: chữ hệ thống phóng quá 1.15 thì từng nhãn co một cỡ khác nhau, khó đọc hơn chữ vừa.
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.15,
      child: AppCard(
        padding: EdgeInsets.zero,
        borderColor: widget.festive ? FestivePatternStrip.borderColor : null,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.festive) const FestivePatternStrip(),
            InkWell(
              key: const ValueKey('today_attendance'),
              onTap: () => context.push('/attendance'),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: strings.todayTitle,
                                  style: AppTypography.titleMedium(color: c.text).copyWith(fontWeight: FontWeight.w600),
                                ),
                                TextSpan(
                                  text: '  ${strings.todayDate(now)}',
                                  style: AppTypography.bodyMedium(color: c.sub),
                                ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: punched ? c.primary.withValues(alpha: 0.14) : c.line,
                            borderRadius: BorderRadius.circular(99),
                          ),
                          child: Text(
                            badge,
                            style: AppTypography.labelSmall(color: punched ? c.primary : c.sub)
                                .copyWith(fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: _PunchTime(Icons.login_rounded, c.primary, strings.checkInTime, inTime, c)),
                          VerticalDivider(width: 32, thickness: 1, color: c.line),
                          Expanded(child: _PunchTime(Icons.logout_rounded, c.secondary, strings.latestCheckOutTime, outTime, c)),
                        ],
                      ),
                    ),
                    if (shift != null) ...[
                      const SizedBox(height: 10),
                      Text(_shiftText(shift, strings), style: AppTypography.bodyMedium(color: c.sub).copyWith(fontSize: 13)),
                    ],
                  ],
                ),
              ),
            ),
            Divider(height: 1, thickness: 1, color: c.line),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _Metric(
                    key: const ValueKey('today_visits'),
                    icon: Icons.storefront_rounded,
                    label: strings.todayVisits,
                    value: visitsUnknown ? '--' : '$visited',
                    unit: strings.stopsUnit,
                    note: visitsUnknown
                        ? (routeStatus == RouteStatus.error ? strings.notLoaded : '…')
                        : open > 0
                        ? strings.visitingNow(open)
                        : (visited > 0 ? strings.visitsDone : strings.noVisitYet),
                    colors: c,
                    onTap: () => context.go('/routes'),
                  ),
                  VerticalDivider(width: 1, thickness: 1, color: c.line),
                  _Metric(
                    key: const ValueKey('today_travel'),
                    icon: Icons.two_wheeler_rounded,
                    label: strings.todayTravel,
                    value: km,
                    unit: 'km',
                    note: kmNote,
                    colors: c,
                    onTap: () {
                      // Màn Quãng đường giữ số của lần tải trước ⇒ tải lại để khớp số vừa bấm (màn chưa mở lần nào thì tự tải).
                      if (ref.exists(travelViewModelProvider)) {
                        unawaited(ref.read(travelViewModelProvider.notifier).loadMyTravel(refresh: true));
                      }
                      context.push('/travel');
                    },
                  ),
                  VerticalDivider(width: 1, thickness: 1, color: c.line),
                  _Metric(
                    key: const ValueKey('today_sync'),
                    icon: syncIcon,
                    label: strings.pendingUpload,
                    value: '${dead > 0 ? dead : pending}',
                    unit: dead > 0 ? strings.errorsUnit : strings.itemsUnit,
                    note: syncNote,
                    accent: syncColor,
                    colors: c,
                    onTap: openSync,
                  ),
                ],
              ),
            ),
            if (dead > 0)
              Material(
                color: c.errorBackground,
                child: InkWell(
                  key: const ValueKey('today_sync_error'),
                  onTap: openSync,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                    child: Row(
                      children: [
                        Expanded(child: Text(strings.failedItemsBanner(dead), style: c.banner)),
                        const SizedBox(width: 8),
                        Text(strings.viewAction, style: c.banner),
                        Icon(Icons.chevron_right_rounded, size: 18, color: c.onErrorBackground),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// Số ĐIỂM BÁN đã ghé xong hôm nay (ghé hai lần tính một) và số lượt đang mở.
  static (int, int) _countVisits(List<VisitEntity> visits, VisitEntity? active, String todayStr) {
    final done = <String>{};
    final open = <String>{};
    for (final v in [...visits, if (active != null && !visits.any((x) => x.id == active.id)) active]) {
      if (v.isCancelled) continue;
      final date = v.visitDate ?? (v.checkinAt == null ? '' : DateFormat('yyyy-MM-dd').format(v.checkinAt!.toLocal()));
      if (date.isNotEmpty && date != todayStr) continue;
      final uuid = v.customerClientUuid ?? '';
      final outlet = v.customerId > 0 ? 'id:${v.customerId}' : (uuid.isNotEmpty ? 'uuid:$uuid' : 'name:${v.customerName}');
      (v.isOpen ? open : done).add(outlet);
    }
    return (done.length, open.length);
  }

  /// Số km hôm nay + dòng ghi chú. Chặng chưa tính xong thì nói rõ, KHÔNG để số thiếu trông như số đủ.
  static (String, String) _travel(AsyncValue<List<TravelDayEntity>> async, String todayStr, AppStrings s) {
    final days = async.valueOrNull;
    if (days == null) return ('--', async.hasError ? s.notLoaded : '…');
    final day = days.where((d) => d.workDate == todayStr).firstOrNull;
    if (day == null || day.legCount == 0) return ('--', s.travelNone);
    final km = (day.roadKm ?? 0).toStringAsFixed(1);
    if (day.hasPendingErrors) return (s.isVietnamese ? km.replaceAll('.', ',') : km, s.travelPartial);
    // Chặng thiếu mốc tính 0 km ⇒ tổng thấp hơn thực tế: luôn hiện kèm số km (như màn Quãng đường).
    if (day.hasMissingAnchors) return (s.isVietnamese ? km.replaceAll('.', ',') : km, s.travelMissing(day.legMissingCount));
    final at = DateTime.tryParse(day.calculatedAt ?? '');
    return (
      s.isVietnamese ? km.replaceAll('.', ',') : km,
      at == null ? '' : s.travelAsOf(DateFormat('HH:mm').format(at.toLocal())),
    );
  }

  static String _shiftText(AttendanceShiftScheduleEntity shift, AppStrings s) {
    if (shift.isShift) return '${shift.shift!.name} ${shift.shift!.timeRange}';
    if (shift.isDayOff) return s.shiftDayOff;
    if (shift.isMultiple) return shift.displayText;
    return s.shiftNone;
  }
}

class _Colors {
  final bool isDark;
  const _Colors(this.isDark);

  Color get text => isDark ? AppColors.darkOnSurface : AppColors.onSurface;
  Color get sub => isDark ? AppColors.darkOnSurfaceVariant : AppColors.onSurfaceVariant;
  Color get line => isDark ? AppColors.darkOutlineVariant : AppColors.surfaceVariant;
  Color get primary => isDark ? AppColors.primaryFixedDim : AppColors.primary;
  Color get secondary => isDark ? AppColors.secondaryFixedDim : AppColors.secondary;
  Color get warning => isDark ? const Color(0xFFFBBF24) : const Color(0xFFB45309);
  Color get error => isDark ? const Color(0xFFFFB4AB) : AppColors.error;
  Color get errorBackground => isDark ? const Color(0xFF4A1512) : AppColors.errorContainer;
  Color get onErrorBackground => isDark ? const Color(0xFFFFB4AB) : AppColors.onErrorContainer;
  TextStyle get banner => AppTypography.bodyMedium(color: onErrorBackground).copyWith(fontSize: 13, fontWeight: FontWeight.w600);
}

class _Label extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String text;
  final Color color;

  const _Label(this.icon, this.iconColor, this.text, this.color);

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    alignment: Alignment.centerLeft,
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 16, color: iconColor),
        const SizedBox(width: 5),
        Text(text, maxLines: 1, softWrap: false, style: AppTypography.bodyMedium(color: color).copyWith(fontSize: 13)),
      ],
    ),
  );
}

class _PunchTime extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String? time;
  final _Colors colors;

  const _PunchTime(this.icon, this.iconColor, this.label, this.time, this.colors);

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      _Label(icon, iconColor, label, colors.sub),
      const SizedBox(height: 2),
      FittedBox(
        fit: BoxFit.scaleDown,
        alignment: Alignment.centerLeft,
        child: Text(
          time ?? '--:--',
          maxLines: 1,
          softWrap: false,
          style: AppTypography.headlineMedium(color: time == null ? colors.sub.withValues(alpha: 0.6) : colors.text)
              .copyWith(fontSize: 30, fontWeight: FontWeight.w700),
        ),
      ),
    ],
  );
}

class _Metric extends StatelessWidget {
  final IconData icon;
  final String label;
  final String value;
  final String unit;
  final String note;

  /// Màu của biểu tượng và con số khi ô mang trạng thái (chờ gửi / lỗi); `null` = màu thường.
  final Color? accent;
  final _Colors colors;
  final VoidCallback onTap;

  const _Metric({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.unit,
    required this.note,
    this.accent,
    required this.colors,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Expanded(
    child: InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 12, 8, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _Label(icon, accent ?? colors.primary, label, colors.sub),
            const SizedBox(height: 2),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text.rich(
                TextSpan(
                  children: [
                    TextSpan(
                      text: value,
                      style: AppTypography.titleLarge(color: accent ?? colors.text).copyWith(fontWeight: FontWeight.w700),
                    ),
                    TextSpan(
                      text: ' $unit',
                      style: AppTypography.bodyMedium(color: colors.sub).copyWith(fontSize: 13),
                    ),
                  ],
                ),
                maxLines: 1,
                softWrap: false,
              ),
            ),
            Text(note, style: AppTypography.bodySmall(color: colors.sub)),
          ],
        ),
      ),
    ),
  );
}
