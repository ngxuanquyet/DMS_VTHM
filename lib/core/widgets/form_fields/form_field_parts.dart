import 'package:flutter/material.dart';

import '../../theme/app_colors.dart';
import '../../theme/app_spacing.dart';
import '../../theme/app_typography.dart';

/// Các mảnh VẼ ô nhập DÙNG CHUNG biểu mẫu khảo sát/thu thập (`MarketFormRenderer` — cách vẽ CHUẨN) và form Thêm/Sửa
/// điểm bán (`DynamicFormBuilder`) — #24756. Chỉ lo hình dạng (nhãn, ô nhập, nhóm lựa chọn, lỗi, khung ảnh, khoảng
/// cách); giá trị, kiểm hợp lệ và trạng thái do màn chứa giữ.

/// Khoảng cách dọc giữa hai ô của form.
const double kFormFieldSpacing = AppSpacing.stackMd;

/// Khoảng cách nhãn → ô nhập (ô chữ, số, chọn xổ xuống, ngày, ảnh).
const double kFormLabelGap = 8;

/// Khoảng cách nhãn → nhóm lựa chọn (nút tròn / ô tick / thẻ chọn).
const double kFormLabelGapChoice = 6;

/// Một lựa chọn của nhóm chọn: [value] là giá trị THẬT màn chứa nhận lại khi chọn.
class FormChoiceOption {
  final Object? value;
  final String label;

  const FormChoiceOption(this.value, this.label);
}

/// Nhãn ô: chữ đậm 14, dấu `*` đỏ khi bắt buộc, dòng mô tả nhỏ bên dưới; [trailing] (huy hiệu số ảnh…) nằm NGAY SAU tên
/// ô, không đẩy ra mép phải (chủ hệ thống yêu cầu 09/11/2026).
class FormFieldLabel extends StatelessWidget {
  final String label;
  final bool isRequired;
  final String? description;
  final Widget? trailing;

  /// Vẽ bằng `Text.rich` thay `RichText` — hình y hệt; nhãn là một `Text` (tìm được bằng `find.text`, như vỏ cũ của form
  /// điểm bán). Biểu mẫu khảo sát giữ `RichText` (nút `Chụp ảnh <nhãn>` không trùng nhãn khi tìm theo chữ).
  final bool asTextWidget;

  const FormFieldLabel({
    super.key,
    required this.label,
    this.isRequired = false,
    this.description,
    this.trailing,
    this.asTextWidget = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final desc = description?.trim() ?? '';
    final span = TextSpan(
      text: label,
      style: AppTypography.titleMedium(
        color: isDark ? AppColors.darkOnSurface : AppColors.onSurface,
      ).copyWith(fontWeight: FontWeight.w600, fontSize: 14),
      children: [
        if (isRequired)
          const TextSpan(
            text: ' *',
            style: TextStyle(color: AppColors.error, fontWeight: FontWeight.bold),
          ),
      ],
    );
    // `inherit: false`: không thừa kế DefaultTextStyle nơi đặt (ListTile / Scaffold…) — vẽ y hệt RichText.
    // RichText mặc định KHÔNG co theo cỡ chữ hệ thống (Text.rich thì có) ⇒ truyền cùng textScaler để hai đường co giãn
    // như nhau khi người dùng tăng cỡ chữ máy (#24760).
    final Widget chu = asTextWidget
        ? Text.rich(span, style: const TextStyle(inherit: false))
        : RichText(text: span, textScaler: MediaQuery.textScalerOf(context));
    // Không mô tả ⇒ chỉ dòng nhãn (không bọc Column — ô nhập là anh em gần nhất của nhãn trong khối ô).
    final nhan = desc.isEmpty
        ? chu
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              chu,
              const SizedBox(height: 3),
              Text(
                desc,
                style: AppTypography.bodySmall(
                  color: isDark ? AppColors.darkOnSurfaceVariant : AppColors.outline,
                ).copyWith(fontSize: 12),
              ),
            ],
          );
    if (trailing == null) return nhan;
    // Tên ô co theo chữ (Flexible, không Expanded) ⇒ huy hiệu đứng liền sau; tên dài thì tự xuống dòng, huy hiệu vẫn kề bên.
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Flexible(child: nhan),
        const SizedBox(width: 6),
        trailing!,
      ],
    );
  }
}

/// Dòng lỗi dưới ô không có viền nhập (nhóm lựa chọn, khung ảnh…). Ô có viền nhập hiện lỗi qua
/// [formFieldDecoration] `errorText`.
class FormFieldErrorText extends StatelessWidget {
  final String error;

