import 'package:flutter/material.dart';
import 'package:get/get.dart';

import '../../constants/app_colors.dart';
import '../../controllers/auth_controller.dart';
import '../../design/tokens.dart';

/// 使用帮助（角色视角手册）。
///
/// 纯静态内容页：不查库、不联网 —— 帮助页自己挂了就会变成第二个「卡住
/// 等数据」的地方，那就讽刺了。内容改这里就行。
///
/// 三份视角：学生手册 / 家长视角 / 老师视角，默认按当前登录角色进入。
/// 每份都按「这份手册给谁、什么场景下用 → 使用过程一步步走」两段写，
/// 而不是一堆功能罗列 —— 家长最常问的是「我明天早上起来先点哪」。
///
/// 学生手册的重点章节是错题本：它的状态流转（待复习 → 复习中 → 待批改 →
/// 已掌握）是全 App 唯一一个「不解释就一定有人卡住」的机制 —— 卷子导出后
/// 错题会从「待复习」消失，学生第一反应是「我的题哪去了」。
class HelpPage extends StatefulWidget {
  const HelpPage({super.key});

  @override
  State<HelpPage> createState() => _HelpPageState();
}

/// 0=学生 1=家长 2=老师。用 int 不用 bool：三种视角以后还可能加。
const _kStudentView = 0;
const _kParentView = 1;
const _kTeacherView = 2;

class _HelpPageState extends State<HelpPage> {
  late int _view;

