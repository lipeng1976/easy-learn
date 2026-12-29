import assert from 'node:assert/strict';
import test from 'node:test';

import { loadConfig } from '../src/config.js';
import { createGateway } from '../src/handler.js';
import { MockModelClient } from '../src/mock-model.js';

/**
 * 每日概念打卡出题（`/ai/checkin/generate`）。
 *
 * 这里只压**会安静出错**的四件事 —— 每一条错了都不会报错，只会让
 * 「学生做对了却被判错」或者「题目根本不存在」：
 *
 * 1. 题型只能是 choice / judge（填空与解答在本地判分下必然误判）；
 * 2. 选择题答案必须是**存在的**选项字母（`E` 落在四选一里 = 永远选不对）；
 * 3. 判断题的 options 由服务端覆盖成 ["正确","错误"]，不信模型措辞；
 * 4. 单条坏题只丢自己，全坏才报错（422/502），不能静默退回「今天没题」。
 */
function build({ intercept } = {}) {
  const config = loadConfig({
    AI_MODEL_CLIENT: 'mock',
    AI_UPLOAD_URL_BASE: 'https://gw.test',
    AI_UPLOAD_SIGNING_SECRET: 'test-secret',
  });
  const model = new MockModelClient({ config, intercept });
  const gateway = createGateway({ config, model });
  return { gateway, model };
}

async function call(gateway, body) {
  const response = await gateway.handle({
    method: 'POST',
    path: '/ai/checkin/generate',
    query: {},
    headers: { 'x-student-id': 'stu_checkin' },
    body,
  });
  return {
    status: response.status,
    json: response.body === '' ? null : JSON.parse(response.body),
  };
}

const ITEMS = [
  { knowledge: '有理数混合运算', wrongCount: 3, wrongReason: '符号写错' },
  { knowledge: '解一元一次方程', wrongCount: 1 },
];

test('checkin：要 4 道就回 4 道，题型交替，答案能被本地判分', async () => {
  const { gateway } = build();

  const res = await call(gateway, { subject: '数学', items: ITEMS, count: 4 });
  assert.equal(res.status, 200);

  const questions = res.json.data.questions;
  assert.equal(questions.length, 4, '题量必须与请求一致');

  const known = new Set(ITEMS.map((item) => item.knowledge));
  for (const q of questions) {
    assert.ok(
      q.type === 'choice' || q.type === 'judge',
      `出了本地判不了的题型：${q.type}`,
    );
    assert.ok(q.stem.trim() !== '', '题干不能为空');
    assert.ok(known.has(q.knowledge), `knowledge 被改写了：${q.knowledge}`);

    if (q.type === 'choice') {
      const letters = ['A', 'B', 'C', 'D', 'E', 'F'];
      const index = letters.indexOf(q.answer);
      assert.ok(index >= 0, `答案不是字母：${q.answer}`);
      assert.ok(
        index < q.options.length,
        `答案 ${q.answer} 超出选项数 ${q.options.length} —— 这道题永远做不对`,
      );
    } else {
      assert.deepEqual(
        q.options,
        ['正确', '错误'],
        '判断题选项必须由服务端固定，不能跟着模型措辞走',
      );
      assert.ok(q.answer === 'T' || q.answer === 'F', `判断题答案应为 T/F：${q.answer}`);
    }
  }

  // 两种题型都出现过才说明「交替出题」真的覆盖到了两条渲染/判分路径。
  const types = new Set(questions.map((q) => q.type));
  assert.equal(types.size, 2, `四种题里只出现了 ${[...types].join('/')}，另一条分支没被走到`);
});

test('checkin：答案字母越界的那道被丢掉，其余保留（不是整批失败）', async () => {
  const { gateway } = build({
    intercept: () => ({
      value: {
        questions: [
          {
            type: 'choice',
            stem: '四个选项，答案却是 E',
            options: ['1', '2', '3', '4'],
            answer: 'E',
            knowledge: '有理数混合运算',
          },
          {
            type: 'judge',
            stem: '这道是好的',
            options: ['正确', '错误'],
            answer: 'T',
            knowledge: '解一元一次方程',
          },
        ],
      },
    }),
  });

  const res = await call(gateway, { items: ITEMS, count: 1 });
  assert.equal(res.status, 200);
  assert.equal(res.json.data.questions.length, 1, '坏题应被丢弃，好题保留');
  assert.equal(res.json.data.questions[0].stem, '这道是好的');
  assert.ok(
    res.json.meta.rejected.some((line) => line.includes('超出选项数')),
    '被丢弃的原因要说出来，否则排查时看不到模型在乱给',
  );
});

