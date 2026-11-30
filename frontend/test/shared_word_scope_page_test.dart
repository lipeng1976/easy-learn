import 'package:easy_learn_app/models/user_profile_model.dart';
import 'package:easy_learn_app/models/word_checkin.dart';
import 'package:easy_learn_app/pages/parent/word_scope_page.dart';
import 'package:easy_learn_app/repositories/user_repository.dart';
import 'package:easy_learn_app/services/word_api.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

/// 家长端「配置词表」里的**公共词表库**入口。
///
/// 压的是分家的目的：没有私有 ima 的学生，也应该能从这里拿到词表。
/// 旧写法把导入区整块挂在 `_books.connected` 上，没连 ima 就什么都不显示 ——
/// 公共库配好了也看不见。
///
/// ⚠️ 不开真实数据库：这一页只在导入弹窗里用孩子年级预填，
/// 注入一个恒 null 的档案仓库就够了。走 `setUpTestDatabase` 反而会拖住用例。
void main() {
  Future<void> pumpPage(WidgetTester tester, Widget page) async {
    tester.view.physicalSize = const Size(1080, 2800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(GetMaterialApp(home: page));
    // 加载态是 CircularProgressIndicator（不确定动画）：`pumpAndSettle`
    // 会一直等它停，直到用例超时。手动推几帧。
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('没有私有 ima、但有公共词表：入口仍然出现', (tester) async {
    final repo = _FakeWordRepo(
      shared: const SharedWordLibrary(
        configured: true,
        grade: '初一',
        term: '上',
        rootPath: '公共词表',
        books: <WordAvailableBook>[
          WordAvailableBook(
            mediaId: 'w1',
            fileName: '人教版七上词表.md',
            title: '人教版七上词表',
            grade: '初一',
            term: '上',
          ),
        ],
      ),
    );

    await pumpPage(
      tester,
      WordScopePage(
        repository: repo,
        studentId: 's1',
        userRepository: const _NullUserRepo(),
      ),
    );

    expect(find.textContaining('公共词表库'), findsOneWidget);
    expect(find.text('人教版七上词表'), findsOneWidget);
    expect(find.textContaining('初一上学期'), findsOneWidget);
    // 私有区不可用（connected:false），它的标题不该出现。
    expect(find.text('从 ima 导入新词表'), findsNothing);
  });

  testWidgets('档案没填学期：上下册分组标注，不是混成一列', (tester) async {
    // 服务端对「档案没填学期」不做过滤（硬过滤会让词表库空掉），于是上下册一起回。
    // 界面必须分组 + 说明，否则看起来就是「上册里混着下册」。
    final repo = _FakeWordRepo(
      shared: const SharedWordLibrary(
        configured: true,
        grade: '初一',
        term: '',
        termFiltered: false,
        rootPath: '公共词表',
        books: <WordAvailableBook>[
          WordAvailableBook(
            mediaId: 'w1',
            fileName: '人教版七上词表.md',
            title: '人教版七上词表',
            grade: '初一',
            term: '上',
          ),
          WordAvailableBook(
            mediaId: 'w2',
            fileName: '人教版七下词表.md',
            title: '人教版七下词表',
            grade: '初一',
            term: '下',
          ),
        ],
      ),
    );

    await pumpPage(
      tester,
      WordScopePage(
        repository: repo,
        studentId: 's1',
        userRepository: const _NullUserRepo(),
      ),
    );

    // 分组头与行内副标题是同一个字符串，只能靠位置区分：
    // 分组头在书名之上，副标题在书名之下（不分组时同样各出现一次）。
    final headerY = tester.getTopLeft(find.text('初一上学期')).dy;
    final firstBookY = tester.getTopLeft(find.text('人教版七上词表')).dy;
    expect(headerY, lessThan(firstBookY), reason: '学期要作为分组头出现在词表之前');

    expect(find.text('初一下学期'), findsOneWidget);
    expect(
      tester.getTopLeft(find.text('初一下学期')).dy,
      lessThan(tester.getTopLeft(find.text('人教版七下词表')).dy),
    );
    expect(find.textContaining('没填学期'), findsOneWidget);
    expect(find.text('人教版七下词表'), findsOneWidget);
  });

  testWidgets('点导入 → 按公共来源导入（否则会去翻家长自己的 ima）', (tester) async {
    final repo = _FakeWordRepo(
      shared: const SharedWordLibrary(
        configured: true,
        grade: '初一',
        rootPath: '公共词表',
        books: <WordAvailableBook>[
          WordAvailableBook(
            mediaId: 'w1',
            fileName: '人教版七上词表.md',
            title: '人教版七上词表',
            grade: '初一',
            term: '上',
          ),
        ],
      ),
    );

    await pumpPage(
      tester,
      WordScopePage(
        repository: repo,
        studentId: 's1',
        userRepository: const _NullUserRepo(),
      ),
    );

    await tester.tap(find.widgetWithText(TextButton, '导入'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(repo.lastImportShared, isTrue);
  });
}

class _NullUserRepo implements UserRepository {
  const _NullUserRepo();

  @override
  Future<UserProfileModel?> queryUserProfile(String userId) async => null;

  @override
  Future<void> updateUserProfile(UserProfileModel profile) async {}

  @override
  Future<List<Map<String, dynamic>>> queryUsersByIds(List<String> ids) async =>
      const <Map<String, dynamic>>[];
}

class _FakeWordRepo implements WordRepository {
  _FakeWordRepo({this.shared = SharedWordLibrary.empty});

  final SharedWordLibrary shared;
  bool? lastImportShared;

  @override
  Future<WordBookList> listBooks(String studentId) async =>
      const WordBookList(connected: false, reason: 'ima_unavailable');

  @override
  Future<SharedWordLibrary> listSharedBooks(String studentId) async => shared;

  @override
  Future<Map<String, dynamic>> importBook({
    required String studentId,
    required String mediaId,
    String? fileName,
    String? title,
    String grade = '',
    String term = '',
    bool shared = false,
  }) async {
    lastImportShared = shared;
    return <String, dynamic>{'imported': true, 'wordCount': 2};
  }

  @override
  Future<List<WordEntry>> listEntries({
    required String studentId,
    required String bookId,
  }) async =>
      const <WordEntry>[];

  @override
  Future<WordScope> getScope(String studentId) async =>
      WordScope(studentId: studentId);

  @override
  Future<WordScope> putScope(WordScope scope) async => scope;

  @override
  Future<void> postDaily({
    required String studentId,
    required String day,
    required int total,
    required int correct,
    required int streak,
    required List<Map<String, dynamic>> wrongWords,
  }) async {}

  @override
  Future<List<WordDailyResult>> listDaily({
    required String studentId,
    String? from,
    String? to,
    int limit = 30,
    int offset = 0,
  }) async =>
      const <WordDailyResult>[];
}
