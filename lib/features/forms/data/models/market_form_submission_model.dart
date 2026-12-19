import 'package:uuid/uuid.dart';
import 'market_form_model.dart';
import '../../../../core/dynamic_form/formula_evaluator.dart';
import '../../../../core/dynamic_form/repeat_group.dart';
import '../../../../core/network/outlet_contract.dart';

/// DTO nộp phiếu biểu mẫu thị trường qua POST /dms/form-submissions
class MarketFormSubmissionModel {
  final int configId;
  final int? visitId; // Bắt buộc với 'survey', KHÔNG ĐƯỢC GỬI với 'collect'
  final int? customerId; // Bắt buộc với 'survey', tuỳ chọn với 'collect'
  final Map<String, dynamic> answers; // Khoá = resolved.code, bỏ khoá nếu rỗng, không gửi null
  final double? submitLat;
  final double? submitLng;
  final String? submitAddress;
  final String clientUuid; // UUID v4 sinh bởi app chống trùng lặp
  final String clientTime; // ISO-8601 kèm múi giờ (+07:00)
  final String? parentUuid; // UUID của lượt viếng thăm cha nếu đi cùng lượt offline
  final bool isOfflineSync;
  final int? queuedSeconds;
  final String? clientBootId;
  final Map<String, List<String>>? localPhotoPaths; // §5: Đường dẫn ảnh gốc trên máy phục vụ tải lại khi cần
  /// Ảnh khôi phục từ nháp chỉ còn token: token → tệp gốc trên máy, chỉ dùng khi server báo token hết hạn.
  final Map<String, String>? tokenFiles;

  /// Mốc tải bản biểu mẫu CÓ CHỮ KÝ (`schema_token` của `/dms/forms/available`) — phiếu đồng bộ ngoại tuyến theo bản cũ được
  /// server kiểm theo bản lúc điền: ô admin thêm sau không bị đòi, lựa chọn đã gỡ vẫn nhận (chủ hệ thống chốt 24/11/2026,
  /// #25869). null ⇒ không gửi (server kiểm chặt).
  final String? schemaToken;

  /// Mã các ô điểm bán của biểu mẫu — CHỈ đi vào hàng đợi (`_outlet_codes`): đồng bộ đổi id điểm bán tạo ngoại tuyến sang id
  /// server ở đúng các ô này (#25875). Không gửi lên server.
  final List<String>? outletFieldCodes;

  /// Bản gốc «Ghi vào» (`target_base`, #26436): giá trị các ô điền sẵn từ điểm bán ĐANG HIỆN lúc mở phiếu — server so với câu trả
  /// lời để biết người nộp BỎ gì (vd gỡ NPP đã bỏ), không gỡ thứ người khác thêm lúc máy ngoại tuyến. null ⇒ không gửi.
  final Map<String, dynamic>? targetBase;

  MarketFormSubmissionModel({
    required this.configId,
    this.visitId,
    this.customerId,
    required this.answers,
    this.submitLat,
    this.submitLng,
    this.submitAddress,
    this.parentUuid,
    String? clientUuid,
    String? clientTime,
    this.isOfflineSync = false,
    this.queuedSeconds,
    this.clientBootId,
    this.localPhotoPaths,
    this.tokenFiles,
    this.schemaToken,
    this.outletFieldCodes,
    this.targetBase,
  })  : clientUuid = clientUuid ?? const Uuid().v4(),
        clientTime = clientTime ?? _formatIsoWithOffset(DateTime.now());

