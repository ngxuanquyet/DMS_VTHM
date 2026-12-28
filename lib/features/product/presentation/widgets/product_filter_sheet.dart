import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/widgets/app_loading.dart';
import '../../../../core/localization/app_strings.dart';
import '../../../../core/localization/language_provider.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/theme/app_spacing.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/utils/string_utils.dart';
import '../../domain/entities/product_entities.dart';
import '../../domain/product_filter.dart';
import '../product_strings.dart';
import '../providers/product_providers.dart';

/// Ô có tới ngần này giá trị thì chọn ngay bằng chip trong tấm lọc; nhiều hơn thì mở danh sách có ô tìm.
const int _inlineChoiceLimit = 6;

/// Mở tấm lọc; trả bộ lọc mới khi bấm «Áp dụng», null khi đóng ngang.
Future<ProductFilter?> showProductFilterSheet(BuildContext context, ProductFilter current) {
  return showModalBottomSheet<ProductFilter>(
    context: context,
    isScrollControlled: true,
    useRootNavigator: true,
    useSafeArea: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ProductFilterSheet(initial: current),
  );
}

class _ProductFilterSheet extends ConsumerStatefulWidget {
  final ProductFilter initial;

  const _ProductFilterSheet({required this.initial});

  @override
  ConsumerState<_ProductFilterSheet> createState() => _ProductFilterSheetState();
}

class _ProductFilterSheetState extends ConsumerState<_ProductFilterSheet> {
  late ProductFilter _draft = widget.initial;
  late final TextEditingController _setOfController = TextEditingController(text: widget.initial.setOf);

  @override
  void dispose() {
    _setOfController.dispose();
    super.dispose();
  }

  Future<void> _pickMany(ProductFacet facet, List<ProductFilterChoice> choices, AppStrings strings) async {
    final picked = await showModalBottomSheet<List<String>>(
      context: context,
      isScrollControlled: true,
      useRootNavigator: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _ChoicePickerSheet(
        title: strings.facetLabel(facet),
        choices: choices,
        selected: _draft.valuesOf(facet),
        strings: strings,
      ),
    );
    if (picked != null && mounted) setState(() => _draft = _draft.withFacet(facet, picked));
  }

