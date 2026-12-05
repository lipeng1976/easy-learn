import { after, before, test } from 'node:test';
import assert from 'node:assert/strict';

import { assertAuthRoleScoped, assertRlsEnforced, createPool } from '../src/db.js';
import { createApp } from '../src/app.js';

/**
 * 班级功能的契约判据（迁移 036，2026-12-02）。
 *
 * 覆盖用户描述的那条完整链路：
 *   老师建班 → 学生凭号申请 → 发布当天作业 → 同学接收/忽略。
 *
 * 每组都带一条**反面**：老师不能读学生作业、非本班学生看不到成员、
 * 家长不能申请、重复接受不造第二条作业。没有反面的"全绿"不算判据。
 */

const SECRET = 'classroom-test-secret-not-for-production';
const PG = {
  host: process.env.TEST_PG_HOST,
  port: Number(process.env.TEST_PG_PORT ?? 0),
  database: process.env.TEST_PG_DATABASE,
  adminUser: process.env.TEST_PG_ADMIN_USER,
  adminPassword: process.env.TEST_PG_ADMIN_PASSWORD,
  appUser: process.env.TEST_PG_APP_USER,
  appPassword: process.env.TEST_PG_APP_PASSWORD,
  authUser: process.env.TEST_PG_AUTH_USER,
  authPassword: process.env.TEST_PG_AUTH_PASSWORD,
};
const PASSWORD = 'abc123';

let adminPool;
let appPool;
let authPool;
let app;

async function call(method, pathname, { token, query, body } = {}) {
  const res = await app({
    method,
    pathname,
    query: query ?? {},
    headers: token ? { authorization: `Bearer ${token}` } : {},
    body: body ?? {},
  });
  return { status: res.status, json: JSON.parse(res.body) };
}

async function signup(role, phone, subject) {
  const res = await call('POST', '/auth/register', {
    body: {
      phone, password: PASSWORD, role,
      name: `${role}-${phone.slice(-2)}`,
      ...(subject ? { subject } : {}),
    },
  });
  assert.equal(res.status, 200, JSON.stringify(res.json));
  return { token: res.json.data.token, userId: res.json.data.user.id };
}

let teacher;
let studentA;
let studentB;
let outsider;
let parent;

before(async () => {
  if (!PG.host || !PG.database) {
    throw new Error('班级契约测试需要 PostgreSQL：请用 npm test 或提供 TEST_PG_*');
  }
  adminPool = createPool({
    host: PG.host, port: PG.port, database: PG.database,
    user: PG.adminUser, password: PG.adminPassword, max: 2,
  });
  // app_user 上的级联会带走班级行；receipt / share 也随黑板级级联。
  await adminPool.query(`
    delete from app_user;
    delete from homework;
  `);

  appPool = createPool({
    host: PG.host, port: PG.port, database: PG.database,
    user: PG.appUser, password: PG.appPassword, max: 4,
  });
  authPool = createPool({
    host: PG.host, port: PG.port, database: PG.database,
    user: PG.authUser, password: PG.authPassword, max: 4,
  });
  assert.equal(await assertRlsEnforced(appPool), PG.appUser);
  assert.equal(await assertAuthRoleScoped(authPool), PG.authUser);

  app = createApp({ pool: appPool, authPool, sessionSecret: SECRET });

  teacher = await signup('teacher', '13800003001', '数学');
  studentA = await signup('student', '13800003002');
  studentB = await signup('student', '13800003003');
  outsider = await signup('student', '13800003004');
  parent = await signup('parent', '13800003005');
  // 花名册底色只认个人页规范词，测试里造一男一女的反面数据。
  await adminPool.query(
    `update app_user set gender = v.gender
       from (values ($1::text, '男'), ($2::text, '女')) as v(id, gender)
      where app_user.id = v.id`,
    [studentA.userId, studentB.userId],
  );
});

after(async () => {
  await appPool?.end().catch(() => {});
  await authPool?.end().catch(() => {});
  await adminPool?.end().catch(() => {});
});

let classCode;
let classroomId;
let homeworkId;
let otherClassId;

test('建班：只有老师能建，班级号由服务端生成', async () => {
  const denied = await call('POST', '/data/classroom', {
    token: studentA.token, body: { name: '学生不能建的班' },
  });
  assert.equal(denied.status, 403, JSON.stringify(denied.json));

  const res = await call('POST', '/data/classroom', {
    token: teacher.token,
    body: {
      name: '四年级二班', schoolCode: 'cs', classNo: '240601',
      id: 'client-made-id', code: 'HACKED',
    },
  });
  assert.equal(res.status, 200, JSON.stringify(res.json));
  const room = res.json.data.classroom;
  assert.notEqual(room.id, 'client-made-id', 'R2：id 只能服务端给');
  assert.equal(room.code, 'CS240601', '2字母学校简称 + 6位班号，统一大写');
  assert.notEqual(room.code, 'HACKED', '客户端自报的班级号不采纳');

  const badSchool = await call('POST', '/data/classroom', {
    token: teacher.token, body: { name: '坏号', schoolCode: 'C', classNo: '240601' },
  });
  assert.equal(badSchool.status, 400, '学校简称必须恰好两位字母');
  const badNo = await call('POST', '/data/classroom', {
    token: teacher.token, body: { name: '坏号', schoolCode: 'CS', classNo: '24A601' },
  });
  assert.equal(badNo.status, 400, '班号必须是 6 位数字');
  const dup = await call('POST', '/data/classroom', {
    token: teacher.token, body: { name: '重号', schoolCode: 'CS', classNo: '240601' },
  });
  assert.equal(dup.status, 400, '同号建班明确报错，不静默换号');
  classCode = room.code;
  classroomId = room.id;

  const listed = await call('GET', '/data/classroom', { token: teacher.token });
  assert.equal(listed.json.data.items.length, 1);
  assert.equal(listed.json.data.items[0].roleInClass, 'head', '建班的人就是班主任');
});

test('反面：老师注册成功 ≠ 老师能读全班作业（visible_students 没有并入）', async () => {
  const created = await call('POST', '/data/homework', {
    token: studentA.token,
    body: {
      studentId: studentA.userId,
      title: '今天的数学', subject: '数学', dueAt: new Date().toISOString(),
    },
  });
  assert.equal(created.status, 200, JSON.stringify(created.json));
  homeworkId = created.json.data.item.id;

  const asTeacher = await call('GET', '/data/homework', { token: teacher.token });
  assert.deepEqual(asTeacher.json.data.items, []);
});

