import { badRequest, forbidden } from '../../../shared/errors.js';
import { UserRoles } from '../../../shared/token.js';
import { requireText } from '../coerce.js';
import { newId, rowToApi, rowsToApi } from '../mapper.js';
import {
  CLASSROOM_MEMBER_ACTIVE,
  CLASSROOM_MEMBER_PENDING,
  CLASSROOM_ROLE,
  CLASSROOM_STUDENT_DECISIONS,
  CLASSROOM_TEACHER_ACTIVE,
  CLASSROOM_TEACHER_DECISIONS,
  CLASSROOM_TEACHER_STATUS,
  CLASS_HOMEWORK_RECEIPT_DECIDED,
  CLASS_HOMEWORK_RECEIPT_STATUS,
} from '../vocab.js';
import { NotificationTypes, notifyUser } from './notify.js';

/**
 * 班级与班级作业分享（迁移 036）。
 *
 * ## 口径（2026-12-02 与用户确认）
 *
 * - 老师自助注册、建班，班级号由服务端生成；
 * - 学生凭班级号申请；默认**申请即加入**（`member.status` 显式写 `active`），
 *   班主任可在班级里打开入班认证，此后新申请写 `pending` 等他确认（迁移 040）；
 * - 学生把**自己已有的**一份当天作业发布到班里，复制的是**文字信息**
 *   （标题/科目/截止/预估时长/说明），照片不复制；
 * - 班里每个其他同学各收到一条 `pending` 回执；**接受** → 在自己名下新建一份作业，
 *   **忽略** → 只改回执状态，什么副动作都没有。
 *
 * ## 为什么"接受"要先抢状态再插作业
 *
 * 两台设备同时点接受时，若先读后插，两边都会读到 `pending`、都插一份作业 ——
 * 而界面上只显示一份，多的那份要等到对账才看得见。
 * 这里用 `update ... where status = 'pending' returning *` 让数据库决定谁抢到；
 * 抢到的那一方在同一个事务里插作业、写回 `homework_id`，失败会整笔回滚。
 *
 * ## 为什么发布/接受都不碰照片
 *
 * 用户选的就是"只复制文字"。作业项可能挂 `homework_image` 行与对象存储字节，
 * 复制它们要处理附件归属、配额与删除联动；不复制则新作业是一条干净的待办。
 */

const SHARE_COLUMNS = `id, classroom_id, sender_id, sender_name, homework_id,
                       title, subject, due_at, estimated_minutes, summary, created_at`;

// 带 s. 前缀的版本只给**有 join 的查询**用：classroom 也有 id，
// 裸写 SHARE_COLUMNS 会 42702 column reference "id" is ambiguous。
const SENT_SHARE_COLUMNS = `s.id, s.classroom_id, s.sender_id, s.sender_name, s.homework_id,
                            s.title, s.subject, s.due_at, s.estimated_minutes,
                            s.summary, s.created_at`;

/** 班级号：2 位学校简称（字母）+ 6 位班号（数字），共 8 位。 */
const CLASS_CODE_RE = /^[A-Z]{2}[0-9]{6}$/;

/**
 * 班级号由班主任给的两个语义片段拼成，不做"服务端随机生成"：
 * 学校简称/班号是**信息**，不是密码；学生凭它入班，老师凭它申请进班。
 * 客户端传来的完整 `code` 一律不采纳（R2：对外展示的标识也只能服务端定）。
 */
function composeClassCode(body) {
  const school = String(body?.schoolCode ?? '').trim().toUpperCase();
  const classNo = String(body?.classNo ?? '').trim();
  if (!/^[A-Z]{2}$/.test(school)) throw badRequest('学校简称必须是 2 个字母');
  if (!/^[0-9]{6}$/.test(classNo)) throw badRequest('班号必须是 6 位数字');
  const code = `${school}${classNo}`;
  if (!CLASS_CODE_RE.test(code)) throw badRequest('班级号格式应为 2 位字母 + 6 位数字');
  return code;
}

function normalizeClassCode(raw) {
  const code = String(raw ?? '').trim().toUpperCase();
  if (!CLASS_CODE_RE.test(code)) {
    throw badRequest('班级号应为 8 位：前 2 位学校简称，后 6 位班号');
  }
  return code;
}

/** Asia/Shanghai 的今天（YYYY-MM-DD）。进度查询默认按它切日。 */
function localToday(now = new Date()) {
  return new Intl.DateTimeFormat('en-CA', {
    timeZone: 'Asia/Shanghai', year: 'numeric', month: '2-digit', day: '2-digit',
  }).format(now);
}

function localDay(raw) {
  if (raw === undefined || raw === null || String(raw).trim() === '') return localToday();
  const day = String(raw).trim();
  if (!/^\d{4}-\d{2}-\d{2}$/.test(day) || Number.isNaN(Date.parse(`${day}T00:00:00Z`))) {
    throw badRequest('date 应为 YYYY-MM-DD');
  }
  return day;
}

/** 只有班主任（classroom.owner_user_id）可以做的事。 */
async function assertHead(client, ctx, classroomId) {
  const r = await client.query(
    'select id, name, code, owner_user_id, created_at from classroom where id = $1 and owner_user_id = $2',
    [classroomId, ctx.userId],
  );
  if (r.rowCount === 0) throw forbidden('只有班主任可以做这件事');
  return r.rows[0];
}

function assertStudent(ctx) {
  if (ctx.role !== UserRoles.student) throw forbidden('只有学生可以做这件事');
}