  @override
  void initState() {
    super.initState();
    final role =
        Get.find<AuthController>().currentUser.value?.role ?? 'student';
    // 🔴 老师必须落自己的视角：旧写法 `role != 'parent'` 会把老师判成学生，
    // 老师点帮助看到的是「怎么交作业」—— 那是他根本用不到的功能。
    _view = switch (role) {
      'parent' => _kParentView,
      'teacher' => _kTeacherView,
      _ => _kStudentView,
    };
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('使用帮助'),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(44),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Row(
              children: [
                _RoleTab(
                  label: '学生手册',
                  selected: _view == _kStudentView,
                  onTap: () => setState(() => _view = _kStudentView),
                ),
                const SizedBox(width: 8),
                _RoleTab(
                  label: '家长视角',
                  selected: _view == _kParentView,
                  onTap: () => setState(() => _view = _kParentView),
                ),
                const SizedBox(width: 8),
                _RoleTab(
                  label: '老师视角',
                  selected: _view == _kTeacherView,
                  onTap: () => setState(() => _view = _kTeacherView),
                ),
              ],
            ),
          ),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: switch (_view) {
          _kStudentView => _studentSections(),
          _kParentView => _parentSections(),
          _ => _teacherSections(),
        },
      ),
    );
  }

  // ===== 学生手册 =====

  List<Widget> _studentSections() => const [
        _Section(
          title: '这份手册给谁 · 什么时候用',
          children: [
            _Paragraph(
              '这本手册给学生自己看：从「刚装好 App，还没和家长连上」讲起，'
                  '一直到你每天放学、写作业、复习错题的完整一天。',
            ),
            _Bullet(
              label: '刚装好',
              text: '先看「第一步：和家长结伴」——没连上家长，后面布置计划、'
                  '看出错本这些功能都没有对象。',
            ),
            _Bullet(
              label: '每天放学',
              text: '照「把作业录进来 → 开专注计时写作业 → 提交」这个顺序走；'
                  '家长另外出的题在「提升」页里，做完就点提交。',
            ),
            _Bullet(
              label: '考前 / 想巩固',
              text: '去「复习」页看错题本。题从「待复习」消失不代表丢了，'
                  '「复习：错题本的完整闭环」那一节讲清楚了它去了哪。',
            ),
            _Bullet(
              label: '攒了积分',
              text: '到「心愿」页许愿、申请兑现；家长确认那一刻才真的扣分。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '第一步：和家长结伴',
          children: [
            _Paragraph(
              '学生和家长是互相邀请结对的，谁先发起都行。',
            ),
            _Bullet(
              label: '怎么结',
              text: '底部第五个「我的」→「伴学结伴」，输入对方的手机号，'
                  '发送结伴邀请。对方在自己的「伴学结伴」页里看到这条邀请，点「通过」就行。',
            ),
            _Bullet(
              label: '结伴后',
              text: '家长能看到你的作业、错题和复习进度，也能给你布置锻炼和学习计划、'
                  '兑现心愿。你也能看到家长写给你的每日点评。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '每天放学：把作业录进来',
          children: [
            _Paragraph(
              '作业页点「拍照识别」：可以一张一张拍（最多 9 张），也可以从相册一次'
                  '多选整份作业。App 会识别出每一行作业，按科目归类，再预填成一个'
                  '「待核对」的表单。',
            ),
            _Paragraph('保存前做两件事：'),
            _Bullet(
              label: '核对标题',
              text: '识别的字可能认错，改对标题即可。标题改对了，「预计耗时」和'
                  '「要不要批改」会跟着自动变对。',
            ),
            _Bullet(
              label: '看是否要批改',
              text: '只有「有标准答案」的作业才需要 AI 批改。详见下一节。',
            ),
            _Paragraph(
              '识别不出来也别慌：App 会给出口，要么重拍、要么直接手工录一条，'
                  '后面的批改和错题复习都照常走。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '哪些作业要 AI 批改，哪些只记完成',
          children: [
            _Paragraph(
              '判断标准只有一条：**这道题的答案有没有被你拍进照片里**。',
            ),
            _Bullet(
              label: '要批改',
              text: '口算、书面题、订正 —— 题目和答案在同一张纸上，模型能照着题面判。'
                  '交上来会给出分数和错题，错的自动进错题本。',
            ),
            _Bullet(
              label: '只记完成',
              text: '默写/听写、抄写/字帖、朗读、背诵、预习 —— 纸上只有你写的东西，'
                  '题干（词表、范字、要背的课文）根本不在照片里，模型没有可判的东西。'
                  '这类交上来的照片是「我做过了」的凭证，不判对错。',
            ),
            _Paragraph(
              '「要不要批改」系统会按标题先帮你选好，你随时可以在录入时或提交前改。'
                  '改了才作数，系统不会在你没动过的地方瞎覆盖。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '写作业时：开专注计时',
          children: [
            _Paragraph(
              '在作业项上点开专注计时，就能给这一项作业记实际用时。',
            ),
            _Bullet(
              label: '只记专注时间',
              text: '暂停不计时，走神、上厕所的时间不算。连续用满 40 分钟会提醒你休息。',
            ),
            _Bullet(
              label: '一次只记一项',
              text: '同时只能有一份作业在计时。要开始另一项，先把上一项暂停并保存 —— '
                  '两科时间叠在一起，那个「实际用时」就没有意义了。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '计划和锻炼：家长布置，你来打卡',
          children: [
            _Paragraph(
              '家长布置的学习计划或锻炼计划，会先出现在你的「提升」页里'
                  '标着「待确认」（底部第二个菜单）。',
            ),
            _Bullet(
              label: '先确认',
              text: '看清楚就点确认（接受），不想做或做不到就拒绝、可以填一句理由，'
                  '家长看到后会调整。',
            ),
            _Bullet(
              label: '再打卡',
              text: '计划生效后，按计划里写的周期（每天/每周/每月）执行，做完在对应'
                  '那天点打卡。「提升」页顶部会提示今天还有几项没打卡。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '复习：错题本的完整闭环',
          children: [
            _Paragraph(
              '错题有三个来源：作业拍照批改（批完自动进本）、扫题录入、手工录入。'
                  '不管哪条路进来，题都先停在「待复习」。',
            ),
            _StateFlow(),
            _Paragraph('每个状态里你该做什么：'),
            _Bullet(
              label: '待复习',
              text: '题在池子里。点卡片能看讲解、出变式题；也可以把同类的题组进'
                  '一份重做卷（支持导出 PDF 打印）。',
            ),
            _Bullet(
              label: '复习中',
              text: '题已经进卷、资料已导出，所以它会从「待复习」里消失——这不是丢了。'
                  '去「复习资料」把卷子做完，做完回传。',
            ),
            _Bullet(
              label: '待批改',
              text: '卷子已回传，等判定。填了答案的题由 AI 判，没填的按你的自评记。',
            ),
            _Bullet(
              label: '已掌握',
              text: '毕业了，不再进池。档案留着，随时能回看。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '错题什么时候能毕业',
          children: [
            _Paragraph(
              '一次做对不算毕业。做对后题目回到「待复习」，等下一轮组卷再考一次；'
                  '连续两轮都通过才算真正掌握、移出错题本。反复错的题就是用这个机制'
                  '逼着多过几遍。',
            ),
            _Paragraph(
              '注意：AI 批改偶尔会误判（把做对的报成错的、把「漏答一问」说成「算错」）。'
                  '发现错因和实际对不上，在错题详情里改掉就行，以你改的为准。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '班级：同学之间互发作业、看公告',
          children: [
            _Paragraph(
              '班级是「同学之间」那条线，和家长布置的作业、计划是两回事。'
                  '要不要进班级由老师决定，不是每个孩子都有班级。',
            ),
            _Bullet(
              label: '怎么进',
              text: '到「伴学结伴 → 按班级号加入班级」输入老师给的 8 位班级号。'
                  '有的班开了「加入需要认证」，提交后是「等班主任通过」，'
                  '通过后才能看班级公告和同学作业。',
            ),
            _Bullet(
              label: '发作业给同学',
              text: '在「班级」页点「发布我的作业」，从当天自己录的作业里挑，'
                  '默认全选、可以取消勾选，一次发完。发的是文字快照，照片不跟着发；'
                  '自己不会收到自己发的。',
            ),
            _Bullet(
              label: '收同学的作业',
              text: '同学发的作业按科目逐条列出来，点「全部接受」会一次新建全部条目'
                  '（标题带「（班级）」）；不想要就点「忽略」，只从待办里清掉。',
            ),
            _Bullet(
              label: '公告与花名册',
              text: '班级公告只显示最新一条，点「详情」看全部；过期的在详情里切「历史」'
                  '才看得到。花名册是本班同学名单，班主任才能改班级内学号。'
                  '你看不到同学的手机号、分数或错题。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '今天要做的题：概念打卡从哪来',
          children: [
            _Paragraph(
              '「提升」页里的三件小练是每天要做的：每日概念打卡、今日概念训练、'
                  '英语单词打卡。家长在手机那头出好题，就直接挂在「每日概念打卡」下面，'
                  '不用先进打卡页找。',
            ),
            _Bullet(
              label: '做题',
              text: '点开那一份，按题作答、交卷当场出分。做错的会进错题本，'
                  '和拍照作业的错题走同一套复习闭环。',
            ),
            _Bullet(
              label: '看不到题',
              text: '让家长确认出题时选的是不是你的名字 —— 家里有两个孩子时，'
                  '题只会挂在被选中的那个孩子名下。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '心愿与积分',
          children: [
            _Paragraph(
              '交作业、运动打卡、学习计划打卡、错题毕业……都能赚积分。攒够了就许个愿。',
            ),
            _Bullet(
              label: '许愿',
              text: '在「心愿」页新增心愿，写明想要什么、要多少积分。',
            ),
            _Bullet(
              label: '申请兑现',
              text: '积分够了就点「申请兑现」。这一步只登记意向、不扣分 —— '
                  '真正的扣分发生在家长确认兑现的那一刻。家长没确认前可以撤回。',
            ),
          ],
        ),
        SizedBox(height: 24),
      ];

  // ===== 家长视角 =====

  List<Widget> _parentSections() => const [
        _Section(
          title: '这份手册给谁 · 什么时候用',
          children: [
            _Paragraph(
              '这本手册给家长看：你能「看得清」孩子的作业和复习进度，'
                  '也能出题、布置计划、兑现心愿 —— 但作业是孩子的产出，你看得到、'
                  '改不了。',
            ),
            _Bullet(
              label: '第一次用',
              text: '先和孩子结伴，再进「提升 → 今天练什么」配一次学科范围。'
                  '范围配一次长期有效，不用每天重填。',
            ),
            _Bullet(
              label: '每天早上',
              text: '到「提升 → 今天练什么」点学科色块出题；想临时换范围就用数学那块的'
                  '「随机出题」，当场自己选学科、知识点、题量和难度。'
                  '出完直接进打卡记录，能看到刚出的那份。',
            ),
            _Bullet(
              label: '孩子交作业后',
              text: '在首页看AI批改结果和错题；想追问细节就看「看懂错题本」那一节。',
            ),
            _Bullet(
              label: '有多个孩子',
              text: '先在顶部那条常驻上下文条上切到要操作的那个孩子，再出题、看记录。'
                  '题只会挂在当前选中的孩子名下。'
                  '⚠️ 只有一个孩子时那个下拉不出现 —— 没有可切的对象。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '和孩子结伴',
          children: [
            _Paragraph(
              '家长和孩子是互相邀请结对的，谁先发起都行。',
            ),
            _Bullet(
              label: '怎么结',
              text: '点底部第五个「我的」→「伴学绑定」，输入孩子的手机号发结伴邀请。'
                  '孩子在自己的「伴学结伴」页点「通过」即可。',
            ),
            _Bullet(
              label: '结伴后',
              text: '你能看到孩子的作业、错题和复习进度，布置学习和锻炼计划、'
                  '兑现心愿、写每日点评。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '你能为孩子做什么',
          children: [
            _Bullet(
              label: '布置计划',
              text: '布置学习计划或锻炼计划。布置后孩子那边会显示「待确认」，'
                  '孩子接受才生效，拒绝会带理由回给你。',
            ),
            _Bullet(
              label: '看作业',
              text: '孩子提交的作业、AI 批改结果、错题都能看。',
            ),
            _Bullet(
              label: '兑现心愿',
              text: '在底部第四个「激励」→ 心愿那一态处理：孩子申请兑现后由你确认，'
                  '确认的那一刻才扣积分。同一页切到「积分」那一段可以定分值、'
                  '加临时奖励、查积分记录。',
            ),
            _Bullet(
              label: '每日点评',
              text: '顶部常驻上下文条上的笔图标（孩子名字右边那个），'
                  '给孩子写一句当天的话。快捷评级四档：非常优秀 / 很好 / 一般 / 待改进。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '今天练什么：配一次，每天点一下',
          children: [
            _Paragraph(
              '「提升」页（底部第二个菜单）上半是「学科范围」（一年改几次），'
                  '下半是「今天出什么」（每天点一下）。把这两件事分开，'
                  '是因为它们的使用频率完全不同。'
                  '同一块下面还有三张卡：英文阅读、朗读打卡、听写（语文 / 英语）。',
            ),
            _Bullet(
              label: '① 先配学科范围',
              text: '点「先配数学」或某科那一行，选教材章节或自己填知识点，'
                  '定好题量和难度。配好后这一科每天点色块就按这份配置出。',
            ),
            _Bullet(
              label: '② 每天出题',
              text: '点「今天出什么」里的学科色块直接出一组；色块上写着「待完成 N 份」'
                  '时点它仍然是再出一组新的，之前那份和成绩都原样保留。',
            ),
            _Bullet(
              label: '③ 临时换范围',
              text: '数学色块上还有「随机出题」——点它进的是概念打卡那张设置页，'
                  '当场自选学科、知识点、题量和难度，不改长期配置。'
                  '十科都能出题，题型只有选择题和判断题。',
            ),
            _Bullet(
              label: '④ 看结果',
              text: '出完直接进打卡记录，能看到刚出的题和答案；孩子做完后这边也能看到'
                  '分数。做错的自动进错题本。',
            ),
            _Paragraph(
              '还没配范围也能点色块：服务端会按这一科错题本里错得最多的知识点自动出。'
                  '配置页写得越准，出的题越贴合孩子现在学到哪。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '看懂错题本：孩子的复习闭环',
          children: [
            _Paragraph(
              '孩子的错题在四个状态里流转。看懂这个，你就知道「他复习到哪一步了」。',
            ),
            _StateFlow(),
            _Bullet(
              label: '待复习',
              text: '错题在池子里，还没进卷。这是「还没开始复习」的信号。',
            ),
            _Bullet(
              label: '复习中',
              text: '已组卷并导出，孩子正在（或该去做）这份重做卷。题从待复习里'
                  '消失是正常的。',
            ),
            _Bullet(
              label: '待批改',
              text: '卷子回传了，正在判定。',
            ),
            _Bullet(
              label: '已掌握',
              text: '连续两轮做对，毕业了。',
            ),
            _Paragraph(
              '注意：AI 批改可能误判。孩子（或你）在错题详情里能改错因，以改的为准。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '常见疑问',
          children: [
            _Faq(
              q: '孩子导出卷子后，「待复习」里的题怎么不见了？',
              a: '它们进了「复习中」。卷子导出后错题就从待复习池移出，避免被重复组卷。'
                  '孩子做完卷子回传，它们会继续往前走。',
            ),
            _Faq(
              q: '手工录入的错题为什么没有「批改」？',
              a: '批改只发生在作业那条链路（拍照交作业后 AI 批改）。手工录入的错题'
                  '没有「当时的批改」，只有复习结果——做完重做卷回传后就能看到判定。',
            ),
            _Faq(
              q: '同一道题能录两次吗？',
              a: '不能。同样的题干 5 分钟内再次保存会提示「刚加过」，不会插入重复。'
                  '隔了很久再录是允许的——那说明真的又错了一次。',
            ),
          ],
        ),
        SizedBox(height: 24),
      ];

  // ===== 老师视角 =====

  List<Widget> _teacherSections() => const [
        _Section(
          title: '这份手册给谁 · 什么场景下用',
          children: [
            _Paragraph(
              '这本手册给老师看。老师端是一个独立首页，底部五个菜单：'
                  '班级 / 作业检查 / 公告 / 花名册 / 我的 —— 只做班级管理这一件事，'
                  '不做家长端的出题、积分、心愿。'
                  '「我的」里放个人信息与使用帮助入口，其余四页是干活的地方。',
            ),
            _Bullet(
              label: '班主任',
              text: '建班、审批进班申请、发布公告、维护班级内学号、看全班所有科目的'
                  '作业完成情况，还能把班主任转给本班已通过的任课老师。',
            ),
            _Bullet(
              label: '任课老师',
              text: '凭班级号申请加入别人的班，通过后只看自己负责那一科的作业。'
                  '客户端怎么勾科目都不影响这个范围 —— 服务端按账号科目剪裁。',
            ),
            _Bullet(
              label: '一个重要边界',
              text: '老师看不到班里孩子的分数、错题、照片或手机号。'
                  '这不是没做出来，是刻意留的权限边界。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '① 建班与进班',
          children: [
            _Paragraph(
              '班级号固定 8 位：2 位学校简称 + 6 位班号，比如 CS240601。'
                  '建班时分别填这两段，服务端拼装、大写归一、自动查重 —— '
                  '自己输入的班级号客户端不当数。',
            ),
            _Bullet(
              label: '班主任建班',
              text: '在「班级」页点右下角「+」，填学校简称和班号。'
                  '建班的那个人自动就是班主任。',
            ),
            _Bullet(
              label: '学生怎么进',
              text: '学生到「伴学结伴 → 按班级号加入班级」输 8 位号。'
                  '默认申请即加入；你在班级详情里打开「加入班级需要认证」后，'
                  '申请会排队到「待确认的学生申请」，由你通过或拒绝。'
                  '关掉开关时，排队的学生会一次性自动转为正式成员。',
            ),
            _Bullet(
              label: '任课老师怎么进',
              text: '入口在「个人信息设置 → 加入其他班级」（不在班级主页，'
                  '这是低频动作）。你在「待确认老师」里通过后，'
                  '他才能看本班作业；拒绝后可以重新申请。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '② 每天看作业完成情况',
          children: [
            _Paragraph(
              '进「作业检查」页，先选班级，再用顶部周历或右边的日历图标选日期。'
                  '日期按 YYYY-MM-DD 筛的是「截止日」，不是当天随手交的时间。',
            ),
            _Bullet(
              label: '科目怎么选',
              text: '班主任能看所有科目：科目按主科/理科/文科/其他分组，'
                  '可多选；一个都不勾等于全部科目。'
                  '任课老师这里没有科目选择框 —— 默认就只显示自己负责那一科。',
            ),
            _Bullet(
              label: '状态怎么读',
              text: '完成状态可切「全部 / 全部完成 / 有未完成」。'
                  '多科里只要一科没完成，该学生勾选科目的作业都会列出来，'
                  '并按学生分组显示「已完成数/总数」，一眼看出哪科欠着。',
            ),
            _Bullet(
              label: '「完成待修改」算完成',
              text: '孩子已经交了、AI 也批了，只是还在等你或孩子更正的，'
                  '状态标「完成待修改」，不写进「未完成」那一栏。'
                  '真没交的才是红牌。点某个学生看逐题详情。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '③ 发公告（只有班主任能发）',
          children: [
            _Paragraph(
              '到「公告」页选班后发布，正文 1～500 字。发布时**必须选有效期**：'
                  '1 / 3 / 7 / 30 天，默认 7 天。',
            ),
            _Bullet(
              label: '到期会怎样',
              text: '到期后公告自动从学生的班级公共区消失，但不会被删。'
                  '老师页的「历史公告」里还看得到（标「已过期」，仍可撤回）；'
                  '孩子在公告详情里切「历史」也能翻到。',
            ),
            _Bullet(
              label: '老公告',
              text: '这次加有效期之前发的公告没有期限，按「长期有效」处理，'
                  '不会因为升级集体消失。',
            ),
            _Bullet(
              label: '期限按服务器时间算',
              text: '手机时间不准也不会提前或延后下架。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '④ 花名册：名单、学号、性别底色',
          children: [
            _Paragraph(
              '「花名册」页是本班同学名单，紧凑表格：一行 2～3 人，'
                  '按学号竖排（数字学号按数值比，没填的排最后）。'
                  '每格写「学号 姓名」，男生浅蓝底、女生浅红底，性别来自学生档案。',
            ),
            _Bullet(
              label: '只有班主任能改学号',
              text: '点格子就能改班级内学号；任课老师的表格是只读的，点不动。'
                  '这个学号只在班级内用，不写进学生档案。',
            ),
            _Bullet(
              label: '看不到什么',
              text: '名单只显示姓名、学号和性别底色 —— 不显示内部 id，'
                  '更没有手机号。',
            ),
          ],
        ),
        SizedBox(height: 14),
        _Section(
          title: '常见疑问',
          children: [
            _Faq(
              q: '为什么我勾了别的科，作业检查里还是没有？',
              a: '任课老师只能看账号绑定的那一科，服务端会剪掉其他科，'
                  '客户端勾选不参与过滤。要看全部科目请用班主任账号。',
            ),
            _Faq(
              q: '学生申请进班后，花名册里怎么没有他？',
              a: '开了「加入需要认证」时，申请先排队，要通过才成为正式成员。'
                  '通过前他不会进花名册，也看不到班级作业。',
            ),
            _Faq(
              q: '公告过期了是不是就没了？',
              a: '没有。它只是不在学生的班级公共区显示，老师页「历史公告」里'
                  '还看得到，仍可撤回；学生在公告详情切「历史」也能翻到。',
            ),
          ],
        ),
        SizedBox(height: 24),
      ];
}

class _RoleTab extends StatelessWidget {
  const _RoleTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: GestureDetector(
        onTap: onTap,
        child: Container(
          height: 36,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected
                ? AppColors.primary.withValues(alpha: 0.1)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(AppRadius.md),
            border: Border.all(
              color: selected ? AppColors.primary : AppColors.border,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: AppType.bodySize,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
              color: selected ? AppColors.primary : AppColors.textMuted,
            ),
          ),
        ),
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section({required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    // 用 `Material` 而不是 `Container + BoxDecoration`：卡里的 FAQ 是
    // `ExpansionTile`（内部 `ListTile`），它要把背景和墨水涟漪画到
    // 最近的 Material 上 —— Container 的 DecoratedBox 会把这一切盖住，
    // 测试框架直接抛断言（ListTile background may be invisible）。
    return Material(
      color: AppColors.card,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppRadius.lg),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(fontSize: AppType.bodySize, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            ...children,
          ],
        ),
      ),
    );
  }
}

class _Paragraph extends StatelessWidget {
  const _Paragraph(this.text);

  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Text(
        text,
        style: const TextStyle(fontSize: AppType.bodySize, height: 1.7),
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet({required this.label, required this.text});

  final String label;
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            margin: const EdgeInsets.only(top: 3),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(AppRadius.sm),
            ),
            child: Text(
              label,
              style: const TextStyle(
                fontSize: AppType.captionSize,
                fontWeight: FontWeight.w600,
                color: AppColors.primaryText,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              text,
              style: const TextStyle(fontSize: AppType.bodySize, height: 1.7),
            ),
          ),
        ],
      ),
    );
  }
}

class _Faq extends StatelessWidget {
  const _Faq({required this.q, required this.a});

  final String q;
  final String a;

  @override
  Widget build(BuildContext context) {
    return Theme(
      data: Theme.of(context).copyWith(dividerColor: AppColors.border),
      child: ExpansionTile(
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(bottom: 8),
        title: Text(
          q,
          style: const TextStyle(fontSize: AppType.bodySize, fontWeight: FontWeight.w600),
        ),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Text(
              a,
              style: const TextStyle(
                fontSize: AppType.bodySize,
                height: 1.7,
                color: AppColors.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 状态流转图：四个状态块 + 箭头，纯 widget 画，不引外部资源。
class _StateFlow extends StatelessWidget {
  const _StateFlow();

  @override
  Widget build(BuildContext context) {
    const states = [
      ('待复习', '在池里，可组卷', AppColors.primary),
      ('复习中', '已进卷，等做完', AppColors.warning),
      ('待批改', '已回传，等判定', AppColors.primary),
      ('已掌握', '毕业，只留档', AppColors.success),
    ];

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 10),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      child: Column(
        children: [
          Row(
            children: [
              for (var i = 0; i < states.length; i++) ...[
                if (i > 0)
                  const Icon(
                    Icons.arrow_forward_ios,
                    size: 12,
                    color: AppColors.textMuted,
                  ),
                Expanded(
                  child: Column(
                    children: [
                      Text(
                        states[i].$1,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: AppType.labelSize,
                          fontWeight: FontWeight.w700,
                          color: states[i].$3,
                        ),
                      ),
                      const SizedBox(height: 3),
                      Text(
                        states[i].$2,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: AppType.captionSize,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          const Text(
            '做对但没到两轮 → 回到「待复习」，下一轮再考',
            style: TextStyle(fontSize: AppType.captionSize, color: AppColors.textMuted),
          ),
        ],
      ),
    );
  }
}