test('申请加入：凭班级号即加入；重复申请不是错误；错号 400；家长被拒', async () => {
  const wrong = await call('POST', '/data/classroom/apply', {
    token: studentA.token, body: { code: 'ZZ999999' },
  });
  assert.equal(wrong.status, 400);

  const parentDenied = await call('POST', '/data/classroom/apply', {
    token: parent.token, body: { code: classCode },
  });
  assert.equal(parentDenied.status, 403);

  const first = await call('POST', '/data/classroom/apply', {
    token: studentA.token, body: { code: classCode.toLowerCase() },
  });
  assert.equal(first.status, 200, JSON.stringify(first.json));
  assert.equal(first.json.data.joined, true);
  assert.equal(first.json.data.member.status, 'active', '申请即加入：显式写 active');

  const again = await call('POST', '/data/classroom/apply', {
    token: studentA.token, body: { code: classCode },
  });
  assert.equal(again.json.data.joined, false, '重复申请幂等');

  const joinedB = await call('POST', '/data/classroom/apply', {
    token: studentB.token, body: { code: classCode },
  });
  assert.equal(joinedB.json.data.joined, true);

  const mine = await call('GET', '/data/classroom', { token: studentA.token });
  assert.equal(mine.json.data.items.length, 1);
  assert.equal(mine.json.data.items[0].roleInClass, 'student');
});

test('成员列表：老师看得到名字；未加入的人看不到这个班（RLS 反面）', async () => {
  const res = await call('GET', '/data/classroom/members', {
    token: teacher.token, query: { classroomId },
  });
  assert.equal(res.status, 200, JSON.stringify(res.json));
  const names = res.json.data.items.map((x) => x.name);
  assert.ok(names.includes('student-02'), JSON.stringify(names));
  assert.ok(names.includes('student-03'));
  const byId = Object.fromEntries(
    res.json.data.items.map((x) => [x.studentId, x]),
  );
  assert.equal(byId[studentA.userId]?.gender, '男', '男生底色要拿得到规范性别词');
  assert.equal(byId[studentB.userId]?.gender, '女', '女生底色要拿得到规范性别词');
  const raw = JSON.stringify(res.json.data.items);
  assert.ok(!raw.includes('phone'), '姓名函数只回 id + name + student_no + gender，不能把手机号漏出去');

  const denied = await call('GET', '/data/classroom/members', {
    token: outsider.token, query: { classroomId },
  });
  assert.equal(denied.status, 403, '未加入的人连班级行都不该看到');
});

test('发布：只有本班学生能发自己的作业；发布者自己不在收件箱', async () => {
  const outsiderRoom = await call('POST', '/data/classroom', {
    token: teacher.token,
    body: { name: '另一个班', schoolCode: 'CS', classNo: '240602' },
  });
  const otherId = outsiderRoom.json.data.classroom.id;
  otherClassId = otherId;

  const notMember = await call('POST', '/data/classroom/share', {
    token: outsider.token, body: { classroomId, homeworkId },
  });
  assert.equal(notMember.status, 403);

  const wrongRoom = await call('POST', '/data/classroom/share', {
    token: studentA.token, body: { classroomId: otherId, homeworkId },
  });
  assert.equal(wrongRoom.status, 403, '跨班发布必须被挡住');

  const notMine = await call('POST', '/data/classroom/share', {
    token: studentB.token, body: { classroomId, homeworkId },
  });
  assert.equal(notMine.status, 403, '不能发布别人的作业');

  const res = await call('POST', '/data/classroom/share', {
    token: studentA.token, body: { classroomId, homeworkId },
  });
  assert.equal(res.status, 200, JSON.stringify(res.json));
  assert.equal(res.json.data.recipients, 1, '此刻班里只有 A、B 两人，除发布者外一条');
  assert.equal(res.json.data.share.senderName, 'student-02');

  const duplicate = await call('POST', '/data/classroom/share', {
    token: studentA.token, body: { classroomId, homeworkId },
  });
  assert.equal(duplicate.json.data.duplicated, true, '重复发布不产生第二条与第二次通知');

  const senderInbox = await call('GET', '/data/classroom/inbox', { token: studentA.token });
  assert.deepEqual(senderInbox.json.data.items, [], '发布者不接收自己的作业');
});

test('已发布列表：join classroom 后 id 不歧义；只列出自己发的', async () => {
  const sent = await call('GET', '/data/classroom/share/sent', { token: studentA.token });
  assert.equal(sent.status, 200, JSON.stringify(sent.json));
  assert.equal(sent.json.data.items.length, 1);
  assert.equal(sent.json.data.items[0].title, '今天的数学');
  assert.equal(sent.json.data.items[0].classroomName, '四年级二班');

  const other = await call('GET', '/data/classroom/share/sent', { token: studentB.token });
  assert.equal(other.status, 200, JSON.stringify(other.json));
  assert.deepEqual(other.json.data.items, [], '只回我发布的，不串别人的');
});

test('接收：同学看到待处理 → 接受后自己名下新建作业；重复接受不多建', async () => {
  const inbox = await call('GET', '/data/classroom/inbox', { token: studentB.token });
  assert.equal(inbox.status, 200, JSON.stringify(inbox.json));
  assert.equal(inbox.json.data.items.length, 1);
  const item = inbox.json.data.items[0];
  assert.equal(item.status, 'pending');
  assert.equal(item.title, '今天的数学');
  assert.equal(item.senderName, 'student-02');
  assert.ok(item.receiptId && item.shareId);

  const before = await call('GET', '/data/homework', { token: studentB.token });
  assert.equal(before.json.data.items.length, 0);

  const accepted = await call('POST', '/data/classroom/inbox/respond', {
    token: studentB.token, body: { receiptId: item.receiptId, action: 'accepted' },
  });
  assert.equal(accepted.status, 200, JSON.stringify(accepted.json));
  assert.equal(accepted.json.data.idempotent, false);
  assert.ok(accepted.json.data.homework.id, '接受必须真的生成一份新作业');
  assert.match(accepted.json.data.homework.title, /班级/);

  const after = await call('GET', '/data/homework', { token: studentB.token });
  assert.equal(after.json.data.items.length, 1, '自己的作业下就多了一条');

  const retry = await call('POST', '/data/classroom/inbox/respond', {
    token: studentB.token, body: { receiptId: item.receiptId, action: 'accepted' },
  });
  assert.equal(retry.json.data.idempotent, true);
  const afterRetry = await call('GET', '/data/homework', { token: studentB.token });
  assert.equal(afterRetry.json.data.items.length, 1, '重试不能造第二条作业');

  const pending = await call('GET', '/data/classroom/inbox', { token: studentB.token });
  assert.deepEqual(pending.json.data.items, [], '已处理的不再出现在待处理列表');
});