test('checkin：判断题的答案是「对」也能归一成 T，options 被覆盖', async () => {
  const { gateway } = build({
    intercept: () => ({
      value: {
        questions: [
          {
            type: 'judge',
            stem: '判断：$0.5=\\frac{1}{2}$',
            // 模型常见的两种走样：选项写成「对/错」、答案写成「对」
            options: ['对', '错', '不一定'],
            answer: '对',
            // 必须是 items 里的知识点：越界题不顶数，否则测不到答案归一
            knowledge: ITEMS[0].knowledge,
          },
        ],
      },
    }),
  });

  const res = await call(gateway, { items: ITEMS, count: 1 });
  assert.equal(res.status, 200);
  const q = res.json.data.questions[0];
  assert.equal(q.answer, 'T');
  assert.deepEqual(q.options, ['正确', '错误']);
});

test('checkin：一条都判不了的时候必须报错，不能静默回空', async () => {
  const { gateway } = build({
    intercept: () => ({
      value: {
        questions: [
          {
            // 本地判不了：既不是 choice 也不是 judge
            type: 'choice',
            stem: '答案字母在选项之外',
            options: ['1', '2'],
            answer: 'D',
            knowledge: '有理数混合运算',
          },
        ],
      },
    }),
  });

  const res = await call(gateway, { items: ITEMS, count: 1 });
  assert.equal(res.status, 502, '全坏应当 502（模型违约），不能 200 + 空数组');
  assert.equal(res.json.error.code, 'schema_violation');
  assert.ok(
    Array.isArray(res.json.error.details?.problems) &&
      res.json.error.details.problems.length > 0,
    '要带上具体被丢掉的原因',
  );
});

test('checkin：items 缺失 / 超量都是 400，且提示说清是哪一条', async () => {
  const { gateway } = build();

  const empty = await call(gateway, { items: [] });
  assert.equal(empty.status, 400);
  assert.match(empty.json.error.message, /items/);

  const noKnowledge = await call(gateway, { items: [{ wrongCount: 2 }] });
  assert.equal(noKnowledge.status, 400);
  assert.match(noKnowledge.json.error.message, /knowledge/);

  const tooMany = await call(gateway, {
    items: Array.from({ length: 7 }, (_, i) => ({ knowledge: `知识点${i}` })),
  });
  assert.equal(tooMany.status, 400);
  assert.match(tooMany.json.error.message, /知识点/);
});

test('checkin：题量被夹在 1..10，模型只收到夹过的数字', async () => {
  const { gateway, model } = build();

  await call(gateway, { items: ITEMS, count: 999 });
  await call(gateway, { items: ITEMS, count: 0 });

  const prompts = model.calls.map((c) => String(c.content));
  assert.ok(
    prompts.some((p) => p.includes('题量：10')),
    'count 999 必须夹成 10 再发给模型',
  );
  assert.ok(
    prompts.some((p) => p.includes('题量：1')),
    'count 0 必须夹成 1（0 道题的打卡没有意义）',
  );
});

test('checkin：模型少出题必须报错，且残缺结果不能写进缓存', async () => {
  let calls = 0;
  const { gateway } = build({
    intercept: () => {
      calls++;
      return {
        value: {
          questions: [
            {
              type: 'choice',
              stem: '只给了一道题',
              options: ['1', '2', '3', '4'],
              answer: 'A',
              knowledge: ITEMS[0].knowledge,
            },
          ],
        },
      };
    },
  });

  const body = { subject: '数学', items: ITEMS, count: 8 };
  const first = await call(gateway, body);
  assert.equal(first.status, 502, '要 8 题只给 1 题必须报错，不能静默收下');
  assert.match(first.json.error.message, /8 题/);

  const second = await call(gateway, body);
  assert.equal(second.status, 502, '第二次仍报错：残缺结果不能被缓存复用');
  assert.equal(calls, 4, '每次请求内部重试一次，共 4 次都打到模型：失败输出没写进缓存');
});

test('checkin：题数够但一半跑出范围 → 报错，且残缺结果不写进缓存', async () => {
  // 真机 12-26：家长配「每次 8 题」，英语教材题只出 4 题。
  // 网关给了 8 道合格题，数据服务按家长指定范围把另外 4 道静默丢掉 ——
  // 网关以为「出满了」，缓存还把这份残缺结果固化，连点几次都是 4 题。
  let calls = 0;
  const { gateway } = build({
    intercept: () => {
      calls++;
      return {
        value: {
          questions: Array.from({ length: 8 }, (_, i) => ({
            type: 'choice',
            stem: `第 ${i + 1} 题`,
            options: ['1', '2'],
            answer: 'A',
            // 前 4 道在范围内，后 4 道是模型「顺手」多出的相关知识点
            knowledge: i < 4 ? ITEMS[0].knowledge : '三角形面积',
          })),
        },
      };
    },
  });

  const body = { subject: '数学', items: ITEMS, count: 8 };
  const first = await call(gateway, body);
  assert.equal(first.status, 502, '要 8 题、范围内只有 4 题必须报错，不能让越界题顶数');
  assert.match(first.json.error.message, /8 题|范围内/);

  const second = await call(gateway, body);
  assert.equal(second.status, 502, '第二次仍报错：残缺结果不能被缓存复用');
  assert.equal(calls, 4, '每次请求内部重试一次，共 4 次都打到模型：越界残缺输出没写进缓存');
});

