enum RelationshipStatus { pending, active, rejected, removed }

class RelationshipModel {
  final String id;
  final String studentId;
  final String parentId;
  final String senderId;
  final String studentName;
  final String parentName;

  /// 双方账号（手机号），只在**已结伴**时由服务端给出，其它状态是空串。
  ///
  /// 它存在的理由是**同名**：家长端「已结伴」里出现两个「李雨霏」时，
  /// 光看名字无法判断哪一条是自己孩子、哪一条是别人家的同名孩子。
  /// 服务端只给 `active` 的关系带手机号 —— 与「同意前不暴露对方是谁」
  /// 同一条口径（见 `008_relationship_peer_name.sql`）。
  final String studentPhone;
  final String parentPhone;
  final RelationshipStatus status;

  RelationshipModel({
    required this.id,
    required this.studentId,
    required this.parentId,
    required this.senderId,
    required this.studentName,
    required this.parentName,
    this.studentPhone = '',
    this.parentPhone = '',
    required this.status,
  });

  bool get isActive => status == RelationshipStatus.active;

  bool isSentBy(String userId) => senderId == userId;
}
