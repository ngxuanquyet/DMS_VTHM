import 'package:flutter/material.dart';
import '../localization/app_strings.dart';
import '../theme/app_colors.dart';
import '../theme/app_spacing.dart';
import '../theme/app_typography.dart';
import 'app_button.dart';

enum LocationDialogType {
  serviceDisabled, // GPS tắt trên thiết bị
  permissionDenied, // Chưa cấp quyền (có thể hiện popup xin quyền hệ thống)
  permissionDeniedForever, // Đã từ chối vĩnh viễn (cần mở Settings)
  reducedAccuracy, // Có quyền nhưng chỉ vị trí GẦN ĐÚNG (tắt «Vị trí chính xác») — toạ độ lệch 1–3 km
}

class LocationPermissionDialog extends StatelessWidget {
  final LocationDialogType type;
  final AppStrings strings;
  final VoidCallback onPrimaryAction;
  final VoidCallback? onDismiss;

  const LocationPermissionDialog({
    super.key,
    required this.type,
    required this.strings,
    required this.onPrimaryAction,
    this.onDismiss,
  });

  static bool isShowing = false;
  static LocationDialogType? currentDialogType;
  static BuildContext? _activeDialogContext;
  static Object? _activeToken;

  /// Route của hộp thoại đang hiện — [dismiss] gỡ ĐÚNG route này (#27337: `pop()` gỡ route trên cùng, có màn đè lên thì
  /// đóng nhầm màn đó).
  static Route<dynamic>? _activeRoute;

  /// `onDismiss` của lượt đang hiện — gọi tay khi [dismiss] gỡ route nằm dưới (removeRoute không chạy PopScope).
  static VoidCallback? _activeOnDismiss;