test('checkin：第一次跑出范围，带错因重试后出满 8 题', async () => {
  // 真机 12-26 下午：严格校验上线后，模型偶发违约让家长连点 4 次都吃 502
  // （每次等 9 秒，界面只有一行灰字，看起来像「点了没反应」）。
  // 违约是随机的，网关应该带着具体错因再问一次，而不是把重试甩给家长。
  const contents = [];
  const { gateway } = build({
    intercept: (one) => {
      contents.push(one.content);
      const first = contents.length === 1;
      return {
        value: {
          questions: Array.from({ length: 8 }, (_, i) => ({
            type: 'choice',
            stem: `第 ${i + 1} 题`,
            options: ['1', '2'],
            answer: 'A',
            knowledge: first && i >= 4 ? '三角形面积' : ITEMS[0].knowledge,
          })),
        },
      };
    },
  });

  const res = await call(gateway, { subject: '数学', items: ITEMS, count: 8 });
  assert.equal(res.status, 200, '模型偶发违约时网关自己重试，不该让家长看到 502');
  const questions = res.json.data.questions;
  assert.equal(questions.length, 8);
  assert.ok(
    questions.every((q) => q.knowledge === ITEMS[0].knowledge),
    '重试结果必须全部落在指定知识点里',
  );
  assert.equal(contents.length, 2, '最多重试一次，不能无限烧模型');
  assert.match(contents[1], /上一次输出不合格/);
  assert.match(contents[1], /范围内只有 4 道/);
});

test('checkin：模型把「知识点+错次+错因」整行抄进 knowledge → 归一回原文', async () => {
  // 真机 12-26 下午第二次事故：提示词把「（累计错 N 次）错因：…」拼在知识点
  // 同一行，又要求「knowledge 一字不差地照抄」，模型就把整行抄了进去 ——
  // 8 道题全越界，网关 502，自动重试的错因也没说清要抄哪一段，连点十几次没用。
  const items = [
    { knowledge: '序数词', wrongCount: 1, wrongReason: '打卡时选了「A. 21th」' },
    { knowledge: '日期表达法', wrongCount: 3, wrongReason: '打卡时选了「D. March the eight」' },
  ];
  const allowed = new Set(items.map((item) => item.knowledge));
  let calls = 0;
  const { gateway, model } = build({
    intercept: () => {
      calls++;
      return {
        value: {
          questions: Array.from({ length: 8 }, (_, i) => {
            const item = items[i % items.length];
            return {
              type: 'choice',
              stem: `第 ${i + 1} 题`,
              options: ['1', '2'],
              answer: 'A',
              knowledge: `${item.knowledge}（累计错 ${item.wrongCount} 次）错因：${item.wrongReason}`,
            };
          }),
        },
      };
    },
  });

  const body = { subject: '英语', items, count: 8 };
  const first = await call(gateway, body);
  assert.equal(first.status, 200, '粘了附加说明的 knowledge 应被归一，不该让家长吃 502');
  assert.equal(first.json.data.questions.length, 8);
  assert.ok(
    first.json.data.questions.every((q) => allowed.has(q.knowledge)),
    'knowledge 必须是家长指定范围的原文，数据服务才认得',
  );
  assert.equal(calls, 1, '这次不该再烧一次模型');

  const second = await call(gateway, body);
  assert.equal(second.status, 200, '缓存命中路径也要是归一后的题');
  assert.ok(
    second.json.data.questions.every((q) => allowed.has(q.knowledge)),
    '缓存里不能存回带错因的原始 knowledge',
  );
  assert.equal(model.calls.length, 1, '第二次应命中缓存');
});

test('checkin：真正无关的知识点不能靠前缀被误归', async () => {
  // 归一只认「知识点原文 + 附加说明（括号/错因）」，不是所有同前缀的词都放行：
  // 否则模型自造一个知识点也会被悄悄改回范围里的名字，家长看不出跑偏。
  let calls = 0;
  const { gateway } = build({
    intercept: () => {
      calls++;
      return {
        value: {
          questions: Array.from({ length: 8 }, (_, i) => ({
            type: 'choice',
            stem: `第 ${i + 1} 题`,
            options: ['1', '2'],
            answer: 'A',
            knowledge: '有理数混合运算应用题',
          })),
        },
      };
    },
  });

  const res = await call(gateway, { subject: '数学', items: ITEMS, count: 8 });
  assert.equal(res.status, 502, '自造知识点不算范围内，不能靠前缀蒙混过关');
  assert.equal(calls, 2, '仍只允许一次自动重试');
});
