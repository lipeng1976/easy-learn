import 'dart:developer' as developer;

import 'package:get/get.dart';

import 'events.dart';

/// §9.1 / §9.6 单向只读事件总线。
///
/// 业务模块只 [publish]，不 import 任何 PetController；宠物模块单向 [subscribe]。
/// 每个订阅者独立 try/catch，宠物模块异常绝不冒泡回业务结算路径（反向隔离）。
class PetEventBus extends GetxService {
  final List<void Function(PetReadOnlyEvent)> _listeners = [];

  void subscribe(void Function(PetReadOnlyEvent) listener) {
    if (!_listeners.contains(listener)) _listeners.add(listener);
  }

  void unsubscribe(void Function(PetReadOnlyEvent) listener) {
    _listeners.remove(listener);
  }

  int get listenerCount => _listeners.length;

  void publish(PetReadOnlyEvent event) {
    for (final listener in List<void Function(PetReadOnlyEvent)>.of(_listeners)) {
      try {
        listener(event);
      } catch (e, st) {
        // 反向隔离：宠物侧崩溃不影响业务侧积分/错题结算
        developer.log('PetReadOnlyEvent listener failed: $e', error: e, stackTrace: st);
      }
    }
  }
}