  /// Chuẩn hóa câu trả lời:
  /// - Loại bỏ các biến ngữ cảnh bắt đầu bằng '@' (như @customer.*) (§4)
  /// - Loại bỏ các trường thuộc nhóm trình bày (heading, divider, note) (§6)
  /// - Loại bỏ các trường đang ẩn nếu có `allowedCodes` (§5, §9)
  /// - Loại bỏ các giá trị rỗng (null, '', [], {})
  /// - Tự bọc trường ảnh thành mảng token `["<token>"]` nếu lỡ truyền chuỗi (§3)
  static Map<String, dynamic> sanitizeAnswers(
    Map<String, dynamic> rawAnswers, {
    Set<String> presentationCodes = const {},
    Set<String>? allowedCodes,
    Set<String>? imageCodes,
    Set<String> keepEmptyLists = const {},
  }) {
    final Map<String, dynamic> clean = {};

    rawAnswers.forEach((key, value) {
      if (key.startsWith('@')) return;
      if (presentationCodes.contains(key)) return;
      if (allowedCodes != null && !allowedCodes.contains(key)) return;
      if (value == null) return;
      if (value is String && value.trim().isEmpty) return;
      // Khối nhóm điền sẵn mà người dùng xoá HẾT thẻ ([keepEmptyLists], #27324) ⇒ gửi `[]` tường minh: máy chủ so với bản gốc để gỡ.
      if (value is List && value.isEmpty && !keepEmptyLists.contains(key)) return;
      if (value is Map) {
        if (value.isEmpty) return;
        // Kiểm tra nếu là ô vị trí hoặc map toàn null/rỗng
        final isAllNullOrEmpty = value.values.every((v) => v == null || (v is String && v.trim().isEmpty));
        if (isAllNullOrEmpty) return;

        // Nếu là map vị trí có chứa lat/lng hoặc address (§3)
        if (value.containsKey('lat') || value.containsKey('lng') || value.containsKey('address')) {
          final latVal = value['lat'];
          final lngVal = value['lng'];
          final addrVal = value['address']?.toString().trim();

          final numLat = latVal is num ? latVal : double.tryParse(latVal?.toString() ?? '');
          final numLng = lngVal is num ? lngVal : double.tryParse(lngVal?.toString() ?? '');

          if (numLat == null && numLng == null && (addrVal == null || addrVal.isEmpty)) {
            return; // Rỗng, bỏ qua (§3)
          }

          final numAccuracy = value['accuracy'] is num
              ? value['accuracy'] as num
              : double.tryParse(value['accuracy']?.toString() ?? '');

          final isMock = value['mock'] == true;

          final locationMap = <String, dynamic>{
            if (addrVal != null && addrVal.isNotEmpty) 'address': addrVal,
            if (numLat != null) 'lat': double.parse(numLat.toStringAsFixed(7)),
            if (numLng != null) 'lng': double.parse(numLng.toStringAsFixed(7)),
            if (numAccuracy != null) 'accuracy': double.parse(numAccuracy.toStringAsFixed(1)),
            'mock': isMock,
          };
          clean[key] = locationMap;
          return;
        }
      }

      // §3: LUÔN gửi mảng cho ô ảnh, kể cả khi chỉ có một ảnh: ["<token>"]
      if (imageCodes != null && imageCodes.contains(key)) {
        if (value is String) {
          clean[key] = [value];
          return;
        } else if (value is List) {
          final list = value.map((e) => e.toString()).where((s) => s.isNotEmpty).toList();
          if (list.isNotEmpty) {
            clean[key] = list;
          }
          return;
        }
      }

      clean[key] = value;
    });

    return clean;
  }

  static String _formatIsoWithOffset(DateTime dt) {
    final offset = dt.timeZoneOffset;
    final sign = offset.isNegative ? '-' : '+';
    final hours = offset.inHours.abs().toString().padLeft(2, '0');
    final minutes = (offset.inMinutes.abs() % 60).toString().padLeft(2, '0');
    final iso = dt.toIso8601String().split('.').first;
    return '$iso$sign$hours:$minutes';
  }

