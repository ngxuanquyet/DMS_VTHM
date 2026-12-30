import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/network/connectivity_provider.dart';
import '../../../../core/sync/sync_service.dart';
import '../../../../core/services/location_service.dart';
import '../../../../core/theme/app_colors.dart';
import '../../../../core/utils/account_key.dart';
import '../../../../core/utils/pop_own_route.dart';
import '../../../../core/theme/app_typography.dart';
import '../../../../core/widgets/app_button.dart';
import '../../../../core/widgets/app_loading.dart';
import '../../../../core/widgets/app_refresh_indicator.dart';
import '../../../../core/widgets/app_snackbar.dart';
import '../../../../core/widgets/draft_restored_banner.dart';
import '../../../../core/widgets/save_draft_dialog.dart';
import '../../../../core/widgets/form_fields/form_template_parts.dart';
import '../../../../core/dynamic_form/repeat_group.dart' show RepeatGroupSpec;
import '../../../../core/dynamic_form/widgets/display_matrix_field_widget.dart'
    show DisplayMatrixCustom;
import '../../data/models/market_form_submission_model.dart';
import '../../data/services/form_draft_store.dart';
import '../../data/services/form_suggest_store.dart';
import '../../domain/entities/market_form_entity.dart';
import '../viewmodels/forms_view_model.dart';
import '../widgets/dynamic_renderer/market_form_renderer.dart';

/// Khoá nội bộ giữ bản gốc «Ghi vào» trong NHÁP phiếu (#26436) — tiền tố `@` (biến ngữ cảnh) bị bỏ khi nộp; màn điền tách ra khi nạp nháp.
const marketFormDraftBaseKey = '@target_base';

/// Bản gốc «Ghi vào» khi MỞ MỚI phiếu (`target_base`, #26436): bản chép SÂU phần điền sẵn từ điểm bán đang hiện — server gỡ đúng thứ
/// người nộp đã thấy rồi bỏ. Chép sâu: biểu mẫu sửa tại chỗ giá trị danh sách / map, dùng chung là bản gốc đổi theo câu trả lời.
@visibleForTesting
Map<String, dynamic> marketFormTargetBase(Map<String, dynamic> prefill) =>
    jsonDecode(jsonEncode({for (final e in prefill.entries) if (e.value != null) e.key: e.value})) as Map<String, dynamic>;

/// Tách bản gốc khỏi nháp đã lưu: (câu trả lời không còn khoá nội bộ, bản gốc). Nháp lưu trước bản này không có bản gốc ⇒ `null`
/// (không gửi — server chỉ nối bổ sung như app cũ).
@visibleForTesting
(Map<String, dynamic>, Map<String, dynamic>?) marketFormSplitDraft(Map<String, dynamic> draft) {
  final answers = Map<String, dynamic>.from(draft);
  final base = answers.remove(marketFormDraftBaseKey);
  return (answers, base is Map ? Map<String, dynamic>.from(base) : null);
}

class MarketFormFillArgs {
  final MarketFormConfigEntity config;
  final String kind; // 'survey' | 'collect'
  final int? customerId;
  final int? visitId;
  final String? dealerName;
  final String? customerCode;
  final String? customerAddress;
  final Map<String, dynamic>? initialAnswers;
  final Map<String, dynamic>? customerContext;
  final bool? lockCustomer;

  /// clientUuid của lượt viếng thăm (phiếu khảo sát) — thành `parentUuid` của mục hàng đợi: tra mã server khi lượt
  /// còn offline, và để check-out offline của lượt chờ phiếu gửi xong (server đếm phiếu bắt buộc ở cổng check-out).
  final String? visitClientUuid;

  /// Tuyến để tự điền ô `ref_dms_route` theo thứ tự ưu tiên (tuyến của lượt, rồi tuyến của điểm bán).
  final List<int> routeIds;

  /// Ô động của hồ sơ điểm bán (bản trên máy) — số hiện trạng làm gợi ý mờ ở ô ma trận cập nhật hồ sơ (#24789).
  final Map<String, dynamic> customerData;

  const MarketFormFillArgs({
    required this.config,
    required this.kind,
    this.customerId,
    this.visitId,
    this.dealerName,
    this.customerCode,
    this.customerAddress,
    this.initialAnswers,
    this.customerContext,
    this.lockCustomer,
    this.visitClientUuid,
    this.routeIds = const [],
    this.customerData = const {},
  });

  /// Kiểm tra xem có cần cố định (khoá) trường khách hàng không
  /// Tự động khoá nếu là khảo sát trong lượt viếng thăm (kind == 'survey' và có customerId)
  bool get isCustomerLocked =>
      lockCustomer ?? (kind == 'survey' && customerId != null);

  /// Dựng ngữ cảnh @customer.* từ các thuộc tính điểm bán theo spec 20/10/2026 (§2)
  static Map<String, dynamic> buildCustomerContext({
    int? typeId,
    List<int>? channelIds,
    List<String>? territoryCodes,
    int? regionId,
  }) {
    return {
      '@customer': {
        'type_id': typeId,
        'channel_ids': channelIds ?? <int>[],
        'territory_codes': territoryCodes ?? <String>[],
        'region_id': regionId,
      },
    };
  }
}

class MarketFormFillScreen extends ConsumerStatefulWidget {
  final MarketFormFillArgs args;

  const MarketFormFillScreen({super.key, required this.args});

  @override
  ConsumerState<MarketFormFillScreen> createState() =>
      _MarketFormFillScreenState();
}

