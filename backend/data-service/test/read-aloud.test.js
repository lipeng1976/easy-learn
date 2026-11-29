import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import test from 'node:test';
import { fileURLToPath } from 'node:url';

import { parseChineseReading, parseChineseReadingOrSingle } from '../src/chinese_reading_import.js';
import { readAloudMultiplier } from '../src/routes/read-aloud.js';

/**
 * 朗读打卡判据。
 *
 * ## 阶梯必须两端一致
 *
 * 客户端算一次分、服务端又算一次分，两份常量隔着语言没法共享。
 * 哪一边的倍数悄悄漂移，孩子的积分就会「手机上显示 20、明细里只有 10」，
 * 而且两边都不报错。所以这里直接读 Dart 常量做跨栈比对。
 *
 * ## 反面对照
 *
 * 每一组阶梯都测「差一秒」：179/180、299/300、599/600。
 * 只测命中值的话，把 `>=` 写成 `>` 也能蒙混过关。
 */

test('朗读积分阶梯：命中与差一秒都正确', () => {
  assert.equal(readAloudMultiplier(0), 0);
  assert.equal(readAloudMultiplier(179), 0);
  assert.equal(readAloudMultiplier(180), 1);
  assert.equal(readAloudMultiplier(299), 1);
  assert.equal(readAloudMultiplier(300), 2);
  assert.equal(readAloudMultiplier(599), 2);
  assert.equal(readAloudMultiplier(600), 4);
  assert.equal(readAloudMultiplier(3600), 4);
});

test('跨栈一致：服务端 TIERS 与 Dart kReadAloudTiers 逐字对应', () => {
  const here = dirname(fileURLToPath(import.meta.url));
  const repoRoot = join(here, '..', '..', '..');
  const dart = readFileSync(
    join(repoRoot, 'frontend', 'lib', 'models', 'point_model.dart'),
    'utf8',
  );
  const m = dart.match(/kReadAloudTiers\s*=\s*\[([\s\S]*?)\];/);
  assert.ok(m, 'Dart 侧找不到 kReadAloudTiers');
  const pairs = [...m[1].matchAll(/seconds:\s*(\d+)[,\s]+multiplier:\s*(\d+)/g)]
    .map((x) => [Number(x[1]), Number(x[2])]);
  assert.deepEqual(pairs, [[180, 1], [300, 2], [600, 4]]);
});

test('语文素材解析：任意层级「第 N 课」都能切，层级漂移不漏课', () => {
  const md = `# 语文朗读素材

# 第1课 春

盼望着，盼望着，东风来了。

## 第 2 篇 夏
夏天是热烈的。

### 第3课 秋
秋天来了。`;
  const lessons = parseChineseReading(md);
  assert.equal(lessons.length, 3);
  assert.deepEqual(lessons.map((l) => l.lessonNo), [1, 2, 3]);
  assert.equal(lessons[0].title, '春');
  assert.ok(lessons[0].body.includes('盼望着'));
  assert.ok(lessons[2].charCount > 0);
});

test('语文素材解析：整篇没有课标题时当第 1 课；空文件返回空', () => {
  const single = parseChineseReadingOrSingle('一只小狗在阳光下奔跑。', '我的素材');
  assert.equal(single.length, 1);
  assert.equal(single[0].lessonNo, 1);
  assert.equal(single[0].title, '我的素材');
  assert.deepEqual(parseChineseReadingOrSingle('   ', '空'), []);
});

test('语文素材解析：base64 图不进正文', () => {
  const md = '# 第1课 测试\n![](data:image/png;base64,AAAA)\n正文在这里。';
  const [lesson] = parseChineseReading(md);
  assert.ok(!lesson.body.includes('base64'));
  assert.ok(lesson.body.includes('正文在这里'));
});
