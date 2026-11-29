import 'dart:typed_data';

import '../models/read_aloud_model.dart';
import '../repositories/read_aloud_repository.dart';
import 'data_api_client.dart';
import 'data_row_values.dart';

/// 朗读打卡的**服务端实现**。
///
/// 家长与孩子是两个账号、常常两台设备，记录只放本地永远对不上 ——
/// 所以这一份数据一开始就走云端，本地实现只作为离线兜底。
class HttpReadAloudRepository implements ReadAloudRepository {
  HttpReadAloudRepository(this._api);

  final DataApiClient _api;

  @override
  Future<ReadAloudSaveResult> saveReadAloudLog(ReadAloudLog log) async {
    // 积分由服务端按 duration_sec 复算并做**每日封顶**，
    // 这里传的是家长设置的基础分，不是客户端算好的最终分 ——
    // 客户端算分等于把积分系统关掉。
    final r = await _api.postJson('/data/read-aloud/save', body: {
      'studentId': log.studentId,
      'id': log.id,
      'subject': log.subject,
      'materialType': log.materialType,
      'materialId': log.materialId,
      'materialTitle': log.materialTitle,
      'durationSec': log.durationSec,
      'basePoints': log.basePoints,
      'startedAt': utcTimeText(DateTime.parse(log.startedAt)),
      'dedupeKey': log.dedupeKey,
      // 服务端会校验这个键确实落在本学生的目录下；空串 = 这次没有音频。
      'audioKey': log.remoteKey,
      'audioMime': log.remoteKey.isEmpty ? '' : kReadAloudAudioMime,
    });
    return ReadAloudSaveResult(
      saved: r['saved'] == true,
      // 顺序很重要：points 是**服务端封顶后**的值，优先用它。
      points: (r['points'] as num?)?.toInt() ?? 0,
      duplicated: r['duplicated'] == true,
      dailyCap: (r['dailyCap'] as num?)?.toInt() ?? 0,
    );
  }

  @override
  Future<List<ReadAloudLog>> queryReadAloudLogs(String studentId) async {
    final items = await _api.getItems(
      '/data/read-aloud/logs',
      // 家长有多个孩子时必须下推：不传就是「所有可见孩子」混在一起，
      // 方块上的「今天读了 2 次」会变成大宝一次、二宝一次。
      query: {if (studentId.isNotEmpty) 'studentId': studentId},
    );
    return items.map(ReadAloudLog.fromJson).toList();
  }

  @override
  Future<bool> deleteReadAloudLog(String id) async {
    final r = await _api.postJson(
      '/data/read-aloud/delete',
      body: {'id': id},
    );
    return r['deleted'] == true;
  }

  @override
  Future<String> uploadReadAloudAudio({
    required String studentId,
    required Uint8List bytes,
    required String mimeType,
  }) async {
    final r = await _api.uploadBytes(
      '/data/read-aloud/audio',
      bytes: bytes,
      contentType: mimeType,
      query: {'studentId': studentId, 'mimeType': mimeType},
    );
    return r['storageKey'] as String? ?? '';
  }

  @override
  Future<Uint8List?> downloadReadAloudAudio(String logId) async {
    try {
      return await _api.downloadBytes(
        '/data/read-aloud/audio',
        query: {'id': logId},
      );
    } catch (_) {
      // 取不到就是「这段听不了」：接口那层已经把 404 / 无录音 / 网络问题
      // 分开了，这里统一收敛成 null，界面按「没有可播放的录音」呈现。
      return null;
    }
  }

  /// 已导入的朗读素材。ima 未开通时服务端回空列表（不是错误）。
  Future<List<ReadAloudMaterial>> queryMaterials(String subject) async {
    final items = await _api.getItems(
      '/data/read-aloud/materials',
      query: {'subject': subject},
    );
    return items.map(ReadAloudMaterial.fromJson).toList();
  }
}
