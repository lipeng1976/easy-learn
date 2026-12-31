# 听写功能设计（唯一来源）

> **本文档是听写口径的唯一来源。** 主体内容自 `db/migrations/044_dictation.sql` 头注搬入
> （2026-12-30 整理），044 头注已改为指向本文档（原指向 `doc/dictation-design.md`，
> 路径与文件都不存在 —— `open-items.md` B41 判据之一）。
> **别从代码反着写第二份副本**（教训见 `需求规格说明书.md` v1.1 数字表，`open-items.md` B40）。
> 本文内所有数字与结构均为 2026-12-30 对照代码逐一核实；核实方式随条目标注。

---

## 1. 产品口径：不判分

听写**不是判分功能**。App 只按间隔念词，结束时列出「已念词语清单」，
**学生对纸面答案**，不记对错、无提交接口。
判据：`lib/services/dictation_api.dart` 的 `DictationRepository` 抽象注释原文 ——
「**没有提交分数的接口** —— 判分拍板是「学生自己对答案」，App 不记对错」。

家长与学生共用同一页面（`lib/pages/shared/dictation_page.dart`）。

## 2. 两条词源，两种隔离口径（`src/routes/dictation.js` 头注原文）

**语文走 `dictation_word`（迁移 044 种子）**：教材课后「读读写写」是**公共只读**表，
不是家庭数据 —— 所有认证用户可见，没有 student 参数，所有孩子看到的同一课词表一样。
家长/学生选的是「**第几课**」。

**英语走公共词表库 `公共词表/<年级><学期>/*.md`（2026-12-10 改）**：
家长不必先导入，按**学生档案年级**找到对应词表，直接从 ima MD 解析。
仍然过 `studentScope`（学生角色取自己，家长必须点名且可见），
再确认 mediaId 在这个孩子年级能选到的文件里，否则 A 家长能读 B 年级的词。
选的是「**Unit 几 + From–To**」，`parseWordlist` 给每个 Unit 内从 1 起的 `sort_no`
（见 `word_import.js`），不是整本词序。

🔴 **缺省即边界**：Unit / From / To 都可缺 —— 缺 Unit 取词表第一个单元（前端据此填下拉），
缺 From / To 就是「整个 Unit」，与「不选范围 = 整单元」的产品口径一致。
两个都给且 `from > to` 仍 **400**；**参数校验先于读库、读 ima**。

## 3. 表结构（`db/migrations/044_dictation.sql`）

```sql
CREATE TABLE dictation_word (
  book_key   TEXT NOT NULL,
  unit_no    INTEGER NOT NULL,
  unit_title TEXT NOT NULL DEFAULT '',
  word       TEXT NOT NULL,
  pinyin     TEXT NOT NULL DEFAULT '',
  sort_no    INTEGER NOT NULL,
  PRIMARY KEY (book_key, unit_no, word)
);
```

- **RLS**：`read_public FOR SELECT USING (true)` —— 全局公共只读。
- **唯一写入口是迁移（种子）**：`REVOKE ALL ... FROM app_rls; GRANT SELECT` ——
  应用角色只读，杜绝家庭间串改。
- **新增年级/教材时只加 SET 种子，不动表结构**（044 头注原文）。
- 现有种子 `chinese-g7-shang`（语文七年级上册，2026-12-30 核实 217 行，
  18 篇课文：济南的冬天 / 雨的四季 / 秋天的怀念 / 散步 / 散文诗二首 / 从百草园到三味书屋 /
  往事依依 / 再塑生命的人 / 回忆我的母亲 / 梅岭三章 / 猫 / 我的白鸽 / 大雁归来 /
  小圣施威降大圣 / 皇帝的新装 / 女娲造人 / 寓言四则）。

### 词源与 OCR 校对（044 头注原文）

🔴 词源：ima 公共教材库「**01_语文_七年级上册_统编版.md**」的「读读写写」段。
PDF→MD 表格把词拆成单字且有 OCR 错字，已按课本课后表与三份公开资料交叉校对：

