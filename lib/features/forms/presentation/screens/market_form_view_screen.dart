import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../../core/database/app_database.dart';
import '../../../../core/dynamic_form/matrix_photo_key.dart';
import '../../../../core/widgets/form_fields/form_template_parts.dart';
import '../../../visit/domain/entities/visit_history_entity.dart';
import '../../data/models/market_form_model.dart';
import '../../domain/entities/market_form_entity.dart';
import '../widgets/dynamic_renderer/market_form_renderer.dart';

/// XEM phiếu biểu mẫu đã nộp (chốt 09/12/2026): vẽ lại ĐÚNG form như lúc điền với các ô đã điền, mọi ô khoá — không sửa,
/// không nộp. Dùng cho thẻ phiếu đã nộp trong lượt đang mở và nút «Xem phiếu» ở chi tiết lượt (lịch sử viếng thăm).
class MarketFormViewScreen extends StatelessWidget {
  /// Tên biểu mẫu.
  final String title;

  /// Dòng phụ dưới tiêu đề — «Đã nộp lúc …» hoặc «Đang chờ gửi lên máy chủ».
  final String? subtitle;

  /// Ô của form: ảnh chụp schema LÚC NỘP (phiếu đã lên máy chủ) hoặc cấu hình đang có trên máy (phiếu chờ gửi).
  final List<MarketFormBlockEntity> blocks;

  /// Câu trả lời đã nộp (khoá = mã ô).
  final Map<String, dynamic> answers;

  /// Ngữ cảnh điểm bán cho điều kiện hiển thị (ô có câu trả lời luôn hiện — [MarketFormRenderer.readOnly]).
  final Map<String, dynamic> customerContext;

  /// Hồ sơ điểm bán (ô ma trận «cập nhật hiện trạng» hiện số hiện trạng ở ô chưa sửa).
  final Map<String, dynamic> customerData;

  /// Tên điểm bán ở chân thẻ đầu form — cũng là tên hiện ở ô điểm bán (`ref_customer`), không phải tra lại máy chủ.
  final String? dealerName;

  /// Điểm bán của lượt (ô điểm bán không có câu trả lời thì hiện điểm bán này).
  final int? customerId;

  /// Tên lúc nộp của điểm bán đã chọn ở ô điểm bán (id → «Tên (mã)», `answer_labels` của chi tiết lượt).
  final Map<String, dynamic> answerLabels;

  final bool isSurvey;

  const MarketFormViewScreen({
    super.key,
    required this.title,
    required this.blocks,
    required this.answers,
    this.subtitle,
    this.customerContext = const {},
    this.customerData = const {},
    this.dealerName,
    this.customerId,
    this.answerLabels = const {},
    this.isSurvey = true,
  });