  const FormFieldErrorText(this.error, {super.key});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 4, left: 4),
        child: Text(error, style: const TextStyle(color: AppColors.error, fontSize: 12)),
      );
}

/// Kiểu chữ giá trị trong ô nhập.
TextStyle formFieldTextStyle(bool isDark) =>
    AppTypography.bodyMedium(color: isDark ? AppColors.darkOnSurface : AppColors.onSurface);

/// Viền + nền + chữ gợi ý + lỗi của mọi ô nhập. [readOnly] ⇒ nền xám (ô khoá).
InputDecoration formFieldDecoration({
  required bool isDark,
  required String? hintText,
  String? errorText,
  Widget? suffixIcon,
  Widget? prefixIcon,
  String? prefixText,
  String? suffixText,
  bool readOnly = false,
}) {
  OutlineInputBorder vien(Color color, [double width = 1.0]) => OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: color, width: width),
      );
  final thuong = vien(isDark ? AppColors.darkOutlineVariant : const Color(0xFFE2E8F0));
  return InputDecoration(
    hintText: hintText,
    hintStyle: AppTypography.bodyMedium(
      color: isDark ? AppColors.darkOutline : const Color(0xFF94A3B8),
    ),
    errorText: errorText,
    errorMaxLines: 3,
    suffixIcon: suffixIcon,
    prefixIcon: prefixIcon,
    prefixText: prefixText,
    suffixText: suffixText,
    filled: true,
    fillColor: readOnly
        ? (isDark ? AppColors.darkSurfaceContainer : AppColors.surfaceContainerHigh)
        : (isDark ? AppColors.darkSurfaceContainer : const Color(0xFFF8FAFC)),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    // Đặt đủ mọi trạng thái — khung giữ bo góc / độ dày khi báo lỗi hoặc khoá.
    border: thuong,
    enabledBorder: thuong,
    disabledBorder: thuong,
    focusedBorder: vien(AppColors.primary, 1.5),
    errorBorder: vien(AppColors.error),
    focusedErrorBorder: vien(AppColors.error, 1.5),
  );
}

/// Ô bấm để chọn (ngày, bảng chọn…): trông như ô nhập, hiện [text] (giá trị hoặc chữ "chưa chọn" mờ).
class FormTapField extends StatelessWidget {
  final String text;
  final bool hasValue;
  final String? errorText;
  final VoidCallback? onTap;
  final Widget? suffixIcon;
  final bool readOnly;

  const FormTapField({
    super.key,
    required this.text,
    required this.hasValue,
    this.errorText,
    this.onTap,
    this.suffixIcon,
    this.readOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: InputDecorator(
        // Không chữ gợi ý: ô luôn có [text] (giá trị hoặc lời mời chọn) nên gợi ý của InputDecorator không bao giờ hiện —
        // truyền vào chỉ để lại một bản chữ ẩn trùng trong cây (#24760).
        decoration: formFieldDecoration(
          hintText: null,
          isDark: isDark,
          errorText: errorText,
          suffixIcon: suffixIcon,
          readOnly: readOnly,
        ),
        child: Text(
          text,
          style: AppTypography.bodyMedium(
            color: hasValue
                ? (isDark ? AppColors.darkOnSurface : AppColors.onSurface)
                : (isDark ? AppColors.darkOutline : AppColors.outlineVariant),
          ),
        ),
      ),
    );
  }
}

/// Ô chọn một kiểu xổ xuống — [items] do màn chứa dựng (giữ kiểu giá trị riêng).
class FormDropdown<T> extends StatelessWidget {
  final T? initialValue;
  final List<DropdownMenuItem<T>> items;
  final ValueChanged<T?>? onChanged;
  final String hintText;
  final String? errorText;
  final FocusNode? focusNode;
  final bool isExpanded;
  final bool readOnly;

