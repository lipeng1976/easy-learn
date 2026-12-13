# 英文阅读积分与朗读有效门槛（2026-12-12）

需求原话：「英文阅读也要有积分奖励，超过 5 分钟就算完成一次阅读；朗读打卡，
超过 1 分钟就算一次有效朗读，也有积分。」

## 1. 定下来的口径

| 项 | 口径 |
|---|---|
| 有效阅读 | **一篇**课文读满 300 秒（5 分钟）才算一次；底部按钮未达标是灰的，显示 `阅读中 m:ss / 5:00` 与「还需阅读 … 才能打卡」 |
| 有效朗读 | 录音满 60 秒（1 分钟）算一次，最低档由原来的 3 分钟降到 1 分钟 |
| 阅读积分 | 新增可配置动作 `readingCompleted`（默认 5 分），**每篇一笔**；家长可在积分设置里改分值 / 关掉 |
| 朗读积分 | 仍是阶梯 `60/300/600 秒 → 1/2/4 倍` 基础分，每日封顶 30 分不变 |
| 打卡与进度 | 阅读进度模型**不动**：仍是 `reading_log` 一行 = 读了一篇，顺序锁死、重复打卡幂等 |

三条口径都是「先对齐再动手」定下来的，见本次会话的确认记录。

## 2. 链路

```
ReadingPage(WidgetsBindingObserver)
  └─ openLesson 成功 → ReadingController._startReadingTimer()   [每秒 +1，切后台停表不清零]
  └─ _BottomBar：readingSeconds < 300 ⇒ 按钮 disabled + 倒计时
  └─ 点打卡 → markRead（controller 再守一次 canMarkRead）
       └─ readLesson(durationSec, basePoints)  → POST /data/reading/tasks/read
            └─ 服务端复算 points = durationSec >= 300 ? basePoints : 0
                 insert reading_log(... duration_sec, points)
                 回传 { logId, points, minimumSec }
       └─ PointController.award(
            action: readingCompleted,
            idempotencyKey: reading:<logId>,
            pointsOverride: 服务端回的 points)
```

**为什么积分要服务端复算**：客户端说「我读了 5 分钟」就直接写分值，等于把积分系统关掉。
`read-aloud.js` 的 `TIERS` 是同一条规矩，两边刻意对齐。

**为什么防重键绑 `logId`**：`reading_log` 本来就有一行 = 一篇的唯一约束。断网重试、
双端同时点同一课，服务端回的是**同一行**的 id，第二次 `award` 只会得到 `duplicated`，
不会「进度没变、分又记一笔」。

**记账失败不回滚打卡**：记录已经存好了，分是奖励不是真相。与「每日练习交卷后发分」同款。

## 3. 改了哪些文件

- `db/migrations/045_reading_points.sql`：`reading_log` 加 `duration_sec` / `points`，DEFAULT 0，
  **历史行不补发分**（历史数据永久保留）。
- `backend/data-service/src/routes/reading.js`：`READING_MIN_SECONDS = 300`；`readLesson`
  收 `durationSec` / `basePoints`、复算积分、回传 `logId` / `points`；`listLogs` 带出两列。
- `frontend/lib/models/point_model.dart`：`kReadAloudTiers` 最低档 180 → 60；新增
  `PointAction.readingCompleted`（label / hint / 默认 5 分 / 可配置）。
- `frontend/lib/controllers/point_controller.dart`：`readingKey(logId)` 防重键单点。
- `frontend/lib/controllers/reading_controller.dart`：本篇计时（暂停 / 续表 / 重置）、
  `canMarkRead`、`_basePointsFor`、`_grantReadingPoints`。
- `frontend/lib/pages/student/reading_page.dart`：`WidgetsBindingObserver` 切后台停表、
  底栏倒计时与门槛、打卡后「本次 +N 分」回执。
- `frontend/lib/repositories/reading_repository.dart` 与
  `frontend/lib/services/http_reading_repository.dart`：`readLesson` 加两个可选入参。
- `frontend/lib/models/reading_models.dart`：`ReadingReadResult.logId/points`、
  `ReadingLogEntry.durationSec/points`（老服务端缺字段安全回退）。
- `frontend/lib/widgets/point_widgets.dart`：新动作的图标。

## 4. 判据（都可证伪）

| 位置 | 盯什么 |
|---|---|
| `frontend/test/reading_points_test.dart`（16 条） | 299/300 边界、切后台停表、倒计时随秒推进、家长配置分值 / 关掉、服务端分值优先、重试幂等、记账失败不回滚、新动作与回包解析 |
| `backend/data-service/test/reading-points.test.js`（9 条） | 服务端插入的 `duration_sec/points`、差一秒 0 分、`logId` 回传、重复打卡不插入、越界 400、记录列表带时长与积分、**跨栈**比对 Dart 门槛与朗读阶梯 |
| `backend/data-service/test/read-aloud.test.js` / `frontend/test/read_aloud_model_test.dart` | 59/60、299/300、599/600 差一秒反面与跨栈阶梯一致 |
| `scripts/verify.mjs` 第 19 段（6 条） | 门槛前后端一致、发分接线、切后台 observer、朗读 60 秒阶梯 |

**证伪记录**：
1. 阅读页按钮改回 `onPressed: busy ? null : onMark` ⇒ 恰好「刚打开：按钮灰着…」那条红，
   `verify` 恰好「阅读页倒计时 + …未达标按钮不可点」红，其余全绿；还原复绿。
2. 服务端 `points` 改回无条件 `basePoints` ⇒ 恰好「差一秒不算一次有效阅读」红，
   `verify` 恰好「5 分钟门槛前后端一致且两处都守」红，其余全绿；还原复绿。

## 5. 已知边界 / 下一步

- 🔴 **时长由客户端计时上报，服务端只做门槛判定与分值复算**（与朗读录音同款）。
  能防「随手点一下就领分」，防不了刻意伪造上报。真要服务端计时，需要签发
  `started_at` 的端点 + 服务端累计时长，属于下一阶段。
- 切课 / 退页会把本篇计时归零；切后台只暂停不清零。**没有跨页面的累计阅读时长**，
  所以「一篇文章分三次各读 2 分钟」不算一次有效阅读（当前按「一次打开读满 5 分钟」算）。
- 家长把动作关掉时 `_basePointsFor` 传 0，服务端也记 `points=0`，不会出现
  「记录写着 +5、明细里找不到」的怪账。
- 阅读**没有每日积分封顶**：5 分钟一篇本身已是门槛，家长仍可通过分值设置调小或关掉。