  @override
  Widget build(BuildContext context) {
    final strings = ref.watch(stringsProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final options = ref.watch(productFilterOptionsProvider);
    final onSurface = isDark ? AppColors.darkOnSurface : AppColors.onSurface;

    // Chừa chỗ bàn phím (ô mã mẫu cùng bộ) — không thì bàn phím che ô gõ và nút «Áp dụng».
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.85,
        minChildSize: 0.5,
        maxChildSize: 0.95,
        // Material (không phải Container có màu nền): SwitchListTile / CheckboxListTile vẽ hiệu ứng chạm lên Material gần nhất.
        builder: (ctx, scroll) => Material(
          color: isDark ? AppColors.darkSurface : AppColors.surfaceContainerLowest,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              const SizedBox(height: 8),
              Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: Colors.grey.withValues(alpha: 0.4), borderRadius: AppRadius.roundedFull),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 8, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(strings.productFilterTitle,
                          style: AppTypography.titleMedium(color: onSurface).copyWith(fontWeight: FontWeight.w700)),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close_rounded),
                      tooltip: strings.close,
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
              ),
              const Divider(height: 1),
              Expanded(
                child: options.when(
                  loading: () => const Center(child: AppLoading(size: 120)),
                  error: (_, __) => Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(strings.productLoadErrorTitle),
                        const SizedBox(height: 8),
                        OutlinedButton(
                          onPressed: () => ref.invalidate(productFilterOptionsProvider),
                          child: Text(strings.retry),
                        ),
                      ],
                    ),
                  ),
                  data: (opts) => ListView(
                    controller: scroll,
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),
                    children: [
                      for (final t in ProductToggle.values)
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          dense: true,
                          activeTrackColor: const Color(0xFF10B981),
                          title: Text(strings.toggleLabel(t), style: AppTypography.bodyMedium(color: onSurface)),
                          value: _draft.toggles.contains(t),
                          onChanged: (v) => setState(() => _draft = _draft.withToggle(t, v)),
                        ),
                      const Divider(),
                      _setBlock(strings, isDark),
                      for (final f in ProductFacet.values) _facetBlock(f, opts.of(f.optionKey), strings, isDark),
                    ],
                  ),
                ),
              ),
              const Divider(height: 1),
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          onPressed: _draft.activeCount == 0 ? null : () {
                                  _setOfController.clear();
                                  setState(() => _draft = _draft.clearCriteria());
                                },
                          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(46)),
                          child: Text(strings.productClearAll),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        flex: 2,
                        child: ElevatedButton(
                          onPressed: () => Navigator.of(context).pop(_draft),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFF10B981),
                            foregroundColor: Colors.white,
                            minimumSize: const Size.fromHeight(46),
                            shape: RoundedRectangleBorder(borderRadius: AppRadius.roundedLg),
                          ),
                          child: Text(strings.productApply(_draft.activeCount),
                              style: const TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// Ghép theo bộ (#27483): Có bộ ghép / Mẫu lẻ (chọn một, chạm lại để bỏ) + ô gõ mã mẫu tìm cả bộ.
  Widget _setBlock(AppStrings strings, bool isDark) {
    final onSurface = isDark ? AppColors.darkOnSurface : AppColors.onSurface;
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(strings.productSetMode,
              style: AppTypography.labelLarge(color: onSurface).copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final m in ProductSetMode.values)
                FilterChip(
                  label: Text(strings.setModeLabel(m)),
                  selected: _draft.setMode == m,
                  selectedColor: const Color(0xFF10B981).withValues(alpha: 0.18),
                  checkmarkColor: const Color(0xFF10B981),
                  onSelected: (on) => setState(() => _draft = _draft.withSetMode(on ? m : null)),
                ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _setOfController,
            maxLength: 64,
            autocorrect: false,
            textInputAction: TextInputAction.done,
            style: AppTypography.bodyMedium(color: onSurface),
            onChanged: (v) => setState(() => _draft = _draft.withSetOf(v)),
            decoration: InputDecoration(
              isDense: true,
              counterText: '',
              hintText: strings.productSetOf,
              prefixIcon: const Icon(Icons.grid_view_rounded, size: 20),
              border: OutlineInputBorder(borderRadius: AppRadius.roundedMd),
            ),
          ),
        ],
      ),
    );
  }

  Widget _facetBlock(ProductFacet f, List<ProductFilterChoice> choices, AppStrings strings, bool isDark) {
    final selected = _draft.valuesOf(f);
    final onSurface = isDark ? AppColors.darkOnSurface : AppColors.onSurface;
    final muted = isDark ? AppColors.darkOnSurfaceVariant : AppColors.onSurfaceVariant;
    final title = Text(strings.facetLabel(f),
        style: AppTypography.labelLarge(color: onSurface).copyWith(fontWeight: FontWeight.w700));

    if (choices.isEmpty) {
      return const SizedBox.shrink();
    }

    if (choices.length <= _inlineChoiceLimit) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            title,
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final c in choices)
                  FilterChip(
                    label: Text(c.label),
                    selected: selected.contains(c.value),
                    selectedColor: const Color(0xFF10B981).withValues(alpha: 0.18),
                    checkmarkColor: const Color(0xFF10B981),
                    onSelected: (on) => setState(() {
                      _draft = on ? _draft.withFacet(f, [...selected, c.value]) : _draft.withoutValue(f, c.value);
                    }),
                  ),
              ],
            ),
          ],
        ),
      );
    }

    final labels = {for (final c in choices) c.value: c.label};
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          InkWell(
            borderRadius: AppRadius.roundedMd,
            onTap: () => _pickMany(f, choices, strings),
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 10),
              child: Row(
                children: [
                  Expanded(child: title),
                  Text(selected.isEmpty ? strings.productAnyValue : strings.productSelectedCount(selected.length),
                      style: AppTypography.bodySmall(color: selected.isEmpty ? muted : const Color(0xFF10B981))),
                  Icon(Icons.chevron_right_rounded, color: muted),
                ],
              ),
            ),
          ),
          if (selected.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final v in selected)
                    InputChip(
                      label: Text(labels[v] ?? v),
                      onDeleted: () => setState(() => _draft = _draft.withoutValue(f, v)),
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Danh sách chọn nhiều có ô tìm không dấu (ô lọc nhiều giá trị: kích thước, màu, bộ sưu tập…).
class _ChoicePickerSheet extends StatefulWidget {
  final String title;
  final List<ProductFilterChoice> choices;
  final List<String> selected;
  final AppStrings strings;

  const _ChoicePickerSheet({required this.title, required this.choices, required this.selected, required this.strings});

  @override
  State<_ChoicePickerSheet> createState() => _ChoicePickerSheetState();
}

class _ChoicePickerSheetState extends State<_ChoicePickerSheet> {
  late final Set<String> _picked = {...widget.selected};
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final onSurface = isDark ? AppColors.darkOnSurface : AppColors.onSurface;
    final s = widget.strings;
    final visible = widget.choices.where((c) => StringUtils.matchesSearch(c.label, _q)).toList();

    return DraggableScrollableSheet(
      expand: false,
      initialChildSize: 0.85,
      minChildSize: 0.5,
      maxChildSize: 0.95,
      // Material (không phải Container có màu nền): SwitchListTile / CheckboxListTile vẽ hiệu ứng chạm lên Material gần nhất.
      builder: (ctx, scroll) => Material(
        color: isDark ? AppColors.darkSurface : AppColors.surfaceContainerLowest,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(widget.title,
                        style: AppTypography.titleMedium(color: onSurface).copyWith(fontWeight: FontWeight.w700)),
                  ),
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(_ordered()),
                    child: Text(s.productDone, style: const TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: TextField(
                autofocus: false,
                onChanged: (v) => setState(() => _q = v),
                decoration: InputDecoration(
                  isDense: true,
                  hintText: s.productSearchOption,
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  border: OutlineInputBorder(borderRadius: AppRadius.roundedMd),
                ),
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: visible.isEmpty
                  ? Center(child: Text(s.productNoOption))
                  : ListView.builder(
                      controller: scroll,
                      itemCount: visible.length,
                      itemBuilder: (_, i) {
                        final c = visible[i];
                        return CheckboxListTile(
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          activeColor: const Color(0xFF10B981),
                          title: Text(c.label, style: AppTypography.bodyMedium(color: onSurface)),
                          value: _picked.contains(c.value),
                          onChanged: (on) => setState(() => on == true ? _picked.add(c.value) : _picked.remove(c.value)),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  /// Giữ thứ tự danh sách giá trị (không theo thứ tự bấm).
  List<String> _ordered() => [
        for (final c in widget.choices)
          if (_picked.contains(c.value)) c.value,
        // Giá trị đã lưu nhưng không còn trong danh sách (bản lưu cũ) — giữ, người dùng tự bỏ bằng chip.
        for (final v in widget.selected)
          if (_picked.contains(v) && !widget.choices.any((c) => c.value == v)) v,
      ];
}
