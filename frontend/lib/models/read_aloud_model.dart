/// 朗读打卡的记录与素材模型。
///
/// ## 时长必须是录音的真实时长
///
/// `durationSec` 只来自 `record` 插件的 `onDurationChanged`，**不接受手填**。
/// 手填时长 = 积分可以随便刷，而「朗读打卡」立刻退化成「点一下领 20 分」。
/// 判据 `read_aloud_model_test.dart` 盯着这条。
///
/// ## 业务键的稳定口径
///
/// [dedupeKey] = `学生|日期|学科|素材键|时分秒`。
///
/// 第一版没有最后那一段，于是同一天同一篇的**第二条被数据库唯一约束挡掉**，
/// 界面上的表现是「重新朗读永远只有第一条记录」。现在每读一次都是一条：
/// 键只为「这条记录对应哪一笔积分流水」服务，删除记录时用它找到流水做冲抵。
///
/// 防刷不在这个键上 —— 那是服务端的每日封顶（`kReadAloudDailyCap`）。
/// 键一旦改口径，删除记录会找不到原流水（分扣不回来，且不报错），
/// 所以分隔符和顺序写死后不许改。
library;

/// 录音的 MIME —— **单点定义**。
///
/// `record` 用 `AudioEncoder.aacLc` 写出的容器是 `.m4a`，对应 `audio/mp4`。
/// 服务端 `attachments.js` 的 `MIME_EXT` 里 `audio/mp4 → .m4a`，所以上传时
/// 声明的类型必须**逐字**是它：声明成 `audio/aac` 也能过白名单，但落盘扩展名
/// 会变成 `.aac`，而字节其实是 m4a 容器 —— 播放端按扩展名猜格式的种类里，
/// 这是「下下来了、播不出」的经典成因。
const String kReadAloudAudioMime = 'audio/mp4';

/// 一次朗读打卡记录。
class ReadAloudLog {
  const ReadAloudLog({
    required this.id,
    required this.studentId,
    required this.subject,
    required this.durationSec,
    required this.startedAt,
    required this.submittedAt,
    this.materialType = 'self',
    this.materialId = '',
    this.materialTitle = '自备素材',
    this.audioPath = '',
    this.remoteKey = '',
    required this.basePoints,
    this.points = 0,
    this.dedupeKey = '',
  });

  final String id;
  final String studentId;

  /// `英语` / `语文`，与 `kSubjectNames` 同一套词。
  final String subject;

  /// `app`（app 提供的素材）/ `self`（自己拿书读）。
  final String materialType;
  final String materialId;
  final String materialTitle;

  /// 录音真实时长（秒）。
  final int durationSec;

  /// 音频文件的**本地**路径。只有录这段的那台设备能读。
  ///
  /// 学生端回放优先用它（不花流量、断网也能听）；家长端这个值永远是空串。
  final String audioPath;

  /// 音频在**服务端存储**里的键，形如 `20261129/<studentId>/<uuid>.m4a`。
  ///
  /// 空串 = 这次没传上去（上传失败、或这个部署没配存储）。家长端据此判断
  /// 「有没有得听」，而不是去猜本地路径。
  ///
  /// ⚠️ 服务端返回的 `audioPath` 字段装的就是它 —— 服务端的 audio_path 列
  /// 语义是「服务端存储键」，与本地那个 audioPath 同名不同义。所以
  /// [fromJson] 把它读进这里，[fromMap] 读本地那份。
  final String remoteKey;

  /// 有没有任何一端能播：本地文件在，或服务端有键。
  bool get hasAudio => audioPath.isNotEmpty || remoteKey.isNotEmpty;

  /// 家长设置的「3 分钟档」基础分；云端按 `durationSec` 复算最终分。
  ///
  /// ⚠️ 与 [points] 不是一回事：传错会把 5 分当基础分再乘 4 倍。
  final int basePoints;

  /// 本次实发积分；0 = 未达阶梯或当日重复。
  final int points;

  final String startedAt;
  final String submittedAt;

  /// 这条记录对应的业务键；见文件头说明。
  final String dedupeKey;

  bool get isAppMaterial => materialType == 'app';

  /// 展示用时长，如 `4分32秒`。
  String get durationLabel {
    final m = durationSec ~/ 60;
    final s = durationSec % 60;
    return m > 0 ? '$m分${s.toString().padLeft(2, '0')}秒' : '$s秒';
  }