  factory MarketFormSubmissionModel.fromJson(Map<String, dynamic> json) {
    Map<String, List<String>>? parsedLocalPhotos;
    if (json['_local_photo_paths'] is Map) {
      final rawMap = json['_local_photo_paths'] as Map;
      parsedLocalPhotos = rawMap.map((k, v) => MapEntry(
            k.toString(),
            v is List ? v.map((e) => e.toString()).toList() : <String>[],
          ));
    }

    return MarketFormSubmissionModel(
      configId: json['config_id'] as int? ?? 0,
      visitId: json['visit_id'] as int?,
      customerId: (OutletContract.read(json, '_id') as num?)?.toInt(),
      answers: json['answers'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(json['answers'] as Map)
          : {},
      submitLat: (json['submit_lat'] as num?)?.toDouble(),
      submitLng: (json['submit_lng'] as num?)?.toDouble(),
      submitAddress: json['submit_address']?.toString(),
      parentUuid: json['parent_uuid']?.toString(),
      clientUuid: json['client_uuid']?.toString(),
      clientTime: json['client_time']?.toString(),
      isOfflineSync: json['is_offline_sync'] == true,
      queuedSeconds: json['queued_seconds'] as int?,
      clientBootId: json['client_boot_id']?.toString(),
      localPhotoPaths: parsedLocalPhotos,
      schemaToken: json['schema_token']?.toString(),
      targetBase: json['target_base'] is Map ? Map<String, dynamic>.from(json['target_base'] as Map) : null,
    );
  }

  Map<String, dynamic> toJson({bool includeInternal = false}) {
    final map = <String, dynamic>{
      'config_id': configId,
      if (visitId != null) 'visit_id': visitId,
      if (customerId != null) 'customer_id': customerId,
      if (parentUuid != null) 'parent_uuid': parentUuid,
      'answers': answers,
      if (submitLat != null) 'submit_lat': submitLat,
      if (submitLng != null) 'submit_lng': submitLng,
      if (submitAddress != null) 'submit_address': submitAddress,
      'client_uuid': clientUuid,
      'client_time': clientTime,
      'is_offline_sync': isOfflineSync,
      if (queuedSeconds != null) 'queued_seconds': queuedSeconds,
      if (clientBootId != null && clientBootId!.isNotEmpty) 'client_boot_id': clientBootId,
      if (schemaToken?.isNotEmpty ?? false) 'schema_token': schemaToken,
      if (targetBase != null) 'target_base': targetBase,
      if (includeInternal && localPhotoPaths != null) '_local_photo_paths': localPhotoPaths,
      if (includeInternal && (tokenFiles?.isNotEmpty ?? false)) '_token_files': tokenFiles,
      if (includeInternal && (outletFieldCodes?.isNotEmpty ?? false)) '_outlet_codes': outletFieldCodes,
    };
    return map;
  }
}

/// Kết quả trả về sau khi nộp biểu mẫu thành công
class MarketFormSubmitResult {
  final bool success;
  final String message;
  final int? submissionId;
  final bool isDuplicate; // §3: duplicate: true khi gửi lại cùng client_uuid

  const MarketFormSubmitResult({
    required this.success,
    required this.message,
    this.submissionId,
    this.isDuplicate = false,
  });

  factory MarketFormSubmitResult.fromJson(Map<String, dynamic> json) {
    int? id;
    bool duplicate = false;
    if (json['data'] is Map<String, dynamic>) {
      id = json['data']['id'] as int?;
      duplicate = json['data']['duplicate'] == true;
    }
    // §3 & §9: Gửi lại cùng client_uuid => server trả duplicate: true, app coi đây là thành công
    final isSuccess = json['success'] == true || duplicate;

    return MarketFormSubmitResult(
      success: isSuccess,
      message: json['message']?.toString() ?? 'Đã nộp biểu mẫu thành công',
      submissionId: id,
      isDuplicate: duplicate,
    );
  }
}

/// Chi tiết phiếu đã nộp trả về từ GET /dms/form-submissions/{id} (§4.3)
class MarketFormSubmissionDetailModel {
  final int id;
  final int configId;
  final int? visitId;
  final int? customerId;
  final Map<String, dynamic> answers;
  final Map<String, String> answerPhotos; // map token -> url xem công khai (§4.3)
  /// Tên LÚC NỘP của ô lấy từ danh mục (chọn từ danh mục, Tỉnh/thành, Xã/phường): `{mã ô: tên | [tên]}` — `answers`
  /// chỉ giữ id.
  final Map<String, dynamic> choiceLabels;
  final String? clientUuid;
  final String? createdAt;