  static Future<void> show(
    BuildContext context, {
    required LocationDialogType type,
    required AppStrings strings,
    required VoidCallback onPrimaryAction,
    VoidCallback? onDismiss,
  }) {
    if (isShowing) {
      if (currentDialogType == type) {
        return Future.value();
      }
      // If switching dialog type, dismiss previous one first
      dismiss();
    }

    isShowing = true;
    currentDialogType = type;
    // Mốc riêng của lượt hiện này: hộp thoại cũ bị [dismiss] để thay bằng loại khác thì `.then` của nó chạy MUỘN —
    // không được xoá trạng thái của hộp thoại mới đang hiện (mất dismiss, chồng hộp thoại trùng).
    final token = Object();
    _activeToken = token;

    return showDialog(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.45),
      builder: (ctx) {
        // builder chạy lại cả lúc hộp thoại CŨ đang đóng (bị thay bằng loại khác) ⇒ chỉ ghi khi lượt này còn hiện hành.
        if (identical(_activeToken, token)) {
          _activeDialogContext = ctx;
          _activeRoute = ModalRoute.of(ctx);
          _activeOnDismiss = onDismiss;
        }
        return PopScope(
          onPopInvokedWithResult: (didPop, result) {
            if (didPop) {
              if (identical(_activeToken, token)) {
                isShowing = false;
                currentDialogType = null;
                _activeDialogContext = null;
                _activeRoute = null;
                _activeOnDismiss = null;
              }
              onDismiss?.call();
            }
          },
          child: LocationPermissionDialog(
            type: type,
            strings: strings,
            onPrimaryAction: onPrimaryAction,
            onDismiss: () {
              isShowing = false;
              currentDialogType = null;
              _activeDialogContext = null;
              onDismiss?.call();
            },
          ),
        );
      },
    ).then((_) {
      if (!identical(_activeToken, token)) return;
      isShowing = false;
      currentDialogType = null;
      _activeDialogContext = null;
      _activeRoute = null;
      _activeOnDismiss = null;
    });
  }

  static void dismiss() {
    if (isShowing) {
      final dialogContext = _activeDialogContext;
      final route = _activeRoute;
      final onDismiss = _activeOnDismiss;
      if (dialogContext != null && dialogContext.mounted) {
        try {
          final navigator = Navigator.of(dialogContext);
          if (route == null || route.isCurrent) {
            navigator.pop(); // PopScope gọi onDismiss
          } else if (route.isActive) {
            // Có màn đè lên hộp thoại ⇒ gỡ đúng route hộp thoại, màn trên giữ nguyên (#27337).
            navigator.removeRoute(route);
            onDismiss?.call();
          }
        } catch (_) {}
      }
      isShowing = false;
      currentDialogType = null;
      _activeDialogContext = null;
      _activeRoute = null;
      _activeOnDismiss = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final String title;
    final String description;
    final String buttonText;
    final IconData iconData;
    final Color iconColor;
    final Color iconBgColor;

    switch (type) {
      case LocationDialogType.serviceDisabled:
        title = strings.locationServiceDisabledTitle;
        description = strings.locationServiceDisabledDesc;
        buttonText = strings.enableGpsAction;
        iconData = Icons.location_off_rounded;
        iconColor = AppColors.secondary;
        iconBgColor = AppColors.secondaryContainer.withValues(alpha: 0.35);
        break;
      case LocationDialogType.permissionDeniedForever:
        title = strings.locationPermissionDeniedTitle;
        description = strings.locationPermissionDeniedForeverDesc;
        buttonText = strings.openSettingsAction;
        iconData = Icons.wrong_location_rounded;
        iconColor = AppColors.error;
        iconBgColor = AppColors.errorContainer.withValues(alpha: 0.35);
        break;
      case LocationDialogType.permissionDenied:
        title = strings.locationPermissionDeniedTitle;
        description = strings.locationPermissionDeniedDesc;
        buttonText = strings.grantPermissionAction;
        iconData = Icons.near_me_disabled_rounded;
        iconColor = AppColors.primary;
        iconBgColor = AppColors.primaryContainer.withValues(alpha: 0.25);
        break;
      case LocationDialogType.reducedAccuracy:
        title = strings.locationReducedAccuracyTitle;
        description = strings.locationReducedAccuracyDesc;
        buttonText = strings.openSettingsAction;
        iconData = Icons.gps_not_fixed_rounded;
        iconColor = AppColors.error;
        iconBgColor = AppColors.errorContainer.withValues(alpha: 0.35);
        break;
    }

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        constraints: const BoxConstraints(maxWidth: 380),
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: isDark
              ? AppColors.darkSurfaceContainer
              : AppColors.surfaceContainerLowest,
          borderRadius: AppRadius.roundedXl,
          boxShadow: AppShadows.level3,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Location Warning Icon Header
            Container(
              width: 58,
              height: 58,
              decoration: BoxDecoration(
                color: iconBgColor,
                shape: BoxShape.circle,
              ),
              child: Center(
                child: Icon(
                  iconData,
                  color: iconColor,
                  size: 32,
                ),
              ),
            ),
            const SizedBox(height: 16),

            // Title
            Text(
              title,
              textAlign: TextAlign.center,
              style: AppTypography.headlineSmall(
                color: isDark ? AppColors.darkOnSurface : AppColors.onSurface,
              ).copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 8),

            // Description
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8.0),
              child: Text(
                description,
                textAlign: TextAlign.center,
                style: AppTypography.bodyMedium(
                  color: isDark
                      ? AppColors.darkOnSurfaceVariant
                      : AppColors.onSurfaceVariant,
                ).copyWith(height: 1.4),
              ),
            ),
            const SizedBox(height: 24),

            // Primary CTA Button
            AppButton(
              text: buttonText,
              width: double.infinity,
              height: 48,
              onPressed: () {
                Navigator.of(context).pop();
                onPrimaryAction();
              },
            ),
            const SizedBox(height: 8),

            // Secondary "Đóng" button
            SizedBox(
              width: double.infinity,
              height: 40,
              child: TextButton(
                style: TextButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: AppRadius.roundedMd,
                  ),
                ),
                onPressed: () {
                  Navigator.of(context).pop();
                  onDismiss?.call();
                },
                child: Text(
                  strings.close,
                  style: AppTypography.labelLarge(
                    color: isDark
                        ? AppColors.primaryFixedDim
                        : AppColors.primary,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
