import '../../core/api/api_client.dart';
import 'platform_repository.dart';

/// NFC checkpoints, timeline, disputes — wraps [PlatformRepository].
class FulfillmentRepository {
  FulfillmentRepository({ApiClient? apiClient})
      : _platform = PlatformRepository(apiClient: apiClient);

  final PlatformRepository _platform;

  Future<Map<String, dynamic>> getTimeline(String publicId) =>
      _platform.getTrackingTimeline(publicId);

  Future<Map<String, dynamic>> confirmNfc({
    required String deliveryId,
    required int checkpoint,
    String? deviceId,
    double? gpsLat,
    double? gpsLng,
    String? paymentIntentId,
  }) =>
      _platform.confirmNfcCheckpoint(
        deliveryId: deliveryId,
        checkpoint: checkpoint,
        deviceId: deviceId,
        gpsLat: gpsLat,
        gpsLng: gpsLng,
        paymentIntentId: paymentIntentId,
      );

  Future<Map<String, dynamic>> openDispute({
    required String deliveryId,
    required String reason,
  }) =>
      _platform.openDispute(deliveryId: deliveryId, reason: reason);

  Future<Map<String, dynamic>> refuseHandoff({
    required String deliveryId,
    required String reason,
    String? note,
  }) =>
      _platform.refuseHandoff(
        deliveryId: deliveryId,
        reason: reason,
        note: note,
      );

  Future<Map<String, dynamic>> getOpenDispute(String deliveryId) =>
      _platform.getOpenDispute(deliveryId);

  Future<List<Map<String, dynamic>>> listNfcCheckpoints(String deliveryId) =>
      _platform.listNfcCheckpoints(deliveryId);

  Future<Map<String, dynamic>> getHandoverOtp({
    required String deliveryId,
    required String handoverType,
  }) =>
      _platform.getHandoverOtp(
        deliveryId: deliveryId,
        handoverType: handoverType,
      );

  Future<Map<String, dynamic>> resendHandoverOtp({
    required String deliveryId,
    required String handoverType,
  }) =>
      _platform.resendHandoverOtp(
        deliveryId: deliveryId,
        handoverType: handoverType,
      );

  Future<Map<String, dynamic>> confirmHandoverOtp({
    required String deliveryId,
    required String handoverType,
    required String code,
    double? gpsLat,
    double? gpsLng,
  }) =>
      _platform.confirmHandoverOtp(
        deliveryId: deliveryId,
        handoverType: handoverType,
        code: code,
        gpsLat: gpsLat,
        gpsLng: gpsLng,
      );
}
