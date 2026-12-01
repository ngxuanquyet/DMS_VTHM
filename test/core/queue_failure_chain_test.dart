import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:vthm_dms/core/sync/queue_failure_chain.dart';

/// Chuỗi lỗi máy chủ của mục con chặn check-out (ảnh / phiếu) — chuyển từ test vật tư cũ khi gỡ tính năng vật tư
/// (01/12/2026); hàm dùng chung cho ảnh / phiếu của lượt nên vẫn giữ.
void main() {
  group('chuỗi lỗi máy chủ của mục hàng đợi', () {
    final basePayload = jsonEncode({'visit_id': 5, 'config_id': 1});
    const t0 = 1_000_000_000;
    const minute = 60 * 1000;

    (String, bool) failN(String p, int n, {required int startMs, int stepMs = 1000}) {
      var cur = p;
      var stop = false;
      for (var i = 0; i < n; i++) {
        (cur, stop) = recordQueueServerFailure(cur, serverError: true, nowMs: startMs + i * stepMs);
      }
      return (cur, stop);
    }

    test('đủ số lần nhưng CHƯA đủ 30 phút (ép đồng bộ liên tục lúc API 502) ⇒ chưa tới trần', () {
      final (p, stop) = failN(basePayload, queueMaxServerFailures + 5, startMs: t0);
      expect(stop, isFalse);
      expect(queueServerFailures(p), queueMaxServerFailures + 5);
      expect(jsonDecode(p)['visit_id'], 5, reason: 'payload còn nguyên');
    });

    test('đủ 30 phút nhưng CHƯA đủ số lần ⇒ chưa tới trần; đủ CẢ HAI ⇒ tới trần', () {
      var (p, stop) = failN(basePayload, queueMaxServerFailures - 1, startMs: t0, stepMs: 4 * minute);
      expect(queueServerFailures(p), queueMaxServerFailures - 1);
      expect(stop, isFalse);
      (p, stop) = recordQueueServerFailure(p, serverError: true, nowMs: t0 + 36 * minute);
      expect(stop, isTrue);
      expect(serverFailureChainExhausted(p), isTrue);
      expect(serverFailureChainExhausted(p, nowMs: t0 + 36 * minute + queueServerFailureChainGap.inMilliseconds + 1),
          isFalse,
          reason: 'chuỗi đã nguội');
    });

    test('khoảng nghỉ dài giữa hai lỗi (ngoại tuyến / tắt máy) ⇒ chuỗi mới', () {
      final (p, _) = failN(basePayload, 2, startMs: t0);
      final (p2, stop) = failN(p, queueMaxServerFailures - 2, startMs: t0 + 300 * minute, stepMs: 5000);
      expect(stop, isFalse);
      expect(queueServerFailures(p2), queueMaxServerFailures - 2, reason: 'chuỗi cũ bị cắt');
      expect(jsonDecode(p2)['_server_failure_first_ms'], t0 + 300 * minute);
      expect(queueServerFailureChainGap > const Duration(minutes: 5), isTrue, reason: 'lớn hơn trần lịch thử lại');
    });

    test('lỗi mạng xen giữa ⇒ cắt chuỗi, đếm lại từ đầu (cả mốc lỗi đầu)', () {
      var (p, _) = failN(basePayload, queueMaxServerFailures - 1, startMs: t0);
      (p, _) = recordQueueServerFailure(p, serverError: false, nowMs: t0 + 31 * minute);
      expect(queueServerFailures(p), 0);
      expect(jsonDecode(p).containsKey('_server_failure_first_ms'), isFalse);
      final (p2, stop) = recordQueueServerFailure(p, serverError: true, nowMs: t0 + 32 * minute);
      expect(stop, isFalse);
      expect(jsonDecode(p2)['_server_failure_first_ms'], t0 + 32 * minute);
      expect(recordQueueServerFailure(basePayload, serverError: false, nowMs: t0).$1, basePayload);
      expect(recordQueueServerFailure('{hỏng', serverError: true, nowMs: t0), ('{hỏng', false));
    });

    test('payload từ bản app trước (có mốc đầu, thiếu mốc gần nhất) ⇒ chuỗi mới', () {
      final old = jsonEncode({
        ...jsonDecode(basePayload) as Map<String, dynamic>,
        '_server_failures': queueMaxServerFailures - 1,
        '_server_failure_first_ms': t0,
      });
      final (p, stop) = recordQueueServerFailure(old, serverError: true, nowMs: t0 + 300 * minute);
      expect(stop, isFalse);
      expect(queueServerFailures(p), 1);
      expect(jsonDecode(p)['_server_failure_last_ms'], t0 + 300 * minute);
    });

    test('trần có giới hạn hợp lý', () {
      expect(queueMaxServerFailures, inInclusiveRange(3, 20));
      expect(queueServerGiveUpAfter.inMinutes, inInclusiveRange(10, 120));
      expect(visitChildFlushTimeout.inSeconds, inInclusiveRange(5, 60));
    });
  });
}
