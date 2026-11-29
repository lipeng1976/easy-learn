# 朗读打卡（英语 + 语文）方案

> 2026-11-29 定稿，同日实现。所有实现只在 `D:\workbuddy-project\handover\easy-learn`。

## 1. 需求与已定决策

学生端「计划」页新增朗读打卡：选素材（app 提供 / 自己拿书读）→ 点开始 → App 录音并计时 → 停止即打卡 → 按时长给积分 → 学生和家长都能查记录。

| 决策点 | 结论 | 理由 |
|---|---|---|
| 录音方式 | **App 内录音**（`record` 7.2.0） | 用户选定；时长直接取自录音，不靠自报 |
| 素材 | **英语 + 语文都要 app 素材** | 英语复用现有 ima 课文；语文新建 ima md 导入 |
| 积分 | **按时长阶梯** | 鼓励读久一点 |
| 记录 | **学生 + 家长都能查** | 家长可监督 |

⚠️ **已知风险（未验证，不假装通过）**：虫子的手机是纯血鸿蒙，APK 跑在卓易通容器里。
App 内录音能否拿到麦克风权限**仍没有真机结论** —— 容器层是否把宿主麦克风透给
Android 应用，查不到公开实测。代码侧已经做到：权限显式声明（清单 + `native_config_test`）、
运行时申请走 `record` 的 `hasPermission()`（默认 `request: true`）、
被拒 / 问不出来 / 启停失败四条路径都有明确提示且不留脏记录（判据
`test/read_aloud_controller_test.dart`）。真机验证仍是验收的最后一项，
验证前不得宣称录音功能可用。

## 2. 数据模型

### 2.1 朗读记录 `read_aloud_log`（本地 sqflite v34 + PG 032）

| 列 | 说明 |
|---|---|
| `id` | 客户端生成 `ra_${uuid}`；服务端写入时采纳服务端 id（R2） |
| `student_id` | 学生 id |
| `subject` | `英语` / `语文`，用 `kSubjectNames` 同一套词 |
| `material_type` | `app`（app 素材）/ `self`（自己拿书读） |
| `material_id` / `material_title` | app 素材时填，自读时为空 / 固定「自备素材」 |
| `duration_sec` | 录音真实时长（秒），start→stop 的单调时钟 Stopwatch，不是手填 |
| `audio_path` | **服务端存储键**（`20261129/<studentId>/<uuid>.m4a`）；空串 = 这次没传上去，音频只在录入设备本地 |
| `audio_mime` | 上传时声明的类型（`audio/mp4`）；读取字节时原样回给播放器 |
| `points` | 本次发放积分（0 = 未达阶梯 / 当日重复不重复给分） |
| `started_at` / `submitted_at` | 开始 / 提交时间 |
| `dedupe_key` | `${studentId}|${yyyyMMdd}|${subject}|${materialKey}`，唯一约束，防重复刷分 |

RLS：`visible_students`（家长可见 active 孩子；学生只读自己）。

### 2.2 素材

- 英语：复用 `reading_book` / `reading_lesson`，加 `subject` 列（值 `英语`，默认兼容既有行）。
- 语文：新建 ima md 导入，目录约定 `教学资料/语文/朗读素材/`，格式为任意层级 `第 N 课 <标题>` + 正文段落。
  解析写成**纯函数** `parseChineseReading`，带单测；切不出课就明确拒绝导入，不存 0 课的书。
- **ima 是可选能力**：未开通 / 无素材时素材区降级为空状态 + 只保留「自己拿书读」，不弹红条、不报错。

## 3. 音频：存储、上传与鉴权播放

### 3.1 链路

| 步 | 动作 | 端点 |
|---|---|---|
| 1 | 录音落本地 `<Documents>/read_aloud/ra_<ts>.m4a` | — |
| 2 | 停止后先把字节传上去，拿存储键 | `POST /data/read-aloud/audio?studentId=&mimeType=`（原始字节） |
| 3 | 写记录，`audioKey` 一起入库 | `POST /data/read-aloud/save` |
| 4 | 回放：先本地文件，没有才去服务端要 | `GET /data/read-aloud/audio?id=<记录id>`（raw） |