test('忽略：只改回执状态，不新建作业，也没有其它动作', async () => {
  const inbox = await call('GET', '/data/classroom/inbox', { token: outsider.token });
  assert.deepEqual(inbox.json.data.items, [], '班外人没有待处理项');

  // outsider 自己也加入同一个班才能收到（前一个用例里它被建了班但没加入）。
  await call('POST', '/data/classroom/apply', {
    token: outsider.token, body: { code: classCode },
  });
  const fresh = await call('POST', '/data/classroom/share', {
    token: studentA.token,
    body: {
      classroomId,
      // 换一份作业，避免撞"同一份不重复发"的唯一约束。
      homeworkId: (await call('POST', '/data/homework', {
        token: studentA.token,
        body: {
          studentId: studentA.userId,
          title: '语文抄写', subject: '语文', dueAt: new Date().toISOString(),
        },
      })).json.data.item.id,
    },
  });
  assert.equal(fresh.json.data.recipients, 2, '新加入的 outsider 也能收到班里新发的作业');

  const list = await call('GET', '/data/classroom/inbox', { token: outsider.token });
  assert.equal(list.json.data.items.length, 1);
  const receiptId = list.json.data.items[0].receiptId;

  const ignored = await call('POST', '/data/classroom/inbox/respond', {
    token: outsider.token, body: { receiptId, action: 'ignored' },
  });
  assert.equal(ignored.json.data.homework, null, '忽略不新建作业');
  const myHomework = await call('GET', '/data/homework', { token: outsider.token });
  assert.deepEqual(myHomework.json.data.items, []);
  const pending = await call('GET', '/data/classroom/inbox', { token: outsider.token });
  assert.deepEqual(pending.json.data.items, []);
  const anyStatus = await call('GET', '/data/classroom/inbox', {
    token: outsider.token, query: { status: 'ignored' },
  });
  assert.equal(anyStatus.json.data.items.length, 1, '忽略后可在历史里查到，只是待处理里没有');
});

test('接口侧面：非法 action / 非法 status 404 式静默都不允许，明确 400', async () => {
  const bad = await call('POST', '/data/classroom/inbox/respond', {
    token: studentA.token, body: { receiptId: 'whatever', action: 'maybe' },
  });
  assert.equal(bad.status, 400);
  const badStatus = await call('GET', '/data/classroom/inbox', {
    token: studentA.token, query: { status: 'whatever' },
  });
  assert.equal(badStatus.status, 400);
});

// ===== 迁移 037：任课老师、班主任转让、作业完成情况 =====

let teacherChinese;
let teacherMath;

test('老师注册必须带科目；科目是服务端过滤依据，不是客户端参数', async () => {
  const noSubject = await call('POST', '/auth/register', {
    body: { phone: '13800003008', password: PASSWORD, role: 'teacher' },
  });
  assert.equal(noSubject.status, 400);

  teacherChinese = await signup('teacher', '13800003006', '语文');
  teacherMath = await signup('teacher', '13800003007', '数学');
  const me = await call('GET', '/auth/me', { token: teacherChinese.token });
  assert.equal(me.json.data.user.subject, '语文');
});

test('任课老师凭号申请 → 班主任确认；pending 不算进班；拒绝后可重新申请', async () => {
  const bad = await call('POST', '/data/classroom/teacher/apply', {
    token: teacherChinese.token, body: { code: 'XX123' },
  });
  assert.equal(bad.status, 400, '班级号仍必须是 8 位');

  const a = await call('POST', '/data/classroom/teacher/apply', {
    token: teacherChinese.token, body: { code: classCode.toLowerCase() },
  });
  assert.equal(a.status, 200, JSON.stringify(a.json));
  assert.equal(a.json.data.applied, true);
  assert.equal(a.json.data.teacher.status, 'pending');

  const m = await call('POST', '/data/classroom/teacher/apply', {
    token: teacherMath.token, body: { code: classCode },
  });
  assert.equal(m.json.data.teacher.status, 'pending');

  // pending 不是 active：此时既看不到班级，也查不了进度。
  const before = await call('GET', '/data/classroom', { token: teacherChinese.token });
  assert.deepEqual(before.json.data.items, []);
  const blocked = await call('GET', '/data/classroom/progress', {
    token: teacherChinese.token, query: { classroomId },
  });
  assert.equal(blocked.status, 403);

  const pending = await call('GET', '/data/classroom/teacher', {
    token: teacher.token, query: { classroomId, status: 'pending' },
  });
  assert.equal(pending.status, 200, JSON.stringify(pending.json));
  assert.equal(pending.json.data.items.length, 2);
  assert.ok(pending.json.data.items.some((x) => x.subject === '语文'));
  assert.ok(!JSON.stringify(pending.json.data.items).includes('phone'), '只回 id/name/subject');

  const nonHead = await call('GET', '/data/classroom/teacher', {
    token: studentA.token, query: { classroomId, status: 'pending' },
  });
  assert.equal(nonHead.status, 403, '学生不是老师，连老师列表入口都没有');

  const approve = await call('POST', '/data/classroom/teacher/decide', {
    token: teacher.token,
    body: { classroomId, teacherId: teacherChinese.userId, action: 'approve' },
  });
  assert.equal(approve.json.data.teacher.status, 'active');
  const reject = await call('POST', '/data/classroom/teacher/decide', {
    token: teacher.token,
    body: { classroomId, teacherId: teacherMath.userId, action: 'reject' },
  });
  assert.equal(reject.json.data.teacher.status, 'removed');

  // 被拒绝的人可以重新申请；已通过的人重复申请不产生第二条。
  const reapply = await call('POST', '/data/classroom/teacher/apply', {
    token: teacherMath.token, body: { code: classCode },
  });
  assert.equal(reapply.json.data.applied, true);
  assert.equal(reapply.json.data.teacher.status, 'pending');
  await call('POST', '/data/classroom/teacher/decide', {
    token: teacher.token,
    body: { classroomId, teacherId: teacherMath.userId, action: 'approve' },
  });
  const again = await call('POST', '/data/classroom/teacher/apply', {
    token: teacherMath.token, body: { code: classCode },
  });
  assert.equal(again.json.data.applied, false, '已通过的老师重复申请幂等');

  const mine = await call('GET', '/data/classroom', { token: teacherMath.token });
  assert.equal(mine.json.data.items.length, 1);
  assert.equal(mine.json.data.items[0].roleInClass, 'teacher');
});