  const FormDropdown({
    super.key,
    required this.initialValue,
    required this.items,
    required this.onChanged,
    required this.hintText,
    this.errorText,
    this.focusNode,
    this.isExpanded = false,
    this.readOnly = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    // Ô KHOÁ (không `onChanged`): DropdownButton bọc mục đang chọn trong màu `disabledColor` (mờ 38%) — khó đọc. Vẽ lại
    // mục hiển thị với ĐÚNG kiểu chữ của ô (chủ hệ thống 09/11/2026: ô chỉ đọc chữ đậm cho dễ nhìn). `disabledHint`
    // không dùng được: khi có giá trị, nút hiện mục đang chọn chứ không hiện hint.
    final style = formFieldTextStyle(isDark);
    return DropdownButtonFormField<T>(
      focusNode: focusNode,
      initialValue: initialValue,
      items: items,
      isExpanded: isExpanded,
      selectedItemBuilder: onChanged != null
          ? null
          : (_) => items.map((i) => DefaultTextStyle(style: style, child: i.child)).toList(),
      style: style,
      dropdownColor: isDark ? AppColors.darkSurfaceContainer : AppColors.surfaceContainerLowest,
      decoration: formFieldDecoration(hintText: hintText, isDark: isDark, errorText: errorText, readOnly: readOnly),
      onChanged: onChanged,
    );
  }
}

/// Khung viền bo của nhóm lựa chọn dạng danh sách (đỏ khi lỗi), ngăn cách từng hàng bằng đường kẻ mảnh.
class _ChoiceListFrame extends StatelessWidget {
  final bool hasError;
  final List<Widget> children;

  const _ChoiceListFrame({required this.hasError, required this.children});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final dividerColor = isDark ? AppColors.darkOutlineVariant.withValues(alpha: 0.4) : const Color(0xFFF1F5F9);
    return Material(
      color: isDark ? AppColors.darkSurfaceContainer : AppColors.surfaceContainerLowest,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: hasError
              ? AppColors.error
              : (isDark ? AppColors.darkOutlineVariant : const Color(0xFFE2E8F0)),
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          for (var i = 0; i < children.length; i++) ...[
            if (i > 0) Divider(height: 1, thickness: 1, color: dividerColor),
            children[i],
          ],
        ],
      ),
    );
  }
}

/// Chọn một — danh sách nút tròn trong khung. [selectedKey] so theo `value.toString()`.
class FormRadioGroup extends StatelessWidget {
  final List<FormChoiceOption> options;
  final String? selectedKey;
  final ValueChanged<Object?>? onChanged;
  final bool hasError;

  const FormRadioGroup({
    super.key,
    required this.options,
    required this.selectedKey,
    required this.onChanged,
    this.hasError = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return _ChoiceListFrame(
      hasError: hasError,
      children: options.map((opt) {
        // ignore: deprecated_member_use
        return RadioListTile<String>(
          controlAffinity: ListTileControlAffinity.trailing,
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          title: Text(opt.label, style: formFieldTextStyle(isDark).copyWith(fontWeight: FontWeight.w500)),
          value: opt.value.toString(),
          // ignore: deprecated_member_use
          groupValue: selectedKey,
          activeColor: AppColors.primary,
          // ignore: deprecated_member_use
          onChanged: onChanged == null ? null : (_) => onChanged!(opt.value),
        );
      }).toList(),
    );
  }
}

/// Chọn nhiều — danh sách ô tick trong khung.
class FormCheckboxGroup extends StatelessWidget {
  final List<FormChoiceOption> options;
  final bool Function(Object? value) isChecked;
  final void Function(Object? value, bool checked)? onChanged;
  final bool hasError;

  const FormCheckboxGroup({
    super.key,
    required this.options,
    required this.isChecked,
    required this.onChanged,
    this.hasError = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return _ChoiceListFrame(
      hasError: hasError,
      children: options.map((opt) {
        return CheckboxListTile(
          controlAffinity: ListTileControlAffinity.trailing,
          dense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          checkboxShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
          title: Text(opt.label, style: formFieldTextStyle(isDark).copyWith(fontWeight: FontWeight.w500)),
          value: isChecked(opt.value),
          activeColor: AppColors.primary,
          onChanged: onChanged == null ? null : (checked) => onChanged!(opt.value, checked == true),
        );
      }).toList(),
    );
  }
}

/// Chọn nhiều — các thẻ chọn xếp hàng.
class FormChipGroup extends StatelessWidget {
  final List<FormChoiceOption> options;
  final bool Function(Object? value) isSelected;
  final void Function(Object? value, bool selected)? onSelected;

