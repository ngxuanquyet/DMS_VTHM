import 'package:flutter/material.dart';

import '../theme/app_colors.dart';
import '../theme/app_typography.dart';

/// Lựa chọn ở [showSaveDraftDialog].
enum SaveDraftChoice { save, discard }

/// Rời màn nhập liệu khi đang có dữ liệu điền dở ⇒ hỏi có lưu nháp không. Chạm ra ngoài / nút back ⇒ null (ở lại màn).
Future<SaveDraftChoice?> showSaveDraftDialog(BuildContext context) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return showDialog<SaveDraftChoice>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: isDark ? AppColors.darkSurfaceContainer : AppColors.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: Text(
        'Lưu nháp?',
        style: AppTypography.titleLarge(
          color: isDark ? AppColors.darkOnSurface : AppColors.onSurface,
        ).copyWith(fontWeight: FontWeight.w700),
      ),
      content: Text(
        'Bạn đang có dữ liệu điền dở. Lưu nháp để lần sau mở lại điền tiếp?',
        style: AppTypography.bodyMedium(
          color: isDark ? AppColors.darkOnSurfaceVariant : AppColors.onSurfaceVariant,
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(SaveDraftChoice.discard),
          child: Text('Không lưu', style: AppTypography.labelLarge(color: AppColors.error)),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            elevation: 0,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          onPressed: () => Navigator.of(ctx).pop(SaveDraftChoice.save),
          child: const Text('Lưu nháp'),
        ),
      ],
    ),
  );
}
