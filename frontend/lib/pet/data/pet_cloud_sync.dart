import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/foundation.dart' show debugPrint;

import '../../services/data_api_client.dart';
import '../models/pet_ledger_entry.dart';
import '../models/pet_state.dart';
import '../repositories/pet_repository.dart';
import 'pet_skill_video_source.dart';

/// 宠物状态云同步的传输接口（测试注入用）。
///
/// 存在意义是把「怎么发请求」与「怎么合并」分开：
/// [SyncedPetRepository] 的合并逻辑用假实现即可逐条验证，
/// 不用起网络也不用构造完整的 [DataApiClient]。
///
/// 2026-12-27 起它还承载**技能视频**的三个读端点（047）—— 见
/// [listSkillVideos] / [signSkillVideo] / [downloadSkillVideo]。
/// 放同一个接口的理由不是「都是 pet 开头的路径」，而是**测试注入面只该有一个**：
/// 播放层要能在不起网络、不构造完整 [DataApiClient] 的情况下被逐条验证。
abstract class PetCloudApi {
  /// 拉某学生的全部宠物状态 + 鱼干流水：`{studentId, states, ledger}`。
  Future<Map<String, dynamic>> fetchSync(String studentId);

  /// 整行 upsert 一只宠物的状态。
  Future<void> putState(Map<String, dynamic> body);

  /// 追加一笔鱼干流水（id 撞主键幂等忽略）。
  Future<void> putLedger(Map<String, dynamic> body);

  /// 服务端认为「哪些招有视频」：`{videos: [{skillId, petId, fileName, mimeType}]}`。
  ///
  /// ⚠️ 它与客户端的 [kSkillVideos] 是**同一份清单的两份抄件**
  /// （服务端 `src/routes/pet.js` 的 `SKILL_VIDEOS`）。这个接口存在的意义是
  /// **对账**：两边漂了，播放层能在这里发现并按服务端的来，而不是
  /// 拿着一个客户端独有的 id 去请求、换一个 404 回来。
  Future<List<PetSkillVideoSource>> listSkillVideos(String studentId);

  /// 签一个**客户端直读**位置（对象存储）。
  ///
  /// 返回 null = 这条路在本部署上不存在（`IMAGE_DRIVER=fs`），
  /// 调用方该走 [downloadSkillVideo] —— **那不是故障**。
  /// 抛 [DataApiException] 时同理：`details['reason']` 区分
  /// 「直读不支持」与「视频还没上传」，但两者的处置都是退字节那条路。
  Future<({String url, Map<String, String> headers})?> signSkillVideo(
      String studentId, int skillId);

  /// 取一段视频的全部字节（`GET /data/pet/skill-video/file`，raw）。
  ///
  /// 这是直读不可用时的**唯一兜底**，也是本机缓存未命中时会走的路。
  /// 技能视频 2.6~5.0MB，全部在函数计算 32 MiB 响应上限之内。
  Future<Uint8List> downloadSkillVideo(String studentId, int skillId);

  /// 把一次技能视频失败原因报给服务端日志（`POST /data/pet/skill-video/diagnostic`）。
  ///
  /// 诊断用，不落库：鸿蒙/卓易通真机拿不到 logcat，客户端 `debugPrint`
  /// 只有经这条路才看得见。调用方必须吞掉它的一切异常 —— 上报失败不能
  /// 把「视频播不了」变成「页面报错」。
  Future<void> reportSkillVideoDiagnostic({
    required String studentId,
    required int skillId,
    required String stage,
    required String reason,
  });
}

/// [PetCloudApi] 的真实实现：走数据服务 `/data/pet/*`（046 状态同步、047 技能视频）。
class HttpPetCloudApi implements PetCloudApi {
  HttpPetCloudApi(this._api);

  final DataApiClient _api;

  /// 技能视频直读的超时。
  ///
  /// 比照片那条（`config.imageTimeout`，默认 20 秒）**更长**：视频 2.6~5.0MB，
  /// 而这条请求要穿过函数计算。20 秒在弱网下会先把连接掐断，
  /// 症状是「点了没反应」—— 与「视频没了」长得一模一样。
  static const Duration _skillVideoTimeout = Duration(seconds: 60);

  @override
  Future<Map<String, dynamic>> fetchSync(String studentId) =>
      _api.getJsonFresh('/data/pet/sync', query: {'studentId': studentId});

  @override
  Future<void> putState(Map<String, dynamic> body) async {
    await _api.putJson('/data/pet/state', body: body);
  }

  @override
  Future<void> putLedger(Map<String, dynamic> body) async {
    await _api.postJson('/data/pet/ledger', body: body);
  }

  @override
  Future<List<PetSkillVideoSource>> listSkillVideos(String studentId) async {
    final data = await _api.getJsonFresh(
      '/data/pet/skill-videos',
      query: {'studentId': studentId},
    );
    final raw = data['videos'];
    if (raw is! List) return const <PetSkillVideoSource>[];
    final out = <PetSkillVideoSource>[];
    for (final row in raw) {
      if (row is! Map) continue;
      final skillId = row['skillId'];
      final fileName = row['fileName'];
      if (skillId is! int || fileName is! String || fileName.isEmpty) continue;
      out.add(PetSkillVideoSource(
        skillId: skillId,
        petId: '${row['petId'] ?? ''}',
        fileName: fileName,
      ));
    }
    return out;
  }