test('进度查询：班主任看全科，任课老师只看本科目；多班隔离；日期剪裁', async () => {
  const today = new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day: '2-digit',
  }).format(new Date());

  const head = await call('GET', '/data/classroom/progress', {
    token: teacher.token, query: { classroomId, date: today },
  });
  assert.equal(head.status, 200, JSON.stringify(head.json));
  assert.equal(head.json.data.isHead, true);
  assert.equal(head.json.data.scopeSubject, '');
  const headSubjects = new Set(head.json.data.items.map((x) => x.subject));
  assert.ok(headSubjects.has('数学') && headSubjects.has('语文'), '班主任看全部科目');
  assert.equal(head.json.data.items.length, 3, '数学两份（原作+接收副本）+ 语文一份');
  assert.ok(head.json.data.items.some((x) => x.fromClass === true), '标出从班级领来的那一份');
  assert.ok(!JSON.stringify(head.json.data.items).includes('phone'), '不把手机号交给老师');

  const math = await call('GET', '/data/classroom/progress', {
    token: teacherMath.token,
    query: { classroomId, date: today, subject: '语文' },
  });
  assert.equal(math.status, 200, JSON.stringify(math.json));
  assert.equal(math.json.data.isHead, false);
  assert.equal(math.json.data.scopeSubject, '数学');
  assert.ok(math.json.data.items.length > 0);
  assert.ok(
    math.json.data.items.every((x) => x.subject === '数学'),
    '客户端传 subject=语文 也不能越权看语文作业',
  );

  const chinese = await call('GET', '/data/classroom/progress', {
    token: teacherChinese.token, query: { classroomId, date: today },
  });
  assert.deepEqual(
    [...new Set(chinese.json.data.items.map((x) => x.subject))], ['语文'],
    '语文老师只看到自己那一科',
  );

  // 另一个班是这位数学老师没加入的：问得到班级号也没用。
  const other = await call('GET', '/data/classroom/progress', {
    token: teacherMath.token, query: { classroomId: otherClassId, date: today },
  });
  assert.equal(other.status, 403, '多班信息必须隔离');
  const wrongDay = await call('GET', '/data/classroom/progress', {
    token: teacher.token, query: { classroomId, date: '1999-01-01' },
  });
  assert.deepEqual(wrongDay.json.data.items, [], '日期剪裁生效');
  const student = await call('GET', '/data/classroom/progress', {
    token: studentA.token, query: { classroomId, date: today },
  });
  assert.equal(student.status, 403, '学生没有老师进度入口');
});

test('班主任转让：只改 owner 一列；原班主任自动变成任课老师', async () => {
  const notInClass = await call('POST', '/data/classroom/teacher/transfer', {
    token: teacher.token, body: { classroomId, teacherId: outsider.userId },
  });
  assert.equal(notInClass.status, 400, '不能转给班外人');

  const transferred = await call('POST', '/data/classroom/teacher/transfer', {
    token: teacher.token, body: { classroomId, teacherId: teacherMath.userId },
  });
  assert.equal(transferred.status, 200, JSON.stringify(transferred.json));
  assert.equal(transferred.json.data.classroom.ownerUserId, teacherMath.userId);

  const oldHeadClasses = await call('GET', '/data/classroom', { token: teacher.token });
  // 他另有自己建的第二个班，不能只看 items[0] —— 那会是另一个班。
  assert.equal(
    oldHeadClasses.json.data.items.find((x) => x.id === classroomId)?.roleInClass,
    'teacher', '原班主任仍是任课老师',
  );
  const newHeadClasses = await call('GET', '/data/classroom', { token: teacherMath.token });
  assert.equal(
    newHeadClasses.json.data.items.find((x) => x.id === classroomId).roleInClass, 'head',
  );

  const oldHeadProgress = await call('GET', '/data/classroom/progress', {
    token: teacher.token, query: { classroomId },
  });
  assert.equal(oldHeadProgress.json.data.isHead, false, '转让后不再看全科');
  assert.equal(oldHeadProgress.json.data.scopeSubject, '数学');

  const reTransfer = await call('POST', '/data/classroom/teacher/transfer', {
    token: teacher.token, body: { classroomId, teacherId: teacherChinese.userId },
  });
  assert.equal(reTransfer.status, 403, '原班主任不能再转');

  // 新班主任才有审批权：再来一位老师，新班主任能确认。
  const extra = await signup('teacher', '13800003009', '英语');
  await call('POST', '/data/classroom/teacher/apply', {
    token: extra.token, body: { code: classCode },
  });
  const decided = await call('POST', '/data/classroom/teacher/decide', {
    token: teacherMath.token,
    body: { classroomId, teacherId: extra.userId, action: 'approve' },
  });
  assert.equal(decided.json.data.teacher.status, 'active', '班主任权限跟着 owner 走');
});

