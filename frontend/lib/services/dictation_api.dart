import '../models/dictation_model.dart';
import 'data_api_client.dart';

/// 听写取词的云端契约。
///
/// 只有读：词库在服务端（语文公共表 / 英语公共词表），播报与清单全在客户端，
/// **没有提交分数的接口** —— 判分拍板是「学生自己对答案」，App 不记对错。
abstract class DictationRepository {
  Future<List<DictationLesson>> listChineseLessons(String bookKey);

  Future<DictationWordSet> listChineseWords({
    required String bookKey,
    required int unitNo,
  });

  /// [unitOrder] 为空 = 词表第一个单元；[from] / [to] 为空 = 整单元。
  /// 词表本身就是整单元全量，前端据此填两个下拉，再本地切片。
  Future<DictationWordSet> listEnglishWords({
    required String studentId,
    required String mediaId,
    int? unitOrder,
    int? from,
    int? to,
  });
}

/// 没连云端时的空仓储：**不抛错**，页面按「无可听写内容」渲染。
/// 可选能力规矩：功能可以缺，不能弹红条、不能拖垮计划页。
class UnavailableDictationRepository implements DictationRepository {
  const UnavailableDictationRepository();

  @override
  Future<List<DictationLesson>> listChineseLessons(String bookKey) async =>
      const <DictationLesson>[];

  @override
  Future<DictationWordSet> listChineseWords({
    required String bookKey,
    required int unitNo,
  }) async =>
      const DictationWordSet(subject: 'chinese', title: '', words: [], available: false);

  @override
  Future<DictationWordSet> listEnglishWords({
    required String studentId,
    required String mediaId,
    int? unitOrder,
    int? from,
    int? to,
  }) async =>
      const DictationWordSet(subject: 'english', title: '', words: [], available: false);
}

class HttpDictationRepository implements DictationRepository {
  const HttpDictationRepository(this._api);

  final DataApiClient _api;

  @override
  Future<List<DictationLesson>> listChineseLessons(String bookKey) async {
    final data = await _api.getJson(
      '/data/dictation/chinese-lessons',
      query: <String, Object?>{'bookKey': bookKey},
    );
    return (data['lessons'] as List? ?? const [])
        .whereType<Map>()
        .map((m) => DictationLesson.fromJson(Map<String, dynamic>.from(m)))
        .toList();
  }

  @override
  Future<DictationWordSet> listChineseWords({
    required String bookKey,
    required int unitNo,
  }) async {
    final data = await _api.getJson(
      '/data/dictation/chinese-words',
      query: <String, Object?>{'bookKey': bookKey, 'unitNo': unitNo},
    );
    return DictationWordSet.fromChineseJson(data);
  }

  @override
  Future<DictationWordSet> listEnglishWords({
    required String studentId,
    required String mediaId,
    int? unitOrder,
    int? from,
    int? to,
  }) async {
    final data = await _api.getJson(
      '/data/dictation/english-words',
      query: <String, Object?>{
        'studentId': studentId,
        'mediaId': mediaId,
        // 空值不发：服务端把「没传」解释成整单元 / 第一个单元。
        'unitOrder': ?unitOrder,
        'from': ?from,
        'to': ?to,
      },
    );
    return DictationWordSet.fromEnglishJson(data);
  }
}
