import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 2026-12-14 三处二次调整的判据（真跑 + 还原证伪，不只看「全绿」）：
///   ① 提升 tab 直接铺开计划内容、运动入口只在页顶一处；
///   ② 复习页「去看待复习」点了真滚到分段（不是 setState 一个本就等于 0 的下标）；
///   ③ 四项设置收进「我的 > 设置」，公共卡片单一真值，ima 对老师隐藏。
///
/// 判据刻意盯「会静默出错」的点：入口只在一处、卡片只有一份实现、
/// 滚动真的绑了锚点。光看页面能渲染证明不了这些。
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

    test('ima 同步卡只有一份实现，个人信息页与设置页共用', () {
      final card = read('lib/widgets/ima_sync_card.dart');
      final profile = codeOnly(read('lib/pages/shared/profile_page.dart'));
      final settings = codeOnly(read('lib/pages/shared/settings_page.dart'));
      // 公共卡是唯一定义处，两处都从它 import。
      expect(card.contains('class ImaSyncCard extends StatefulWidget'), isTrue);
      expect(card.contains("await Get.toNamed('/ima-settings')"), isTrue);
      expect(profile.contains("import '../../widgets/ima_sync_card.dart';"),
          isTrue);
      expect(settings.contains("import '../../widgets/ima_sync_card.dart';"),
          isTrue);
      // 旧的私有类已删除：留着就会出现两份状态逻辑各自漂移。
      expect(profile.contains('class _ImaSyncCard'), isFalse);
      expect(profile.contains('const ImaSyncCard()'), isTrue);
      expect(settings.contains('const ImaSyncCard()'), isTrue);
    });

    test('ima 对老师隐藏（老师没有伴学学生，不给空壳入口）', () {
      final profile = codeOnly(read('lib/pages/shared/profile_page.dart'));
      final settings = codeOnly(read('lib/pages/shared/settings_page.dart'));
      expect(profile.contains("DatabaseService.isCloud && user.role != 'teacher'"),
          isTrue,
          reason: '个人信息页对老师必须隐藏 ima 卡');
      expect(settings.contains("role != 'teacher'"), isTrue,
          reason: '设置页同样对老师隐藏 ima 卡');
    });

    test('个人信息页其余三项保留（家长 / 老师的老入口没被搬走）', () {
      final profile = codeOnly(read('lib/pages/shared/profile_page.dart'));
      for (final kept in [
        'const TtsSettingsTile()',
        'const UpdateCard()',
        'const BetaUpdateCard()',
      ]) {
        expect(profile.contains(kept), isTrue,
            reason: '$kept 是个人信息页原有项，用户要求保留');
      }
    });
  });
}
