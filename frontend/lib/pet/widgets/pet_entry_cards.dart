import '../data/pet_asset_store.dart';
import '../data/pet_catalog_store.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../../services/database_service.dart';
import '../../../services/local_database_service.dart';
import '../../controllers/auth_controller.dart';
import '../data/pet_cloud_sync.dart';
import '../domain/event_bus.dart';
import '../domain/pet_controller.dart';
import '../domain/points_ledger.dart';
import '../theme/pet_theme.dart';
import '../pages/adopt_page.dart';
import '../pages/pet_home_page.dart';
import 'pet_exchange_card.dart';

/// §9.2 领养入口定案（2026-12-25 起修订）：入口长在「我的」tab 的
/// 「萌宠」菜单（路由 `/pet-center`，页面 `pet/pages/pet_center_page.dart`）
/// —— 不做首页邀请卡、不做弹窗强推。原「个人信息页内嵌 PetEntryCards」
/// 已整体搬走，本类保留一份兼容实现，只为旧调用点（测试）存在；
/// 业务代码不应再实例化它。
/// §9.1 未领养时，宠物相关入口只有这一张「领养卡」；已领养才出现
/// 「我的宠物」与「积分兑鱼干」。学生端守卫在调用方。
///
/// 本文件持有 [ensurePetModules]：宠物模块（账本 + 事件总线 + 控制器）
/// 的幂等注册点。学生首页 `initState`（App 重启后一进学生端就注册，打卡
/// 事件不会先于总线被丢掉）与萌宠中心页 `initState` 都会调用它。
///
/// 注册放在这里而不是 main.dart 的理由与 [StudentHomePage] 装配 AI 运行时
/// 相同 —— 身份要等登录之后才有值，启动时注册会拿到一个空的 studentId，
/// 宠物状态就查在空账号上。
///
/// 换账号后重拉用文件级单飞标志，理由见 [_ensureAndBuild] 的注释。
Future<void>? _reinitInFlight;

class PetEntryCards extends StatelessWidget {
  const PetEntryCards({super.key});

  @override
  Widget build(BuildContext context) {
    final user = Get.find<AuthController>().currentUser.value;
    final sid = user?.id ?? '';
    return Column(
      children: [
        _ensureAndBuild(sid),
        const SizedBox(height: 12),
        // 兑换卡只有一份实现：2026-12-25 抽成公共组件 [PetExchangeCard]，
        // 萌宠中心页（/pet-center）与这里共用同一份兑换规则。
        const PetExchangeCard(),
      ],
    );
  }

  /// 幂等注册宠物三件套后取控制器。注册与 [ensurePetModules] 共用同一判据
  /// （`Get.isRegistered<PetController>`），这里只是先触发一次再取。
  ///
  /// 账号缝隙期的补偿：`AuthController._resetAccountScopedState()` 只清内容
  /// 不销毁实例（实测删不掉，理由见其注释），所以登出后 [Get.isRegistered]
  /// 仍为 true。新账号登录、`initState` 里 `ensurePetModules` 直接 return、
  /// `init()` 不再重跑 —— 若不补这一步，新账号会一直看到复位后的空状态。
  /// 判据是账本余额为 0 且无流水（复位后必为 0；真实账号有积分则非 0）。
  /// 防连点用文件级 [_reinitInFlight]：本 widget 每次 build 都是新实例，
  /// 实例字段挡不住跨实例的重复 build。
  Widget _ensureAndBuild(String sid) {
    ensurePetModules();
    final c = Get.find<PetController>();
    final l = Get.find<PointsLedger>();
    if (l.points.value == 0 && l.ledger.isEmpty && _reinitInFlight == null) {
      _reinitInFlight = c.init();
      unawaited(_reinitInFlight!.whenComplete(() => _reinitInFlight = null));
    }
    return Obx(() => c.petAdopted.value ? _adoptedEntry(c) : _adoptEntry(c, sid));
  }

