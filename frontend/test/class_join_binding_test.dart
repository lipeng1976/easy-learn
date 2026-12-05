import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'package:easy_learn_app/controllers/auth_controller.dart';
import 'package:easy_learn_app/controllers/classroom_controller.dart';
import 'package:easy_learn_app/controllers/profile_controller.dart';
import 'package:easy_learn_app/models/chat_message_model.dart';
import 'package:easy_learn_app/models/relationship_model.dart';
import 'package:easy_learn_app/models/user_model.dart';
import 'package:easy_learn_app/models/user_profile_model.dart';
import 'package:easy_learn_app/pages/shared/binding_page.dart';
import 'package:easy_learn_app/repositories/relationship_repository.dart';
import 'package:easy_learn_app/repositories/user_repository.dart';
import 'package:easy_learn_app/services/data_api_client.dart';
import 'package:easy_learn_app/services/data_config.dart';
import 'package:easy_learn_app/services/http_classroom_repository.dart';

/// 「学生在哪入班」的判据（2026-12-03）。
///
/// 这类问题不会报错，只会表现为「找不到入口」：
///  ① 入口搬去伴学结伴后，个人信息页还留着 → 同一件事两个地方，
///     两边文案各自演化，最后一边是旧说法；
///  ② 入口搬过去了但只对老师渲染 → 学生进去看不到，还是「没地方加入」；
///  ③ 卡片在了，但提交时班级号没归一（大小写）→ 服务端查不到班，报「班级不存在」。
class _FakeRelationships implements RelationshipRepository {
  _FakeRelationships({this.items = const []});

  final List<RelationshipModel> items;

  @override
  Future<List<RelationshipModel>> queryRelationships(String userId) async =>
      items;

  @override
  Future<RelationshipModel> createRelationshipInvitation({
    required String senderId,
    required String targetPhone,
  }) async => throw UnimplementedError();

  @override
  Future<void> updateRelationshipStatus({
    required String id,
    required RelationshipStatus status,
  }) async {}

  @override
  Future<void> revokeRelationship({required String id}) async {}

  @override
  Future<List<ChatMessageModel>> queryChatMessages({
    required String relationshipId,
    required String requesterId,
  }) async => const [];

  @override
  Future<ChatMessageModel> sendChatMessage({
    required String relationshipId,
    required String senderId,
    required String content,
  }) async => throw UnimplementedError();
}

class _FakeUsers implements UserRepository {
  @override
  Future<UserProfileModel?> queryUserProfile(String userId) async => null;

  @override
  Future<void> updateUserProfile(UserProfileModel profile) async {}

  @override
  Future<List<Map<String, dynamic>>> queryUsersByIds(List<String> ids) async =>
      const [];
}

class _FakeApi extends DataApiClient {
  _FakeApi() : super(config: const DataConfig(baseUrl: 'http://127.0.0.1:1'));

  final appliedCodes = <String>[];

  @override
  Future<Map<String, dynamic>> getJson(
    String path, {
    Map<String, Object?>? query,
  }) async => {'items': <dynamic>[]};

  @override
  Future<Map<String, dynamic>> postJson(
    String path, {
    Object? body,
    String? authToken,
    Duration? timeout,
  }) async {
    if (path == '/data/classroom/apply') {
      final map = Map<String, dynamic>.from(body as Map);
      appliedCodes.add(map['code'] as String);
      return {
        'joined': true,
        'inClass': true,
        'pending': false,
        'status': 'active',
      };
    }
    return {};
  }
}

ProfileController _profile({List<RelationshipModel> relationships = const []}) =>
    ProfileController(
      relationships: _FakeRelationships(items: relationships),
      users: _FakeUsers(),
    );

void _login(String role) {
  Get.put(AuthController()).currentUser.value = UserModel(
    id: 'u1',
    name: '小明',
    phone: '13800000000',
    role: role,
    avatar: '👦',
  );
}

