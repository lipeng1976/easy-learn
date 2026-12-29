import 'dart:typed_data';

import 'package:easy_learn_app/pet/data/pet_cloud_sync.dart';
import 'package:easy_learn_app/pet/data/pet_skill_video_source.dart';
import 'package:easy_learn_app/pet/domain/event_bus.dart';
import 'package:easy_learn_app/pet/domain/pet_controller.dart';
import 'package:easy_learn_app/pet/domain/points_ledger.dart';
import 'package:easy_learn_app/pet/models/pet_ledger_entry.dart';
import 'package:easy_learn_app/pet/models/pet_state.dart';
import 'package:easy_learn_app/pet/repositories/pet_repository.dart';
import 'package:flutter_test/flutter_test.dart';

/// 萌宠状态云同步判据（2026-12-26，v40 起云端为唯一真值）。
///
/// 背景：pet_state / pet_ledger 原先只存本机 SQLite，同账号换台手机或覆盖
/// 安装就显示「未领养」，领养扣的积分却已经在云端扣了。现在云端是账号
/// 唯一真值，本地只做缓存（v40 升级清空重建）。这里钉住：
///   1. 云端有行/流水 → 拉下来整体替换本地缓存（换机/重装能看到已领养）；
///   2. 云端为空 → 本地缓存清空（不再把本地旧数据补推上云）；
///   3. 云端没有的本地脏行 → 被清掉，不推上云（多机互串的根因）；
///   4. 本地写 → 云端镜像推送；
///   5. 网络失败静默保持本地，不影响宠物功能；
///   6. 没有云端（纯本地）时全部空操作；
///   7. `ensureLoaded`：reset（登出复位）后同一学生能重新加载，
///      不会再卡在「未领养」直到杀进程。
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const sid = 's1';

  group('SyncedPetRepository', () {
    test('云端有行/流水 → 拉下来整体替换本地缓存', () async {
      final local = _MemPetRepo();
      final cloud = _FakeCloudApi();
      cloud.states['$sid/cat'] = const PetState(
        studentId: sid, petId: 'cat', adopted: true, petName: '猫玲薇',
        intimacy: 12,
      ).toMap();
      cloud.ledger['pf_1'] = {
        'id': 'pf_1', 'studentId': sid, 'type': 'feed', 'wallet': 'fish',
        'amount': -5, 'fromWallet': null, 'toWallet': null, 'rate': null,
        'dailyQuotaUsed': 0, 'createdAt': '2026-12-26T08:00:00.000',
      };
      final repo = SyncedPetRepository(local, api: () => cloud);

      await repo.pullIntoLocal(sid);

      final states = await local.queryAllPetStates(sid);
      expect(states.length, 1, reason: '云端行必须落进本地');
      expect(states.single.adopted, isTrue);
      expect(states.single.petName, '猫玲薇');
      expect(states.single.intimacy, 12);
      final ledger = await local.queryPetLedger(sid);
      expect(ledger.map((e) => e.id), ['pf_1']);
      expect(ledger.single.amount, -5);
      expect(cloud.states.length, 1, reason: '云端已有的行不该重复推');
      expect(cloud.ledger.length, 1);
    });

    test('云端为空、本地有行 → 本地缓存清空，不补推上云（云端唯一真值）', () async {
      final local = _MemPetRepo();
      final cloud = _FakeCloudApi();
      await local.savePetState(const PetState(
        studentId: sid, petId: 'cat', adopted: true, petName: '猫玲薇',
      ));
      await local.insertPetLedger(const PetLedgerEntry(
        id: 'pf_local', studentId: sid, type: 'welcome', wallet: 'fish',
        amount: 300, toWallet: 'fish', createdAt: '2026-12-25T10:00:00.000',
      ));
      final repo = SyncedPetRepository(local, api: () => cloud);

      final ok = await repo.pullIntoLocal(sid);

      expect(ok, isTrue);
      expect(await local.queryAllPetStates(sid), isEmpty,
          reason: '云端为空时本地旧数据必须清掉，不能再把本地当账号数据');
      expect(await local.queryPetLedger(sid), isEmpty);
      expect(cloud.states, isEmpty, reason: '绝不能把本地数据补推污染云端');
      expect(cloud.ledger, isEmpty);
    });

    test('云端行整体替换本地：本地独有的脏行被清掉，不推上云', () async {
      final local = _MemPetRepo();
      final cloud = _FakeCloudApi();
      await local.savePetState(const PetState(
        studentId: sid, petId: 'cat', adopted: true, petName: '旧名',
      ));
      await local.savePetState(const PetState(
        studentId: sid, petId: 'ghost', adopted: true, petName: '脏行',
      ));
      cloud.states['$sid/cat'] = const PetState(
        studentId: sid, petId: 'cat', adopted: true, petName: '猫玲薇',
        intimacy: 9,
      ).toMap();
      final repo = SyncedPetRepository(local, api: () => cloud);

      await repo.pullIntoLocal(sid);

      final states = await local.queryAllPetStates(sid);
      expect(states.map((s) => s.petId), ['cat'],
          reason: '云端没有的 ghost 行必须被清掉');
      final cat = states.single;
      expect(cat.petName, '猫玲薇', reason: '云端是账号真值，覆盖本地旧名');
      expect(cat.intimacy, 9);
      expect(cloud.states.containsKey('$sid/ghost'), isFalse,
          reason: '本地脏行不得再推上云');
      expect(cloud.states['$sid/cat']!['intimacy'], 9);
    });

    test('拉取失败（断网/未登录/服务端未迁移）静默保持本地，不抛', () async {
      final local = _MemPetRepo();
      final cloud = _FakeCloudApi()..failFetch = true;
      await local.savePetState(const PetState(
        studentId: sid, petId: 'cat', adopted: true, petName: '猫玲薇',
      ));
      final repo = SyncedPetRepository(local, api: () => cloud);

      await repo.pullIntoLocal(sid); // 不应抛

      final states = await local.queryAllPetStates(sid);
      expect(states.single.adopted, isTrue, reason: '同步失败不能动本地真值');
    });

    test('本地写 → 同步推送云端；无云端时纯本地照常', () async {
      final local = _MemPetRepo();
      final cloud = _FakeCloudApi();
      final repo = SyncedPetRepository(local, api: () => cloud);

      await repo.savePetState(const PetState(
        studentId: sid, petId: 'cat', adopted: true, petName: '猫玲薇',
      ));
      final inserted = await repo.insertPetLedger(const PetLedgerEntry(
        id: 'pf_w', studentId: sid, type: 'feed', wallet: 'fish',
        amount: -5, fromWallet: 'fish', createdAt: '2026-12-26T09:00:00.000',
      ));
      // 推送是 unawaited，让微任务跑完再断言
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(inserted, isTrue);
      expect(cloud.states['$sid/cat']!['adopted'], 1);
      expect(cloud.ledger['pf_w']!['amount'], -5);

      // 无云端：写入只落本地、不抛
      final offline = SyncedPetRepository(local, api: () => null);
      await offline.savePetState(const PetState(
        studentId: sid, petId: 'ice', adopted: true, petName: '冰雪玲薇',
      ));
      expect((await local.queryAllPetStates(sid)).length, 2);
    });
  });

  group('PetController.ensureLoaded', () {
    test('同一学生只加载一次；reset（登出复位）后再 ensureLoaded 能重新加载回已领养', () async {
      final repo = _MemPetRepo();
      await repo.savePetState(const PetState(
        studentId: sid, petId: 'cat', adopted: true, petName: '猫玲薇',
      ));
      final ledger = PointsLedger(repository: repo, studentId: () => sid);
      final pet = PetController(
        ledger: ledger,
        bus: PetEventBus(),
        repository: repo,
        studentId: () => sid,
      );

      expect(pet.petAdopted.value, isFalse);
      await pet.ensureLoaded();
      expect(pet.petAdopted.value, isTrue, reason: '库里已领养要恢复出来');
      expect(pet.petName.value, '猫玲薇');
      final queriesAfterFirst = repo.stateQueries;

      await pet.ensureLoaded();
      expect(repo.stateQueries, queriesAfterFirst, reason: '同一学生重复调用是空操作');

      // 模拟登出时 resetPetModulesForAccountSwitch → PetController.reset()
      pet.reset();
      expect(pet.petAdopted.value, isFalse);
      await pet.ensureLoaded();
      expect(pet.petAdopted.value, isTrue,
          reason: '复位后重新登录必须能重新加载，不能再卡在未领养');
    });

    test('换手机场景：本地空、云端已领养 → ensureLoaded 后看到已领养', () async {
      final local = _MemPetRepo();
      final cloud = _FakeCloudApi();
      cloud.states['$sid/cat'] = const PetState(
        studentId: sid, petId: 'cat', adopted: true, petName: '猫玲薇',
      ).toMap();
      final repo = SyncedPetRepository(local, api: () => cloud);
      final ledger = PointsLedger(repository: repo, studentId: () => sid);
      final pet = PetController(
        ledger: ledger,
        bus: PetEventBus(),
        repository: repo,
        studentId: () => sid,
      );

      expect(pet.petAdopted.value, isFalse);
      await pet.ensureLoaded();
      expect(pet.petAdopted.value, isTrue,
          reason: 'init 必须先拉云端并合并进本地，再恢复宠物状态');
      expect(pet.petName.value, '猫玲薇');
    });
  });
}

