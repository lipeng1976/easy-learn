import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';

import '../services/app_update_service.dart';
import '../services/database_service.dart';

/// 更新检测的三态。用枚举而不是 bool：`checking` 时按钮要转圈、不能重复点。
enum UpdatePhase { idle, checking, downloading, ready, failed }

/// 更新流程的唯一状态源。
///
/// 页面（个人页卡片）与启动弹窗共用同一个实例，避免「两处各查一次、
/// 一个说有新版一个说没有」——那种分叉在服务端的清单变了时尤其容易发生。
class UpdateController extends GetxController {
  // 用 this._service 会把私有字段暴露成命名参数，破坏「只能由工厂注入」的约束。
  // ignore: prefer_initializing_formals
  UpdateController({
    AppUpdateService? service,
    ApkInstaller? installer,
    this.channel = UpdateChannel.stable,
  })  : _service = service, // ignore: prefer_initializing_formals
        _installer = installer; // ignore: prefer_initializing_formals

  /// 本控制器负责的通道。「测试版本验证」用 tag='beta' 的独立实例，
  /// 避免两个通道各查一次、把对方的 info 覆盖掉。
  final UpdateChannel channel;

  AppUpdateService? _service;
  ApkInstaller? _installer;

  final phase = UpdatePhase.idle.obs;
  final info = Rxn<UpdateInfo>();
  final progress = 0.0.obs;
  final message = ''.obs;

  /// 编译期烧入的版本号。构建脚本每次构建都会递增，见 tools/build-local-apk.mjs。
  static const int currentVersionCode =
      int.fromEnvironment('APP_VERSION_CODE', defaultValue: 1);
  static const String currentVersionName =
      String.fromEnvironment('APP_VERSION_NAME', defaultValue: '1.0.0');

  /// 这个包是哪个通道的。构建脚本给本机包烧 `beta`；没烧（云版 / 老包）
  /// 一律按正式版处理，行为与改动前一致。
  static const String currentChannelName =
      String.fromEnvironment('APP_UPDATE_CHANNEL', defaultValue: 'stable');
  static UpdateChannel get currentChannel => currentChannelName.toLowerCase() == 'beta'
      ? UpdateChannel.beta
      : UpdateChannel.stable;

  AppUpdateService get _effectiveService => _service ??= AppUpdateService(
        httpClient: null,
        currentVersionCode: currentVersionCode,
        currentVersionName: currentVersionName,
      );

  ApkInstaller get _effectiveInstaller => _installer ??= const MethodChannelApkInstaller(
        channel: MethodChannel('cn.easylearn.app/updater'),
      );

  /// 候选地址：与业务请求同一份（首选 + FRP 备用），不另造一份配置。
  List<String> get _baseUrls {
    final api = DatabaseService.cloud?.api;
    if (api == null) return const [];
    return <String>[api.activeBaseUrl, ...api.config.fallbackBaseUrls];
  }

  Future<UpdateCheckResult> check({bool showSpinner = true}) async {
    final bases = _baseUrls;
    // 纯本地模式没有数据服务 —— 不是故障，安静跳过（ima 那条硬规矩）。
    if (bases.isEmpty) return const UpdateCheckResult(available: false);
    if (showSpinner) phase.value = UpdatePhase.checking;
    message.value = '';
    try {
      final result = await _effectiveService.check(bases, channel: channel);
      // 必须清空旧 info：服务端从「有新版」回退到「无更新」时，
      // 留着旧对象会让卡片的按钮继续可点，点开却下载不到东西。
      // hasUpdate 从 info 派生，所以这里一赋值，卡片按钮立刻跟着变。
      info.value = result.latest;
      phase.value = UpdatePhase.idle;
      return result;
    } on Object catch (e) {
      message.value = '检查更新失败：$e';
      info.value = null; // 检查失败也不能留着上次的「可升级」状态。
      phase.value = UpdatePhase.failed;
      return const UpdateCheckResult(available: false);
    }
  }

  /// 从可观察的 [info] 派生，卡片按钮才会在检查完成后自动重绘。
  bool get hasUpdate {
    final latest = info.value;
    return latest != null && latest.versionCode > currentVersionCode && latest.hasSafeFileName;
  }

  /// 启动自动提示的**唯一**判据（只作用于正式通道）。纯函数，便于直接证伪。
  ///
  /// 规则：
  /// 1. 正式清单版本更高 → 提示（所有客户端的常规升级）；
  /// 2. 版本更低 → 不提示（Android 会拒绝降级覆盖安装）；
  /// 3. 版本相同 → 只有「装的是测试包 **且** 清单指向另一份包」才提示装回正式版。
  ///
  /// ⚠️ 第 3 条用 `versionName` 排掉「清单指向的就是我手上这个包」：
  /// 正常流程下正式包是重新构建的、versionCode 必然更大（走第 1 条），
  /// 这条只在清单被手工改过 / 版本码撞车时兜底，避免**每次启动都弹**。
  static bool shouldPromptStable(
    UpdateInfo latest, {
    required int currentCode,
    required String currentName,
    required UpdateChannel installedChannel,
  }) {
    if (!latest.hasSafeFileName) return false;
    if (latest.versionCode > currentCode) return true;
    if (latest.versionCode < currentCode) return false;
    return installedChannel == UpdateChannel.beta && latest.versionName != currentName;
  }

  Future<DownloadedApk?> downloadAndInstall() async {
    final latest = info.value;
    if (latest == null || !hasUpdate) return null;
    phase.value = UpdatePhase.downloading;
    progress.value = 0;
    message.value = '';
    try {
      final apk = await _effectiveService.download(
        _baseUrls,
        latest,
        channel: channel,
        onProgress: (received, total) {
          progress.value = total > 0 ? (received / total).clamp(0.0, 1.0) : 0;
        },
      );
      phase.value = UpdatePhase.ready;
      return apk;
    } on UpdateDownloadException catch (e) {
      message.value = e.message;
      phase.value = UpdatePhase.failed;
      return null;
    } on Object catch (e) {
      message.value = '下载失败：$e';
      phase.value = UpdatePhase.failed;
      return null;
    }
  }

  /// 拉起系统安装器。`false` 不是异常 —— 卓易通容器很可能拒绝 intent，
  /// 那种情况下界面必须把 APK 路径告诉用户，让他自己去文件管理器点装。
  Future<bool> install(DownloadedApk apk) => _effectiveInstaller.install(apk.path);

  /// Web 版没有 APK 安装器：下载仍能做，但提示语要说清楚「这是给手机用的包」。
  bool get canInstallApk => !kIsWeb;
}