test('班级公告：班主任发、本班成员读；学生和任课老师不能发，只有作者能撤回', async () => {
  // 此时 teacherMath 是班主任，teacher 已转成本科任课老师。
  const studentPublish = await call('POST', '/data/classroom/announcement', {
    token: studentA.token, body: { classroomId, content: '学生不能发' },
  });
  assert.equal(studentPublish.status, 403, '学生没有公告发布入口');

  const teacherPublish = await call('POST', '/data/classroom/announcement', {
    token: teacher.token, body: { classroomId, content: '任课老师不能发' },
  });
  assert.equal(teacherPublish.status, 403, '只有班主任能发全班公告');

  const blank = await call('POST', '/data/classroom/announcement', {
    token: teacherMath.token, body: { classroomId, content: '   ' },
  });
  assert.equal(blank.status, 400, '空公告 400');
  const tooLong = await call('POST', '/data/classroom/announcement', {
    token: teacherMath.token, body: { classroomId, content: 'x'.repeat(501) },
  });
  assert.equal(tooLong.status, 400, '超长公告 400');

  const created = await call('POST', '/data/classroom/announcement', {
    token: teacherMath.token,
    body: { classroomId, content: '  本周三前交作业  ' },
  });
  assert.equal(created.status, 200, JSON.stringify(created.json));
  const announcement = created.json.data.announcement;
  assert.equal(announcement.content, '本周三前交作业', '公告内容由服务端 trim');
  assert.equal(announcement.authorId, teacherMath.userId, '作者认 token，不认请求体');

  const studentRead = await call('GET', '/data/classroom/announcement', {
    token: studentA.token, query: { classroomId },
  });
  assert.equal(studentRead.status, 200, JSON.stringify(studentRead.json));
  assert.equal(studentRead.json.data.items.length, 1);
  assert.equal(studentRead.json.data.items[0].content, '本周三前交作业');

  const teacherRead = await call('GET', '/data/classroom/announcement', {
    token: teacher.token, query: { classroomId },
  });
  assert.equal(teacherRead.status, 200, '任课老师也能看本班公告');

  // outsider 在"忽略"那条用例里已经入班；跨班反面必须换一个真没进班的人。
  const stranger = await signup('student', '13800003010');
  const outsiderRead = await call('GET', '/data/classroom/announcement', {
    token: stranger.token, query: { classroomId },
  });
  assert.equal(outsiderRead.status, 403, '跨班读公告必须挡住');

  const studentDelete = await call('POST', '/data/classroom/announcement/retract', {
    token: studentA.token, body: { id: announcement.id },
  });
  assert.equal(studentDelete.status, 403, '学生不能删公告');
  const otherTeacherDelete = await call('POST', '/data/classroom/announcement/retract', {
    token: teacher.token, body: { id: announcement.id },
  });
  assert.equal(otherTeacherDelete.status, 403, '不是作者也不能删');

  const deleted = await call('POST', '/data/classroom/announcement/retract', {
    token: teacherMath.token, body: { id: announcement.id },
  });
  assert.equal(deleted.status, 200, JSON.stringify(deleted.json));
  const after = await call('GET', '/data/classroom/announcement', {
    token: studentA.token, query: { classroomId },
  });
  assert.deepEqual(after.json.data.items, [], '撤回后学生端立刻看不到');
});

test('公告有效期：过期后不在默认列表里，历史能查到；非法天数一律 400', async () => {
  const invalid = await call('POST', '/data/classroom/announcement', {
    token: teacherMath.token,
    body: { classroomId, content: '零天', expiresInDays: 0 },
  });
  assert.equal(invalid.status, 400, '0 天不是"长期有效"，是非法输入');

  const tooLongDays = await call('POST', '/data/classroom/announcement', {
    token: teacherMath.token,
    body: { classroomId, content: '一年以上', expiresInDays: 366 },
  });
  assert.equal(tooLongDays.status, 400, '超过 365 天必须拒绝，不能悄悄截断');

  const created = await call('POST', '/data/classroom/announcement', {
    token: teacherMath.token,
    body: { classroomId, content: '下下周的事', expiresInDays: 14 },
  });
  assert.equal(created.status, 200, JSON.stringify(created.json));
  const longNotice = created.json.data.announcement;
  assert.ok(longNotice.expiresAt, '有效期要落库并回传');
  assert.equal(longNotice.expired, false, '刚发的公告不是过期状态');
  const days = (Date.parse(longNotice.expiresAt) - Date.now()) / 86400000;
  assert.ok(days > 13.9 && days < 14.1, `14 天应等于 now + 14 天，实得 ${days}`);

  // 旧客户端不带 expiresInDays：按默认 7 天发，而不是 400 ——
  // 否则升级顺序一颠倒（服务先上）旧版老师就发不出公告。
  const legacy = await call('POST', '/data/classroom/announcement', {
    token: teacherMath.token,
    body: { classroomId, content: '旧客户端发的' },
  });
  assert.equal(legacy.status, 200, JSON.stringify(legacy.json));
  const legacyDays =
    (Date.parse(legacy.json.data.announcement.expiresAt) - Date.now()) / 86400000;
  assert.ok(legacyDays > 6.9 && legacyDays < 7.1, `缺省应为 7 天，实得 ${legacyDays}`);

  const shortLived = await call('POST', '/data/classroom/announcement', {
    token: teacherMath.token,
    body: { classroomId, content: '今天的事', expiresInDays: 1 },
  });
  // 等一天不是测试能做的事：直接把这条改成「一分钟前过期」。
  await adminPool.query(
    `update class_announcement set expires_at = now() - interval '1 minute'
      where id = $1`,
    [shortLived.json.data.announcement.id],
  );

  const visible = await call('GET', '/data/classroom/announcement', {
    token: studentA.token, query: { classroomId },
  });
  assert.equal(visible.status, 200, JSON.stringify(visible.json));
  assert.deepEqual(
    visible.json.data.items.map((x) => x.content).sort(),
    ['下下周的事', '旧客户端发的'].sort(),
    '过期的那条不该再出现在学生的班级公共区',
  );

  const history = await call('GET', '/data/classroom/announcement', {
    token: studentA.token, query: { classroomId, includeExpired: '1' },
  });
  assert.equal(history.status, 200, JSON.stringify(history.json));
  assert.equal(history.json.data.items.length, 3, '历史要连过期的一起回');
  const expiredRow = history.json.data.items.find((x) => x.content === '今天的事');
  assert.equal(expiredRow.expired, true, '过期与否由库算，client 时钟不参与');

  await adminPool.query('delete from class_announcement where classroom_id = $1', [classroomId]);
});