**顺序不能反**：先传后写，`audioKey` 才能随记录一次入库。事后补写要走 update，
而 update 会把「这条记录不可改」的约束一起打开。

### 3.2 为什么复用作业附件的存储

「字节存哪、键怎么长、按类型限多大」在 `attachments.js` + `imagestore.js` /
`ossimagestore.js` 里已经定过一次，`IMAGE_DRIVER=fs|oss` 是本机与云上的唯一开关。
朗读录音再写一套存储，多一处实现就多一处漏配，症状是「照片好好的、录音传不上」。

键格式 `<YYYYMMDD>/<studentId>/<uuid>.m4a`，与照片同一套 `buildStorageKey`。

### 3.3 鉴权（两道，都在服务端）

1. **写入**：`audioKey` 只接受本服务存储键，且**第二段必须等于该学生 id**。
   不校验的话，客户端能把别人的键写进自己这行 —— 家长端一播就放出别人家孩子的录音，
   而且全程不报错。
2. **读取**：只收记录 `id`（不收键），SQL 是
   `where id = $1 and student_id = any($2::text[])` —— 可见范围由 RLS 的
   `visible_students` 决定。解除结伴后同一个 id 立刻 404，不需要额外权限表。

**没有音频**与**看不到记录**刻意分开回：同是 404，message 不同
（「没有上传录音」vs「不在你的可见范围内」）。家长据此判断是「等孩子重录」
还是「这不该我看」。

### 3.4 上传失败不影响打卡

弱网、存储没配、服务端 5xx 时 `audioKey` 写空串：**记录照常入库、积分照常发**，
学生端界面提示「这次录音没传上云端，家长端听不到」。理由是孩子确实读了那几分钟，
那段证据不该因为传文件失败而作废。

唯一的失败是「录音本身没成立」：权限被拒、时长 < 1 秒。

### 3.5 码率

`AudioEncoder.aacLc` + 单声道 48kbps。默认码率下一段 10 分钟朗读接近 10MB，
而本机 dev-server 的请求体上限是 12MB —— 越长的朗读越可能「录完传不上去」。
语音清晰度对朗读打卡足够。

### 3.6 已知限制

- **网页版不能录音**：`dart:io` 在 Web 上不存在（`read_aloud_audio_stub.dart`），
  录音页明确提示「请在手机 App 里朗读」。回放不受影响。
- **对象存储部署没有走直读签名**：音频通常 1–3MB，远低于函数 32MiB 响应体上限，
  统一走 `GET .../audio?id=` 更简单。超过 32MiB 的朗读（约 90 分钟）本就不合理。

### 3.7 权限与失败路径（11-29 补）

- **清单**：`android/app/src/main/AndroidManifest.xml` 显式声明 `RECORD_AUDIO`。
  record 插件自己的清单里也有这条，靠 manifest merger 也能合出来 —— 但那是**看不见的约定**
  （插件升级挪了声明、或换掉录音实现，release 包里就一条权限都没有，而症状不是崩溃，
  是 `hasPermission()` 恒为 false）。所以显式写一份，`test/native_config_test.dart` 盯着它。
  iOS 侧加 `NSMicrophoneUsageDescription`：缺了不是 Dart 异常，是原生层直接杀进程。
- **运行时**：`record` 的 `hasPermission()` 默认 `request: true`，第一次调用就弹系统授权框，
  不需要额外权限插件。
- **四条失败路径**，一律不抛、一律不留脏记录：

| 场景 | 表现 |
|---|---|
| 权限被拒 | 红字提示去系统设置允许录音；不调 start、不写 0 秒记录 |
| 权限状态读不出来（通道异常） | 红字带原因。**不抛** —— 页面 `await start()` 没有 catch，抛进异步里就变成「点了没反应」 |
| `start()` 抛（设备被占） | 状态回「未录音」，计时器不启动 |
| `stop()` 抛（设备丢了） | `recording` 立刻落下 + `cancel()` 放开硬件。旧写法这里会停在「录音中」：按钮一直显示「停止并打卡」、秒数还在涨，而麦克风实际早没了 |