async function assertClassroom(client, ctx, classroomId) {
  const r = await client.query(
    `select id, name, code, owner_user_id, created_at from classroom where id = $1`,
    [classroomId],
  );
  if (r.rowCount === 0) throw forbidden('找不到这个班级（或你不在班里）');
  return r.rows[0];
}

/** 建班：只有老师，建班的人就是班主任；班级号由两个语义片段拼出。 */
export async function createClassroom(client, ctx, body) {
  if (ctx.role !== UserRoles.teacher) throw forbidden('只有老师可以新建班级');
  const name = requireText(body?.name, '班级名称');
  const code = composeClassCode(body);

  // 两个班用同一个号是"学生加错班"，不是可容忍的碰撞。UNIQUE 是最后一道；
  // 这里的 400 是**用户能改的输入错误**，不是重试能解决的服务端抖动。
  try {
    const r = await client.query(
      `insert into classroom (id, name, code, owner_user_id)
       values ($1, $2, $3, $4) returning *`,
      [newId(), name, code, ctx.userId],
    );
    return { classroom: rowToApi(r.rows[0]) };
  } catch (e) {
    if (e?.code === '23505' && e.constraint === 'classroom_code_key') {
      throw badRequest('这个班级号已被使用，请换一个班号');
    }
    throw e;
  }
}

/** 我的班级：班主任看到自己建的，任课老师看到自己加入的，学生看到自己加入的。 */
export async function listClassrooms(client, ctx) {
  const r = await client.query(
    `select c.id, c.name, c.code, c.owner_user_id, c.created_at, c.require_approval,
            (select count(*)::int from classroom_member m
              where m.classroom_id = c.id and m.status = $2) as member_count,
            (c.owner_user_id = $1) as is_owner,
            exists(
              select 1 from classroom_teacher t
               where t.classroom_id = c.id and t.teacher_id = $1 and t.status = $3
            ) as is_teacher
       from classroom c
      order by c.created_at desc, c.id`,
    [ctx.userId, CLASSROOM_MEMBER_ACTIVE, CLASSROOM_TEACHER_ACTIVE],
  );
  return {
    items: r.rows.map((x) => ({
      ...rowToApi(x),
      roleInClass: x.is_owner
        ? CLASSROOM_ROLE.head
        : x.is_teacher ? CLASSROOM_ROLE.teacher : CLASSROOM_ROLE.student,
    })),
  };
}

/**
 * 凭班级号申请加入。默认申请即通过；班主任打开入班认证后写 pending。
 *
 * `set_config('app.class_code', ...)` 是读班级行的唯一钥匙：classroom 的 policy
 * 只放行"我建的 / 我所在的 / code 恰好等于这个 GUC"三种，不能对所有人 USING(true)。
 * GUC 由服务端在事务里设置，客户端传的 code 只决定查不查得到，不能扩大可见范围。
 *
 * 重复申请不是错误，且**不重置申请时间**：active 的原样回 active，pending 的
 * 原样回 pending。只有被拒（removed）的才允许重新申请，避免学生连点几下把
 * 班主任的待办时间戳冲掉。
 */
export async function applyToClassroom(client, ctx, body) {
  assertStudent(ctx);
  const code = normalizeClassCode(body?.code);

  await client.query('select set_config($1, $2, true)', ['app.class_code', code]);
  const found = await client.query(
    `select id, name, code, owner_user_id, require_approval
       from classroom where code = $1`,
    [code],
  );
  if (found.rowCount === 0) throw badRequest('班级号不存在，请向老师确认');
  const classroom = found.rows[0];
  if (classroom.owner_user_id === ctx.userId) throw badRequest('不能加入自己建的班级');

  const wantStatus = classroom.require_approval
    ? CLASSROOM_MEMBER_PENDING
    : CLASSROOM_MEMBER_ACTIVE;
  const inserted = await client.query(
    `insert into classroom_member (id, classroom_id, student_id, sender_id, status)
     values ($1, $2, $3, $4, $5)
     on conflict (classroom_id, student_id) do update
       set status = excluded.status
     where classroom_member.status = 'removed'
     returning id, classroom_id, student_id, sender_id, status, created_at`,
    [newId(), classroom.id, ctx.userId, ctx.userId, wantStatus],
  );
  let member = inserted.rows[0];
  if (!member) {
    const existing = await client.query(
      `select id, classroom_id, student_id, sender_id, status, created_at
         from classroom_member where classroom_id = $1 and student_id = $2`,
      [classroom.id, ctx.userId],
    );
    member = existing.rows[0];
  }
  return {
    // joined 保持原义＝**这次**是否新插入；重复申请仍是 false（老判据盯着它）。
    // 客户端要区分的是「我现在在不在班里/是否待审」，另看 inClass 与 status。
    joined: inserted.rowCount > 0,
    inClass: member?.status === CLASSROOM_MEMBER_ACTIVE,
    status: member?.status ?? '',
    pending: member?.status === CLASSROOM_MEMBER_PENDING,
    classroom: rowToApi(classroom),
    member: member ? rowToApi(member) : null,
  };
}

/**
 * 班主任设置「加入班级是否需要认证」。
 *
 * 关闭时把该班所有 pending 一并转 active：否则开关关了，之前排队的学生
 * 还得再点一次申请才进得去，界面上也看不出为什么还卡着。
 */
