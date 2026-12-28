import 'dart:io';
import '../../domain/entities/position_declaration_entity.dart';
import '../../domain/entities/position_reason_entity.dart';

enum PositionDeclarationStatus {
  initial,
  loading,
  submitting,
  success,
  error,
}

class PositionDeclarationState {
  final PositionDeclarationStatus status;
  final List<PositionReasonEntity> reasons;
  final PositionReasonEntity? selectedReason;

  /// Điểm bán liên quan — chỉ dùng khi lý do đòi ([PositionReasonEntity.requiresOutlet]).
  final int? outletId;
  final List<File> photos;
  final double? lat;
  final double? lng;
  final double? accuracyM;
  final String? address;
  final bool isMockLocation;
  final bool isFetchingLocation;
  final String? errorMessage;
  final String? successMessage;
  final PositionDeclarationEntity? lastSubmitted;
  final List<PositionDeclarationEntity> history;
  final bool isLoadingHistory;

  const PositionDeclarationState({
    this.status = PositionDeclarationStatus.initial,
    this.reasons = const [],
    this.selectedReason,
    this.outletId,
    this.photos = const [],
    this.lat,
    this.lng,
    this.accuracyM,
    this.address,
    this.isMockLocation = false,
    this.isFetchingLocation = false,
    this.errorMessage,
    this.successMessage,
    this.lastSubmitted,
    this.history = const [],
    this.isLoadingHistory = false,
  });

  bool get canSubmit =>
      selectedReason != null &&
      lat != null &&
      lng != null &&
      status != PositionDeclarationStatus.submitting;

  PositionDeclarationState copyWith({
    PositionDeclarationStatus? status,
    List<PositionReasonEntity>? reasons,
    PositionReasonEntity? selectedReason,
    bool clearSelectedReason = false,
    int? outletId,
    bool clearOutlet = false,
    List<File>? photos,
    bool clearLocation = false,
    double? lat,
    double? lng,
    double? accuracyM,
    String? address,
    bool? isMockLocation,
    bool? isFetchingLocation,
    String? errorMessage,
    String? successMessage,
    PositionDeclarationEntity? lastSubmitted,
    List<PositionDeclarationEntity>? history,
    bool? isLoadingHistory,
  }) {
    return PositionDeclarationState(
      status: status ?? this.status,
      reasons: reasons ?? this.reasons,
      selectedReason:
          clearSelectedReason ? null : (selectedReason ?? this.selectedReason),
      outletId: clearOutlet ? null : (outletId ?? this.outletId),
      photos: photos ?? this.photos,
      lat: clearLocation ? null : (lat ?? this.lat),
      lng: clearLocation ? null : (lng ?? this.lng),
      accuracyM: clearLocation ? null : (accuracyM ?? this.accuracyM),
      address: clearLocation ? null : (address ?? this.address),
      isMockLocation: isMockLocation ?? this.isMockLocation,
      isFetchingLocation: isFetchingLocation ?? this.isFetchingLocation,
      errorMessage: errorMessage,
      successMessage: successMessage,
      lastSubmitted: lastSubmitted ?? this.lastSubmitted,
      history: history ?? this.history,
      isLoadingHistory: isLoadingHistory ?? this.isLoadingHistory,
    );
  }
}