class _MarketFormFillScreenState extends ConsumerState<MarketFormFillScreen>
    with WidgetsBindingObserver {
  GlobalKey<MarketFormRendererState> _rendererKey = GlobalKey();
  bool _isSubmitting = false;
  bool _isExiting = false;

  /// Biểu mẫu đang điền — kéo xuống làm mới ([_refreshForm]) thay bằng bản mới từ server.
  late MarketFormConfigEntity _config = widget.args.config;

  /// Nháp phiếu THU THẬP (chủ hệ thống chốt 20/11/2026): mỗi biểu mẫu một nháp, ngăn riêng theo tài khoản
  /// ([FormDraftStore.collectSlot]) — chưa rõ tài khoản thì tắt nháp ở [initState].
  late final bool _isCollectDraft =
      widget.args.kind == 'collect' && widget.args.initialAnswers == null;

  /// Nháp ([FormDraftStore]): phiếu khảo sát trong lượt viếng thăm, hoặc phiếu thu thập — mở mới (không mang sẵn câu trả lời).
  late bool _draftEnabled =
      _isCollectDraft ||
      (widget.args.kind == 'survey' &&
          widget.args.initialAnswers == null &&
          ((widget.args.visitClientUuid?.isNotEmpty ?? false) ||
              (widget.args.visitId ?? 0) > 0));
  late bool _draftLoaded = !_draftEnabled;

  /// Ngăn lưu nháp: ngăn lượt viếng thăm (mặc định) hoặc ngăn thu thập của tài khoản.
  String? _draftSlot;

  /// Gợi ý từ các phiếu đã nộp cho ô chữ bật `suggest_from_history` ([FormSuggestStore]).
  Map<String, List<String>> _suggestions = const {};
  late Set<String> _suggestCodes = FormSuggestStore.enabledCodes(
    _config.schema.blocks,
  );
  Map<String, dynamic>? _draftAnswers;

  /// Câu trả lời tự điền từ phiếu cũ khi chạm một gợi ý ([_fillFromSuggestion]) — dựng lại biểu mẫu với bộ này.
  Map<String, dynamic>? _seedAnswers;

  /// Bản gốc «Ghi vào» (#26436): giá trị các ô có điền sẵn từ điểm bán ([MarketFormConfigEntity.prefill]) ĐANG HIỆN lúc mở phiếu —
  /// chụp một lần khi dựng biểu mẫu lần đầu ([_initialAnswers]), gửi kèm phiếu làm `target_base`. Mở từ nháp ⇒ là giá trị trong nháp
  /// (thứ người dùng đã thấy), nên khách người khác nối sau lúc lưu nháp không bị gỡ nhầm.
  Map<String, dynamic>? _targetBase;

  /// Phần điền sẵn ĐÃ HIỆN khi phiếu mở mới (bản chép sâu, chụp một lần ở [initState] / [_restartWithoutDraft]); `null` = phiếu mở từ
  /// nháp / câu trả lời mở kèm (không điền sẵn). Nguồn giá trị ban đầu ([_initialAnswers]) và mốc «ô chưa đụng» ([_hasEnteredData]) —
  /// KHÔNG đọc `_config.prefill` đang sống: kéo làm mới thay bản mới mà biểu mẫu vẫn giữ giá trị cũ.
  Map<String, dynamic>? _openPrefill;

  /// Giá trị các ô điền sẵn mà renderer THỰC SỰ giữ sau khung hình đầu (renderer có thể bỏ lựa chọn đã gỡ / ép kiểu lúc dựng) — mốc
  /// «ô chưa đụng» của [_hasEnteredData] khi mở mới; `null` = chưa chụp.
  Map<String, dynamic>? _pristine;
  bool _pristineScheduled = false;
  DateTime? _draftSavedAt;
  Map<String, dynamic>? _pendingDraft;

  /// Ảnh khôi phục từ nháp: token → tệp gốc ([FormDraftStore] `token_files`) — renderer chỉ còn token của chúng.
  Map<String, String> _draftTokenFiles = {};
  Map<String, String> _pendingTokenFiles = {};
  Timer? _draftTimer;
  Map<String, String> _draftPhotoMemo = {};

  /// Tăng khi "Xoá nháp, làm lại" — kết quả của lần ghi bắt đầu TRƯỚC đó không được ghi đè [_lastDraftSaveOk].
  int _draftGen = 0;

  /// Lần ghi nháp gần nhất có thành công không — hỏng thì rời màn phải hỏi như khi chưa có nháp.
  bool _lastDraftSaveOk = true;

  /// Lần ghi nháp gần nhất — «Lưu nháp» rời màn đợi nó và đọc THẲNG kết quả của nó (#25632).
  Future<bool?>? _lastDraftSave;

  /// Số thứ tự lần ghi: chỉ lần MỚI NHẤT được ghi [_lastDraftSaveOk] — nhánh lỗi sớm (đọc tài khoản / ngoại lệ) xong trước lần
  /// cũ còn chờ trong kho nháp, để lần cũ đè «true» lên là cờ nói dối.
  int _draftSaveSeq = 0;

  /// Đang đợi ghi nháp để rời màn ⇒ chặn lần thoát thứ hai (mở hai hộp thoại / pop nhầm route).
  bool _exitSaving = false;

  int get _visitId => _isCollectDraft
      ? FormDraftStore.collectVisitId
      : widget.args.visitId ?? 0;
  String get _visitUuid => _isCollectDraft
      ? FormDraftStore.collectUuid
      : widget.args.visitClientUuid ?? '';
  int get _configId => _config.configId;

  @override
  void initState() {
    super.initState();
    if (_suggestCodes.isNotEmpty) _loadSuggestions();
    if (widget.args.initialAnswers == null) {
      _openPrefill = marketFormTargetBase(_config.prefill);
      _targetBase = marketFormTargetBase(_config.prefill);
    }
    if (!_draftEnabled) return;
    WidgetsBinding.instance.addObserver(this);
    _openDraft();
  }

  /// Bản lưu trong máy dùng NGAY (mất mạng không phải chờ trần tải), rồi thay bằng bản mới từ server khi có.
  Future<void> _loadSuggestions() async {
    try {
      final store = ref.read(formSuggestStoreProvider);
      final formId = _config.formId;
      final cached = await store.cached(formId);
      if (mounted && cached.isNotEmpty) setState(() => _suggestions = cached);
      final fresh = await store.load(formId);
      if (mounted) setState(() => _suggestions = fresh);
    } catch (e) {
      // Không có gợi ý thì ô vẫn là ô chữ thường — không làm hỏng màn điền phiếu.
      debugPrint('[MarketFormFill] Không nạp được gợi ý: $e');
    }
  }

  Future<void> _openDraft() async {
    if (_isCollectDraft) {
      final account = cacheAccountKey(await SharedPreferences.getInstance());
      if (!mounted) return;
      if (account == null) {
        WidgetsBinding.instance.removeObserver(this);
        setState(() {
          _draftEnabled = false;
          _draftLoaded = true;
        });
        return;
      }
      _draftSlot = FormDraftStore.collectSlot(account);
    }
    final d = await FormDraftStore.load(
      visitId: _visitId,
      clientUuid: _visitUuid,
      configId: _configId,
      slotKey: _slot!,
    );
    if (!mounted) return;
    final split = d == null ? null : marketFormSplitDraft(d.answers);
    setState(() {
      _draftAnswers = split?.$1;
      // Có nháp ⇒ bản gốc là bản đã lưu kèm nháp (thứ người dùng thấy lúc mở lần đầu), biểu mẫu hiện nháp (không điền sẵn);
      // không nháp ⇒ giữ bản chụp lúc mở mới.
      if (split != null) {
        _targetBase = split.$2;
        _openPrefill = null;
        _pristine = null;
      }
      _draftSavedAt = d?.savedAt;
      _draftTokenFiles = d?.tokenFiles ?? {};
      _draftLoaded = true;
    });
  }

  /// Ngăn nháp đang dùng; `null` = phiếu thu thập chưa rõ ngăn (đang đọc tài khoản) ⇒ KHÔNG ghi / xoá gì — rơi về ngăn
  /// lượt là ghi đè cả ngăn của lượt đang mở (mất nháp khảo sát).
  String? get _slot => _isCollectDraft ? _draftSlot : FormDraftStore.visitSlot;

  @override
  void dispose() {
    if (_draftEnabled) {
      WidgetsBinding.instance.removeObserver(this);
      _flushDraft();
    }
    super.dispose();
  }

  /// App xuống nền / sắp bị đóng ⇒ ghi nháp ngay, không đợi nhịp tự lưu.
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _flushDraft();
  }

  void _onAnswersChanged(Map<String, dynamic> answers) {
    if (!_draftEnabled || _isSubmitting || _isExiting) return;
    _pendingDraft = answers;
    // Chụp lúc đổi: lúc ghi ở dispose, renderer (con) đã bị gỡ.
    _pendingTokenFiles = {
      ..._draftTokenFiles,
      ...?_rendererKey.currentState?.uploadedPhotoFiles,
    };
    // Đang đợi ghi nháp để rời màn: giữ làm «chờ ghi» (ghi hỏng ⇒ ở lại màn, lần ghi sau mang nó) nhưng không hẹn nhịp tự
    // lưu — vòng đợi không bị thay đổi phát sinh lúc này (ô tự điền, chữ chốt khi mất focus) kéo dài.
    if (_exitSaving) return;
    _draftTimer?.cancel();
    _draftTimer = Timer(const Duration(seconds: 1), _flushDraft);
  }

  /// Ghi nháp đang chờ (nhịp tự lưu / app xuống nền / rời màn); kết quả vào [_lastDraftSaveOk] và trả về (null = không có
  /// gì chờ ghi / lần ghi đã bị bỏ).
  Future<bool?> _flushDraft() async {
    _draftTimer?.cancel();
    final pending = _pendingDraft;
    if (pending == null) return null;
    _pendingDraft = null;
    // Bản chụp ĐỘC LẬP (cả map lồng), chụp đồng bộ tại đây: biểu mẫu sửa tại chỗ giá trị ma trận / nhóm lặp trong lúc kho
    // nháp còn chờ chép tệp. Không mã hoá được ⇒ coi như không lưu được.
    final Map<String, dynamic> answers;
    try {
      answers = jsonDecode(jsonEncode(pending)) as Map<String, dynamic>;
      final base = _targetBase;
      if (base != null) answers[marketFormDraftBaseKey] = jsonDecode(jsonEncode(base));
    } catch (_) {
      ++_draftSaveSeq;
      _lastDraftSaveOk = false;
      return _lastDraftSave = Future.value(false);
    }
    final slot = _slot;
    if (slot == null) return null;
    final seq = ++_draftSaveSeq;
    final gen = _draftGen;
    return _lastDraftSave = _saveDraft(slot, gen, seq, answers);
  }

  Future<bool?> _saveDraft(
    String slot,
    int gen,
    int seq,
    Map<String, dynamic> answers,
  ) async {
    bool latest() => gen == _draftGen && seq == _draftSaveSeq;
    final bool ok;
    try {
      // Bị đăng xuất khi màn còn mở (logout đã xoá ngăn + ảnh nháp của người này) ⇒ không ghi lại nháp của tài khoản cũ.
      if (_isCollectDraft &&
          slot !=
              FormDraftStore.collectSlot(
                cacheAccountKey(await SharedPreferences.getInstance()) ?? '',
              )) {
        if (latest()) _lastDraftSaveOk = false;
        return false;
      }
      if (gen != _draftGen) return null; // nháp đã bị bỏ trong lúc chờ
      ok = await FormDraftStore.save(
        visitId: _visitId,
        clientUuid: _visitUuid,
        configId: _configId,
        answers: answers,
        photoMemo: _draftPhotoMemo,
        tokenFiles: _pendingTokenFiles,
        slotKey: slot,
      );
    } catch (e) {
      debugPrint('[MarketFormFill] Ghi nháp lỗi: $e');
      if (latest()) _lastDraftSaveOk = false;
      return false;
    }
    if (gen != _draftGen) return null;
    if (latest()) _lastDraftSaveOk = ok;
    return ok;
  }

  void _discardDraft() {
    _draftTimer?.cancel();
    _pendingDraft = null;
    // Lần ghi đang chờ đọc tài khoản ([_saveDraft]) không được ghi lại nháp vừa bỏ.
    _draftGen++;
    final slot = _slot;
    if (slot != null)
      FormDraftStore.remove(
        visitId: _visitId,
        clientUuid: _visitUuid,
        configId: _configId,
        slotKey: slot,
      );
  }

  /// "Xoá nháp, làm lại": bỏ nháp rồi dựng lại biểu mẫu trống.
  void _restartWithoutDraft() {
    if (_exitSaving) return;
    // Ảnh đang tải lên của biểu mẫu cũ: dựng lại lúc này là lượt tải xong ghi nháp mới mang ảnh cũ.
    if (_rendererKey.currentState?.hasUploadingPhotos ?? false) {
      AppSnackBar.showInvalid(
        context,
        'Ảnh đang được xử lý, vui lòng chờ xong rồi làm lại.',
      );
      return;
    }
    _discardDraft();
    _draftGen++;
    _lastDraftSaveOk = true;
    // Map MỚI: lần ghi cũ còn chạy vẫn ghi vào map của nó, không lẫn vào biểu mẫu mới.
    _draftPhotoMemo = {};
    _draftTokenFiles = {};
    setState(() {
      _draftAnswers = null;
      _seedAnswers = null;
      // Làm lại từ đầu ⇒ điền sẵn lại theo điểm bán đang có.
      _openPrefill = marketFormTargetBase(_config.prefill);
      _pristine = null;
      _pristineScheduled = false;
      _targetBase = marketFormTargetBase(_config.prefill);
      _draftSavedAt = null;
      _rendererKey = GlobalKey();
    });
  }

  /// Chạm gợi ý ô [code] ⇒ điền CẢ phiếu theo phiếu cũ mới nhất mang giá trị đó (chủ hệ thống chốt 24/11/2026): chép mọi ô
  /// trừ ảnh / tệp (server đã bỏ); ảnh đã chụp trong phiếu đang điền giữ nguyên. Đã nhập ô khác ⇒ hỏi trước khi ghi đè.
  Future<void> _fillFromSuggestion(String code, String value) async {
    // Chỉ phiếu THU THẬP (Khảo sát NPP — chốt 24/11/2026): phiếu khảo sát gắn điểm bán của lượt, chép phiếu cũ là mang ô
    // điểm bán / tuyến của lượt khác sang. Phiếu mở kèm câu trả lời sẵn (sửa / xem lại) — bộ đó thắng, không dựng lại.
    if (widget.args.kind != 'collect' || widget.args.initialAnswers != null || _exitSaving)
      return;
    final fill = await ref
        .read(formSuggestStoreProvider)
        .fillFor(_config.formId, code, value);
    final renderer = _rendererKey.currentState;
    // Đang đợi ghi nháp để rời màn (bắt đầu trong lúc chờ mạng) ⇒ không mở hộp hỏi / dựng lại — pop lúc ghi xong đóng nhầm.
    if (!mounted || fill == null || fill.isEmpty || renderer == null || _exitSaving) return;
    if (renderer.hasUploadingPhotos) {
      AppSnackBar.showInvalid(
        context,
        'Ảnh đang được xử lý, chờ xong rồi chọn lại để điền theo phiếu cũ.',
      );
      return;
    }
    final current = renderer.currentAnswers;
    // Ô mang ảnh của phiếu đang điền — giữ nguyên ([_keepPhotos]); server đã bỏ ảnh khỏi phiếu cũ.
    final kept = _keepPhotos(current, fill);
    final others = {
      for (final e in current.entries)
        if (e.key != code &&
            !kept.containsKey(e.key) &&
            !renderer.isAutoDefault(e.key))
          e.key: e.value,
    };
    if (_hasEnteredData(others) && await _confirmOverwrite(value) != true)
      return;
    if (!mounted || !identical(renderer, _rendererKey.currentState) || _exitSaving) return;

    final seed = <String, dynamic>{...fill, ...kept, code: value};
    // Dòng bảng lặp chép từ phiếu cũ mang `line_id` của phiếu đó — khoá dòng phải riêng từng phiếu ⇒ cấp mới.
    for (final b in _config.schema.blocks) {
      final c = b.resolved.code;
      final rows = seed[c];
      if (!b.resolved.isRepeatGroup || kept.containsKey(c) || rows is! List)
        continue;
      seed[c] = [
        for (final r in rows)
          if (r is Map) {...r, 'line_id': RepeatGroupSpec.newLineId()} else r,
      ];
    }
    // Tệp gốc của ảnh đã tải lên — renderer mới chỉ nhận token, nháp cần tệp này ([FormDraftStore] `token_files`).
    _draftTokenFiles = {..._draftTokenFiles, ...renderer.uploadedPhotoFiles};
    setState(() {
      _seedAnswers = seed;
      _rendererKey = GlobalKey();
    });
    _onAnswersChanged(seed);
    AppSnackBar.showSuccess(
      context,
      'Đã điền theo phiếu gần nhất của «$value» — kiểm tra lại trước khi nộp.',
    );
  }

  /// Giá trị ô mang ẢNH của phiếu đang điền cần giữ khi tự điền: ô ảnh / tệp; ảnh (`photos`) của ô ma trận trưng bày ghép vào
  /// giá trị lấy từ phiếu cũ; bảng lặp có ô con ảnh / tệp đã có dòng thì giữ cả bảng (không thay dòng đang chụp ảnh dở —
  /// bảng đó vì thế không được tự điền).
  Map<String, dynamic> _keepPhotos(
    Map<String, dynamic> current,
    Map<String, dynamic> fill,
  ) {
    bool laAnh(Object? t) =>
        const {'image', 'file'}.contains('$t'.toLowerCase());
    final out = <String, dynamic>{};
    for (final b in _config.schema.blocks) {
      final c = b.resolved.code;
      final cur = current[c];
      if (cur == null) continue;
      final type = b.resolved.inputType.toLowerCase();
      if (laAnh(type)) {
        out[c] = cur;
      } else if (type == 'display_matrix' &&
          cur is Map &&
          cur['photos'] != null) {
        // Loại tự thêm (`custom`): HỢP của phiếu cũ (đi kèm số đếm lấy từ phiếu cũ) và phiếu đang điền (đi kèm ảnh giữ lại) —
        // thiếu bên nào thì renderer bỏ hàng / ảnh của loại lạ bên đó.
        final custom = DisplayMatrixCustom.fromValue(fill[c])
            .merge(DisplayMatrixCustom.fromValue(cur));
        out[c] = {
          ...?(fill[c] is Map ? fill[c] as Map : null),
          'photos': cur['photos'],
          if (!custom.isEmpty) 'custom': custom.toJson(),
          // Mã SKU nhân viên đã chọn ở phiếu đang điền giữ lại như ảnh (tự điền không đè lựa chọn vừa làm).
          if (cur['skus'] != null) 'skus': cur['skus'],
        };
      } else if (b.resolved.isRepeatGroup && cur is List && cur.isNotEmpty) {
        final coAnh = b.resolved.groupItems.any((i) {
          final r = i is Map && i['resolved'] is Map
              ? i['resolved'] as Map
              : (i is Map ? i : const {});
          return laAnh(r['input_type']);
        });
        if (coAnh) out[c] = cur;
      }
    }
    return out;
  }

  Future<bool?> _confirmOverwrite(String value) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark
            ? AppColors.darkSurfaceContainer
            : AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Điền theo phiếu cũ?',
          style: AppTypography.titleLarge(
            color: isDark ? AppColors.darkOnSurface : AppColors.onSurface,
          ).copyWith(fontWeight: FontWeight.w700),
        ),
        content: Text(
          'Các ô bạn đã nhập sẽ được thay bằng nội dung phiếu gần nhất của «$value» (ảnh đã chụp giữ nguyên).',
          style: AppTypography.bodyMedium(
            color: isDark
                ? AppColors.darkOnSurfaceVariant
                : AppColors.onSurfaceVariant,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              'Chỉ điền tên',
              style: AppTypography.labelLarge(
                color: isDark
                    ? AppColors.darkOnSurfaceVariant
                    : AppColors.onSurfaceVariant,
              ),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Điền theo phiếu cũ'),
          ),
        ],
      ),
    );
  }

  /// Kéo xuống ở đầu trang ⇒ tải lại biểu mẫu từ server (danh sách được giao cùng loại / điểm bán). Biểu mẫu đổi
  /// (`schemaToken` khác) ⇒ dựng lại, phần người dùng đã nhập giữ nguyên (ô tự điền để renderer mới tự điền lại theo bản
  /// mới). Không đổi / không còn trong danh sách / không tải được ⇒ giữ nguyên màn đang điền.
  Future<void> _refreshForm() async {
    if (_isSubmitting || _isExiting || _exitSaving) return;
    // Gọi THẲNG server — kho biểu mẫu rơi về bản lưu trong máy khi mạng yếu, bản đó có thể CŨ hơn bản đang mở.
    final List<MarketFormConfigEntity> forms;
    try {
      forms = (await ref.read(formsApiServiceProvider).getAvailableForms(
        kind: widget.args.kind,
        customerId: widget.args.kind == 'survey' ? widget.args.customerId : null,
      )).map((m) => m.toEntity()).toList();
    } catch (e) {
      debugPrint('[MarketFormFill] Không tải lại được biểu mẫu: $e');
      return;
    }
    final fresh = forms.where((f) => f.configId == _configId).firstOrNull;
    // Đang nộp / đang rời màn (bắt đầu trong lúc chờ mạng) ⇒ không dựng lại giữa chừng.
    if (!mounted || fresh == null || _isSubmitting || _isExiting || _exitSaving) return;
    if (fresh.schemaToken != null && fresh.schemaToken == _config.schemaToken) {
      setState(() => _config = fresh);
      return;
    }
    final renderer = _rendererKey.currentState;
    if (renderer == null) return;
    // Ảnh đang đóng dấu / tải lên chưa vào câu trả lời — dựng lại lúc này là mất ảnh.
    if (renderer.hasUploadingPhotos) {
      AppSnackBar.showInvalid(context, 'Biểu mẫu có bản mới — chờ ảnh xử lý xong rồi kéo xuống làm mới lại.');
      return;
    }
    final answers = _userAnswers(renderer);
    // Tệp gốc của ảnh đã tải lên — renderer mới chỉ nhận token, nháp cần tệp này ([FormDraftStore] `token_files`).
    _draftTokenFiles = {..._draftTokenFiles, ...renderer.uploadedPhotoFiles};
    setState(() {
      _config = fresh;
      _suggestCodes = FormSuggestStore.enabledCodes(fresh.schema.blocks);
      _seedAnswers = answers;
      _rendererKey = GlobalKey();
    });
  }

  /// Giá trị ban đầu của biểu mẫu: bộ chép từ phiếu cũ / kéo làm mới, câu trả lời mở kèm, nháp — không có thì phần điền sẵn từ điểm
  /// bán lúc mở mới ([_openPrefill], #26436). Có nháp / bộ chép ⇒ giữ đúng thứ đó (kể cả ô người dùng đã xoá trắng).
  Map<String, dynamic> _initialAnswers() {
    final open = _openPrefill;
    // Mở mới có điền sẵn ⇒ chụp [_pristine] sau khung hình đầu của renderer (một lần).
    if (open != null && open.isNotEmpty && _pristine == null && !_pristineScheduled) {
      _pristineScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _openPrefill == null) return;
        final cur = _rendererKey.currentState?.currentAnswers;
        try {
          if (cur == null) throw StateError('renderer chưa dựng');
          _pristine = jsonDecode(jsonEncode({for (final k in open.keys) k: cur[k]})) as Map<String, dynamic>;
        } catch (e) {
          // Không chụp được ⇒ lần dựng sau thử lại; trong lúc đó mốc là phần điền sẵn thô (hỏi lưu nháp thừa, không mất dữ liệu).
          _pristineScheduled = false;
          debugPrint('[MarketFormFill] Chưa chụp được mốc ô điền sẵn: $e');
        }
      });
    }
    return _seedAnswers ?? widget.args.initialAnswers ?? _draftAnswers ?? open ?? const <String, dynamic>{};
  }

  /// Câu trả lời người dùng NHẬP — bỏ ô còn đúng giá trị renderer tự điền ([MarketFormRendererState.isAutoDefault]).
  static Map<String, dynamic> _userAnswers(MarketFormRendererState renderer) => {
        for (final e in renderer.currentAnswers.entries)
          if (!renderer.isAutoDefault(e.key)) e.key: e.value,
      };

  void _safePop([bool result = false]) {
    if (!mounted) return;
    setState(() => _isExiting = true);
    if (Navigator.of(context).canPop()) {
      popOwnRoute(context, result);
    } else {
      try {
        context.pop(result);
      } catch (_) {}
    }
  }

  bool _hasEnteredData([Map<String, dynamic>? answers]) {
    final renderer = _rendererKey.currentState;
    final ans = answers ?? (renderer == null ? const {} : _userAnswers(renderer));
    // Ô còn ĐÚNG giá trị điền sẵn lúc mở (#26436) không phải dữ liệu người dùng nhập — mở phiếu rồi thoát không bị hỏi lưu nháp;
    // ô điền sẵn đã bị ĐỔI / XOÁ TRẮNG thì là thay đổi của người dùng (kiểm TRƯỚC `ans` rỗng: xoá trắng ô duy nhất ⇒ `ans` rỗng).
    // Chỉ xét khi đọc từ biểu mẫu — người gọi truyền tập con ([_fillFromSuggestion]) thì không.
    // Mốc: mở mới ⇒ giá trị renderer giữ sau khung đầu ([_pristine], chưa chụp thì phần điền sẵn); mở từ nháp ⇒ bản gốc lưu kèm nháp
    // (nháp đã xoá ô điền sẵn thì vẫn là thay đổi cần giữ — không xoá nháp im lặng).
    final mocBase = _pristine ?? _openPrefill ?? (_draftAnswers != null ? _targetBase : null);
    final prefill = answers == null ? (mocBase ?? const <String, dynamic>{}) : const <String, dynamic>{};
    if (renderer != null && prefill.keys.any((k) => jsonEncode(prefill[k]) != jsonEncode(ans[k]))) return true;
    if (ans.isEmpty) return false;
    for (final e in ans.entries) {
      final val = e.value;
      if (prefill.containsKey(e.key) && jsonEncode(prefill[e.key]) == jsonEncode(val)) continue;
      if (val == null) continue;
      if (val is String && val.trim().isNotEmpty) return true;
      if (val is List && val.isNotEmpty) return true;
      if (val is Map && val.isNotEmpty) return true;
      if (val is num) return true;
      if (val is bool) return true;
    }
    return false;
  }

  static const _draftSlowMsg = 'Đang lưu nháp (máy chậm), vui lòng chờ giây lát rồi thoát lại.';
  static const _draftFailMsg = 'Không lưu được nháp. Thử lại (máy đầy bộ nhớ thì giải phóng dung lượng), hoặc nộp phiếu — '
      'thoát lúc này sẽ bỏ phần đã nhập.';

  /// «Lưu nháp» rời màn (#25632): ghi nốt phần chờ và đợi lần ghi MỚI NHẤT — kể cả lần tự lưu đang chạy dở / lần ghi phát
  /// sinh trong lúc đợi (app xuống nền, ô tự chọn bất đồng bộ) — trong MỘT hạn chót chung. Trả (kết quả lần ghi cuối, quá
  /// giờ). Quá giờ KHÔNG phải hỏng (lần ghi có thể còn chạy) ⇒ không hạ [_lastDraftSaveOk]; lần ghi đó về hỏng mà màn còn
  /// mở thì báo lúc ấy.
  Future<(bool?, bool)> _saveDraftForExit() async {
    // Trần KỸ THUẬT chống khoá màn (kho nháp treo), không phải tham số nghiệp vụ ⇒ không đưa lên mobile-rules. Đồng hồ đơn
    // điệu: chỉnh giờ máy giữa chừng không kéo dài lúc chờ.
    const limit = Duration(seconds: 20);
    final watch = Stopwatch()..start();
    while (true) {
      // KHÔNG await: [_flushDraft] gán [_lastDraftSave] đồng bộ rồi trả lần ghi — await nó là đợi ngoài hạn chót.
      unawaited(_flushDraft());
      final last = _lastDraftSave;
      if (last == null) return (null, false);
      final left = limit - watch.elapsed;
      var timedOut = left <= Duration.zero;
      final ok = timedOut
          ? null
          : await last.timeout(left, onTimeout: () {
              timedOut = true;
              return null;
            });
      if (timedOut) {
        unawaited(last.then((r) {
          if (r == false && mounted && identical(last, _lastDraftSave)) {
            AppSnackBar.showInvalid(context, _draftFailMsg);
          }
        }));
        return (null, true);
      }
      if (!mounted) return (ok, false);
      // Có việc MỚI hơn (lần ghi mới / phần chờ ghi) ⇒ đợi tiếp nó — kết quả của lần cũ không còn là trạng thái thật.
      if (!identical(last, _lastDraftSave) || _pendingDraft != null) continue;
      return (ok, false);
    }
  }

  Future<void> _handleExit() async {
    if (_isSubmitting || _isExiting || _exitSaving) return;

    // Ảnh đang đóng dấu / tải lên chưa vào câu trả lời (cũng chưa vào nháp) — rời lúc này là mất ảnh.
    if (_draftEnabled &&
        (_rendererKey.currentState?.hasUploadingPhotos ?? false)) {
      AppSnackBar.showInvalid(
        context,
        'Ảnh đang được xử lý, vui lòng chờ xong rồi thoát.',
      );
      return;
    }

    if (!_hasEnteredData()) {
      // Biểu mẫu trống (kể cả người dùng xoá trắng nháp) ⇒ không giữ nháp nào. Nháp chưa đọc xong (màn còn vòng chờ) thì
      // biểu mẫu trống vì CHƯA dựng — giữ nháp.
      if (_draftEnabled && _draftLoaded) _discardDraft();
      _safePop(false);
      return;
    }
    // Có nháp tự lưu ⇒ hỏi giữ nháp hay bỏ — trừ khi lần ghi gần nhất hỏng: khi đó không giữ được nháp ⇒ hỏi rời màn như
    // chưa có nháp. Lưu: ghi NỐT phần còn chờ và đợi kết quả TRƯỚC khi rời màn — ghi ở dispose mà hỏng (đầy bộ nhớ) thì
    // người dùng tưởng đã lưu (#25632). Đợi lần ghi MỚI NHẤT (kể cả lần tự lưu đang chạy dở, có thể hỏng trong lúc hộp thoại
    // mở) và đọc kết quả của chính nó; hỏng ⇒ báo, ở lại màn (bấm thoát lần nữa sẽ hỏi rời màn không nháp).
    if (_draftEnabled && _lastDraftSaveOk) {
      final choice = await showSaveDraftDialog(context);
      if (choice == null || !mounted) return;
      if (choice == SaveDraftChoice.discard) _discardDraft();
      if (choice == SaveDraftChoice.save) {
        FocusManager.instance.primaryFocus?.unfocus();
        setState(() => _exitSaving = true);
        bool? ok;
        var timedOut = false;
        try {
          (ok, timedOut) = await _saveDraftForExit();
        } finally {
          if (mounted) setState(() => _exitSaving = false);
        }
        if (!mounted) return;
        if (timedOut || ok == false || !_lastDraftSaveOk) {
          // Phần đổi trong lúc đợi không có nhịp tự lưu hẹn sẵn ([_onAnswersChanged]) ⇒ hẹn lại khi ở lại màn.
          if (_pendingDraft != null) {
            _draftTimer?.cancel();
            _draftTimer = Timer(const Duration(seconds: 1), _flushDraft);
          }
          AppSnackBar.showInvalid(context, timedOut ? _draftSlowMsg : _draftFailMsg);
          return;
        }
      }
      _safePop(false);
      return;
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark
            ? AppColors.darkSurfaceContainer
            : AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: AppColors.error.withValues(alpha: 0.12),
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.warning_amber_rounded,
                color: AppColors.error,
                size: 22,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'Rời khỏi biểu mẫu?',
                style: AppTypography.titleLarge(
                  color: isDark ? AppColors.darkOnSurface : AppColors.onSurface,
                ).copyWith(fontWeight: FontWeight.w700),
              ),
            ),
          ],
        ),
        content: Text(
          'Dữ liệu bạn đã nhập sẽ không được lưu. Bạn có chắc chắn muốn rời khỏi không?',
          style: AppTypography.bodyMedium(
            color: isDark
                ? AppColors.darkOnSurfaceVariant
                : AppColors.onSurfaceVariant,
          ),
        ),
        actionsPadding: const EdgeInsets.symmetric(
          horizontal: 16,
          vertical: 12,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              'Tiếp tục điền',
              style: AppTypography.labelLarge(
                color: isDark
                    ? AppColors.darkOnSurfaceVariant
                    : AppColors.onSurfaceVariant,
              ),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.error,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text(
              'Rời khỏi',
              style: TextStyle(fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
    );

    if (confirmed == true && mounted) {
      // Người dùng đã chấp nhận bỏ phần vừa nhập ⇒ nháp cũ hơn (lần ghi trước) cũng không khôi phục lại.
      if (_draftEnabled) _discardDraft();
      _safePop(false);
    }
  }

  Future<void> _handleSubmit() async {
    // Đang đợi ghi nháp để rời màn: xong là pop — nộp chen vào thì pop đóng nhầm hộp xác nhận / rời màn giữa lúc nộp.
    if (_exitSaving) return;
    // Ảnh đang đóng dấu / tải lên: câu trả lời còn mang ảnh GỐC chưa đóng dấu — nộp lúc này là gửi ảnh sai.
    if (_rendererKey.currentState?.hasUploadingPhotos ?? false) {
      AppSnackBar.showInvalid(
        context,
        'Ảnh đang được xử lý, vui lòng chờ xong rồi nộp.',
      );
      return;
    }
    final answers = _rendererKey.currentState?.validateAndGetAnswers();
    if (answers == null) {
      // Báo ĐÚNG lý do (vd ma trận SOS thiếu ảnh / chưa đủ số thương hiệu), không chỉ câu chung.
      AppSnackBar.showInvalid(
        context,
        _rendererKey.currentState?.firstErrorMessage ??
            'Vui lòng kiểm tra và điền đầy đủ các thông tin bắt buộc.',
      );
      return;
    }

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: isDark
            ? AppColors.darkSurfaceContainer
            : AppColors.surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.send_rounded, color: AppColors.primary, size: 24),
            const SizedBox(width: 10),
            Text(
              'Xác nhận nộp phiếu',
              style: AppTypography.titleLarge(
                color: isDark ? AppColors.darkOnSurface : AppColors.onSurface,
              ).copyWith(fontWeight: FontWeight.w700),
            ),
          ],
        ),
        content: Text(
          'Bạn có chắc chắn muốn nộp biểu mẫu này không?\n\nLưu ý: Sau khi nộp thành công, thông tin sẽ được chốt và không thể chỉnh sửa.',
          style: AppTypography.bodyMedium(
            color: isDark
                ? AppColors.darkOnSurfaceVariant
                : AppColors.onSurfaceVariant,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(
              'Kiểm tra lại',
              style: AppTypography.labelLarge(
                color: isDark
                    ? AppColors.darkOnSurfaceVariant
                    : AppColors.onSurfaceVariant,
              ),
            ),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: AppColors.primary,
              foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Nộp phiếu'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _isSubmitting = true;
    });

    try {
      // 1. Lấy vị trí GPS hiện tại
      double? lat;
      double? lng;
      String? address;

      try {
        final position = await ref
            .read(locationServiceProvider)
            .checkAndGetLocation(context);
        if (position != null) {
          lat = position.latitude;
          lng = position.longitude;
        }
      } catch (_) {}

      // 2. Tạo submission DTO
      final localPhotos = _rendererKey.currentState?.getLocalPhotoPaths();
      final submission = MarketFormSubmissionModel(
        configId: _config.configId,
        visitId: widget.args.kind == 'survey' ? widget.args.visitId : null,
        customerId: widget.args.customerId,
        answers: answers,
        submitLat: lat,
        submitLng: lng,
        submitAddress: address,
        localPhotoPaths: localPhotos,
        tokenFiles: _draftTokenFiles,
        parentUuid: widget.args.kind == 'survey'
            ? widget.args.visitClientUuid
            : null,
        schemaToken: _config.schemaToken,
        targetBase: _targetBase,
        outletFieldCodes: _rendererKey.currentState
            ?.outletFieldCodes()
            .toList(),
      );

      final isOnline = ref.read(connectivityProvider).isOnline;
      final submitUseCase = ref.read(submitMarketFormUseCaseProvider);

      final result = await submitUseCase(submission, isOffline: !isOnline);

      // Kích hoạt đồng bộ nền để tải các ảnh đang chờ lên server
      ref.read(syncServiceProvider).syncQueue();

      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });

        if (result.success && _suggestCodes.isNotEmpty) {
          unawaited(
            ref
                .read(formSuggestStoreProvider)
                .remember(_config.formId, answers, _suggestCodes),
          );
        }

        if (mounted) {
          if (result.success) {
            if (_draftEnabled) _discardDraft();
            AppSnackBar.showSuccess(context, result.message);
            _safePop(true);
          } else {
            AppSnackBar.showError(context, result.message);
          }
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isSubmitting = false;
        });
        AppSnackBar.showError(context, e);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final config = _config;
    final subtitle =
        (widget.args.dealerName != null &&
            widget.args.dealerName!.trim().isNotEmpty)
        ? widget.args.dealerName!.trim()
        : (widget.args.kind == 'survey'
              ? 'Khảo sát điểm bán'
              : 'Thu thập thị trường');

    return PopScope(
      canPop: _isExiting,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop || _isExiting) return;
        _handleExit();
      },
      // Đang đợi ghi nháp để rời màn ⇒ khoá cả màn + vòng quay: gõ thêm lúc này chỉ còn lần ghi ở dispose (hỏng không ai
      // biết), mở hộp thoại / bảng chọn thì pop lúc ghi xong đóng nhầm nó (#25632).
      child: Stack(
        children: [
          AbsorbPointer(
            absorbing: _exitSaving,
            child: ExcludeFocus(
              excluding: _exitSaving,
              // (thân Scaffold giữ thụt lề cũ — không thụt lại cả khối, diff gọn)
              child: Scaffold(
        backgroundColor: FormTemplateTokens.pageBg(isDark),
        appBar: FormTemplateAppBar(
          title: config.name,
          subtitle: subtitle,
          onBack: _handleExit,
        ),
        body: AppRefreshIndicator(
          onRefresh: _refreshForm,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                FormHeroCard(
                  categoryIcon: widget.args.kind == 'survey'
                      ? Icons.storefront_outlined
                      : Icons.assignment_outlined,
                  categoryLabel: widget.args.kind == 'survey'
                      ? 'Khảo sát điểm bán'
                      : 'Thu thập thị trường',
                  requiredTag:
                      config.isRequired ? 'Bắt buộc trước khi Check-out' : null,
                  title: config.name,
                  description: config.descriptionText,
                  footerText: widget.args.dealerName,
                ),
                const SizedBox(height: 16),

                if (_draftSavedAt != null) ...[
                  DraftRestoredBanner(
                    savedAt: _draftSavedAt!,
                    onRestart: _isSubmitting ? null : _restartWithoutDraft,
                  ),
                  const SizedBox(height: 16),
                ],

                // Form Renderer
                if (!_draftLoaded)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 32),
                    child: Center(child: AppLoading()),
                  )
                else
                  MarketFormRenderer(
                    key: _rendererKey,
                    blocks: config.schema.blocks,
                    initialAnswers: _initialAnswers(),
                    targetBase: _targetBase ?? const {},
                    onChanged: _draftEnabled ? _onAnswersChanged : null,
                    customerContext: widget.args.customerContext ?? const {},
                    defaultCustomerId: widget.args.customerId,
                    defaultCustomerName: widget.args.dealerName,
                    defaultCustomerCode: widget.args.customerCode,
                    defaultCustomerAddress: widget.args.customerAddress,
                    lockCustomer: widget.args.isCustomerLocked,
                    defaultRouteIds: widget.args.routeIds,
                    customerData: widget.args.customerData,
                    onUploadPhoto: (file) =>
                        ref.read(formsApiServiceProvider).uploadPhoto(file),
                    suggestions: _suggestions,
                    onSuggestionSelected: _fillFromSuggestion,
                  ),
                const SizedBox(height: 80),
              ],
            ),
          ),
        ),
        bottomNavigationBar: FormBottomDock(
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8), // khớp góc bo AppButton
              boxShadow: isDark
                  ? null
                  : const [
                      BoxShadow(
                        color: Color(0x40166534),
                        blurRadius: 16,
                        offset: Offset(0, 6),
                      ),
                    ],
            ),
            child: AppButton(
              text: 'NỘP BIỂU MẪU',
              variant: AppButtonVariant.gradient,
              icon: Icons.send_rounded,
              width: double.infinity,
              isLoading: _isSubmitting,
              onPressed: _isSubmitting ? null : _handleSubmit,
            ),
          ),
        ),
      ),
            ),
          ),
          if (_exitSaving)
            const Positioned.fill(
              child: ColoredBox(
                color: Colors.black26,
                child: Center(child: AppLoading(size: 140)),
              ),
            ),
        ],
      ),
    );
  }
}