  /// Nhóm trường lặp theo ẢNH CHỤP schema lúc nộp (`form_schema_snapshot`): mã nhóm → đặc tả — để in mỗi đối tượng một
  /// dòng đúng thứ tự ô con và NHÃN lựa chọn; rỗng khi phiếu không có nhóm / server không gửi ảnh chụp.
  final Map<String, RepeatGroupSpec> repeatGroups;

  /// Ô CÔNG THỨC theo ảnh chụp schema: mã ô → cấu hình định dạng (`null` = ô công thức thiếu biểu thức ⇒ dạng số mặc
  /// định); rỗng khi phiếu cũ không có ảnh chụp ⇒ màn xem in giá trị thô như trước.
  final Map<String, FormulaConfig?> formulas;

  const MarketFormSubmissionDetailModel({
    required this.id,
    required this.configId,
    this.visitId,
    this.customerId,
    required this.answers,
    this.answerPhotos = const {},
    this.choiceLabels = const {},
    this.clientUuid,
    this.createdAt,
    this.repeatGroups = const {},
    this.formulas = const {},
  });

  factory MarketFormSubmissionDetailModel.fromJson(Map<String, dynamic> json) {
    final snapshot = json['form_schema_snapshot'];
    final blocks = snapshot is Map<String, dynamic> ? MarketFormSchemaModel.fromJson(snapshot).blocks : const <MarketFormBlockModel>[];
    Map<String, String> photos = {};
    if (json['answer_photos'] is Map) {
      final rawPhotos = json['answer_photos'] as Map;
      rawPhotos.forEach((k, v) {
        if (k != null && v != null) {
          photos[k.toString()] = v.toString();
        }
      });
    }

    return MarketFormSubmissionDetailModel(
      id: (json['id'] as num?)?.toInt() ?? 0,
      configId: (json['config_id'] as num?)?.toInt() ?? 0,
      visitId: (json['visit_id'] as num?)?.toInt(),
      customerId: (OutletContract.read(json, '_id') as num?)?.toInt(),
      answers: json['answers'] is Map<String, dynamic>
          ? Map<String, dynamic>.from(json['answers'] as Map)
          : {},
      answerPhotos: photos,
      choiceLabels: json['choice_labels'] is Map ? Map<String, dynamic>.from(json['choice_labels'] as Map) : const {},
      clientUuid: json['client_uuid']?.toString(),
      createdAt: json['created_at']?.toString(),
      repeatGroups: {
        for (final b in blocks)
          if (b.resolved.inputType == 'group_table') b.resolved.code: b.resolved.toEntity().repeatGroup,
      },
      formulas: {
        for (final b in blocks)
          if (b.resolved.inputType.toLowerCase() == 'formula') b.resolved.code: b.resolved.toEntity().formula,
      },
    );
  }

  /// Chữ hiển thị của ô công thức [code] (số server đã tính + lưu, định dạng như form nhập); không phải ô công thức theo
  /// ảnh chụp / giá trị không phải số ⇒ `null` (màn xem in như cũ).
  String? formulaTextOf(String code, dynamic value) {
    if (!formulas.containsKey(code)) return null;
    final so = FormulaEvaluator.toNum(value);
    return so == null ? null : FormulaEvaluator.formatWith(so, formulas[code]);
  }

  /// Tên lúc nộp của ô [code] (nhiều lựa chọn nối bằng dấu phẩy), hoặc null nếu ô không lấy từ danh mục.
  String? choiceLabelOf(String code) {
    final v = choiceLabels[code];
    if (v is List) return v.isEmpty ? null : v.join(', ');
    return v?.toString();
  }

  /// §4.3 & §9: Trả về đường xem công khai nếu còn tồn tại, hoặc null nếu tệp đã mất
  String? getPhotoUrl(String token) {
    return answerPhotos[token];
  }

  /// §4.3 & §9: Token có trong answers mà vắng trong answer_photos nghĩa là tệp đã mất
  bool isPhotoMissing(String token) {
    return !answerPhotos.containsKey(token);
  }
}
