/// 萌宠图片与目录的服务端加载（048）。
///
/// 2026-12-27 定案：APK 不再内嵌任何萌宠立绘/拆件（38 张、27MB），改由服务端
/// `pet_asset` / `pet_catalog` 下发，客户端按资源键惰性下载并缓存在应用支持目录。
///
/// 统一入口是 [PetAssetImage]（[ImageProvider]）：旧代码里的
/// `Image.asset('assets/images/猫玲薇/猫玲薇.png', ...)` 只需换成
/// `Image(image: PetAssetImage('assets/images/猫玲薇/猫玲薇.png'), ...)`，
/// 其余参数原样保留；[normalizeAssetKey] 负责把旧资产路径剥成资源键。
///
/// 「没有功能不可错」：未登录、纯本地、离线、目录/图片尚未上传时返回一张
/// 1×1 透明占位图，不抛异常、不弹红条、不拖垮主流程。
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';

import '../../services/database_service.dart';
import '../domain/pet_controller.dart';

/// 1×1 透明 PNG：图片不可用时静默占位（不发网络请求、不抛异常）。
const List<int> kPetAssetTransparentPixel = <int>[
  137, 80, 78, 71, 13, 10, 26, 10, 0, 0, 0, 13, 73, 72, 68, 82,
  0, 0, 0, 1, 0, 0, 0, 1, 8, 6, 0, 0, 0, 31, 21, 196, 137,
  0, 0, 0, 11, 73, 68, 65, 84, 120, 156, 99, 248, 207, 192, 240, 31,
  0, 5, 0, 1, 255, 167, 142, 226, 57, 0, 0, 0, 0, 73, 69, 78, 68,
  174, 66, 96, 130,
];

/// 旧资产路径 / 新资源键 → 服务端资源键。
///
/// `'assets/images/猫玲薇/猫玲薇.png'` → `'猫玲薇/猫玲薇.png'`；
/// `'猫玲薇/猫玲薇.png'` 原样返回。
String normalizeAssetKey(String asset) {
  const prefix = 'assets/images/';
  return asset.startsWith(prefix) ? asset.substring(prefix.length) : asset;
}

/// 资源键 → 稳定 ASCII 文件名（避免中文/斜杠在文件系统上出岔子）。
String petAssetFileName(String key) =>
    '${sha256.convert(utf8.encode(key)).toString()}.png';

/// 萌宠图片的长期本机副本（与 `PetSkillVideoCache` 同一套「.part → 改名 + LRU」）。
class PetAssetCache {
  PetAssetCache({this.rootDir, this.limitBytes = defaultMaxBytes, this.keepBytes = defaultKeepBytes});

  final Future<Directory> Function()? rootDir;
  static const int defaultMaxBytes = 48 * 1024 * 1024;
  static const int defaultKeepBytes = 32 * 1024 * 1024;
  final int limitBytes;
  final int keepBytes;

  Future<Directory> _root() async {
    final make = rootDir;
    if (make != null) return make();
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/pet_images');
  }

  Future<File> _file(String key) async =>
      File('${(await _root()).path}/${petAssetFileName(key)}');

  Future<File?> find(String key) async {
    try {
      final file = await _file(key);
      if (!await file.exists()) return null;
      if (await file.length() < 32) {
        await file.delete();
        return null;
      }
      return file;
    } catch (_) {
      return null;
    }
  }

  Future<File?> save(String key, List<int> bytes) async {
    if (bytes.length < 32) return null;
    try {
      final file = await _file(key);
      final dir = file.parent;
      if (!await dir.exists()) await dir.create(recursive: true);
      final part = File('${file.path}.part');
      await part.writeAsBytes(bytes, flush: true);
      await part.rename(file.path);
      unawaited(trim());
      return file;
    } catch (_) {
      return null;
    }
  }

  Future<void> trim() async {
    try {
      final root = await _root();
      if (!await root.exists()) return;
      final entries = <({File file, int bytes, int at})>[];
      var total = 0;
      await for (final node in root.list(followLinks: false)) {
        if (node is! File || node.path.endsWith('.part')) continue;
        final st = await node.stat();
        total += st.size;
        entries.add((file: node, bytes: st.size, at: st.modified.millisecondsSinceEpoch));
      }
      if (total <= limitBytes) return;
      entries.sort((a, b) => a.at.compareTo(b.at));
      var live = total;
      for (final e in entries) {
        if (live <= keepBytes) break;
        try {
          await e.file.delete();
        } catch (_) {}
        live -= e.bytes;
      }
    } catch (_) {}
  }
}

/// 按资源键加载萌宠图片的 [ImageProvider]，可直接替换 [AssetImage]。
///
/// 顺序：本机缓存 → 服务端 `GET /data/pet/asset/file`（下载后落本机缓存）
/// → 不可用时返回 1×1 透明像素（静默降级）。
class PetAssetImage extends ImageProvider<PetAssetImage> {
  const PetAssetImage(this.asset);

  /// 兼容旧 `assets/images/...` 路径与新资源键。
  final String asset;

  /// 测试接缝：注入字节加载器，绕开真实网络。
  static Future<Uint8List> Function(String key)? debugByteLoader;

  /// 测试接缝：跳本机缓存（每次都走 debugByteLoader），验证下载路径。
  static bool debugSkipCache = false;

  @override
  Future<PetAssetImage> obtainKey(ImageConfiguration configuration) =>
      SynchronousFuture<PetAssetImage>(this);

  @override
  ImageStreamCompleter loadImage(PetAssetImage key, ImageDecoderCallback decode) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: 1.0,
      informationCollector: () => <DiagnosticsNode>[
        DiagnosticsProperty<String>('petAsset', key.asset),
      ],
    );
  }

  Future<ui.Codec> _loadAsync(
    PetAssetImage key,
    ImageDecoderCallback decode,
  ) async {
    final assetKey = normalizeAssetKey(key.asset);
    final cache = PetAssetCache();
    Uint8List bytes;
    final cached = debugSkipCache ? null : await cache.find(assetKey);
    if (cached != null) {
      bytes = await cached.readAsBytes();
    } else {
      final loader = debugByteLoader;
      if (loader != null) {
        bytes = await loader(assetKey);
      } else {
        bytes = await _fetchFromServer(assetKey);
      }
      if (!debugSkipCache) unawaited(cache.save(assetKey, bytes));
    }
    final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
    return decode(buffer);
  }

  Future<Uint8List> _fetchFromServer(String assetKey) async {
    try {
      final api = DatabaseService.cloud?.api;
      final sid = Get.isRegistered<PetController>()
          ? Get.find<PetController>().currentStudentId
          : '';
      if (api == null || sid.isEmpty) {
        return Uint8List.fromList(kPetAssetTransparentPixel);
      }
      return await api.downloadBytes(
        '/data/pet/asset/file',
        query: {'studentId': sid, 'key': assetKey},
        accept: 'image/png',
        what: '萌宠图片',
      );
    } catch (_) {
      return Uint8List.fromList(kPetAssetTransparentPixel);
    }
  }

  @override
  bool operator ==(Object other) => other is PetAssetImage && other.asset == asset;

  @override
  int get hashCode => asset.hashCode;

  @override
  String toString() => 'PetAssetImage("$asset")';
}