export async function setClassroomApproval(client, ctx, body) {
  if (ctx.role !== UserRoles.teacher) throw forbidden('只有班主任可以设置入班认证');
  const classroomId = requireText(body?.classroomId, 'classroomId');
  await assertHead(client, ctx, classroomId);
  // 严格认布尔：字符串 'false' 被当成 true 会静默改变全班入班行为。
  const requireApproval = body?.requireApproval === true;
  const r = await client.query(
    `update classroom set require_approval = $1 where id = $2
     returning id, name, code, owner_user_id, require_approval, created_at`,
    [requireApproval, classroomId],
  );
  let promoted = 0;
  if (!requireApproval) {
    const p = await client.query(
      `update classroom_member set status = $1
        where classroom_id = $2 and status = $3`,
      [CLASSROOM_MEMBER_ACTIVE, classroomId, CLASSROOM_MEMBER_PENDING],
    );
    promoted = p.rowCount;
  }
  return {
    requireApproval: r.rows[0].require_approval,
    promoted,
    classroom: rowToApi(r.rows[0]),
  };
}

/** 待确认的学生申请。名字只经受控函数取得，不给老师放开 app_user 整行。 */
export async function listPendingStudents(client, ctx, query) {
  const classroomId = requireText(query?.classroomId, 'classroomId');
  await assertHead(client, ctx, classroomId);
  const r = await client.query(
    `select member_id, student_id, name, requested_at
       from classroom_pending_students($1)`,
    [classroomId],
  );
  return { items: r.rows.map((x) => rowToApi(x)) };
}

/** 班主任审批入班申请。拒绝写 removed，学生日后可以重新申请。 */
export async function decideStudent(client, ctx, body) {
  if (ctx.role !== UserRoles.teacher) throw forbidden('只有班主任可以审批入班申请');
  const classroomId = requireText(body?.classroomId, 'classroomId');
  // 字段名刻意不叫 studentId：app.js 会把它收窄到 ctx.visibleStudents，
  // 老师的可见集合恒空，用那个名字班主任必然 403（同 setMemberStudentNo）。
  const memberId = requireText(body?.memberId, 'memberId');
  const action = requireText(body?.decision, 'decision');
  const nextStatus = CLASSROOM_STUDENT_DECISIONS[action];
  if (!nextStatus) throw badRequest('decision 只能是 approve / reject');
  await assertHead(client, ctx, classroomId);
  const r = await client.query(
    `update classroom_member set status = $1
      where id = $2 and classroom_id = $3 and status = $4
      returning id, student_id, status`,
    [nextStatus, memberId, classroomId, CLASSROOM_MEMBER_PENDING],
  );
  if (r.rowCount === 0) throw badRequest('申请不存在或已处理，请刷新后再试');
  return { status: r.rows[0].status, memberId: r.rows[0].id };
}

/**
 * 班级成员列表。
 *
 * 名字走 `classroom_peer_names()` 这个 SECURITY DEFINER 函数而不是直接 join
 * `app_user`：后者给同班同学开了读整行（含手机号）的口子。函数只返回
 * id + name + student_no + gender（gender 只给花名册上色），且内部校验
 * 调用者确实在该班（见 036 / 039 / 043 迁移）。
 */
export async function listClassroomMembers(client, ctx, query) {
  const classroomId = requireText(query?.classroomId, 'classroomId');
  const classroom = await assertClassroom(client, ctx, classroomId);
  const r = await client.query(
    'select id, name, student_no, gender from classroom_peer_names($1) order by name, id',
    [classroomId],
  );
  return {
    classroom: rowToApi(classroom),
    // 受控函数只放行这四个字段 —— 不能在这里顺手 join app_user，
    // 那会把同班同学的手机号也暴露出去。
    items: r.rows.map((x) => ({
      studentId: x.id,
      name: x.name,
      studentNo: x.student_no ?? '',
      gender: x.gender ?? '',
    })),
  };
}

/** 班主任给本班学生填/改班级内学号。空串＝清除，任课老师与学生一律 403。 */
export async function setMemberStudentNo(client, ctx, body) {
  if (ctx.role !== UserRoles.teacher) throw forbidden('只有老师可以维护花名册');
  const classroomId = requireText(body?.classroomId, 'classroomId');
  // 字段名刻意不叫 studentId：app.js 会把任何 body.studentId 收窄到
  // ctx.visibleStudents，而老师的 visibleStudents 恒为空（权限边界），
  // 用那个名字会让班主任永远 403。成员 id 由下面的班级范围 SQL 校验。
  const memberId = requireText(body?.memberId, 'memberId');
  const studentNo = String(body?.studentNo ?? '').trim();
  if (studentNo.length > 32) throw badRequest('学号最多 32 个字');
  await assertHead(client, ctx, classroomId);
  const r = await client.query(
    `update classroom_member
        set student_no = $1
      where classroom_id = $2 and student_id = $3 and status = $4
      returning id`,
    [studentNo, classroomId, memberId, CLASSROOM_MEMBER_ACTIVE],
  );
  if (r.rowCount === 0) throw badRequest('这个学生不在本班，或已退班');
  return { updated: true };
}