  /// Mở phiếu đã lên máy chủ từ chi tiết lượt ([VisitHistoryFormEntity] mang ảnh chụp schema lúc nộp). Phiếu cũ không có ảnh
  /// chụp ⇒ không có khuôn để vẽ form, trả `false` để nơi gọi báo.
  static Future<bool> openSubmitted(
    BuildContext context,
    VisitHistoryFormEntity form, {
    String? dealerName,
    int? customerId,
    Map<String, dynamic> customerContext = const {},
    Map<String, dynamic> customerData = const {},
  }) async {
    final snapshot = form.formSchemaSnapshot;
    if (snapshot == null) return false;
    final blocks = MarketFormSchemaModel.fromJson(snapshot).toEntity().blocks;
    if (blocks.isEmpty) return false;
    await Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => MarketFormViewScreen(
        title: form.formName,
        subtitle: form.submittedAt == null ? 'Phiếu đã nộp' : 'Đã nộp lúc ${form.submittedAt}',
        blocks: blocks,
        answers: form.answers,
        customerContext: customerContext,
        // Số hiện trạng LÚC NỘP của máy chủ (ô ma trận «cập nhật hiện trạng»); thiếu ⇒ hồ sơ nơi gọi đưa (hiện tại).
        customerData: {...customerData, ...?form.outletData},
        dealerName: dealerName,
        customerId: customerId,
        answerLabels: form.answerLabels ?? const {},
        isSurvey: form.kind != 'collect',
      ),
    ));
    return true;
  }

  /// Câu trả lời của phiếu CHỜ GỬI trong hàng đợi (dòng `form_submission`): ảnh chưa tải lên nằm ở `_local_photo_paths`
  /// (bản chép trong thư mục hàng đợi) — ghép vào ô ảnh để xem được không cần mạng.
  static Map<String, dynamic> queuedAnswers(SyncQueueEntry entry) {
    final payload = jsonDecode(entry.payload) as Map<String, dynamic>;
    final answers = payload['answers'] is Map
        ? Map<String, dynamic>.from(payload['answers'] as Map)
        : <String, dynamic>{};
    final local = payload['_local_photo_paths'];
    if (local is Map) {
      local.forEach((key, paths) {
        if (paths is List && hasPhotoSlot(answers, '$key')) {
          applyPhotoList(answers, '$key', [for (final p in paths) '$p']);
        }
      });
    }
    return answers;
  }

  /// Phiếu chờ gửi vẽ bằng cấu hình ĐANG có trên máy: lựa chọn admin đã gỡ SAU lúc nộp vẫn là câu trả lời sẽ gửi đi ⇒ thêm lại
  /// thành lựa chọn (nhãn = giá trị) để ô chọn hiện đúng, không trống — cả ô chọn con của nhóm lặp (giá trị từ mọi dòng). Ô
  /// ngoài nhóm cho nhập «Khác…» bỏ qua: giá trị ngoài danh sách là chữ người dùng gõ, renderer tự chọn «Khác…» + điền chữ. Ô
  /// con của nhóm thì KHÔNG bỏ qua: nhóm khoá không hiện «Khác…» (`RepeatGroupFieldWidget`) ⇒ chữ gõ tay cũng thêm thành lựa chọn.
  static List<MarketFormBlockEntity> withAnsweredOptions(
    List<MarketFormBlockEntity> blocks,
    Map<String, dynamic> answers,
  ) =>
      [
        for (final b in blocks)
          if (b.resolved.isRepeatGroup)
            _withGroupOptions(b, answers[b.resolved.code])
          else if (_laOChon(b.resolved.inputType) && !b.resolved.allowOther)
            () {
              final thieu = _giaTriThieu([answers[b.resolved.code]], b.resolved.options.map((o) => o.value));
              return thieu.isEmpty
                  ? b
                  : _copy(b, options: [...b.resolved.options, for (final x in thieu) MarketFormOptionEntity(value: x, label: x)]);
            }()
          else
            b,
      ];

  static bool _laOChon(String inputType) => const {'select', 'radio', 'multiselect', 'checkbox'}.contains(inputType.toLowerCase());

  /// Giá trị (đơn hoặc danh sách) trong [values] không có trong [options].
  static List<String> _giaTriThieu(Iterable<dynamic> values, Iterable<dynamic> options) {
    final daCo = {for (final o in options) '$o'};
    final out = <String>[];
    for (final v in values) {
      for (final x in (v is List ? v : [v])) {
        if (x != null && '$x'.trim().isNotEmpty && !daCo.contains('$x') && !out.contains('$x')) out.add('$x');
      }
    }
    return out;
  }

  /// Ô con của nhóm lặp (`{ref, required, resolved: {code, input_type, config: {options, allow_other}}}`).
  static MarketFormBlockEntity _withGroupOptions(MarketFormBlockEntity b, dynamic rows) {
    if (rows is! List || rows.isEmpty) return b;
    var doi = false;
    final items = [
      for (final it in b.resolved.groupItems)
        () {
          final r = it is Map && it['resolved'] is Map ? it['resolved'] as Map : null;
          final cfg = r?['config'] is Map ? r!['config'] as Map : null;
          if (r == null || cfg == null || !_laOChon('${r['input_type']}')) return it;
          final opts = cfg['options'] is List ? cfg['options'] as List : const [];
          final thieu = _giaTriThieu(
            [for (final row in rows) if (row is Map) row[r['code']]],
            opts.map((o) => o is Map ? o['value'] : o),
          );
          if (thieu.isEmpty) return it;
          doi = true;
          return {
            ...Map<String, dynamic>.from(it as Map),
            'resolved': {
              ...Map<String, dynamic>.from(r),
              'config': {
                ...Map<String, dynamic>.from(cfg),
                'options': [...opts, for (final x in thieu) {'value': x, 'label': x}],
              },
            },
          };
        }(),
    ];
    return doi ? _copy(b, groupItems: items) : b;
  }

  static MarketFormBlockEntity _copy(MarketFormBlockEntity b, {List<MarketFormOptionEntity>? options, List<dynamic>? groupItems}) {
    final r = b.resolved;
    return MarketFormBlockEntity(
      ref: b.ref,
      type: b.type,
      required: b.required,
      colSpan: b.colSpan,
      showIf: b.showIf,
      requiredIf: b.requiredIf,
      hiddenOnApp: b.hiddenOnApp,
      resolved: MarketFormResolvedEntity(
        code: r.code,
        label: r.label,
        inputType: r.inputType,
        config: r.config,
        description: r.description,
        options: options ?? r.options,
        validation: r.validation,
        maxFiles: r.maxFiles,
        minFiles: r.minFiles,
        groupItems: groupItems ?? r.groupItems,
      ),
    );
  }

  /// Dòng hàng đợi của phiếu cấu hình [configId] trong lượt [visitClientUuid] (mới nhất trước), hoặc `null`.
  static SyncQueueEntry? findQueued(List<SyncQueueEntry> entries, String visitClientUuid, int configId) {
    for (final e in entries) {
      if (e.parentUuid != visitClientUuid) continue;
      try {
        final payload = jsonDecode(e.payload);
        if (payload is Map && (payload['config_id'] as num?)?.toInt() == configId) return e;
      } catch (_) {
        // Dòng hỏng ⇒ bỏ qua.
      }
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Scaffold(
      backgroundColor: FormTemplateTokens.pageBg(isDark),
      appBar: FormTemplateAppBar(
        title: title,
        subtitle: subtitle,
        onBack: () => Navigator.of(context).maybePop(),
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            FormHeroCard(
              categoryIcon: isSurvey ? Icons.storefront_outlined : Icons.assignment_outlined,
              categoryLabel: isSurvey ? 'Khảo sát điểm bán' : 'Thu thập thị trường',
              requiredTag: 'Chỉ xem — không sửa được',
              title: title,
              footerText: dealerName,
            ),
            const SizedBox(height: 16),
            MarketFormRenderer(
              blocks: blocks,
              initialAnswers: answers,
              customerContext: customerContext,
              customerData: customerData,
              defaultCustomerId: customerId,
              defaultCustomerName: dealerName,
              lockCustomer: customerId != null,
              answerLabels: answerLabels,
              readOnly: true,
            ),
            const SizedBox(height: 24),
          ],
        ),
      ),
    );
  }
}