void main() {
  late _FakeApi api;
  late ClassroomController classroom;

  setUp(() {
    Get.testMode = true;
    api = _FakeApi();
    classroom = Get.put(
      ClassroomController(repository: HttpClassroomRepository(api)),
    );
  });

  tearDown(Get.reset);

  testWidgets('学生进「伴学结伴」能看到入班卡片，提交的班级号已归一', (tester) async {
    _login('student');
    await tester.pumpWidget(
      GetMaterialApp(home: BindingPage(controller: _profile())),
    );
    await tester.pumpAndSettle();

    expect(find.text('伴学结伴'), findsOneWidget);
    expect(find.text('按班级号加入班级'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'cs240601');
    await tester.tap(find.text('申请'));
    await tester.pumpAndSettle();

    expect(api.appliedCodes, ['CS240601'], reason: '班级号必须大写后再提交');
    expect(classroom.message.value, '已加入班级');

    // 提示条自带 3s 自动关闭定时器；不走完，测试结束时会报「仍有 Timer」。
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
  });

  testWidgets('家长进「伴学结伴」看不到入班卡片', (tester) async {
    _login('parent');
    await tester.pumpWidget(
      GetMaterialApp(home: BindingPage(controller: _profile())),
    );
    await tester.pumpAndSettle();

    expect(find.text('按班级号加入班级'), findsNothing, reason: '家长没有班级');
    expect(find.text('按手机号邀请学生'), findsOneWidget);
  });

  testWidgets('已结伴卡片带账号：同名孩子靠打码手机号分得清', (tester) async {
    // 真机反馈：家长端「已结伴」里两条「李雨霏」，没有账号信息，
    // 看不出哪条不对。服务端现在只在 active 时下发手机号，界面把它打码显示。
    _login('parent');
    await tester.pumpWidget(
      GetMaterialApp(
        home: BindingPage(
          controller: _profile(
            relationships: [
              RelationshipModel(
                id: 'r_1',
                studentId: 's_1',
                parentId: 'u1',
                senderId: 'u1',
                studentName: '李雨霏',
                parentName: '李鹏',
                studentPhone: '18570346120',
                status: RelationshipStatus.active,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('学生账号 185****6120'),
      findsOneWidget,
      reason: '同名时唯一能分辨的就是账号；不打码会把完整号码晾在屏幕上',
    );
  });

  testWidgets('没有账号信息时退回原来的说明，不显示半截「学生账号」', (tester) async {
    // `pending` / 旧数据没有手机号（服务端只为 active 下发）。
    // 这里要的是「降级成一句正常的说明」，而不是「学生账号 」后面空着。
    _login('parent');
    await tester.pumpWidget(
      GetMaterialApp(
        home: BindingPage(
          controller: _profile(
            relationships: [
              RelationshipModel(
                id: 'r_2',
                studentId: 's_2',
                parentId: 'u1',
                senderId: 'u1',
                studentName: '憨憨',
                parentName: '李鹏',
                status: RelationshipStatus.active,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('学生：憨憨'), findsOneWidget);
    expect(find.textContaining('学生账号'), findsNothing);
  });

  /// 两个 active 孩子（都是我这一侧），用于默认孩子星标判据。
  List<RelationshipModel> twoActive() => [
    RelationshipModel(
      id: 'r_1',
      studentId: 's_1',
      parentId: 'u1',
      senderId: 'u1',
      studentName: '老大',
      parentName: '李鹏',
      studentPhone: '18570346120',
      status: RelationshipStatus.active,
    ),
    RelationshipModel(
      id: 'r_2',
      studentId: 's_2',
      parentId: 'u1',
      senderId: 's_2',
      studentName: '老二',
      parentName: '李鹏',
      status: RelationshipStatus.active,
    ),
  ];

  Widget bindingWithDefault({
    required List<RelationshipModel> relationships,
    required String initialDefault,
    required List<String> writes,
  }) {
    var stored = initialDefault;
    return GetMaterialApp(
      home: BindingPage(
        controller: _profile(relationships: relationships),
        readDefaultChild: (_) async => stored,
        writeDefaultChild: (_, childId) async {
          writes.add(childId);
          stored = childId;
        },
      ),
    );
  }

  testWidgets('多孩家长在已结伴列表点星标设默认：写对了孩子，星标跟着挪',
      (tester) async {
    _login('parent');
    final writes = <String>[];
    // 设了老二为默认，但老二排在第二个 —— 星标必须认偏好，不认「第一个」。
    await tester.pumpWidget(bindingWithDefault(
      relationships: twoActive(),
      initialDefault: 's_2',
      writes: writes,
    ));
    await tester.pumpAndSettle();

    expect(find.text('点孩子右侧的星标，指定打开 App 默认先看谁'), findsOneWidget);
    // 实星星标恰好一个，且落在老二那张卡上。
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    final starRow = find.ancestor(
      of: find.byIcon(Icons.star_rounded).first,
      matching: find.byType(Row),
    ).first;
    expect(
      find.descendant(of: starRow, matching: find.text('老二')).evaluate().isNotEmpty,
      isTrue,
      reason: '默认偏好是老二，星标就不能亮在老大身上',
    );

    await tester.tap(find.byTooltip('设为默认孩子'));
    await tester.pumpAndSettle();

    expect(writes, ['s_1'], reason: '点的老大，就该写老大的 studentId');
    expect(find.byIcon(Icons.star_rounded), findsOneWidget);
    final movedRow = find.ancestor(
      of: find.byIcon(Icons.star_rounded).first,
      matching: find.byType(Row),
    ).first;
    expect(
      find.descendant(of: movedRow, matching: find.text('老大')).evaluate().isNotEmpty,
      isTrue,
    );
  });

  testWidgets('当前默认的星标不可再点，不会给出「点了没反应」的按钮', (tester) async {
    _login('parent');
    final writes = <String>[];
    await tester.pumpWidget(bindingWithDefault(
      relationships: twoActive(),
      initialDefault: 's_2',
      writes: writes,
    ));
    await tester.pumpAndSettle();

    final current = tester.widgetList<IconButton>(find.byType(IconButton))
        .where((b) => b.tooltip == '当前默认孩子')
        .toList();
    expect(current.length, 1);
    expect(current.first.onPressed, isNull, reason: '点自己不会有任何变化，别给能点的按钮');
  });

  testWidgets('单孩家长不显示星标：只有一个孩子时设默认没有意义', (tester) async {
    _login('parent');
    final writes = <String>[];
    await tester.pumpWidget(bindingWithDefault(
      relationships: twoActive().sublist(0, 1),
      initialDefault: 's_1',
      writes: writes,
    ));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.star_border_rounded), findsNothing);
    expect(find.byIcon(Icons.star_rounded), findsNothing);
  });

  testWidgets('学生端结伴列表没有设默认的星标', (tester) async {
    _login('student');
    final writes = <String>[];
    await tester.pumpWidget(bindingWithDefault(
      relationships: [
        RelationshipModel(
          id: 'r_1',
          studentId: 'u1',
          parentId: 'p_1',
          senderId: 'p_1',
          studentName: '小明',
          parentName: '李鹏',
          status: RelationshipStatus.active,
        ),
        RelationshipModel(
          id: 'r_2',
          studentId: 'u1',
          parentId: 'p_2',
          senderId: 'p_2',
          studentName: '李鹏',
          parentName: '李鹏',
          status: RelationshipStatus.active,
        ),
      ],
      initialDefault: '',
      writes: writes,
    ));
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.star_border_rounded), findsNothing);
    expect(find.byIcon(Icons.star_rounded), findsNothing);
  });

  testWidgets('别人的关系行不渲染（旧服务端返回也会被挡掉）', (tester) async {
    // 真机形状：家长的列表里混进了「孩子 ↔ 另一位家长」那一行，
    // 于是「已结伴」出现两个同名孩子，其中一张卡片没账号、点解除必然失败。
    // 服务端已修；客户端再挡一道，避免「服务先上、客户端后上」的空窗期里
    // 用户看到那张假卡片。
    _login('parent'); // id = u1
    await tester.pumpWidget(
      GetMaterialApp(
        home: BindingPage(
          controller: _profile(
            relationships: [
              RelationshipModel(
                id: 'r_mine_1',
                studentId: 's_1',
                parentId: 'u1',
                senderId: 'u1',
                studentName: '李雨霏',
                parentName: '李鹏',
                studentPhone: '18570346120',
                status: RelationshipStatus.active,
              ),
              RelationshipModel(
                id: 'r_mine_2',
                studentId: 's_2',
                parentId: 'u1',
                senderId: 's_2',
                studentName: '憨憨',
                parentName: '李鹏',
                status: RelationshipStatus.active,
              ),
              // 另一位家长与同一个孩子的关系：parentId 不是我。
              RelationshipModel(
                id: 'r_other',
                studentId: 's_1',
                parentId: 'p_other',
                senderId: 'p_other',
                studentName: '李雨霏',
                parentName: '',
                status: RelationshipStatus.active,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('李雨霏'), findsOneWidget, reason: '同一张假卡片不该出现第二次');
    expect(find.text('憨憨'), findsOneWidget);
    // 反向：我自己那两条都在（别把过滤写成「全不显示」）。
    expect(find.text('学生账号 185****6120'), findsOneWidget);
  });
}