/** 发布我的一份作业到班级：文字快照 + 给每个同学一条待接收回执。 */
export async function publishHomework(client, ctx, body) {
  assertStudent(ctx);
  const classroomId = requireText(body?.classroomId, 'classroomId');
  // 新客户端传 homeworkIds（一次可多份）；老客户端仍传 homeworkId —— 必须兼容，
  // 否则服务端一升级，还没升级的手机发布时全部失败（静默坏掉里最贵的一种）。
  const rawIds = body?.homeworkIds;
  const ids = Array.isArray(rawIds) && rawIds.length
    ? [...new Set(rawIds.map((x) => requireText(x, 'homeworkIds[]')))]
    : [requireText(body?.homeworkId, 'homeworkId')];

  // 作业必须全是我自己的（ctx.students 对学生就是 [我]）。
  const hw = await client.query(
    `select id, title, subject, due_at, estimated_minutes, summary
       from homework where id = any($1::text[]) and student_id = any($2::text[])`,
    [ids, ctx.students],
  );
  if (hw.rowCount !== ids.length) throw forbidden('找不到这份作业（或不是你的）');

  const joined = await client.query(
    `select 1 from classroom_member
      where classroom_id = $1 and student_id = $2 and status = $3`,
    [classroomId, ctx.userId, CLASSROOM_MEMBER_ACTIVE],
  );
  if (joined.rowCount === 0) throw forbidden('你还不在该班级里，不能往班里发作业');

  await assertClassroom(client, ctx, classroomId);
  const me = await client.query('select name from app_user where id = $1', [ctx.userId]);
  const senderName = me.rows[0]?.name ?? '';

  // 幂等的口径是「**一份作业只发一次**」，不是「一批里有一份发过就整批作废」。
  // 🔴 2026-12-03 事故：之前按后者实现，学生先单独发过一份，再点「默认全选」
  //    发整批时整批被吞（HTTP 200、duplicated=true），同学收件箱里什么都没有。
  //    这里只跳过已发过的那几份，剩下的照常发；全发过才回 duplicated。
  //    查两处：share.homework_id（历史单份）与 item 表（迁移 042 后的批量真相）。
  const published = await client.query(
    `select s.homework_id from class_homework_share s
      where s.classroom_id = $1 and s.sender_id = $2 and s.homework_id = any($3::text[])
      union
     select i.homework_id from class_homework_share_item i
       join class_homework_share s on s.id = i.share_id
      where s.classroom_id = $1 and s.sender_id = $2 and i.homework_id = any($3::text[])`,
    [classroomId, ctx.userId, ids],
  );
  const publishedIds = new Set(published.rows.map((x) => x.homework_id));
  const freshIds = ids.filter((id) => !publishedIds.has(id));
  if (!freshIds.length) {
    const existed = await client.query(
      `select ${SHARE_COLUMNS} from class_homework_share
        where classroom_id = $1 and sender_id = $2 and homework_id = any($3::text[])
        order by created_at desc, id limit 1`,
      [classroomId, ctx.userId, ids],
    );
    return {
      share: existed.rowCount ? rowToApi(existed.rows[0]) : null,
      recipients: 0,
      duplicated: true,
      itemCount: 0,
      skippedCount: ids.length,
    };
  }
  const source = hw.rows.find((x) => x.id === freshIds[0]);

  // 一条分享 = 一次发布（批次）。share 自身那几列仍写第一份，
  // 供旧客户端和没有 item 行的历史数据回退读取。
  // `on conflict do nothing` 不是 catch 23505：PG 里语句失败会让事务进入 aborted，
  // catch 之后再 SELECT 只会得到 25P02，于是"重复发布"变 500。
  const inserted = await client.query(
    `insert into class_homework_share
       (id, classroom_id, sender_id, sender_name, homework_id,
        title, subject, due_at, estimated_minutes, summary)
     values ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10)
     on conflict (classroom_id, sender_id, homework_id) do nothing
     returning ${SHARE_COLUMNS}`,
    [
      newId(), classroomId, ctx.userId, senderName, source.id,
      source.title ?? '', source.subject ?? '', source.due_at,
      source.estimated_minutes, source.summary ?? '',
    ],
  );
  if (inserted.rowCount === 0) {
    const back = await client.query(
      `select ${SHARE_COLUMNS} from class_homework_share
        where classroom_id = $1 and sender_id = $2 and homework_id = $3`,
      [classroomId, ctx.userId, source.id],
    );
    return { share: rowToApi(back.rows[0]), recipients: 0, duplicated: true };
  }
  const share = inserted.rows[0];

  // item 表才是"这一批有哪几份"的真相。sort_order 固定客户端勾选顺序，
  // 否则接收方的作业项顺序每次都可能不同（看着像"丢了一项"）。
  const byId = new Map(hw.rows.map((x) => [x.id, x]));
  for (let i = 0; i < freshIds.length; i += 1) {
    const item = byId.get(freshIds[i]);
    await client.query(
      `insert into class_homework_share_item
         (id, share_id, homework_id, title, subject, due_at, estimated_minutes,
          summary, sort_order)
       values ($1, $2, $3, $4, $5, $6, $7, $8, $9)`,
      [
        newId(), share.id, item.id, item.title ?? '', item.subject ?? '',
        item.due_at, item.estimated_minutes, item.summary ?? '', i,
      ],
    );
  }

  // 发布者要列出同班同学才能给每人插一条回执。
  // classroom_member 的 policy 平时只放行"自己 / 自己建的班"，这里临时把
  // 本次班级号放进 GUC，只在这一次事务、这一张表上开口子。
  await client.query('select set_config($1, $2, true)', [
    'app.publish_class_id', classroomId,
  ]);
  const peers = await client.query(
    `select student_id from classroom_member
      where classroom_id = $1 and status = $2 and student_id <> $3
      order by student_id`,
    [classroomId, CLASSROOM_MEMBER_ACTIVE, ctx.userId],
  );

  for (const peer of peers.rows) {
    await client.query(
      `insert into class_homework_receipt (id, share_id, student_id, status)
       values ($1, $2, $3, $4)
       on conflict (share_id, student_id) do nothing`,
      [newId(), share.id, peer.student_id, CLASS_HOMEWORK_RECEIPT_STATUS.pending],
    );
    // 通知用既有 homework 类型：新增类型要同步客户端枚举，漏改会静默显示成"系统"。
    const label = freshIds.length > 1
      ? `${freshIds.length} 份作业`
      : `《${share.title || '一份作业'}》`;
    await notifyUser(client, peer.student_id, {
      title: '班级作业待接收',
      body: `${senderName} 发布了${label}，点一次「接受」全部收下。`,
      type: NotificationTypes.homework,
      relatedBizId: share.id,
    });
  }

  return {
    share: rowToApi(share),
    recipients: peers.rowCount,
    duplicated: false,
    // 报**真正发出去**的份数，不是客户端勾选的份数：
    // 已发过的那几份被跳过，提示里要说清楚，不能假装全发成功了。
    itemCount: freshIds.length,
    skippedCount: ids.length - freshIds.length,
  };
}

