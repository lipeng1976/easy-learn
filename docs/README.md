# 文档索引

> 最后整理：2026-12-30（与代码同步刷新）。本仓 `docs/` 分四类：**用户手册**、**设计与现状文档**、**历史记录（留档备查）**、**整理版基线快照**。

## 接手先读

| 文档 | 内容 |
|---|---|
| [`../README.md`](../README.md) | 技术栈、本地启动、环境变量、建库、交接注意事项 |
| [`migration.md`](migration.md) | ★ 全量源码迁入映射、排除清单、已知规范差异、验收口径 |
| [`local-deployment.md`](local-deployment.md) | ★ 本机后台启动链路：看门狗新指向、依赖联接、数据库沿用与回滚 |
| [`DETAIL.md`](DETAIL.md) | ★ 「静默失败」全表与判据纪律（原工程治理沉淀） |
| [`需求规格说明书.md`](需求规格说明书.md) | ★ 全貌入口：产品/架构/关键约定，实现变了要回来改它 |

## 用户手册（怎么用）

| 文档 | 给谁 | 说明 |
|---|---|---|
| [`操作手册.md`](操作手册.md) | 学生 / 家长 / 老师 | 每一步点哪里、看到什么、出错怎么办；与 app 内「使用帮助」页同口径 |
| app 内 `lib/pages/shared/help_page.dart` | 三端 | 纯静态三视角手册（学生/家长/老师），入口「我的 → 使用帮助」 |

## 设计与现状文档（当前实现口径）

| 主题 | 文档 |
|---|---|
| 复习与错题 | `错题闭环设计.md`、`review-vs-plan.md`、`exam-mistake-import.md` |
| 打卡与出题 | `student-daily-checkin-layout.md`、`subject-board-design.md`、`subject-textbook-design.md`、`textbook-ima-format.md`、`concept-drill-c-plan.md`、`专注计时设计.md` |
| 英语能力 | `word-checkin-design.md`、`word-checkin-ima-prompt.md`、`english-reading-points-design.md`、`read-aloud-design.md` |
| ima 知识库 | `ima-integration-design.md`、`shared-ima-design.md` |
| 萌宠 / 听写 | `pet-design.md`、`dictation-design.md`（2026-12-30 补，见下） |
| 其他 | `multi-device-architecture.md`、`parent-push-notification-todo.md`、`open-items.md`（⚠️ 头部标注截至 2026-09-28，状态以各节内最新补记为准） |

### ✅ 两块成体系的功能已补设计文档（2026-12-30 · `open-items.md` **B41** 已修）

2026-12-30 体检查出萌宠与听写**零设计文档**（判据：`find . -iname '*pet*' -name '*.md'` 返回空；
`044` 头注「听写交互见 `doc/dictation-design.md`」指向一个不存在的文件）。**同日已修**：

| 功能 | 新文档 | 做法 |
|---|---|---|
| **萌宠** | [`pet-design.md`](pet-design.md) | 把 `046~049` 头注**搬进来并标注日期**成为唯一来源；迁移头注加指向。含 2026-12-30 逐项核实：4 宠物 / 15 技能双源一致 / 视频清单 9→11 演进 / 10 条路由 / RLS 两种口径 / 规则真值 / 76 条台词库 / v37 主键 |
| **听写** | [`dictation-design.md`](dictation-design.md) | 把 `044` 头注搬进来（词源 / OCR 校对 / 「只加 SET 种子不动表结构」）；`044` 头注指向已顺手从 `doc/` 改 `docs/`。含两段式交互、不判分口径、3 条路由、三层架构、12 条测试判据 |

> 补文档时**别从代码反着写一份「设计说明」** —— 那只会变成第二份会漂的副本。
> 正确做法就是把 `046~049` 的头注**搬过来并标注日期**，让它们成为唯一来源，
> 迁移文件里改成指过来。否则就是 `需求规格说明书.md` v1.1 里那种
> 「同一事实多处副本、只改了一处」的老毛病。

## 历史记录（留档备查，不是待办清单）

| 阶段 | 文档 |
|---|---|
| 上云与架构 | `architecture-refactor-plan.md`、`cloud-migration-plan.md`、`self-hosting-feasibility.md` |
| 发版与安卓 | `release-guide.md`、`android-deploy-guide.md` |
| 阿里云阶段 | `aliyun-deploy-plan.md`、`stage-archive-aliyun.md`、`android-deploy-guide.md`、`credential-rotation-and-hygiene.md`、`auth-extension-seams.md` |
| 火山引擎阶段 | `volcengine-decloud-plan.md`、`volcengine-migration-plan.md` |
| 本地化搬迁 | `local-migration-plan.md`、`migration-2026-10-18.md` |
| 数据治理 | `historical-data-plan.md` |

> ⚠️ 这几份描述的是**当时的决策**，与当前混云形态（阿里云 FC/RDS/OSS + 百炼）的对应关系：
> `volcengine-decloud-plan.md` §13 是唯一与当前形态一致的（2026-09-30 拍板留档）。

## 整理版基线快照（`baseline/`）

上一轮交付的 59 个规范骨架文件，**完整保留、不删除**。它们是「目标规范形态」，不是当前运行真值：

| 位置 | 内容 |
|---|---|
| `baseline/frontend/` | Flutter 分层骨架（config / core / data / pages）+ 相对路径规则判据 |
| `baseline/backend/` | 双服务最小骨架 + `shared/{config,paths,session}.js` 单点规范 |
| `baseline/db/` | `001_schema.sql` 合并终态 DDL（43 表 / **42** 开 RLS / `rel_path` 域）+ 字典种子。⚠️ 2026-12-30 订正：原写 44 —— `app_dict` 刻意不开（公共只读字典，注释在 `001_schema.sql` 内），且 `grep -c "ENABLE ROW LEVEL SECURITY"` 会数到循环模板行，**真数法是循环内 33 + 单独 9 = 42** |
| `baseline/docs/` | 架构、环境、数据库、源码索引、交接注意事项、文档索引 |
| `baseline/scripts/` | `init-db.mjs` / `check-env.mjs` / `create-user.mjs` / `verify.mjs` |

> ⚠️ `baseline/db/001_schema.sql` 是合并终态，**不能对已有库直接执行**；
> 现有库继续走 `db/migrations/001~049.sql`（当前唯一真值）。两者差异见 [`migration.md`](migration.md) §4。

## UI 设计（2026-12-14 改版）

| 位置 | 内容 |
|---|---|
| `ui-design-20261214/ui-design-spec.html` | 三端 tab / 令牌 / 职责重排的设计规范（页面内嵌样式） |
| `ui-design-20261214/prototype/` | 改版原型 |

> 判据：`frontend/test/*_navigation_map_test.dart`、`*_chrome_test.dart`、`teacher_me_tab_test.dart`。
> 改导航/布局前先跑判据，别只看设计稿。