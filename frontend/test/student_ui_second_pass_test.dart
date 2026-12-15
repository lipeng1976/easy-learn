import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 2026-12-14 三处二次调整的判据（真跑 + 还原证伪，不只看「全绿」）：
///   ① 提升 tab 直接铺开计划内容、运动入口只在页顶一处；
///   ② 复习页「去看待复习」点了真滚到分段（不是 setState 一个本就等于 0 的下标）；
///   ③ 四项设置收进「我的 > 设置」，公共卡片单一真值，ima 对老师隐藏；
///      2026-12-15 职责重排后：资料页只留「我是谁」，其余全在设置页。
///
/// 判据刻意盯「会静默出错」的点：入口只在一处、卡片只有一份实现、
/// 滚动真的绑了锚点、某一侧丢了某张卡。光看页面能渲染证明不了这些 ——
/// 尤其 2026-12-15 把整项搬离资料页之后，"资料页少了什么"只能靠判据盯。
String read(String p) => File(p).readAsStringSync();

/// 只取代码行：注释里引用历史写法不该假红。
String codeOnly(String src) => src
    .split('\n')
    .where((l) => !l.trimLeft().startsWith('//'))
    .join('\n');

void main() {
  group('① 提升页 = 计划内容，运动入口一处', () {
    test('提升页直接铺 PlanTab，不再有旧的入口页包装', () {
      final boost = codeOnly(read('lib/pages/student/tabs/boost_tab.dart'));
      expect(boost.contains('const PlanTab(showWorkoutEntry: true)'), isTrue);
      // 旧入口页的三件东西全消失：可选提示卡 / 两个入口行 / 待定关联说明。
      for (final gone in ['这些是额外练习', '爸妈布置的计划', '待定的关联']) {
        expect(boost.contains(gone), isFalse,
            reason: '提升页已改为直接铺计划内容，$gone 是旧入口页的残留');
      }
      // 单一真值：日常打卡卡只在 PlanTab 里，没被复制到提升页。
      for (final card in [
        'DailyPracticeBlock',
        'ReadAloudCard',
        'ReadingTaskCard',
      ]) {
        expect(boost.contains(card), isFalse,
            reason: '$card 只能在 PlanTab 一份，复制到提升页会规则漂移');
      }
    });

    test('运动区与学习计划并列，且仍由开关控制只在提升页出现', () {
      final card =
          codeOnly(read('lib/pages/student/widgets/workout_entry_card.dart'));
      final plan = codeOnly(read('lib/pages/student/tabs/plan_tab.dart'));
      expect(card.contains("Get.toNamed('/boost-workout')"), isTrue);
      expect(plan.contains('if (widget.showWorkoutEntry)'), isTrue);
      // 2026-12-14 三改：单张运动入口卡退役，改为与学习计划并列的标题行 +
      // 有效计划列表；进入运动页的入口收进页底按钮，仍只有一处。
      expect(plan.contains('const WorkoutEntryCard()'), isFalse);
      expect(plan.contains("_sectionHeader('运动计划', controller)"), isTrue);
      expect(plan.contains("Get.toNamed('/boost-workout')"), isTrue);
      // 计划页单独进入时不应无条件挂着运动区。
      final guardAt = plan.indexOf('if (widget.showWorkoutEntry)');
      final sectionAt =
          plan.indexOf("_sectionHeader('运动计划', controller)");
      expect(guardAt, lessThan(sectionAt));
    });
  });

  group('② 复习页「去看待复习」按钮真有落点', () {
    test('按钮不再 setState 一个本就等于 0 的下标，而是切段 + 滚动到锚点', () {
      final src = codeOnly(read('lib/pages/student/tabs/review_tab.dart'));
      expect(src.contains('onGoPending: _goToPending'), isTrue,
          reason: '流程卡按钮必须绑到有滚动的动作');
      expect(src.contains('setState(() => _segment = 0)'), isTrue,
          reason: '切到待复习段仍然要做');
      expect(src.contains('Scrollable.ensureVisible('), isTrue,
          reason: '只切段不滚动 = 点了没反应，必须把分段滚进视野');
      expect(src.contains('key: _segmentAnchor'), isTrue,
          reason: '滚动要有锚点，否则滚不到分段那一行');
      expect(src.contains('controller: _scrollController'), isTrue);
      expect(src.contains('_scrollController.dispose()'), isTrue,
          reason: 'ScrollController 必须释放，泄漏会在切 tab 后累积');
    });
  });

  group('③ 设置收进「我的 > 设置」', () {
    test('我的 tab 有设置入口，指向新路由', () {
      final me = codeOnly(read('lib/pages/student/tabs/me_tab.dart'));
      expect(me.contains("Get.toNamed('/settings')"), isTrue);
      expect(me.contains("title: '设置'"), isTrue);
      // 个人信息入口仍在：设置不是把它搬走，是多一条路。
      expect(me.contains("Get.toNamed('/profile')"), isTrue);
    });

    test('设置页聚合四项，且全用公共卡片（不是复制实现）', () {
      final src = codeOnly(read('lib/pages/shared/settings_page.dart'));
      expect(src.contains('const TtsSettingsTile()'), isTrue);
      expect(src.contains('const ImaSyncCard()'), isTrue);
      expect(src.contains('const UpdateCard()'), isTrue);
      expect(src.contains('const BetaUpdateCard()'), isTrue);
      // 设置页自己不实现任何状态逻辑：徽标 / 下载 / TTS 全在公共组件里。
      expect(src.contains('getStatus('), isFalse);
      expect(src.contains('downloadAndInstall'), isFalse);
    });

    test('ima 同步卡只有一份实现，只有设置页这一处入口', () {
      final card = read('lib/widgets/ima_sync_card.dart');
      final profile = codeOnly(read('lib/pages/shared/profile_page.dart'));
      final settings = codeOnly(read('lib/pages/shared/settings_page.dart'));
      // 公共卡是唯一定义处，也是唯一的状态逻辑所在。
      expect(card.contains('class ImaSyncCard extends StatefulWidget'), isTrue);
      expect(card.contains("await Get.toNamed('/ima-settings')"), isTrue);
      // 2026-12-15 职责重排：ima 同步整项搬离资料页。资料页连 import 都不
      // 该有 —— 留着 import 不实例化是死代码，实例化是第二份入口，两者都要红。
      expect(profile.contains("import '../../widgets/ima_sync_card.dart';"),
          isFalse,
          reason: 'ima 入口已搬去设置页，资料页不该再引用它');
      expect(profile.contains('const ImaSyncCard()'), isFalse);
      // 旧的私有类已删除：留着就会出现两份状态逻辑各自漂移。
      expect(profile.contains('class _ImaSyncCard'), isFalse);
      // 唯一实例化点 = 设置页。
      expect(settings.contains("import '../../widgets/ima_sync_card.dart';"),
          isTrue);
      expect(settings.contains('const ImaSyncCard()'), isTrue);
      // 状态只有一份的证据链：设置页的卡跳 `/ima-settings`，
      // `ImaSettingsPage` 用 `Get.isRegistered` 复用同一个 `ImaController`，
      // 两边不会各持一份状态。
      expect(card.contains("Get.toNamed('/ima-settings')"), isTrue);
      expect(read('lib/pages/shared/ima_settings_page.dart')
          .contains('Get.isRegistered<ImaController>()'), isTrue,
          reason: '配置页必须复用已注册的 ImaController，不许自己再 put 一份');
    });

    test('ima 对老师隐藏（老师没有伴学学生，不给空壳入口）', () {
      // 2026-12-15 起 ima 卡只剩设置页一处实例化，守卫也只剩一处。
      // 「资料页对老师隐藏」不再可判 —— 整项已搬走，判据只盯真正的那一处。
      final settings = codeOnly(read('lib/pages/shared/settings_page.dart'));
      expect(settings.contains("role != 'teacher'"), isTrue,
          reason: '老师没有伴学学生，设置页的 ima 入口必须隐藏');
    });

    test('个人信息页只留「我是谁」，其余四项全搬去设置页', () {
      // 2026-12-15 职责重排：这一页只剩姓名 / 性别 / 任教学科 / 年级 / 学期 /
      // 个人简介的表单 + 积分卡；朗读偏好、ima、版本更新（含测试版）搬去设置页。
      final profile = codeOnly(read('lib/pages/shared/profile_page.dart'));
      final settings = codeOnly(read('lib/pages/shared/settings_page.dart'));
      // 资料页：搬走的四项连 import 都不该留（留 import 不实例化是死代码）。
      for (final gone in [
        'const TtsSettingsTile()',
        'const UpdateCard()',
        'const BetaUpdateCard()',
        'const ImaSyncCard()',
      ]) {
        expect(profile.contains(gone), isFalse,
            reason: '$gone 已整项搬去设置页，资料页不该再实例化');
      }
      // 只留「我是谁」的表单：字段一个不少。兴趣是 `Text` 标题 +
      // `FilterChip` 多选，不走 `labelText`，单独盯。
      for (final field in ['名称', '性别', '任教学科', '年级', '学期', '个人简介']) {
        expect(profile.contains("labelText: '$field'"), isTrue,
            reason: '资料页核心字段 $field 不能丢');
      }
      expect(profile.contains("'兴趣爱好（可多选）'"), isTrue,
          reason: '兴趣爱好是资料页的核心字段之一（标题文案）');
      expect(profile.contains('PointBalanceCard('), isTrue,
          reason: '积分卡是「我是谁」的一部分，留在资料页');
      expect(profile.contains("import 'point_ledger_page.dart';"), isTrue,
          reason: '积分流水页从资料页积分卡进入，是「我是谁」的组成部分');
      // 设置页：四项全在，且都走公共组件（单一真值）。
      for (final kept in [
        'const TtsSettingsTile()',
        'const ImaSyncCard()',
        'const UpdateCard()',
        'const BetaUpdateCard()',
      ]) {
        expect(settings.contains(kept), isTrue,
            reason: '$kept 是设置页承接的条目，搬走一个都算丢');
      }
    });
  });
}
