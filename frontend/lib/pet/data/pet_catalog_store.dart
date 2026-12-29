/// 后台宠物目录（048）与技能视频清单（047）—— 启动/回前台时拉一次
/// `GET /data/pet/catalog` 与 `GET /data/pet/skill-videos`，覆盖内置静态兜底；
/// 后台新增宠物 / 必杀技 / 换装 / 视频后，客户端刷新即可见，**无需重打包**。
///
/// 设计底线：
/// · **静默降级**：没目录表、没登录、离线、解析失败都保留 `petDefs`/`skills`/
///   `outfits`/`kSkillVideos` 兜底，不抛错、不弹红条（与「可选能力不是人人都有」一致）。
/// · **不落库**：目录与清单是部署级共享内容，每次启动拉最新；版本只用于日志与判据。
library;

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';

import '../../services/database_service.dart';
import '../domain/pet_controller.dart';
import '../domain/points_ledger.dart';
import 'pet_asset_store.dart';
import 'pet_cloud_sync.dart';
import 'pet_defs.dart';
import 'pet_skill_video_source.dart' as video_sources;
import 'skills.dart';
import 'skills.dart' as skilldefs;

/// 后台可配的萌宠规则（049，随 pet_catalog.rules 下发）。
///
/// 默认值与后台初值一致（100 积分领养 / 100 鱼干兑换一个必杀技），
/// 目录没拉到时静默按这套兜底，不报错、不弹红条。
class PetRules {
  const PetRules({this.adoptPoints = 100, this.skillFish = 100});

  final int adoptPoints;
  final int skillFish;

  static int _positiveInt(dynamic raw, int fallback) {
    final v = num.tryParse('${raw ?? ''}')?.toInt() ?? 0;
    return v > 0 ? v : fallback;
  }

  factory PetRules.fromMap(dynamic raw) {
    if (raw is! Map) return const PetRules();
    return PetRules(
      adoptPoints: _positiveInt(raw['adoptPoints'], 100),
      skillFish: _positiveInt(raw['skillFish'], 100),
    );
  }
}

class PetCatalogStore {
  PetCatalogStore._();

  static final PetCatalogStore I = PetCatalogStore._();

  /// 服务端目录版本；0 = 还没拉到（用内置兜底）。
  int version = 0;

  /// 后台规则：领养积分 / 必杀技鱼干。
  PetRules rules = const PetRules();

  List<PetDef>? _pets;
  List<SkillDef>? _skills;
  List<OutfitDef>? _outfits;

  /// 服务端下发的技能视频清单（`/data/pet/skill-videos`）；null = 未拉到，用内置兜底。
  List<video_sources.PetSkillVideoSource>? _videoSources;

  /// 在途的 load()，避免冷启动并发重复拉目录与视频清单。
  Future<void>? _loading;

  List<PetDef> get pets => _pets ?? petDefs;
  List<SkillDef> get skills => _skills ?? skilldefs.skills;
  List<OutfitDef> get outfits => _outfits ?? skilldefs.outfits;

  /// 当前有效的视频清单：服务端清单优先，未拉到时回退内置兜底。
  List<video_sources.PetSkillVideoSource> get skillVideoSources =>
      _videoSources ?? video_sources.kSkillVideos;

  /// 这一招的播放源（服务端清单优先）。播放层与 loader 都查这里，
  /// 后台新增招式/视频后无需重打包。
  video_sources.PetSkillVideoSource? skillVideoSource(int skillId) {
    for (final one in skillVideoSources) {
      if (one.skillId == skillId) return one;
    }
    return null;
  }

  bool hasSkillVideo(int skillId) => skillVideoSource(skillId) != null;

  /// 测试接缝：不碰真实网络，直接注入一份目录。
  static Future<Map<String, dynamic>> Function()? debugCatalogLoader;

  /// 测试接缝：不碰真实网络，直接注入一份视频清单。
  static Future<List<video_sources.PetSkillVideoSource>> Function()?
      debugVideoListLoader;

  /// 确保目录与视频清单已尝试拉过一次；同一时刻只发一轮请求。
  ///
  /// 冷启动直接冲进技能页时，播放层会等它返回再判「这一招有没有视频」，
  /// 免得刚下发的新招在第一帧被静态兜底误判成「视频待导入」。
  Future<void> ensureLoaded() {
    final running = _loading;
    if (running != null) return running;
    if (version > 0 && _videoSources != null) return Future.value();
    final future = load().whenComplete(() => _loading = null);
    _loading = future;
    return future;
  }

  Future<void> load() async {
    try {
      final Map<String, dynamic> data;
      final loader = debugCatalogLoader;
      if (loader != null) {
        data = await loader();
      } else {
        final api = DatabaseService.cloud?.api;
        final sid = Get.isRegistered<PetController>()
            ? Get.find<PetController>().currentStudentId
            : '';
        if (api == null || sid.isEmpty) {
          if (debugVideoListLoader != null) await _loadSkillVideos();
          return;
        }
        data = await api.getJsonFresh('/data/pet/catalog', query: {'studentId': sid});
      }
      final v = num.tryParse('${data['version'] ?? 0}')?.toInt() ?? 0;
      if (v <= 0) return;
      final nextRules = PetRules.fromMap(data['rules']);
      final pets = _parsePets(data['pets'], nextRules);
      final sk = _parseSkills(data['skills'], nextRules);
      final out = _parseOutfits(data['outfits']);
      if (pets.isEmpty) return;
      version = v;
      rules = nextRules;
      _pets = pets;
      _skills = sk.isEmpty ? null : sk;
      _outfits = out.isEmpty ? null : out;
      if (Get.isRegistered<PointsLedger>()) {
        final ledger = Get.find<PointsLedger>();
        ledger.configRx.value = ledger.config.copyWith(
          adoptCost: nextRules.adoptPoints,
          skillFish: nextRules.skillFish,
        );
      }
      debugPrint('萌宠目录已刷新：version=$v pets=${pets.length} skills=${sk.length} '
          'adoptPoints=${nextRules.adoptPoints} skillFish=${nextRules.skillFish}');
      await _loadSkillVideos();
    } catch (e) {
      debugPrint('萌宠目录拉取失败，沿用内置兜底：$e');
    }
  }