  /// 未领养：只有这一张卡提到宠物。
  ///
  /// [adoptCost] 走 `c.config`（PetConfig，家长端/运营可配）；
  /// 积分不足只提示缺口，仍允许进入领养页（§9.2 步 5 的按钮会如实显示缺口）。
  Widget _adoptEntry(PetController c, String sid) => Obx(() {
        final cost = c.config.adoptCost;
        final short = c.adoptShortfall;
        return GestureDetector(
          onTap: () => Get.to(() => const AdoptPage()),
          child: Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                  colors: [PetTheme.entryGradientStart, PetTheme.entryGradientEnd],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight),
              borderRadius: BorderRadius.circular(PetRadius.dialog),
              border: Border.all(color: PetTheme.accent.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                Image(image: PetAssetImage(
                  'assets/images/猫玲薇/猫玲薇.png'), width: 66, height: 66, fit: BoxFit.contain, errorBuilder: (_, _, _) => Container(
                    width: 66,
                    height: 66,
                    decoration: BoxDecoration(
                      color: PetTheme.accent.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(PetRadius.pedestal),
                    ),
                    child: const Icon(Icons.pets_rounded, size: 40, color: PetTheme.accent),
                  )),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('领养萌宠',
                          style: TextStyle(
                              fontSize: PetType.feature,
                              fontWeight: FontWeight.w700,
                              color: PetTheme.textMain)),
                      const SizedBox(height: 4),
                      const Text('有只小猫想和你做朋友',
                          style: TextStyle(fontSize: PetType.label, color: PetTheme.textSub)),
                      const SizedBox(height: 6),
                      Text('领养价 $cost 积分',
                          style: const TextStyle(
                              fontSize: PetType.caption,
                              color: PetTheme.accent,
                              fontWeight: FontWeight.w600)),
                    ],
                  ),
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const Icon(Icons.chevron_right_rounded,
                        color: PetTheme.accent, size: 22),
                    if (short > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text('还差 $short 积分',
                            style: const TextStyle(
                                fontSize: PetType.tiny, color: PetTheme.textSub)),
                      ),
                  ],
                ),
              ],
            ),
          ),
        );
      });

  /// 已领养：入口变「我的宠物」，同时下方出现积分兑鱼干卡。
  Widget _adoptedEntry(PetController c) => GestureDetector(
        onTap: () => Get.to(() => const PetHomePage()),
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
                colors: [PetTheme.entryGradientStart, PetTheme.entryGradientEnd],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight),
            borderRadius: BorderRadius.circular(PetRadius.dialog),
            border: Border.all(color: PetTheme.accent.withValues(alpha: 0.35)),
          ),
          child: Row(
            children: [
              Image(image: PetAssetImage(
                c.portraitAsset), width: 66, height: 66, fit: BoxFit.contain, errorBuilder: (_, _, _) => Container(
                  width: 66,
                  height: 66,
                  decoration: BoxDecoration(
                    color: PetTheme.accent.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(PetRadius.pedestal),
                  ),
                  child: const Icon(Icons.pets_rounded, size: 40, color: PetTheme.accent),
                )),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Obx(() => Text('我的宠物 · ${c.petName.value}',
                        style: const TextStyle(
                            fontSize: PetType.feature,
                            fontWeight: FontWeight.w700,
                            color: PetTheme.textMain))),
                    const SizedBox(height: 4),
                    Obx(() => Text('心情 ${_moodText(c.mood)} · 亲密度 ${c.intimacy.value}',
                        style: const TextStyle(fontSize: PetType.label, color: PetTheme.textSub))),
                    const SizedBox(height: 6),
                    const Text('查看状态 · 喂养 · 必杀技',
                        style: TextStyle(
                            fontSize: PetType.caption,
                            color: PetTheme.accent,
                            fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              const Icon(Icons.chevron_right_rounded, color: PetTheme.accent, size: 22),
            ],
          ),
        ),
      );

  String _moodText(PetMood m) => switch (m) {
        PetMood.happy => '开心',
        PetMood.neutral => '平淡',
        PetMood.sad => '委屈',
      };
}

/// 宠物模块幂等注册（账本 → 事件总线 → 控制器 → init）。
///
/// 判据是 `Get.isRegistered<PetController>()`：重复进入个人信息页、
/// 换 tab、回首页都不会重复注册。注册点放在页面侧而不是 main.dart，
/// 理由见 [PetEntryCards] 的类注释 —— 身份要等登录之后才有值。
///
/// [studentId] 由调用方传入当前学生 id；不传则走 PetController 默认的
/// AuthController 路径（与主工程学生身份同一条路）。
void ensurePetModules({String? studentId}) {
  if (Get.isRegistered<PetController>()) {
    // 账号缝隙 / 登出后再登录：旧逻辑直接 return 不重载，宠物会停在复位后的
    // 未领养态（直到杀进程重启）。现在让控制器自己判断「当前学生是否已加载」，
    // 没加载就补一次 init()（幂等，已加载的学生是空操作）。
    unawaited(Get.find<PetController>().ensureLoaded());
    // 后台新增宠物/必杀技后，重新进宠物页就能刷新目录（静默失败）。
    unawaited(PetCatalogStore.I.load());
    return;
  }
  // 本地 SQLite 为主库 + 云端镜像（046）：同账号多设备一致。
  // 纯本地模式（未连云端）下 api 取不到，同步层是空操作。
  final repo = SyncedPetRepository(
    LocalDatabaseService.instance,
    api: () {
      final api = DatabaseService.cloud?.api;
      return api == null ? null : HttpPetCloudApi(api);
    },
  );
  // 构造参数是公开名 `repository` / `studentId`（`this._repository` 只是
  // 声明时的内部字段名），调用点传公开名。顺序必须 ledger → bus →
  // controller：PetController 的 ledger/bus 缺省靠 Get.find，未注册即抛。
  Get.put(PointsLedger(
    repository: repo,
    studentId: () => studentId ?? _authStudentId(),
  ));
  Get.put(PetEventBus());
  final pet = Get.put(
    PetController(
      repository: repo,
      studentId: () => studentId ?? _authStudentId(),
    ),
  );
  unawaited(pet.ensureLoaded());
  unawaited(PetCatalogStore.I.load());
}

String _authStudentId() =>
    Get.isRegistered<AuthController>()
        ? Get.find<AuthController>().currentUser.value?.id ?? ''
        : '';

/// 换账号/登出时复位宠物模块（挂进 [AuthController._resetAccountScopedState]）。
///
/// 不清的话新账号在自己的数据拉回来之前，看到的是上一个账号的猫 ——
/// 与 PointController.resetForAccountSwitch 同一条理由。
void resetPetModulesForAccountSwitch() {
  if (Get.isRegistered<PointsLedger>()) {
    Get.find<PointsLedger>().reset();
  }
  if (Get.isRegistered<PetController>()) {
    Get.find<PetController>().reset();
  }
  PetCatalogStore.I.reset();
}