test('公告历史：过期公告再多，也不能把还在有效期的老公告挤出列表', async () => {
  // 「一个 limit 里混着有效和过期」的写法在这里会翻车：50 条新的过期公告
  // 按时间倒序排完，那条 60 天前发布、还有 30 天有效的老公告就被截断丢掉了。
  // 学生端会**少一条当前公告**，而且哪里都不报错。
  await adminPool.query(
    `insert into class_announcement
       (id, classroom_id, author_id, author_name, content, created_at, expires_at)
     select 'old_exp_' || g, $1, $2, '张老师', '旧的过期公告 ' || g,
            now(), now() - interval '1 day'
       from generate_series(1, 50) g`,
    [classroomId, teacherMath.userId],
  );
  await adminPool.query(
    `insert into class_announcement
       (id, classroom_id, author_id, author_name, content, created_at, expires_at)
     values ('ancient_active', $1, $2, '张老师', '还有效的旧公告',
             now() - interval '60 days', now() + interval '30 days')`,
    [classroomId, teacherMath.userId],
  );

  try {
    const all = await call('GET', '/data/classroom/announcement', {
      token: studentA.token, query: { classroomId, includeExpired: '1' },
    });
    assert.equal(all.status, 200, JSON.stringify(all.json));
    assert.equal(all.json.data.items.length, 51, '有效 1 条 + 历史 50 条都要在');
    assert.ok(
      all.json.data.items.some((x) => x.id === 'ancient_active'),
      '还在有效期的老公告不能被一堆新的过期公告挤掉',
    );
    assert.equal(all.json.data.items.at(-1).id, 'ancient_active', '最老的那条排在最后');
    const times = all.json.data.items.map((x) => Date.parse(x.createdAt));
    assert.deepEqual(
      times,
      [...times].sort((a, b) => b - a),
      '两段拼起来后仍要按发布时间倒序',
    );

    const visible = await call('GET', '/data/classroom/announcement', {
      token: studentA.token, query: { classroomId },
    });
    assert.deepEqual(
      visible.json.data.items.map((x) => x.id),
      ['ancient_active'],
      '默认列表只有那一条仍然有效的',
    );
  } finally {
    await adminPool.query(
      `delete from class_announcement
        where classroom_id = $1 and (id = 'ancient_active' or id like 'old_exp_%')`,
      [classroomId],
    );
  }
});

test('花名册学号：班主任可填/清空，本班成员读到；学生与任课老师不能改', async () => {
  const before = await call('GET', '/data/classroom/members', {
    token: teacherMath.token, query: { classroomId },
  });
  assert.equal(before.status, 200, JSON.stringify(before.json));
  const rowA = before.json.data.items.find((x) => x.studentId === studentA.userId);
  assert.ok(rowA, '班主任能看到本班学生');
  assert.equal(rowA.studentNo, '', '学号默认空，不能拿 id 冒充');
  assert.equal(rowA.phone, undefined, '花名册不能带出手机号');

  const byStudent = await call('POST', '/data/classroom/member/student-no', {
    token: studentA.token,
    body: { classroomId, memberId: studentA.userId, studentNo: '001' },
  });
  assert.equal(byStudent.status, 403, '学生不能给自己改学号');

  const bySubjectTeacher = await call('POST', '/data/classroom/member/student-no', {
    token: teacher.token,
    body: { classroomId, memberId: studentA.userId, studentNo: '001' },
  });
  assert.equal(bySubjectTeacher.status, 403, '任课老师不能改花名册');

  // 用 studentId 这个名字会被 app.js 的统一收窄当成「访问学生数据」，
  // 老师的 visibleStudents 恒为空 ⇒ 403。改名是刻意避开这个语义冲突。
  const wrongField = await call('POST', '/data/classroom/member/student-no', {
    token: teacherMath.token,
    body: { classroomId, studentId: studentA.userId, studentNo: '001' },
  });
  assert.equal(wrongField.status, 403, 'studentId 字段会被框架统一收窄挡住');

  const stranger = await signup('student', '13800003011');
  const strangerRead = await call('GET', '/data/classroom/members', {
    token: stranger.token, query: { classroomId },
  });
  assert.equal(strangerRead.status, 403, '不是本班的人看不到花名册');
  const notMyStudent = await call('POST', '/data/classroom/member/student-no', {
    token: teacherMath.token,
    body: { classroomId, memberId: stranger.userId, studentNo: '001' },
  });
  assert.equal(notMyStudent.status, 400,
    '班主任也不能给别人班的学生填号：本班成员 SQL 匹配不到');

  const set = await call('POST', '/data/classroom/member/student-no', {
    token: teacherMath.token,
    body: { classroomId, memberId: studentA.userId, studentNo: '  20260101  ' },
  });
  assert.equal(set.status, 200, JSON.stringify(set.json));
  const asStudent = await call('GET', '/data/classroom/members', {
    token: studentA.token, query: { classroomId },
  });
  assert.equal(asStudent.json.data.items.find((x) => x.studentId === studentA.userId).studentNo,
    '20260101', '学生能看到自己的班级内学号，学号由服务端 trim');

  const clear = await call('POST', '/data/classroom/member/student-no', {
    token: teacherMath.token,
    body: { classroomId, memberId: studentA.userId, studentNo: '' },
  });
  assert.equal(clear.status, 200, '允许清空学号');
  const after = await call('GET', '/data/classroom/members', {
    token: teacherMath.token, query: { classroomId },
  });
  assert.equal(after.json.data.items.find((x) => x.studentId === studentA.userId).studentNo, '');
});