| OCR 错字 | 校对后 |
|---|---|
| 邈遏 | 邋遢 |
| 绒默 | 缄默 |
| 不輟 | 不辍 |
| 衣棠 | 衣裳 |

## 4. 服务端路由（`backend/data-service/src/app.js`，3 条，2026-12-30 核实）

| 路由 | 方法 | 说明 |
|---|---|---|
| `/data/dictation/chinese-lessons` | GET | 按 bookKey 分组列课文（unit_no / title / wordCount） |
| `/data/dictation/chinese-words` | GET | 按 sort_no 取词（播报顺序即此顺序） |
| `/data/dictation/english-words` | GET | 按学生年级定位词表，Unit + From–To 取单元内序号 |

## 5. 客户端三层架构

| 层 | 文件 | 职责 |
|---|---|---|
| 状态机 | `lib/controllers/dictation_runner.dart` | 纯状态机 `DictationPhase {idle, playing, paused, finished}`，判据直驱 |
| 控制 | `lib/controllers/dictation_controller.dart` | Timer 调度 + 出声（`ServerTts`，服务端合成，不依赖设备 TTS） |
| 页面 | `lib/pages/shared/dictation_page.dart` | 三段式交互（见 §6） |

其余：`lib/models/dictation_model.dart`、`lib/widgets/dictation_card.dart`、
`lib/services/dictation_api.dart`（`DictationRepository` 抽象 / `UnavailableDictationRepository` /
`HttpDictationRepository`，3 端点，空值不发）。

关键实现事实：

- **`finish()` vs `stop()`**：结束页由 `phase == finished` 驱动；回 idle 会丢已念清单（Runner 注释）。
- **resume 从 cursor+1 继续**，不重念不跳词。
- **可变字段不重建 controller**：`intervalSeconds` / `repeatCount` 曾在 `late final` 上二次赋值抛
  `LateInitializationError`（2026-12-11 真机踩过，见 Controller 头注）。
- `_announceSeq` 作废机制：旧播报序列被新序列顶掉。
- `speak` 是测试接缝。

## 6. 页面三段式交互（`dictation_page.dart`，1000 行）

1. **选范围**：语文 `_bookKey = 'chinese-g7-shang'` 写死（服务端不猜，客户端写死）；
   英语选 mediaId / Unit / From / To 下拉（**0 是「没选」哨兵**，缺省即边界）。
2. **播报中不显示当前词**（避免学生盯屏幕）。
3. **结束清单无对错**（§1 口径）。

**备词预热**：`_readyBatch = 5` —— 前 5 个词备好即开播；
预览一出现就 `_backgroundPrewarm()`（新进程首次直连实测 **16.5 秒**，之后每个词约 1 秒，
让「看词表」的时间把它吃掉）。备词音频默认 `ServerTts.prepareWords`（本机男声）。

## 7. 判据（`backend/data-service/test/dictation.test.js`，12 条，2026-12-30 核实）

| 判据 | 行号 |
|---|---|
| 语文按 bookKey 列课文，不掺学生维度 | 121 |
| 语文取词按 sort_no 顺序，词条带 word | 129 |
| 英语按学生年级找公共词表，Unit + From/To 取单元内序号 | 136 |
| 英语选到 2 段短语词表：照常按 Unit 出词，不因无音标变空 | 172 |
| 英语不给 From/To 就是整个 Unit，并回传单元目录 | 191 |
| 英语单元名取标题原文，顺序号不被当成 Unit 编号 | 231 |
| 英语缺 Unit 取词表第一个单元，而不是空词表 | 249 |
| 英语只给 From / 只给 To 时另一端取边界 | 261 |
| 英语文件不在当前年级 → 2xx 空词表，不报错 | 279 |
| 英语 from>to 400，且参数校验先于查库和读 ima | 294 |
| 英语缺配置恒 2xx：可用能力没有时静默降级 | 309 |
| 学生角色不传 studentId 也能取公共词表（不空报 400） | 332 |

前端：`frontend/test/dictation_page_test.dart`、`frontend/test/dictation_runner_test.dart`。