class _MemPetRepo implements PetRepository {
  final states = <String, PetState>{};
  final ledger = <String, PetLedgerEntry>{};
  int stateQueries = 0;

  @override
  Future<PetState?> queryPetState(String studentId, {String? petId}) async {
    if (petId != null) return states['$studentId/$petId'];
    final all = await queryAllPetStates(studentId);
    return all.isEmpty ? null : all.first;
  }

  @override
  Future<List<PetState>> queryAllPetStates(String studentId) async {
    stateQueries++;
    final list =
        states.values.where((s) => s.studentId == studentId).toList()
          ..sort((a, b) => a.petId.compareTo(b.petId));
    return list;
  }

  @override
  Future<void> savePetState(PetState state) async {
    states['${state.studentId}/${state.petId}'] = state;
  }

  @override
  Future<List<PetLedgerEntry>> queryPetLedger(String studentId) async =>
      ledger.values.where((e) => e.studentId == studentId).toList();

  @override
  Future<bool> insertPetLedger(PetLedgerEntry entry) async {
    if (ledger.containsKey(entry.id)) return false;
    ledger[entry.id] = entry;
    return true;
  }

  @override
  Future<void> replacePetData(String studentId, List<PetState> newStates,
      List<PetLedgerEntry> entries) async {
    states.removeWhere((_, v) => v.studentId == studentId);
    for (final s in newStates) {
      states['$studentId/${s.petId}'] = s;
    }
    ledger.removeWhere((_, v) => v.studentId == studentId);
    for (final e in entries) {
      ledger[e.id] = e;
    }
  }
}