test('入班认证开关：默认关，班主任可开；pending 不进花名册，审批后才进', async () => {
  const head = teacherMath;          // 转让后 teacherMath 是班主任
  const subjectTeacher = teacher;    // 转让后 teacher 是本科任课老师

  const listedBefore = await call('GET', '/data/classroom', { token: head.token });
  const roomBefore = listedBefore.json.data.items.find((x) => x.id === classroomId);
  assert.equal(roomBefore.requireApproval, false, '默认申请即加入，老班行为不变');

  const byTeacher = await call('POST', '/data/classroom/approval', {
    token: subjectTeacher.token, body: { classroomId, requireApproval: true },
  });
  assert.equal(byTeacher.status, 403, '任课老师不能改认证开关');
  const byStudent = await call('POST', '/data/classroom/approval', {
    token: studentA.token, body: { classroomId, requireApproval: true },
  });
  assert.equal(byStudent.status, 403, '学生不能改认证开关');

  const opened = await call('POST', '/data/classroom/approval', {
    token: head.token, body: { classroomId, requireApproval: true },
  });
  assert.equal(opened.status, 200, JSON.stringify(opened.json));
  assert.equal(opened.json.data.requireApproval, true);

  const applicant = await signup('student', '13800003021');
  const applied = await call('POST', '/data/classroom/apply', {
    token: applicant.token, body: { code: classCode },
  });
  assert.equal(applied.status, 200, JSON.stringify(applied.json));
  assert.equal(applied.json.data.joined, true, '申请行确实创建成功');
  assert.equal(applied.json.data.inClass, false, '需要认证时不能算已加入');
  assert.equal(applied.json.data.status, 'pending');
  assert.equal(applied.json.data.pending, true);

  const roster = await call('GET', '/data/classroom/members', {
    token: head.token, query: { classroomId },
  });
  assert.equal(roster.json.data.items.some((x) => x.studentId === applicant.userId), false,
    '待审学生不能提前进花名册');

  const pendingDenied = await call('GET', '/data/classroom/students/pending', {
    token: subjectTeacher.token, query: { classroomId },
  });
  assert.equal(pendingDenied.status, 403, '任课老师看不到待审名单');
  const pending = await call('GET', '/data/classroom/students/pending', {
    token: head.token, query: { classroomId },
  });
  assert.equal(pending.status, 200, JSON.stringify(pending.json));
  const row = pending.json.data.items.find((x) => x.studentId === applicant.userId);
  assert.ok(row, '待审名单里有这个学生');
  assert.ok(row.memberId && row.memberId !== applicant.userId, '审批用的是成员行 id');
  assert.equal(row.name, 'student-21', '受控函数只回姓名，不回手机号');
  assert.equal(row.phone, undefined);

  const again = await call('POST', '/data/classroom/apply', {
    token: applicant.token, body: { code: classCode },
  });
  assert.equal(again.json.data.status, 'pending');
  const pending2 = await call('GET', '/data/classroom/students/pending', {
    token: head.token, query: { classroomId },
  });
  assert.equal(pending2.json.data.items.find((x) => x.studentId === applicant.userId).requestedAt,
    row.requestedAt, '重复申请不冲掉申请时间');

  const wrongField = await call('POST', '/data/classroom/student/decide', {
    token: head.token,
    body: { classroomId, studentId: applicant.userId, decision: 'approve' },
  });
  assert.equal(wrongField.status, 403, '审批只认 memberId，借 studentId 会被框架收窄');

  const decideDenied = await call('POST', '/data/classroom/student/decide', {
    token: subjectTeacher.token,
    body: { classroomId, memberId: row.memberId, decision: 'approve' },
  });
  assert.equal(decideDenied.status, 403, '任课老师不能审批');

  const rejected = await call('POST', '/data/classroom/student/decide', {
    token: head.token,
    body: { classroomId, memberId: row.memberId, decision: 'reject' },
  });
  assert.equal(rejected.json.data.status, 'removed');
  const reapply = await call('POST', '/data/classroom/apply', {
    token: applicant.token, body: { code: classCode },
  });
  assert.equal(reapply.json.data.status, 'pending', '被拒后可以重新申请');
  const p3 = await call('GET', '/data/classroom/students/pending', {
    token: head.token, query: { classroomId },
  });
  const row2 = p3.json.data.items.find((x) => x.studentId === applicant.userId);
  const approved = await call('POST', '/data/classroom/student/decide', {
    token: head.token,
    body: { classroomId, memberId: row2.memberId, decision: 'approve' },
  });
  assert.equal(approved.json.data.status, 'active');
  const roster2 = await call('GET', '/data/classroom/members', {
    token: head.token, query: { classroomId },
  });
  assert.ok(roster2.json.data.items.some((x) => x.studentId === applicant.userId),
    '审批通过后才进花名册');
  const afterApprove = await call('POST', '/data/classroom/apply', {
    token: applicant.token, body: { code: classCode },
  });
  assert.equal(afterApprove.json.data.inClass, true, '通过后学生端看到的是已加入');
  assert.equal(afterApprove.json.data.joined, false, '重复申请仍不改 joined 的原义');
});

test('关闭认证：pending 自动转 active，不需要学生再点一次', async () => {
  const applicant = await signup('student', '13800003022');
  const applied = await call('POST', '/data/classroom/apply', {
    token: applicant.token, body: { code: classCode },
  });
  assert.equal(applied.json.data.status, 'pending');
  const closed = await call('POST', '/data/classroom/approval', {
    token: teacherMath.token, body: { classroomId, requireApproval: false },
  });
  assert.equal(closed.status, 200, JSON.stringify(closed.json));
  assert.equal(closed.json.data.promoted, 1, '排队的那一个被自动放进班');
  const roster = await call('GET', '/data/classroom/members', {
    token: teacherMath.token, query: { classroomId },
  });
  assert.ok(roster.json.data.items.some((x) => x.studentId === applicant.userId));
});

// ===== ⑨ 一次发布多份作业（迁移 042，2026-12-03）=====
//
// 用户口径：学生发布「我的作业」默认全选；接收方点一次「接受」收下全部。
// 反面必须盯住三件事：只建**一条**分享、接受真的建**多份**作业、
// 老客户端只传 homeworkId 时不会突然发布失败。
test('批量发布：一次带两份作业，同学点一次接受把两份都收下', async () => {
  const make = async (title, subject) => (await call('POST', '/data/homework', {
    token: studentA.token,
    body: {
      studentId: studentA.userId, title, subject,
      dueAt: new Date().toISOString(),
    },
  })).json.data.item.id;
  const ids = [await make('批量-数学', '数学'), await make('批量-英语', '英语')];

  const pub = await call('POST', '/data/classroom/share', {
    token: studentA.token, body: { classroomId, homeworkIds: ids },
  });
  assert.equal(pub.status, 200, JSON.stringify(pub.json));
  assert.equal(pub.json.data.duplicated, false);
  assert.equal(pub.json.data.itemCount, 2, '一次发布要报出带的份数');
  const shareId = pub.json.data.share.id;

  const itemRows = await adminPool.query(
    'select homework_id, sort_order from class_homework_share_item where share_id = $1 order by sort_order',
    [shareId],
  );
  assert.deepEqual(itemRows.rows.map((x) => x.homework_id), ids,
    '分享项表要按客户端勾选顺序逐份落库');

  const inbox = await call('GET', '/data/classroom/inbox', { token: studentB.token });
  const row = inbox.json.data.items.find((x) => x.shareId === shareId);
  assert.ok(row, 'B 应该收到这条批量分享');
  assert.equal(row.homeworkItems.length, 2, '收件箱一条回执要带出两份作业项');
  assert.deepEqual(row.homeworkItems.map((x) => x.title).sort(), ['批量-数学', '批量-英语']);

  const before = await call('GET', '/data/homework', { token: studentB.token });
  const count = before.json.data.items.length;
  const accepted = await call('POST', '/data/classroom/inbox/respond', {
    token: studentB.token, body: { receiptId: row.receiptId, action: 'accepted' },
  });
  assert.equal(accepted.json.data.homeworks.length, 2,
    '点一次接受必须收下全部作业项，不能只给第一份');
  assert.equal(accepted.json.data.homework.id, accepted.json.data.homeworks[0].id,
    '旧字段 homework 仍是第一份，保证没升级的客户端也拿得到');
  const after = await call('GET', '/data/homework', { token: studentB.token });
  assert.equal(after.json.data.items.length, count + 2, '自己的作业下就多两条');

  // 旧客户端只传 homeworkId：仍然只能带一份，但不能失败。
  const oldId = await make('单份-兼容', '物理');
  const single = await call('POST', '/data/classroom/share', {
    token: studentA.token, body: { classroomId, homeworkId: oldId },
  });
  assert.equal(single.status, 200);
  assert.equal(single.json.data.itemCount, 1, '老请求按一份处理');
  const singleId = single.json.data.share.id;
  const singleRows = await adminPool.query(
    'select * from class_homework_share_item where share_id = $1', [singleId],
  );
  assert.equal(singleRows.rowCount, 1);

  // 历史分享没有 item 行：删掉后仍要能从 share 自身回退读到一项。
  await adminPool.query('delete from class_homework_share_item where share_id = $1', [singleId]);
  const back = await call('GET', '/data/classroom/inbox', { token: studentB.token });
  const backRow = back.json.data.items.find((x) => x.shareId === singleId);
  assert.ok(backRow);
  assert.equal(backRow.homeworkItems.length, 1, '历史分享不能因为新表没行就消失');
  assert.equal(backRow.homeworkItems[0].title, '单份-兼容');

  await call('POST', '/data/classroom/inbox/respond', {
    token: studentB.token,
    body: { receiptId: backRow.receiptId, action: 'accepted' },
  });
  const finalList = await call('GET', '/data/homework', { token: studentB.token });
  assert.equal(finalList.json.data.items.length, count + 3, '历史那份也能正常接受');
});

