import 'dart:io';
import 'package:dio/dio.dart';
import '../../../../core/errors/app_exceptions.dart';
import '../../../../core/network/api_client.dart';
import '../../../../core/utils/image_upload_helper.dart';
import '../models/form_photo_model.dart';
import '../models/market_form_model.dart';
import '../models/market_form_submission_model.dart';
import '../../../../core/network/outlet_contract.dart';

/// Gợi ý của một biểu mẫu: giá trị theo mã ô + câu trả lời tự điền theo (mã ô, giá trị).
typedef FormSuggestions = ({
  Map<String, List<String>> fields,
  Map<String, Map<String, Map<String, dynamic>>> fills,
});

class FormsApiService {
  final ApiClient _apiClient;

  FormsApiService(this._apiClient);

  /// Lấy danh sách biểu mẫu còn hiệu lực theo đặc tả §1:
  /// GET /dms/forms/available?kind=survey&outlet_id=8338
  /// GET /dms/forms/available?kind=collect
  Future<List<MarketFormConfigModel>> getAvailableForms({
    required String kind,
    int? customerId,
  }) async {
    final Map<String, dynamic> queryParams = {
      'kind': kind,
      // Báo máy chủ app hiểu điền sẵn KHỐI NHÓM LẶP (dòng kèm `line_id` — sửa / xoá dòng điền sẵn, có hoàn tác; #27324). App cũ không gửi
      // ⇒ máy chủ không điền sẵn khối nhóm.
      'group_prefill': 1,
    };
    if (customerId != null) {
      queryParams['outlet_id'] = customerId;
    }

    final queryStr = queryParams.entries
        .map((e) => '${e.key}=${Uri.encodeComponent(e.value.toString())}')
        .join('&');

    final response = await _apiClient.get('/dms/forms/available?$queryStr');

    List<dynamic> items = [];
    if (response is Map<String, dynamic>) {
      if (response['data'] is List) {
        items = response['data'] as List;
      }
    } else if (response is List) {
      items = response;
    }

    return items
        .whereType<Map<String, dynamic>>()
        .map((item) => MarketFormConfigModel.fromJson(item))
        .toList();
  }

  /// Tải 1 tấm ảnh lên nhận token 32-hex theo đặc tả §2:
  /// POST /dms/form-photos
  /// Header: Authorization: Bearer `<token>`
  /// Multipart: file, tối đa 10 MB, định dạng jpg, jpeg, png, gif, webp, bmp
  Future<FormPhotoModel> uploadPhoto(File file) async {
    final preparedFile = await ImageUploadHelper.prepareImageForUpload(file);
    final fileName = ImageUploadHelper.getValidFileName(preparedFile.path);

    final formData = FormData.fromMap({
      'file': await MultipartFile.fromFile(
        preparedFile.path,
        filename: fileName,
      ),
    });

    final response = await _apiClient.postMultipart(
      '/dms/form-photos',
      formData: formData,
    ).whenComplete(() => ImageUploadHelper.discardPrepared(source: file, prepared: preparedFile));

    if (response is Map<String, dynamic>) {
      final data = response['data'];
      if (data is Map<String, dynamic>) {
        return FormPhotoModel.fromJson(data);
      }
    }

    throw AppException('Phản hồi tải ảnh biểu mẫu không hợp lệ từ máy chủ');
  }

  /// Nộp phiếu biểu mẫu thị trường theo đặc tả §2:
  /// POST /dms/form-submissions
  Future<MarketFormSubmitResult> submitForm(MarketFormSubmissionModel submission) async {
    final response = await _apiClient.post(
      '/dms/form-submissions',
      data: OutletContract.toWire(submission.toJson()),
    );

    if (response is Map<String, dynamic>) {
      return MarketFormSubmitResult.fromJson(response);
    }

    return const MarketFormSubmitResult(
      success: true,
      message: 'Đã nộp phiếu biểu mẫu thành công.',
    );
  }

  /// Gợi ý từ các phiếu đã nộp của mọi ô bật `suggest_from_history` trong biểu mẫu:
  /// GET /dms/form-submissions/suggest?form_id= → `{data: {fields: {mã ô: [giá trị…]}, fills: {mã ô: {giá trị: {câu trả lời}}}}}`.
  /// `fills` (chốt 24/11/2026): câu trả lời (đã bỏ ảnh / tệp) của phiếu mới nhất mang giá trị đó — chọn gợi ý thì tự điền cả
  /// phiếu; server cũ không gửi ⇒ rỗng.
  Future<FormSuggestions> getSuggestions(int formId) async {
    final response = await _apiClient.get('/dms/form-submissions/suggest?form_id=$formId');
    final data = response is Map ? response['data'] : null;
    final fields = data is Map ? data['fields'] : null;
    final fills = data is Map ? data['fills'] : null;

    return (
      fields: {
        if (fields is Map)
          for (final e in fields.entries)
            if (e.value is List) '${e.key}': [for (final v in e.value as List) if (v is String) v],
      },
      fills: {
        if (fills is Map)
          for (final e in fills.entries)
            if (e.value is Map)
              '${e.key}': {
                for (final f in (e.value as Map).entries)
                  if (f.value is Map) '${f.key}': Map<String, dynamic>.from(f.value as Map),
              },
      },
    );
  }

  /// Xem lại chi tiết phiếu đã nộp kèm khoá answer_photos theo đặc tả §4.3:
  /// GET /dms/form-submissions/{id}
  Future<MarketFormSubmissionDetailModel> getSubmissionDetail(int id) async {
    final response = await _apiClient.get('/dms/form-submissions/$id');

    if (response is Map<String, dynamic>) {
      final data = response['data'] ?? response;
      if (data is Map<String, dynamic>) {
        return MarketFormSubmissionDetailModel.fromJson(data);
      }
    }

    throw AppException('Không tìm thấy thông tin phiếu');
  }
}
