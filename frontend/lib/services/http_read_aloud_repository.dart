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
  Future<bool> saveReadAloudLog(ReadAloudLog log) async {
    // 积分由服务端按 duration_sec 复算，这里传的是家长设置的基础分，
    // 不是客户端算好的最终分 —— 客户端算分等于把积分系统关掉。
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
    });
    return r['saved'] == true;
  }

  @override
  Future<List<ReadAloudLog>> queryReadAloudLogs(String studentId) async {
    final items = await _api.getItems('/data/read-aloud/logs');
    return items.map(ReadAloudLog.fromJson).toList();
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