class _FakeCloudApi implements PetCloudApi {
  final states = <String, Map<String, dynamic>>{};
  final ledger = <String, Map<String, dynamic>>{};
  bool failFetch = false;

  @override
  Future<Map<String, dynamic>> fetchSync(String studentId) async {
    if (failFetch) throw StateError('offline');
    return {
      'studentId': studentId,
      'states': states.values.toList(),
      'ledger': ledger.values.toList(),
    };
  }

  @override
  Future<void> putState(Map<String, dynamic> body) async {
    states['${body['studentId']}/${body['petId']}'] = Map.of(body);
  }

  @override
  Future<void> putLedger(Map<String, dynamic> body) async {
    ledger.putIfAbsent(body['id'] as String, () => Map.of(body));
  }

  // ── 技能视频（047）三个端点 ───────────────────────────────────────────
  // 这个假件只服务状态同步的判据，视频那三条它用不到；
  // 但 `implements` 要求全部实现，所以给一个**会吵的**默认值：
  // 谁在状态同步的判据里意外走到视频那条路，这里立刻炸，
  // 而不是悄悄回一个空清单让判据假绿。

  @override
  Future<List<PetSkillVideoSource>> listSkillVideos(String studentId) =>
      throw UnimplementedError('状态同步判据不该走技能视频清单');

  @override
  Future<({String url, Map<String, String> headers})?> signSkillVideo(
          String studentId, int skillId) =>
      throw UnimplementedError('状态同步判据不该签技能视频直读');

  @override
  Future<Uint8List> downloadSkillVideo(String studentId, int skillId) =>
      throw UnimplementedError('状态同步判据不该下载技能视频');

  @override
  Future<void> reportSkillVideoDiagnostic({
    required String studentId,
    required int skillId,
    required String stage,
    required String reason,
  }) => throw UnimplementedError('状态同步判据不该上报技能视频诊断');
}