  const FormChipGroup({super.key, required this.options, required this.isSelected, required this.onSelected});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: options.map((opt) {
        final chon = isSelected(opt.value);
        return FilterChip(
          label: Text(opt.label),
          selected: chon,
          selectedColor: isDark
              ? AppColors.primary.withValues(alpha: 0.3)
              : AppColors.primaryContainer.withValues(alpha: 0.3),
          checkmarkColor: isDark ? AppColors.primaryFixedDim : AppColors.primary,
          labelStyle: TextStyle(
            color: chon
                ? (isDark ? AppColors.primaryFixedDim : AppColors.primary)
                : (isDark ? AppColors.darkOnSurface : AppColors.onSurface),
            fontWeight: chon ? FontWeight.w600 : FontWeight.normal,
          ),
          onSelected: onSelected == null ? null : (s) => onSelected!(opt.value, s),
        );
      }).toList(),
    );
  }
}

/// Ô Đúng/Sai dạng HAI NÚT (chốt 08/12/2026, thay công tắc): tên ô bên trái (tự xuống dòng), hai nút cố định bên phải.
/// Nút đã chọn tô màu — «Có/Đúng» xanh, «Không/Sai» đỏ nhạt; [value] `null` = chưa trả lời (cả hai trắng) — công tắc cũ không
/// phân biệt được «Không» với «chưa chọn». Nhãn theo `bool_labels` của ô ([BoolLabels]).
class FormBoolChoiceTile extends StatelessWidget {
  final Widget title;
  final bool? value;
  final String yesLabel;
  final String noLabel;
  final ValueChanged<bool>? onChanged;
  final bool hasError;

  const FormBoolChoiceTile({
    super.key,
    required this.title,
    required this.value,
    required this.yesLabel,
    required this.noLabel,
    required this.onChanged,
    this.hasError = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceContainer : AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: hasError ? AppColors.error : (isDark ? AppColors.darkOutlineVariant : AppColors.outlineVariant),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(child: title),
          const SizedBox(width: 8),
          _pill(context, isDark, yesLabel, value == true, true),
          const SizedBox(width: 6),
          _pill(context, isDark, noLabel, value == false, false),
        ],
      ),
    );
  }

  Widget _pill(BuildContext context, bool isDark, String label, bool selected, bool isYes) {
    final Color bg;
    final Color fg;
    final Color border;
    if (selected && isYes) {
      bg = AppColors.primary;
      fg = AppColors.onPrimary;
      border = AppColors.primary;
    } else if (selected) {
      bg = AppColors.errorContainer;
      fg = AppColors.error;
      border = AppColors.error;
    } else {
      bg = Colors.transparent;
      fg = isDark ? AppColors.darkOnSurface : AppColors.onSurface;
      border = hasError ? AppColors.error : (isDark ? AppColors.darkOutline : AppColors.outline);
    }
    return Material(
      color: bg,
      shape: StadiumBorder(side: BorderSide(color: border)),
      child: InkWell(
        customBorder: const StadiumBorder(),
        onTap: onChanged == null ? null : () => onChanged!(isYes),
        child: Container(
          constraints: const BoxConstraints(minWidth: 56, minHeight: 36),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          alignment: Alignment.center,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (selected) ...[Icon(Icons.check, size: 16, color: fg), const SizedBox(width: 4)],
              Text(label, style: AppTypography.labelLarge(color: fg)),
            ],
          ),
        ),
      ),
    );
  }
}

/// Huy hiệu số ảnh của ô ảnh ("2/10 ảnh · tối thiểu 3") — đỏ khi chưa đủ tối thiểu, màu chính khi đã đủ tối đa.
class FormPhotoCountBadge extends StatelessWidget {
  final int count;
  final int max;
  final int min;

  const FormPhotoCountBadge({super.key, required this.count, required this.max, this.min = 0});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceContainer : AppColors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Text(
        min > 0 ? '$count/$max ảnh · tối thiểu $min' : '$count/$max ảnh',
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        textAlign: TextAlign.end,
        style: AppTypography.labelSmall(
          color: count > 0 && count < min
              ? AppColors.error
              : count >= max
                  ? AppColors.primary
                  : (isDark ? AppColors.darkOnSurfaceVariant : AppColors.onSurfaceVariant),
        ).copyWith(fontWeight: FontWeight.w600),
      ),
    );
  }
}

/// Khung chứa ảnh đã chụp + nút chụp của ô ảnh (đỏ đậm khi lỗi).
class FormPhotoFrame extends StatelessWidget {
  final bool hasError;
  final Widget child;

  const FormPhotoFrame({super.key, required this.hasError, required this.child});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurfaceContainer : AppColors.surfaceContainerLowest,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: hasError ? AppColors.error : (isDark ? AppColors.darkOutlineVariant : AppColors.outlineVariant),
          width: hasError ? 1.5 : 1.0,
        ),
      ),
      child: child,
    );
  }
}