  @override
  Future<({String url, Map<String, String> headers})?> signSkillVideo(
      String studentId, int skillId) async {
    final data = await _api.getJson(
      '/data/pet/skill-video/sign',
      query: {'studentId': studentId, 'skillId': skillId},
    );
    final url = (data['readUrl'] as String?) ?? '';
    final raw = data['headers'];
    if (url.isEmpty || raw is! Map) return null;
    // ⚠️ 一个头都不能挑、不能改 —— 改动的表现是 SignatureDoesNotMatch，
    // 而那个错误看起来像密钥配错了（与上传侧同一条规矩）。
    final headers = <String, String>{
      for (final e in raw.entries)
        if (e.value != null) '${e.key}': '${e.value}',
    };
    if (headers.isEmpty) return null;
    return (url: url, headers: headers);
  }

  @override
  Future<Uint8List> downloadSkillVideo(String studentId, int skillId) =>
      _api.downloadBytes(
        '/data/pet/skill-video/file',
        query: {'studentId': studentId, 'skillId': skillId},
        accept: 'video/mp4',
        timeout: _skillVideoTimeout,
        what: '技能视频',
      );

  @override
  Future<void> reportSkillVideoDiagnostic({
    required String studentId,
    required int skillId,
    required String stage,
    required String reason,
  }) =>
      _api.postJson('/data/pet/skill-video/diagnostic', body: {
        'studentId': studentId,
        'skillId': skillId,
        'stage': stage,
        'reason': reason,
      });
}

/// 本地 SQLite 缓存 + 云端为唯一真值的宠物仓储（2026-12-26 v40 改）。
///
/// ## 口径
///
/// 云端（`/data/pet/sync`）是账号唯一真值，本地只做缓存：
/// · 读路径：透传本地缓存；每次 [pullIntoLocal] 成功后**整体替换**
///   某学生的本地 `pet_state` / `pet_ledger` —— 云端没有的行（多台手机
///   各自本地数据互相串出来的脏行）直接消失，不再「本地独有补推上云」；
/// · 写路径：本地先落再 `unawaited` 推云端（离线可用；失败只打日志，
///   下一次拉取以云端为准）；
/// · 升级清空：本地库 v40 迁移一次性清掉旧 `pet_state` / `pet_ledger`，
///   随后 `init` 拉云端重建。
///
/// 这样同一账号换台手机、覆盖安装、重装，看到的两只萌宠及其数值都一致。
/// 纯本地模式（`api` 为 null / 取不到）下所有同步方法都是空操作。
class SyncedPetRepository implements PetRepository {
  SyncedPetRepository(this._local, {this.api});

  final PetRepository _local;

  /// 取当前云端接口；返回 null = 纯本地模式（所有同步为空操作）。
  final PetCloudApi? Function()? api;

  @override
  Future<PetState?> queryPetState(String studentId, {String? petId}) =>
      _local.queryPetState(studentId, petId: petId);

  @override
  Future<List<PetState>> queryAllPetStates(String studentId) =>
      _local.queryAllPetStates(studentId);

  @override
  Future<List<PetLedgerEntry>> queryPetLedger(String studentId) =>
      _local.queryPetLedger(studentId);

  @override
  Future<void> savePetState(PetState state) async {
    await _local.savePetState(state);
    final api = this.api?.call();
    if (api == null) return;
    unawaited(_pushState(api, state));
  }

  @override
  Future<bool> insertPetLedger(PetLedgerEntry entry) async {
    final inserted = await _local.insertPetLedger(entry);
    final api = this.api?.call();
    if (api == null) return inserted;
    unawaited(_pushLedger(api, entry));
    return inserted;
  }

  @override
  Future<void> replacePetData(String studentId, List<PetState> states,
          List<PetLedgerEntry> entries) =>
      _local.replacePetData(studentId, states, entries);

  /// 启动时用云端数据整体替换本地缓存（云端 = 账号唯一真值）。
  ///
  /// 返回 true = 已按云端同步完（或无云端、纯本地模式）；false = 拉取
  /// 失败（断网/未登录/服务端未迁移），本地保持现状，稍后再试。
  /// 任何失败都只打日志、不抛异常 —— 宠物功能不能因同步失败不可用。
  Future<bool> pullIntoLocal(String studentId) async {
    final api = this.api?.call();
    if (api == null || studentId.isEmpty) return true;

    final Map<String, dynamic> data;
    try {
      data = await api.fetchSync(studentId);
    } catch (e) {
      debugPrint('[pet-sync] 拉取失败（保持本地缓存）: $e');
      return false;
    }

    final cloudStates = <PetState>[];
    final rawStates = data['states'];
    if (rawStates is List) {
      for (final row in rawStates) {
        if (row is Map) {
          cloudStates.add(PetState.fromMap(Map<String, dynamic>.from(row)));
        }
      }
    }
    final cloudLedger = <PetLedgerEntry>[];
    final rawLedger = data['ledger'];
    if (rawLedger is List) {
      for (final row in rawLedger) {
        if (row is Map) {
          cloudLedger.add(PetLedgerEntry.fromMap(Map<String, dynamic>.from(row)));
        }
      }
    }

    try {
      // 云端为准：本地该学生的旧行（含云端没有的脏行）全部清掉再写云端行。
      // 不再补推本地独有行 —— 那正是多台手机互相覆盖、列表信息乱的源头。
      await _local.replacePetData(studentId, cloudStates, cloudLedger);
      return true;
    } catch (e) {
      debugPrint('[pet-sync] 写入本地缓存失败（保持本地现状）: $e');
      return false;
    }
  }

  Future<void> _pushState(PetCloudApi api, PetState state) async {
    try {
      await api.putState(state.toMap());
    } catch (e) {
      debugPrint('[pet-sync] 上传宠物状态失败（本地已保存）: $e');
    }
  }

  Future<void> _pushLedger(PetCloudApi api, PetLedgerEntry entry) async {
    try {
      await api.putLedger(entry.toMap());
    } catch (e) {
      debugPrint('[pet-sync] 上传鱼干流水失败（本地已保存）: $e');
    }
  }
}