  /// 拉服务端技能视频清单（与目录同步刷新；静默降级，失败不覆盖兜底）。
  Future<void> _loadSkillVideos() async {
    try {
      final loader = debugVideoListLoader;
      final List<video_sources.PetSkillVideoSource> list;
      if (loader != null) {
        list = await loader();
      } else {
        final api = DatabaseService.cloud?.api;
        final sid = Get.isRegistered<PetController>()
            ? Get.find<PetController>().currentStudentId
            : '';
        if (api == null || sid.isEmpty) return;
        list = await HttpPetCloudApi(api).listSkillVideos(sid);
      }
      // 空清单视为「服务端还没配 / 老版本不支持」，不覆盖内置兜底。
      if (list.isEmpty) return;
      _videoSources = List<video_sources.PetSkillVideoSource>.unmodifiable(list);
      debugPrint('技能视频清单已刷新：${list.length} 条');
    } catch (e) {
      debugPrint('技能视频清单拉取失败，沿用内置兜底：$e');
    }
  }

  /// 切账号/登出时清掉上一账号的目录缓存。
  void reset() {
    version = 0;
    rules = const PetRules();
    _pets = null;
    _skills = null;
    _outfits = null;
    _videoSources = null;
    _loading = null;
  }

  /// 这一招有没有视频：目录里的 `video` 字段优先，兜底查静态登记清单。
  bool skillHasVideo(int id) {
    final raw = _rawSkills['$id'];
    if (raw != null && raw.containsKey('video')) {
      return raw['video'] == true || '${raw['video']}' == 'true';
    }
    return video_sources.skillVideoSource(id) != null;
  }

  Map<String, Map<String, dynamic>> _rawSkills = const {};

  List<PetDef> _parsePets(dynamic raw, PetRules activeRules) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((m) {
      return PetDef(
        id: '${m['id'] ?? ''}',
        name: '${m['name'] ?? ''}',
        desc: '${m['desc'] ?? ''}',
        portraitAsset: normalizeAssetKey('${m['portraitAsset'] ?? ''}'),
        extraPortraits: (m['extraPortraits'] as List?)
                ?.map((e) => normalizeAssetKey('$e'))
                .toList(growable: false) ??
            const <String>[],
        expressionTones: _parseExpressionTones(m['expressionAssets']),
        cost: activeRules.adoptPoints,
        welcomeFish: num.tryParse('${m['welcomeFish'] ?? 0}')?.toInt() ?? 0,
        voice: '${m['voice'] ?? ''}',
      );
    }).toList(growable: false);
  }

  /// 目录 `expressionAssets` → `{归一化资源键: [tone...]}`。
  /// 旧目录没有该字段时返回空 Map，选图自动回退 `allPortraits` 随机。
  static Map<String, List<String>> _parseExpressionTones(dynamic raw) {
    if (raw is! List) return const <String, List<String>>{};
    final out = <String, List<String>>{};
    for (final item in raw) {
      if (item is! Map) continue;
      final asset = normalizeAssetKey('${item['asset'] ?? ''}');
      if (asset.isEmpty) continue;
      final tones = (item['tones'] as List?)
              ?.map((t) => '$t'.trim())
              .where((t) => t.isNotEmpty)
              .toList(growable: false) ??
          const <String>[];
      out[asset] = tones;
    }
    return Map<String, List<String>>.unmodifiable(out);
  }

  List<SkillDef> _parseSkills(dynamic raw, PetRules activeRules) {
    if (raw is! List) return const [];
    final out = <SkillDef>[];
    _rawSkills = {};
    for (final item in raw) {
      if (item is! Map) continue;
      final id = num.tryParse('${item['id']}')?.toInt();
      if (id == null) continue;
      _rawSkills['$id'] = Map<String, dynamic>.from(item);
      out.add(SkillDef(
        id: id,
        name: '${item['name'] ?? ''}',
        price: activeRules.skillFish,
        form: '${item['form'] ?? 'base'}',
        owned: item['owned'] == true,
        demo: item['demo'] == true,
        fixed: item['fixed'] == true,
        gate: item['gate'] == true,
        petId: item['petId'] == null ? null : '${item['petId']}',
      ));
    }
    return out;
  }

  List<OutfitDef> _parseOutfits(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((m) {
      return OutfitDef(
        id: '${m['id'] ?? ''}',
        name: '${m['name'] ?? ''}',
        asset: normalizeAssetKey('${m['asset'] ?? ''}'),
        price: num.tryParse('${m['price'] ?? 0}')?.toInt() ?? 0,
        tag: m['tag'] == null ? null : '${m['tag']}',
        petId: m['petId'] == null ? null : '${m['petId']}',
      );
    }).toList(growable: false);
  }
}