/** 我收到的班级作业（默认只看待处理；可传 status 看已处理）。 */
export async function listInbox(client, ctx, query) {
  const status = query?.status ? String(query.status) : CLASS_HOMEWORK_RECEIPT_STATUS.pending;
  if (!Object.values(CLASS_HOMEWORK_RECEIPT_STATUS).includes(status)) {
    throw badRequest(`status 只能是 ${Object.values(CLASS_HOMEWORK_RECEIPT_STATUS).join(' / ')}`);
  }
  const r = await client.query(
    `select r.id as receipt_id, r.status, r.decided_at, r.homework_id as accepted_homework_id,
            s.id as share_id, s.title, s.subject, s.due_at, s.estimated_minutes,
            s.summary, s.sender_id, s.sender_name, s.created_at,
            c.id as classroom_id, c.name as classroom_name
       from class_homework_receipt r
       join class_homework_share s on s.id = r.share_id
       join classroom c on c.id = s.classroom_id
      where r.student_id = any($1::text[]) and r.status = $2
      order by r.created_at desc, r.id
      limit 200`,
    [ctx.students, status],
  );
  // 一次分享可能带多份作业项。一次查完再按 share_id 分组，不在每行里子查询 ——
  // 收件箱最多 200 条，逐行查会把 1 次往返放大成 201 次。
  const shareIds = [...new Set(r.rows.map((x) => x.share_id))];
  const itemRows = shareIds.length
    ? await client.query(
        `select id, share_id, homework_id, title, subject, due_at,
                estimated_minutes, summary, sort_order
           from class_homework_share_item
          where share_id = any($1::text[])
          order by share_id, sort_order`,
        [shareIds],
      )
    : { rows: [] };
  const byShare = new Map();
  for (const item of itemRows.rows) {
    if (!byShare.has(item.share_id)) byShare.set(item.share_id, []);
    byShare.get(item.share_id).push(rowToApi(item));
  }
  const items = r.rows.map((x) => {
    const row = { ...rowToApi(x), status };
    // 历史分享没有 item 行：用 share 自身那一份回退，旧数据不会凭空消失。
    row.homeworkItems = byShare.get(x.share_id) ?? [
      {
        id: x.share_id,
        homeworkId: x.homework_id,
        title: x.title,
        subject: x.subject,
        dueAt: x.due_at,
        estimatedMinutes: x.estimated_minutes,
        summary: x.summary,
      },
    ];
    return row;
  });
  return { items };
}

/** 我发布过的班级作业（发出去的那一侧，不含回执）。 */
export async function listSentShares(client, ctx) {
  const r = await client.query(
    `select ${SENT_SHARE_COLUMNS}, c.name as classroom_name
       from class_homework_share s
       join classroom c on c.id = s.classroom_id
      where s.sender_id = any($1::text[])
      order by s.created_at desc, s.id
      limit 200`,
    [ctx.students],
  );
  // 发布弹窗要知道「哪些已经发过」才能不默认勾选。share 自身只存第一份，
  // 所以必须把 item 表也带出来；历史分享没有 item 行时回退成一份（与收件箱同口径）。
  const shareIds = [...new Set(r.rows.map((x) => x.id))];
  const itemRows = shareIds.length
    ? await client.query(
        `select id, share_id, homework_id, title, subject, due_at,
                estimated_minutes, summary, sort_order
           from class_homework_share_item
          where share_id = any($1::text[])
          order by share_id, sort_order`,
        [shareIds],
      )
    : { rows: [] };
  const byShare = new Map();
  for (const item of itemRows.rows) {
    if (!byShare.has(item.share_id)) byShare.set(item.share_id, []);
    byShare.get(item.share_id).push(rowToApi(item));
  }
  const items = r.rows.map((x) => ({
    ...rowToApi(x),
    homeworkItems: byShare.get(x.id) ?? [
      {
        id: x.id,
        homeworkId: x.homework_id,
        title: x.title,
        subject: x.subject,
        dueAt: x.due_at,
        estimatedMinutes: x.estimated_minutes,
        summary: x.summary,
      },
    ],
  }));
  return { items };
}

/**
 * 接收或忽略一条班级作业。
 *
 * 忽略 = 只有回执状态变化，不插作业、不发通知、不碰原分享（用户原话：
 * "就没有任何其他动作"）。接受 = 复制文字快照生成自己的新作业。
 */