- **录音中按返回**：`PopScope` 拦下来问一句（继续朗读 / 放弃并离开）。放弃走 `cancel()`：
  停硬件、删半截文件、不写记录也不发分。控制器是 `Get.put` 的常驻实例，路由 pop 不触发
  `onClose`，没有这一步人回到计划页了、麦克风还亮着、计时还在涨。
- 判据 `test/read_aloud_controller_test.dart`（12 条，含一条「录音中返回」的 widget 判据）。
  证伪两轮：① 去掉 stop 失败路径里的 `_abort()` ⇒ 恰好「stop 抛错」那条红；
  ② `canPop` 改成 `true` ⇒ 恰好「正在录音」那条红，其余仍绿。

## 4. 积分规则

- 新增 `PointAction.readAloud`（`code=readAloud`，家长设置页可见、可调基础分）。
- 阶梯常量**单点定义**在 `point_model.dart`：`kReadAloudTiers = [(180, 1), (300, 2), (600, 4)]`
  （`秒数, 倍数`），取**达到的最高一档**（不累加）。
- 家长设置的基础分 = 3 分钟档的分值（默认 5）；实发 = `基础分 × 倍数`。
  倍数写死在常量里，避免比例换算引入小数和歧义。
- 防刷：`dedupe_key` 唯一约束保证**同一天同一素材只发一次分**；
  重录同一素材仍留记录，但 `points=0`。自读素材的 `materialKey` 用当天日期，所以自读每天最多一次分。
- 未达 3 分钟：留记录，`points=0`（不倒扣）。

## 5. 入口与查询

- 学生端：计划页 `DailyPracticeBlock` 之后、`ReadingTaskCard` 之前插入 `ReadAloudCard`
  （显示今日是否打卡 + 「开始朗读」按钮 + 「记录」入口）。
- 录音页路由 `/read-aloud`：学科切换（英语/语文）→ 素材列表 / 自读 → 开始 → 实时计时 → 停止 → 保存。
- 记录页路由 `/read-aloud-logs`：学生查自己，家长从「积分」tab 查孩子，共用同一个 widget。
  `ReadAloudLogsView` 只收一个 `loadAudio(log)` 回调 —— 走本地还是走服务端由 controller 判断
  （学生优先本地文件、家长只能走服务端）。列表按 `submittedAt` 降序，有音频才显示播放键。

## 6. 验收标准（做完逐条对照）

1. `flutter analyze` 无 error；`flutter test` 新增判据全绿。
2. `npm run verify` 12 项全绿；服务端迁移 032 可在真库执行。
3. 判据必须**证伪**：去掉 `dedupe_key` 唯一约束，恰好「同日同素材只发一次分」变红；
   改成手填时长，恰好「时长来自 start→stop 单调时钟」变红。
   ⚠️ `record` 7.2.0 **没有 duration 流**（只有 onStateChanged / onAmplitudeChanged），
   所以计时用 Stopwatch，不走插件流；页面无暂停功能，墙钟与录音长度一致。
4. DB 版本三处同步（sqflite v34、PG 032、文档）。
5. ima 未开通 / 无素材时：素材区空状态、自读可用、无红条无异常（专门判据）。
6. 家长端能查到孩子的朗读记录（真 API 判据）。
7. **录音鉴权（真 HTTP + 真库，已验）**：
   - 学生上传 → 保存 → 读回，字节逐字节一致；
   - 家长**未结伴**读同一个 id → 404；建 active 关系后 → 200 且字节一致；
   - 另一个学生读 → 404；无票 → 401；
   - `audioKey` 写成别的学生目录 → 400 且不落行。
8. **真机验证（未做不得宣称可用）**：卓易通容器内 `record` 能拿到麦克风、能录出非 0 秒音频；
   权限被拒时界面有明确提示且不产生脏记录；录完能在家长手机上一段段点开听。

## 7. 明确不做

- 不做跟读评分 / 语音识别（无现成能力，且评测准确性无法保证）。
- 不做音频播放的进度记忆 / 变速 / 降噪。
- 不改现有英语阅读任务的"读完一篇"语义；朗读打卡是独立记录，不推进阅读进度。
