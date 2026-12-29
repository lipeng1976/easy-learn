import 'package:easy_learn_app/pet/data/pet_asset_store.dart';
import 'package:easy_learn_app/pet/data/pet_catalog_store.dart';
import 'package:easy_learn_app/pet/data/pet_defs.dart';
import 'package:easy_learn_app/pet/data/pet_skill_video_source.dart';
import 'package:easy_learn_app/pet/data/skills.dart';
import 'package:flutter_test/flutter_test.dart';

/// 048 后台目录与图片资源判据（2026-12-27）。
///
/// 钉住三件事（漂了都不报错、只表现为「后台加了前台不刷新」或「包又变大」）：
///  1. 目录来自服务端：load() 后宠物/技能/换装定义被目录覆盖；
///  2. 无视频的招不显示：visibleSkillsForPet 只返回有视频的招；
///  3. 资源键归一：旧 `assets/images/...` 路径与服务端资源键一致。
void main() {
  setUp(() {
    PetCatalogStore.debugCatalogLoader = null;
    PetCatalogStore.debugVideoListLoader = null;
    PetAssetImage.debugByteLoader = null;
    PetAssetImage.debugSkipCache = false;
    PetCatalogStore.I.reset();
  });
  tearDown(() {
    PetCatalogStore.debugCatalogLoader = null;
    PetCatalogStore.debugVideoListLoader = null;
    PetAssetImage.debugByteLoader = null;
    PetAssetImage.debugSkipCache = false;
    PetCatalogStore.I.reset();
  });

  test('无后台目录时静默回退内置兜底：四只宠物、无视频招不显示', () {
    expect(PetCatalogStore.I.version, 0);
    expect(PetCatalogStore.I.pets.length, 4);
    expect(visibleSkillsForPet('cat').map((s) => s.id), [4, 5, 7, 8, 9]);
    expect(visibleSkillsForPet('xiaojiu').map((s) => s.id), [10, 11]);
    expect(visibleSkillsForPet('mengxiaoniu').map((s) => s.id), [12, 13]);
    expect(visibleSkillsForPet('danxiaofen').map((s) => s.id), [14, 15]);
    for (final id in [1, 2, 3, 6]) {
      expect(visibleSkillsForPet('cat').any((s) => s.id == id), isFalse,
          reason: '没有视频的第 $id 招不得显示');
    }
  });

  test('后台目录刷新：新增宠物与必杀技后前台从数据加载，无需发版', () async {
    PetCatalogStore.debugCatalogLoader = () async => {
      'version': 7,
      'rules': {'adoptPoints': 120, 'skillFish': 60},
      'pets': [
        {
          'id': 'newpet',
          'name': '新萌宠',
          'desc': '后台新增',
          'portraitAsset': '新萌宠/新萌宠.png',
          'extraPortraits': ['新萌宠/招手.png'],
          'cost': 300,
          'welcomeFish': 100,
          'voice': 'zh-CN-XiaoyiNeural',
        },
      ],
      'skills': [
        {
          'id': 20,
          'name': '新招',
          'price': 100,
          'form': 'ice',
          'petId': 'newpet',
          'video': true,
        },
        {
          'id': 21,
          'name': '无视频招',
          'price': 100,
          'form': 'base',
          'petId': 'newpet',
          'video': false,
        },
      ],
      'outfits': [
        {
          'id': 'S9',
          'name': '新装',
          'asset': '新萌宠/新装.png',
          'price': 0,
          'petId': 'newpet',
        },
      ],
    };

    await PetCatalogStore.I.load();

    expect(PetCatalogStore.I.version, 7);
    expect(PetCatalogStore.I.rules.adoptPoints, 120);
    expect(PetCatalogStore.I.rules.skillFish, 60);
    expect(petDefById('newpet')?.name, '新萌宠');
    expect(petDefById('newpet')?.portraitAsset, '新萌宠/新萌宠.png');
    expect(petDefById('newpet')?.cost, 120, reason: '领养价跟后台规则走，不是写死的 100');
    expect(visibleSkillsForPet('newpet').map((s) => s.id), [20]);
    expect(visibleSkillsForPet('newpet').single.price, 60,
        reason: '必杀技鱼干价跟后台规则走');
    expect(PetCatalogStore.I.skillHasVideo(20), isTrue);
    expect(PetCatalogStore.I.skillHasVideo(21), isFalse);
    expect(outfitsForPet('newpet').single.asset, '新萌宠/新装.png');
  });

  test('目录拉取失败静默降级：不抛、不覆盖兜底，规则保持 100/100', () async {
    PetCatalogStore.debugCatalogLoader = () async => throw StateError('offline');
    await PetCatalogStore.I.load();
    expect(PetCatalogStore.I.version, 0);
    expect(PetCatalogStore.I.rules.adoptPoints, 100);
    expect(PetCatalogStore.I.rules.skillFish, 100);
    expect(PetCatalogStore.I.pets.length, 4);
    expect(visibleSkillsForPet('cat').length, 5);
    expect(visibleSkillsForPet('cat').first.price, 100);
  });

  test('资源键归一：旧资产路径与服务端资源键同形', () {
    expect(normalizeAssetKey('assets/images/猫玲薇/猫玲薇.png'), '猫玲薇/猫玲薇.png');
    expect(normalizeAssetKey('猫小九/毛茸茸.png'), '猫小九/毛茸茸.png');
    expect(normalizeAssetKey('pet_parts/head.png'), 'pet_parts/head.png');
    expect(petAssetFileName('猫玲薇/猫玲薇.png'), endsWith('.png'));
    expect(petAssetFileName('猫玲薇/猫玲薇.png'),
        isNot(petAssetFileName('猫玲薇/安睡.png')));
  });

  test('目录表情语气标签：expressionAssets 随后台下发，资源键归一', () async {
    PetCatalogStore.debugCatalogLoader = () async => {
      'version': 8,
      'rules': {'adoptPoints': 100, 'skillFish': 100},
      'pets': [
        {
          'id': 'cat',
          'name': '猫玲薇',
          'portraitAsset': '猫玲薇/猫玲薇.png',
          'extraPortraits': [
            'assets/images/猫玲薇/招手.png',
            '猫玲薇/生气.png',
          ],
          'expressionAssets': [
            {'asset': 'assets/images/猫玲薇/招手.png', 'tones': ['praise']},
            {'asset': '猫玲薇/生气.png', 'tones': ['strict']},
          ],
          'welcomeFish': 50,
          'voice': 'zh-CN-XiaoyiNeural',
        },
      ],
      'skills': [],
      'outfits': [],
    };

    await PetCatalogStore.I.load();
    final tones = petDefById('cat')!.expressionTones;
    expect(tones['猫玲薇/招手.png'], ['praise']);
    expect(tones['猫玲薇/生气.png'], ['strict']);
  });

  test('旧目录无 expressionAssets 时静默兼容：空标签回退全池随机', () async {
    PetCatalogStore.debugCatalogLoader = () async => {
      'version': 9,
      'rules': {'adoptPoints': 100, 'skillFish': 100},
      'pets': [
        {
          'id': 'cat',
          'name': '猫玲薇',
          'portraitAsset': '猫玲薇/猫玲薇.png',
          'extraPortraits': ['猫玲薇/招手.png'],
          'welcomeFish': 50,
          'voice': 'zh-CN-XiaoyiNeural',
        },
      ],
      'skills': [],
      'outfits': [],
    };

    await PetCatalogStore.I.load();
    expect(petDefById('cat')!.expressionTones, isEmpty);
    expect(petDefById('cat')!.allPortraits.length, 2);
  });

  test('内置兜底三只宠物的表情语气覆盖 praise/careful/strict', () {
    for (final p in petDefs) {
      final pool = p.allPortraits.map(normalizeAssetKey).toSet();
      final byTone = <String, List<String>>{
        'praise': [],
        'careful': [],
        'strict': [],
      };
      p.expressionTones.forEach((asset, tones) {
        expect(pool.contains(asset), isTrue,
            reason: '${p.id} 的 $asset 不在形象池里，语气选图永远抽不到');
        for (final t in tones) {
          byTone.putIfAbsent(t, () => []).add(asset);
        }
      });
      for (final entry in byTone.entries) {
        expect(entry.value, isNotEmpty,
            reason: '${p.id} 缺 ${entry.key} 档表情');
      }
    }
  });

  // ── 运行时视频清单：后台新增招式/视频无需重打包 ─────────────────────

  test('视频清单随目录运行时拉取：静态表里没有的新招也能查到播放源', () async {
    PetCatalogStore.debugCatalogLoader = () async => {
      'version': 10,
      'pets': [
        {
          'id': 'newpet',
          'name': '新萌宠',
          'portraitAsset': '新萌宠/新萌宠.png',
          'welcomeFish': 100,
        },
      ],
      'skills': [
        {
          'id': 30,
          'name': '新招',
          'petId': 'newpet',
          'video': true,
        },
      ],
    };
    PetCatalogStore.debugVideoListLoader = () async => [
      ...kSkillVideos,
      const PetSkillVideoSource(
          skillId: 30, petId: 'newpet', fileName: 'skill_brand_new.mp4'),
    ];

    await PetCatalogStore.I.load();

    expect(PetCatalogStore.I.skillVideoSource(30)?.fileName,
        'skill_brand_new.mp4');
    expect(PetCatalogStore.I.hasSkillVideo(30), isTrue);
    expect(PetCatalogStore.I.skillVideoSource(14)?.fileName,
        'skill_explosive_arrow.mp4');
    // 反证：静态兜底里确实没有 30，查得到只可能来自运行时清单。
    expect(skillVideoSource(30), isNull);
    expect(hasSkillVideo(30), isFalse);

    PetCatalogStore.I.reset();
    expect(PetCatalogStore.I.hasSkillVideo(30), isFalse,
        reason: '切账号后不能残留上一账号的动态清单');
    expect(PetCatalogStore.I.hasSkillVideo(14), isTrue,
        reason: 'reset 后回到内置兜底');
  });

  test('视频清单拉取失败静默降级：不抛、不覆盖内置兜底', () async {
    PetCatalogStore.debugCatalogLoader = () async => {
      'version': 11,
      'pets': [
        {
          'id': 'cat',
          'name': '猫玲薇',
          'portraitAsset': '猫玲薇/猫玲薇.png',
        },
      ],
      'skills': [],
    };
    PetCatalogStore.debugVideoListLoader = () async =>
        throw StateError('offline');

    await PetCatalogStore.I.load();

    expect(PetCatalogStore.I.version, 11, reason: '目录本身拉取成功');
    expect(PetCatalogStore.I.hasSkillVideo(14), isTrue);
    expect(PetCatalogStore.I.hasSkillVideo(30), isFalse);
  });

  test('空视频清单不覆盖兜底（老服务端 / 尚未配置）', () async {
    PetCatalogStore.debugCatalogLoader = () async => {
      'version': 12,
      'pets': [
        {
          'id': 'cat',
          'name': '猫玲薇',
          'portraitAsset': '猫玲薇/猫玲薇.png',
        },
      ],
      'skills': [],
    };
    PetCatalogStore.debugVideoListLoader = () async => const [];

    await PetCatalogStore.I.load();

    expect(PetCatalogStore.I.hasSkillVideo(4), isTrue);
    expect(PetCatalogStore.I.hasSkillVideo(14), isTrue);
  });

  test('ensureLoaded 并发只发一轮请求', () async {
    var calls = 0;
    PetCatalogStore.debugCatalogLoader = () async {
      calls++;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return {
        'version': 13,
        'pets': [
          {
            'id': 'cat',
            'name': '猫玲薇',
            'portraitAsset': '猫玲薇/猫玲薇.png',
          },
        ],
        'skills': [],
      };
    };
    PetCatalogStore.debugVideoListLoader = () async => [
      const PetSkillVideoSource(
          skillId: 30, petId: 'cat', fileName: 'skill_brand_new.mp4'),
    ];

    await Future.wait([
      PetCatalogStore.I.ensureLoaded(),
      PetCatalogStore.I.ensureLoaded(),
      PetCatalogStore.I.ensureLoaded(),
    ]);
    expect(calls, 1);
    expect(PetCatalogStore.I.hasSkillVideo(30), isTrue);
    // 已加载过，再调一次不发请求。
    await PetCatalogStore.I.ensureLoaded();
    expect(calls, 1);
  });
}
