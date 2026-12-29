/// 萌宠技能视频的**素材清单**（客户端侧）。
///
/// ## 为什么从 `skills.dart` 搬出来
///
/// 2026-12-26 虫子定：「不要打包到 pkg 包里，只有解锁了特技才首次去加载，
/// 缓存的本机，如果本机没缓存，那就再次从服务端下载播放」。
///
/// 于是视频不再躺在 `frontend/assets/skills/`（9 段合计约 29MB 被整个打进包），
/// 改放服务端（047 `pet_skill_video`）。播放层因此需要三样东西才能干活：
/// **哪一招有视频**（本文件）、**字节在哪**（服务端）、**本机有没有存过**
/// （`pet/services/pet_skill_video_cache.dart`）。
///
/// **运行时真值**是 `GET /data/pet/skill-videos`（服务端 `src/routes/pet.js`
/// 的 `SKILL_VIDEOS`），由 `PetCatalogStore` 与目录一起拉取并缓存；
/// 本文件的静态表只是**离线 / 老服务端 / 未登录时的内置兜底**，
/// 以及清单内部一致性的判据基准。播放层与 loader 一律查
/// `PetCatalogStore.I.skillVideoSource`，不直接读本表。
///
/// 因此后台新增萌宠与视频后，客户端刷新目录即可播放，**不需要重打包**。
/// 静态兜底与服务端清单仍保持逐字对齐，漂了会被判据钉红。
///
/// ## 为什么仍保留静态兜底
///
/// 「没有功能不可错」：纯本地、离线、服务端尚未迁移 047 时，清单拉不到，
/// 已有招式照常按兜底播放，不弹红条、不拖垮主流程。
///
/// 判据在三处，都不看运行结果、只看清单本身：
/// `backend/data-service/test/pet.test.js`（服务端 ↔ 本文件抄件）、
/// `frontend/test/pet_page_widget_test.dart`（播放层真的按它取文件）、
/// `frontend/test/pet_skill_video_source_test.dart`（本文件的内部一致性）。
///
/// ## 为什么清单里没有第 1/2/3/6 招
///
/// 那四招是全局招、至今没有视频素材。播放层据此显示「视频待导入」角标 ——
/// 那是**清单里没有**，与「清单里有但服务端还没上传」是两档，文案刻意分开，
/// 理由见 `skills_page.dart` 的 `_PlaceholderPlayer`。
library;

/// 一段技能视频在服务端的位置与形态。
///
/// [fileName] 是**素材用的 ASCII 名**，同时充当本机缓存的文件名
/// （`pet_skill_video_cache` 按它落盘）。它不是资产路径 ——
/// 视频已经不在 APK 里了，没有 `assets/skills/` 那种路径可拼。
class PetSkillVideoSource {
  const PetSkillVideoSource({
    required this.skillId,
    required this.petId,
    required this.fileName,
  });

  /// 技能 id（全局连续编号，与 `SkillDef.id` 同一套）。
  final int skillId;

  /// 所属宠物 id（`pet_defs` 的 id）。
  final String petId;

  /// 服务端上的 ASCII 文件名，例如 `skill_ice_barrier.mp4`。
  final String fileName;
}

/// 有视频的技能清单。**与服务端 `src/routes/pet.js` 的 `SKILL_VIDEOS` 逐字对齐。**
///
/// 顺序按 skillId 升序，与服务端一致 —— 排序不是美观问题：
/// `test/pet.test.js` 的对齐判据按 id 集合比对，而本清单被播放层线性扫描。
const List<PetSkillVideoSource> kSkillVideos = [
  PetSkillVideoSource(skillId: 4, petId: 'cat', fileName: 'skill_ice_barrier.mp4'),
  PetSkillVideoSource(skillId: 5, petId: 'cat', fileName: 'skill_frost_pierce.mp4'),
  PetSkillVideoSource(skillId: 7, petId: 'cat', fileName: 'skill_dragon_fang.mp4'),
  PetSkillVideoSource(skillId: 8, petId: 'cat', fileName: 'skill_ice_sword.mp4'),
  PetSkillVideoSource(skillId: 9, petId: 'cat', fileName: 'skill_ice_lotus_burst.mp4'),
  PetSkillVideoSource(skillId: 10, petId: 'xiaojiu', fileName: 'skill_ice_fox_shadow.mp4'),
  PetSkillVideoSource(skillId: 11, petId: 'xiaojiu', fileName: 'skill_frost_starfall.mp4'),
  PetSkillVideoSource(skillId: 12, petId: 'mengxiaoniu', fileName: 'skill_starlight_charge.mp4'),
  PetSkillVideoSource(skillId: 13, petId: 'mengxiaoniu', fileName: 'skill_heart_wave.mp4'),
  PetSkillVideoSource(skillId: 14, petId: 'danxiaofen', fileName: 'skill_explosive_arrow.mp4'),
  PetSkillVideoSource(skillId: 15, petId: 'danxiaofen', fileName: 'skill_hurricane_power.mp4'),
];

/// 这一招有没有登记视频。
///
/// 播放层用它决定「要不要去拉」。`false` 时连缓存都不查 ——
/// 没登记的招去问服务端只会拿到一句「技能 N 没有登记视频」。
bool hasSkillVideo(int skillId) => skillVideoSource(skillId) != null;

/// 按 id 取清单行；**清单里没有这一招时返回 null**（不是抛、不是空对象）。
///
/// 9 条的线性扫描足够快（播放层一次播放只查一次），不值得建 Map：
/// 建了就多一个「Map 与 List 会不会漂」的问题，而这里只有一份真值。
PetSkillVideoSource? skillVideoSource(int skillId) {
  for (final one in kSkillVideos) {
    if (one.skillId == skillId) return one;
  }
  return null;
}