export async function respondToShare(client, ctx, body) {
  assertStudent(ctx);
  const receiptId = requireText(body?.receiptId, 'receiptId');
  const action = String(body?.action ?? '').trim();
  if (!CLASS_HOMEWORK_RECEIPT_DECIDED.includes(action)) {
    throw badRequest(
      `action 只能是 ${CLASS_HOMEWORK_RECEIPT_DECIDED.join(' 或 ')}`,
    );
  }

  // 先抢状态。rowCount = 0 有两种情况：不是我的回执、或已被处理过（并发/重试）。
  const claimed = await client.query(
    `update class_homework_receipt
        set status = $2, decided_at = now()
      where id = $1 and student_id = $3 and status = $4
      returning *`,
    [receiptId, action, ctx.userId, CLASS_HOMEWORK_RECEIPT_STATUS.pending],
  );
  if (claimed.rowCount === 0) {
    const current = await client.query(
      'select * from class_homework_receipt where id = $1 and student_id = $2',
      [receiptId, ctx.userId],
    );
    if (current.rowCount === 0) throw forbidden('找不到这条班级作业（或不是你的）');
    // 已经处理过：返回现状，让客户端直接跳到对应状态。不新建作业，不报错。
    return {
      receipt: rowToApi(current.rows[0]),
      homework: null,
      homeworks: [],
      idempotent: true,
    };
  }

  if (action === CLASS_HOMEWORK_RECEIPT_STATUS.ignored) {
    return {
      receipt: rowToApi(claimed.rows[0]),
      homework: null,
      homeworks: [],
      idempotent: false,
    };
  }

  const shareRow = await client.query(
    `select ${SHARE_COLUMNS} from class_homework_share where id = $1`,
    [claimed.rows[0].share_id],
  );
  if (shareRow.rowCount === 0) throw badRequest('这条班级作业已被删除');
  const share = shareRow.rows[0];

  // 一次发布带几份就收几份。item 表是真相；没有 item 行的历史分享
  // 回退到 share 自身那一份，老数据不会因为这次升级而"接受不到作业"。
  const itemRows = await client.query(
    `select homework_id, title, subject, due_at, estimated_minutes, summary
       from class_homework_share_item where share_id = $1 order by sort_order`,
    [share.id],
  );
  const sources = itemRows.rows.length
    ? itemRows.rows
    : [{
        homework_id: share.homework_id,
        title: share.title,
        subject: share.subject,
        due_at: share.due_at,
        estimated_minutes: share.estimated_minutes,
        summary: share.summary,
      }];

  // 与 routes/homework.js: createHomework 的写入形状一致（status 由服务端定）。
  // 不复制照片：见文件头。
  const created = [];
  for (const source of sources) {
    const r = await client.query(
      `insert into homework (
         id, student_id, title, subject, image_url, due_at, estimated_minutes,
         needs_grading, ai_enabled, summary, status,
         wrong_count, image_count, submit_batch_id, grading_source
       ) values ($1, $2, $3, $4, null, $5, $6, false, false, $7, 'pending', 0, 0, '', '')
       returning *`,
      [
        newId(), ctx.userId,
        // 标题带上来源标记：学生自己也有同名作业时要能分清"这是班里领来的"。
        source.title ? `${source.title}（班级）` : '班级作业',
        source.subject ?? '', source.due_at, source.estimated_minutes, source.summary ?? '',
      ],
    );
    created.push(r.rows[0]);
  }
  const done = await client.query(
    `update class_homework_receipt set homework_id = $2 where id = $1 returning *`,
    [receiptId, created[0]?.id ?? ''],
  );
  return {
    receipt: rowToApi(done.rows[0]),
    // homework 是旧字段（只第一份），homeworks 是新字段（全部）—— 两份都给，
    // 新旧客户端共存期间谁都不会"点了接受却没作业"。
    homework: created[0] ? rowToApi(created[0]) : null,
    homeworks: created.map(rowToApi),
    idempotent: false,
  };
}

// ===== 任课老师（迁移 037）=====
//
// 老师凭班级号申请 → 班主任确认 → active。班主任是 classroom.owner_user_id，
// 不是这张表里的一个标记：转让只改那一列，不会出现"两个班主任"。

/** 老师凭 8 位班级号申请加入；已通过时幂等，被拒绝过可以重新申请。 */
export async function applyTeacher(client, ctx, body) {
  if (ctx.role !== UserRoles.teacher) throw forbidden('只有老师可以申请加入班级');
  const code = normalizeClassCode(body?.code);

  await client.query('select set_config($1, $2, true)', ['app.class_code', code]);
  const found = await client.query(
    'select id, name, code, owner_user_id from classroom where code = $1',
    [code],
  );
  if (found.rowCount === 0) throw badRequest('班级号不存在，请向班主任确认');
  const classroom = found.rows[0];
  if (classroom.owner_user_id === ctx.userId) {
    throw badRequest('你是这个班的班主任，不必再申请');
  }

  // 班主任查到班级后，把精确 id 放进 GUC，让 classroom_teacher 的
  // WITH CHECK 只放行"这一次申请"；否则老师可以往任意班级插老师行。
  await client.query('select set_config($1, $2, true)', ['app.apply_class_id', classroom.id]);
  const r = await client.query(
    `insert into classroom_teacher (id, classroom_id, teacher_id, status, sender_id)
     values ($1, $2, $3, $4, $3)
     on conflict (classroom_id, teacher_id) do update
        set status = $4, sender_id = $3, created_at = now()
      where classroom_teacher.status <> $5
     returning id, classroom_id, teacher_id, status, created_at`,
    [
      newId(), classroom.id, ctx.userId,
      CLASSROOM_TEACHER_STATUS.pending, CLASSROOM_TEACHER_ACTIVE,
    ],
  );
  return {
    applied: r.rowCount > 0,
    classroom: rowToApi(classroom),
    teacher: r.rowCount > 0 ? rowToApi(r.rows[0]) : null,
  };
}