  /// 业务键的**唯一构造入口**。任何地方都不许自己拼字符串。
  ///
  /// 末尾的 `时分秒` 是让同一天同一篇的多次朗读各有一条独立记录的关键；
  /// 同一秒内不可能录完两段，所以秒级足够。
  static String buildDedupeKey({
    required String studentId,
    required DateTime submittedAt,
    required String subject,
    required String materialId,
  }) {
    final yyyyMMdd =
        '${submittedAt.year.toString().padLeft(4, '0')}'
        '${submittedAt.month.toString().padLeft(2, '0')}'
        '${submittedAt.day.toString().padLeft(2, '0')}';
    final hhmmss =
        '${submittedAt.hour.toString().padLeft(2, '0')}'
        '${submittedAt.minute.toString().padLeft(2, '0')}'
        '${submittedAt.second.toString().padLeft(2, '0')}';
    final key = materialId.isEmpty ? 'self' : materialId;
    return '$studentId|$yyyyMMdd|$subject|$key|$hhmmss';
  }

  Map<String, dynamic> toMap() => {
        'id': id,
        'studentId': studentId,
        'subject': subject,
        'materialType': materialType,
        'materialId': materialId,
        'materialTitle': materialTitle,
        'durationSec': durationSec,
        'audioPath': audioPath,
        'remoteKey': remoteKey,
        'basePoints': basePoints,
        'points': points,
        'startedAt': startedAt,
        'submittedAt': submittedAt,
        'dedupeKey': dedupeKey,
      };

  factory ReadAloudLog.fromMap(Map<String, dynamic> m) => ReadAloudLog(
        id: m['id'] as String? ?? '',
        studentId: m['studentId'] as String? ?? '',
        subject: m['subject'] as String? ?? '英语',
        materialType: m['materialType'] as String? ?? 'self',
        materialId: m['materialId'] as String? ?? '',
        materialTitle: m['materialTitle'] as String? ?? '自备素材',
        durationSec: (m['durationSec'] as num?)?.toInt() ?? 0,
        audioPath: m['audioPath'] as String? ?? '',
        remoteKey: m['remoteKey'] as String? ?? '',
        basePoints: (m['basePoints'] as num?)?.toInt() ?? 5,
        points: (m['points'] as num?)?.toInt() ?? 0,
        startedAt: m['startedAt'] as String? ?? '',
        submittedAt: m['submittedAt'] as String? ?? '',
        dedupeKey: m['dedupeKey'] as String? ?? '',
      );

  factory ReadAloudLog.fromJson(Map<String, dynamic> j) => ReadAloudLog(
        id: j['id'] as String? ?? '',
        studentId: j['studentId'] as String? ?? '',
        subject: j['subject'] as String? ?? '英语',
        materialType: j['materialType'] as String? ?? 'self',
        materialId: j['materialId'] as String? ?? '',
        materialTitle: j['materialTitle'] as String? ?? '自备素材',
        durationSec: (j['durationSec'] as num?)?.toInt() ?? 0,
        // 服务端的 audio_path 是**存储键**，不是本地路径 —— 装进 remoteKey。
        // 本地那份路径跨设备没意义，所以这里留空。
        audioPath: '',
        remoteKey: j['audioPath'] as String? ?? '',
        basePoints: (j['basePoints'] as num?)?.toInt() ?? 5,
        points: (j['points'] as num?)?.toInt() ?? 0,
        startedAt: j['startedAt'] as String? ?? '',
        submittedAt: j['submittedAt'] as String? ?? '',
        dedupeKey: j['dedupeKey'] as String? ?? '',
      );
}

/// 打卡页可选的一篇朗读素材。
class ReadAloudMaterial {
  const ReadAloudMaterial({
    required this.id,
    required this.title,
    this.subject = '英语',
    this.subtitle = '',
    this.body = '',
    this.lessonNo = 1,
    this.charCount = 0,
  });

  final String id;
  final String title;
  final String subject;

  /// 展示用副标题（作者 / 来源路径）。
  final String subtitle;

  /// 供学生跟读的正文（可为空 —— 自读素材没有正文）。
  final String body;

  /// 这一个 md 里的第几课。
  final int lessonNo;
  final int charCount;

  factory ReadAloudMaterial.fromJson(Map<String, dynamic> j) =>
      ReadAloudMaterial(
        id: j['id'] as String? ?? '',
        title: j['title'] as String? ?? '未命名素材',
        subject: j['subject'] as String? ?? '英语',
        subtitle: j['sourcePath'] as String? ?? '',
        body: j['body'] as String? ?? '',
        lessonNo: (j['lessonNo'] as num?)?.toInt() ?? 1,
        charCount: (j['charCount'] as num?)?.toInt() ?? 0,
      );
}