// 🔴 2026-12-03 真机事故的反面判据：
// 学生之前单独发过一份作业，后来「默认全选」把当天所有作业一次发出去。
// 旧实现只要批里有一份发过就整批 duplicate（HTTP 200、没有回执），
// 同学那边一份都收不到。判据必须盯住「跳过旧的、发出新的」而不是只看状态码。
test('批量全选时跳过已发过的那一份，其余照常发给同学', async () => {
  const make = async (title) => (await call('POST', '/data/homework', {
    token: studentA.token,
    body: {
      studentId: studentA.userId, title, subject: '数学',
      dueAt: new Date().toISOString(),
    },
  })).json.data.item.id;

  // 先单独发一份（老口径 homeworkId），模拟用户之前手动发过的那份。
  const oldOne = await make('曾经单独发过');
  const first = await call('POST', '/data/classroom/share', {
    token: studentA.token, body: { classroomId, homeworkId: oldOne },
  });
  assert.equal(first.json.data.duplicated, false);
  const firstShareId = first.json.data.share.id;

  const fresh1 = await make('全选新作业-一');
  const fresh2 = await make('全选新作业-二');
  const pub = await call('POST', '/data/classroom/share', {
    token: studentA.token,
    body: { classroomId, homeworkIds: [oldOne, fresh1, fresh2] },
  });
  assert.equal(pub.status, 200, JSON.stringify(pub.json));
  assert.equal(pub.json.data.duplicated, false,
    '批里有一份发过，不能把整批吞掉');
  assert.equal(pub.json.data.itemCount, 2, '只报真正发出去的份数');
  assert.equal(pub.json.data.skippedCount, 1, '已发过的那份要如实报出来');
  assert.ok(pub.json.data.recipients >= 2,
    '同学必须拿到新回执（前面用例陆续入班，这里不写死人数）');
  const shareId = pub.json.data.share.id;
  assert.notEqual(shareId, firstShareId, '这批应该真的新建了分享');

  const itemRows = await adminPool.query(
    'select homework_id from class_homework_share_item where share_id = $1 order by sort_order',
    [shareId],
  );
  assert.deepEqual(itemRows.rows.map((x) => x.homework_id), [fresh1, fresh2],
    '新分享里不能混入已发过的那份');

  const inbox = await call('GET', '/data/classroom/inbox', { token: studentB.token });
  const row = inbox.json.data.items.find((x) => x.shareId === shareId);
  assert.ok(row, '同学要真的在收件箱里看到这批');
  assert.deepEqual(row.homeworkItems.map((x) => x.homeworkId).sort(),
    [fresh1, fresh2].sort());

  // 发件箱要能看到这一批的全部作业项，否则客户端没法把"已发过"标出来。
  const sent = await call('GET', '/data/classroom/share/sent', { token: studentA.token });
  const sentRow = sent.json.data.items.find((x) => x.id === shareId);
  assert.ok(sentRow);
  assert.equal(sentRow.homeworkItems.length, 2,
    'share.homework_id 只存第一份，发件箱必须把 item 表也带出来');

  // 再勾同一批：一份都不该新建，也不能再给同学发一次通知。
  const sharesBefore = await adminPool.query(
    'select count(*)::int as n from class_homework_share',
  );
  const again = await call('POST', '/data/classroom/share', {
    token: studentA.token,
    body: { classroomId, homeworkIds: [oldOne, fresh1, fresh2] },
  });
  assert.equal(again.json.data.duplicated, true);
  assert.equal(again.json.data.itemCount, 0);
  assert.equal(again.json.data.skippedCount, 3);
  const sharesAfter = await adminPool.query(
    'select count(*)::int as n from class_homework_share',
  );
  assert.equal(sharesAfter.rows[0].n, sharesBefore.rows[0].n,
    '整批都发过时不能新建分享');

  // 反向确认：已发过的是**按作业项**查的，不只看 share.homework_id。
  // fresh1 是上一批的第二份（只存在 item 表里），再带上它也不能重复发。
  const third = await make('第三批新作业');
  const mixed = await call('POST', '/data/classroom/share', {
    token: studentA.token,
    body: { classroomId, homeworkIds: [fresh1, third] },
  });
  assert.equal(mixed.json.data.duplicated, false);
  assert.equal(mixed.json.data.itemCount, 1,
    'item 表里的已发布项也要跳过，不能因为不在 share.homework_id 就重发');
  assert.equal(mixed.json.data.skippedCount, 1);
  const mixedRows = await adminPool.query(
    'select homework_id from class_homework_share_item where share_id = $1',
    [mixed.json.data.share.id],
  );
  assert.deepEqual(mixedRows.rows.map((x) => x.homework_id), [third]);
});