/** 班级教师名单。pending 只有班主任能看——申请内容不该给其他老师。 */
export async function listTeachers(client, ctx, query) {
  if (ctx.role !== UserRoles.teacher) throw forbidden('只有老师可以查询班级教师');
  const classroomId = requireText(query?.classroomId, 'classroomId');
  await assertClassroom(client, ctx, classroomId);
  const status = query?.status ? String(query.status) : CLASSROOM_TEACHER_ACTIVE;
  if (!Object.values(CLASSROOM_TEACHER_STATUS).includes(status)) {
    throw badRequest(`status 只能是 ${Object.values(CLASSROOM_TEACHER_STATUS).join(' / ')}`);
  }
  // 名字与科目走受控函数：直接 join app_user 会把手机号一起暴露。
  const r = await client.query(
    'select id, name, subject from classroom_teacher_people($1, $2)',
    [classroomId, status],
  );
  return {
    items: r.rows.map((x) => ({
      teacherId: x.id, name: x.name, subject: x.subject, status,
    })),
  };
}

/** 班主任确认 / 拒绝一位任课老师的申请。重复点击幂等。 */
export async function decideTeacher(client, ctx, body) {
  const classroomId = requireText(body?.classroomId, 'classroomId');
  const teacherId = requireText(body?.teacherId, 'teacherId');
  const action = String(body?.action ?? '').trim();
  if (!Object.hasOwn(CLASSROOM_TEACHER_DECISIONS, action)) {
    throw badRequest('action 只能是 approve 或 reject');
  }
  await assertHead(client, ctx, classroomId);

  const r = await client.query(
    `update classroom_teacher set status = $3, decided_at = now()
      where classroom_id = $1 and teacher_id = $2 and status = $4
     returning id, classroom_id, teacher_id, status, decided_at`,
    [
      classroomId, teacherId,
      CLASSROOM_TEACHER_DECISIONS[action], CLASSROOM_TEACHER_STATUS.pending,
    ],
  );
  if (r.rowCount === 0) {
    const current = await client.query(
      `select id, classroom_id, teacher_id, status
         from classroom_teacher where classroom_id = $1 and teacher_id = $2`,
      [classroomId, teacherId],
    );
    if (current.rowCount === 0) throw badRequest('这位老师没有申请加入本班');
    return { teacher: rowToApi(current.rows[0]), idempotent: true };
  }
  return { teacher: rowToApi(r.rows[0]), idempotent: false };
}

/** 班主任转让：原班主任自动留下做任课老师，目标必须已 active。 */
export async function transferHead(client, ctx, body) {
  const classroomId = requireText(body?.classroomId, 'classroomId');
  const teacherId = requireText(body?.teacherId, 'teacherId');
  await assertHead(client, ctx, classroomId);

  const target = await client.query(
    `select 1 from classroom_teacher
      where classroom_id = $1 and teacher_id = $2 and status = $3`,
    [classroomId, teacherId, CLASSROOM_TEACHER_ACTIVE],
  );
  if (target.rowCount === 0) throw badRequest('目标老师不在本班，或申请还没通过');

  // 真正的 UPDATE 在数据库函数里再做一遍校验：就算端点漏判，
  // 也不可能把班主任转给班外人。
  const after = await client.query(
    'select * from classroom_transfer_head($1, $2)', [classroomId, teacherId],
  );
  return { classroom: rowToApi(after.rows[0]) };
}

/**
 * 指定班级、指定日期的作业完成情况（老师端）。
 *
 * 日期默认 Asia/Shanghai 今天；科目过滤**只信服务端 app_user.subject**：
 * 客户端传的 `subject` 是显示用的回显，不进 SQL。班主任看全班所有科目，
 * 任课老师只看自己那一科——两层的剪裁都在 037 迁移的受控函数里。
 */
export async function classroomProgress(client, ctx, query) {
  if (ctx.role !== UserRoles.teacher) throw forbidden('只有老师可以查询作业完成情况');
  const classroomId = requireText(query?.classroomId, 'classroomId');
  const day = localDay(query?.date);

  const mine = await client.query(
    `select 1 from classroom c
      where c.id = $1 and (
        c.owner_user_id = $2
        or exists (
          select 1 from classroom_teacher t
           where t.classroom_id = c.id and t.teacher_id = $2 and t.status = $3
        )
      )`,
    [classroomId, ctx.userId, CLASSROOM_TEACHER_ACTIVE],
  );
  if (mine.rowCount === 0) throw forbidden('你不在这个班里，不能查询本班作业');

  const me = await client.query('select subject from app_user where id = $1', [ctx.userId]);
  const head = await client.query(
    'select owner_user_id = $2 as is_head from classroom where id = $1',
    [classroomId, ctx.userId],
  );
  const r = await client.query(
    'select * from classroom_homework_progress($1, $2::date)',
    [classroomId, day],
  );
  return {
    items: r.rows.map(rowToApi),
    day,
    isHead: head.rows[0]?.is_head === true,
    scopeSubject: head.rows[0]?.is_head ? '' : (me.rows[0]?.subject ?? ''),
  };
}

// ===== 班级公告（迁移 038，有效期见迁移 041）=====

/** 没带期限时按 7 天发。旧客户端（升级前那版）不会带这个字段，不能因此 400。 */
const DEFAULT_ANNOUNCEMENT_DAYS = 7;
const MAX_ANNOUNCEMENT_DAYS = 365;
const ANNOUNCEMENT_PAGE_SIZE = 50;
const ANNOUNCEMENT_MAX_PAGE_SIZE = 200;

