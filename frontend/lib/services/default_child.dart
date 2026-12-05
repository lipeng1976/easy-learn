import 'database_service.dart';

/// 家长「默认孩子」偏好：打开 App 时先看谁。
///
/// ## 为什么存本机、不写用户档案
///
/// 这是**这台设备上打开 App 看谁**的偏好，不是孩子或家长的属性。
/// 与 `AppSettings.restReminderMinutes` 同一条路线：写进 `app_setting`（v27），
/// 不需要迁移表结构，服务端零改动。
///
/// ## 为什么 key 要带家长 id
///
/// 一台手机上可能有爸爸和妈妈两个账号。key 不带 parentId 的话，
/// 爸爸设了老大，妈妈登录后会被静默带到老大的页面 ——
/// 又是一个「配置串到别人身上」的静默失败（见 11-13 英语配置那次）。
///
/// ## 坏数据怎么处理
///
/// `load` 只负责把存的字符串读回来，**不判断它是不是有效孩子**。
/// 孩子解绑后 id 会失效，但那时该回退到第一个孩子，而不是清掉设置 ——
/// 重新结伴后默认仍然生效。有效性交给 `ParentController` 对照结伴列表判断。
abstract final class DefaultChildSettings {
  static const String prefix = 'parent.defaultStudent.';

  static String keyFor(String parentId) => '$prefix$parentId';

  /// 读默认孩子 id。没设过 / 读坏了都返回 null，**不抛**：
  /// 偏好读不出来时正确表现是「按原样进第一个孩子」，不是让家长首页打不开。
  static Future<String?> load(String parentId) async {
    if (parentId.isEmpty) return null;
    try {
      final raw = await DatabaseService.instance.readLocalSetting(keyFor(parentId));
      if (raw == null || raw.trim().isEmpty) return null;
      return raw.trim();
    } catch (_) {
      return null;
    }
  }

  /// 记下默认孩子 id。写失败不抛：这次没记住，下次重设即可。
  static Future<void> save(String parentId, String studentId) async {
    if (parentId.isEmpty || studentId.isEmpty) return;
    try {
      await DatabaseService.instance.writeLocalSetting(
        keyFor(parentId),
        studentId,
      );
    } catch (_) {
      // 设置项不是关键路径，见上。
    }
  }
}