/**
 * 公告期限 = 一个天数，服务端换算成 `now() + N days`。
 *
 * ## 为什么不让客户端传 `expiresAt` 时间戳
 *
 * 手机时钟可能慢几分钟、时区也可能被手动改过；用客户端算出来的绝对时间入库，
 * 有效期就会被这些偏差带着走（钟快一小时 = 公告早一小时消失）。
 * 传「几天」由服务端统一按库时钟算，只有一处时间源。
 *
 * 缺省 7 天（旧客户端兼容）；非整数 / 越界一律 400，绝不静默取默认值 ——
 * 那会让老师选了 30 天却发成 7 天，而且没有任何提示。
 */
function announcementDays(raw) {
  if (raw === undefined || raw === null || raw === '') {
    return DEFAULT_ANNOUNCEMENT_DAYS;
  }
  const days = typeof raw === 'number' ? raw : Number(String(raw).trim());
  if (!Number.isInteger(days) || days < 1 || days > MAX_ANNOUNCEMENT_DAYS) {
    throw badRequest(`公告有效期应为 1～${MAX_ANNOUNCEMENT_DAYS} 天`);
  }
  return days;
}

/** 班主任发公告。任课老师/学生写了会被 assertHead 挡住，不靠客户端藏按钮。 */
export async function publishAnnouncement(client, ctx, body) {
  if (ctx.role !== UserRoles.teacher) throw forbidden('只有老师可以发布班级公告');
  const classroomId = requireText(body?.classroomId, 'classroomId');
  const content = String(body?.content ?? '').trim();
  if (content.length === 0 || content.length > 500) {
    throw badRequest('公告内容应为 1～500 个字');
  }
  const days = announcementDays(body?.expiresInDays);
  await assertHead(client, ctx, classroomId);
  const me = await client.query('select name from app_user where id = $1', [ctx.userId]);
  const r = await client.query(
    `insert into class_announcement
       (id, classroom_id, author_id, author_name, content, expires_at)
     values ($1, $2, $3, $4, $5, now() + make_interval(days => $6))
     returning *, (expires_at is not null and expires_at <= now()) as expired`,
    [newId(), classroomId, ctx.userId, me.rows[0]?.name ?? '', content, days],
  );
  return { announcement: rowToApi(r.rows[0]) };
}

/**
 * 本班成员读公告（班主任、任课老师、学生）；非本班的人被 RLS 挡成 403。
 *
 * 默认**只回未过期的**（`expires_at is null` 的历史行算长期）。
 * `includeExpired=1` 回全部，给「历史公告」用 —— 老师端也走这条，
 * 才能在同一个列表里看到「已过期」并撤回。
 *
 * `expired` 由**库算**（`expires_at <= now()`），不由客户端比时钟：
 * 手机时间不准时，界面上会出现「已过期」却仍在列表里（或反过来）的矛盾。
 *
 * 过期不删行：老师要说「上周布置过什么」，删了就再也查不到。
 */
export async function listAnnouncements(client, ctx, query) {
  const classroomId = requireText(query?.classroomId, 'classroomId');
  await assertClassroom(client, ctx, classroomId);

  const includeExpired = query?.includeExpired === true
    || query?.includeExpired === '1'
    || query?.includeExpired === 'true';
  const rawLimit = Number.parseInt(String(query?.limit ?? ''), 10);
  const limit = Number.isInteger(rawLimit) && rawLimit > 0
    ? Math.min(rawLimit, ANNOUNCEMENT_MAX_PAGE_SIZE)
    : ANNOUNCEMENT_PAGE_SIZE;

  // 两段各取一次，而不是「一个 limit 50 里混着有效和过期」：
  // 后者在公告攒够 50 条之后，会把**还在有效期的老公告**挤出列表（按时间倒序，
  // 新的过期公告排在它前面）——学生那边就少了一条，而且没有任何提示。
  // `now()` 在同一个事务里是同一个值（PG 的 statement_timestamp 不是，但 now() 是事务开始时间），
  // 所以两条 SQL 的「过期边界」一致，不会出现一条两边都不在的公告。
  const select = `select id, classroom_id, author_id, author_name, content, expires_at,
            (expires_at is not null and expires_at <= now()) as expired,
            created_at
       from class_announcement`;
  const active = await client.query(
    `${select}
      where classroom_id = $1 and (expires_at is null or expires_at > now())
      order by created_at desc, id desc
      limit $2`,
    [classroomId, limit],
  );
  if (!includeExpired) {
    return { items: active.rows.map(rowToApi), includeExpired };
  }

  const expired = await client.query(
    `${select}
      where classroom_id = $1 and expires_at is not null and expires_at <= now()
      order by created_at desc, id desc
      limit $2`,
    [classroomId, limit],
  );
  // 前端按「最新在前」展示，两段拼起来必须重新排序（有效段整体更晚，
  // 但边界上可能交错，比如刚过期的就在有效段最新一条之前一分钟）。
  const rows = [...active.rows, ...expired.rows].sort((a, b) => {
    const delta = new Date(b.created_at) - new Date(a.created_at);
    return delta !== 0 ? delta : String(b.id).localeCompare(String(a.id));
  });
  return { items: rowsToApi(rows), includeExpired };
}

/** 撤回公告：只能删自己发的那条（RLS 的 DELETE policy 是最后一道）。 */
export async function deleteAnnouncement(client, ctx, body) {
  const id = requireText(body?.id, 'id');
  const r = await client.query(
    'delete from class_announcement where id = $1 returning id',
    [id],
  );
  if (r.rowCount === 0) throw forbidden('公告不存在，或不是你发布的');
  return { deleted: true };
}
