import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

/// 立绘「正常比例 / 不被压扁」判据（2026-12-27）。
///
/// 背景：素材导入脚本用连通域 flood-fill 抠近白底，阈值偏低时背景噪点缝隙
/// 会漏进角色的浅色衣服/裤子，把萌小妞的浅粉裤子和白色高光整片吃掉，
/// 立绘只剩中间一条粉色上衣（主体宽 18%），在各处头像里看起来又细又扁。
/// 本判据直接读 PNG 的 alpha 实体包围盒，防止「抠底把角色抠瘦」回归：
/// - 主体必须占满画布高度（>=75%）；
/// - 主体宽度不能塌成细条（>=30%）；
/// - 宽高比在合理站立区间，不允许横向/纵向被压扁；
/// - 四角必须透明（没有残留白底方块）。
void main() {
  group('萌宠立绘 proportion / 抠底完整性', () {
    // 2026-12-27 起图片不在 APK 里，抠底产物落在 staging 后上传服务端（048）。
    const root = 'D:/easy_learn_home/tmp/pet_assets_staging';
    const mnn = '$root/萌小妞';
    const xiaojiu = '$root/猫小九';
    const lingwei = '$root/猫玲薇';
    const danxiaofen = '$root/蛋小粉';

    test('萌小妞主立绘：正常站立比例、不细不扁、四角透明', () {
      final info = _pngInfo('$mnn/萌小妞.png');
      expect(info.width, 1024);
      expect(info.height, 1024);
      expect(info.fillH, greaterThanOrEqualTo(0.75));
      expect(info.fillW, greaterThanOrEqualTo(0.30),
          reason: '主体宽度低于 30% 说明浅色裤子/高光被抠掉了，会显得左右压扁');
      expect(info.aspect, inInclusiveRange(0.30, 0.65),
          reason: '站立全身像宽高比应在正常区间，不应是细条或压扁');
      expect(info.cornerAlpha, <int>[0, 0, 0, 0]);
    });

    test('萌小妞全部表情：主体完整、不塌成细条、四角透明', () {
      for (final name in ['委屈', '安睡', '招手', '生气', '疑惑', '祈祷']) {
        final info = _pngInfo('$mnn/$name.png');
        expect(info.fillH, greaterThanOrEqualTo(0.75), reason: '$name 高度不足');
        expect(info.fillW, greaterThanOrEqualTo(0.30),
            reason: '$name 宽度塌成细条（${info.fillW.toStringAsFixed(2)}），浅色衣物被误抠');
        expect(info.aspect, inInclusiveRange(0.30, 1.20),
            reason: '$name 宽高比异常（${info.aspect.toStringAsFixed(2)}）');
        expect(info.cornerAlpha, <int>[0, 0, 0, 0], reason: '$name 四角有残留底色');
      }
    });

    test('猫小九 / 猫玲薇主立绘：未因抠图算法调整而回归', () {
      final jiu = _pngInfo('$xiaojiu/猫小九.png');
      expect(jiu.width, greaterThan(1000));
      expect(jiu.height, greaterThan(1000));
      expect(jiu.fillH, greaterThanOrEqualTo(0.75));
      expect(jiu.fillW, greaterThanOrEqualTo(0.50));

      final ling = _pngInfo('$lingwei/猫玲薇.png');
      expect(ling.width, greaterThan(1000));
      expect(ling.height, greaterThan(1000));
      expect(ling.fillH, greaterThanOrEqualTo(0.75));
    });

    test('蛋小粉主立绘与表情：抠底完整、不压扁、四角透明', () {
      final main = _pngInfo('$danxiaofen/蛋小粉.png');
      expect(main.width, 1024);
      expect(main.height, 1024);
      expect(main.fillH, greaterThanOrEqualTo(0.75));
      expect(main.fillW, greaterThanOrEqualTo(0.30));
      expect(main.cornerAlpha, <int>[0, 0, 0, 0]);
      for (final name in ['委屈', '安睡', '开心', '生气', '疑惑', '祈祷']) {
        final info = _pngInfo('$danxiaofen/$name.png');
        // 安睡是横躺姿：按最大边占满、短边不塌判，不套站姿的高度阈值。
        if (info.fillW > info.fillH) {
          expect(info.fillW, greaterThanOrEqualTo(0.75), reason: '$name 横向主体不足');
          expect(info.fillH, greaterThanOrEqualTo(0.45), reason: '$name 高度塌成细条');
        } else {
          expect(info.fillH, greaterThanOrEqualTo(0.75), reason: '$name 高度不足');
          expect(info.fillW, greaterThanOrEqualTo(0.30), reason: '$name 宽度塌成细条');
        }
        expect(info.cornerAlpha, <int>[0, 0, 0, 0], reason: '$name 四角有残留底色');
      }
    });
  });
}

class _PngInfo {
  final int width;
  final int height;
  final double fillW;
  final double fillH;
  final double aspect;
  final List<int> cornerAlpha;

  _PngInfo(this.width, this.height, int x0, int y0, int x1, int y1,
      this.cornerAlpha)
      : fillW = (x1 - x0) / width,
        fillH = (y1 - y0) / height,
        aspect = (x1 - x0) / (y1 - y0);
}

/// 解 PNG（8-bit RGB/RGBA，非隔行）并量 alpha>=64 的实体包围盒。
_PngInfo _pngInfo(String path) {
  final bytes = File(path).readAsBytesSync();
  if (bytes.length < 33 || bytes[0] != 0x89 || bytes[1] != 0x50) {
    fail('不是合法 PNG: $path');
  }
  final width = _be32(bytes, 16);
  final height = _be32(bytes, 20);
  final bitDepth = bytes[24];
  final colorType = bytes[25];
  final interlace = bytes[28];
  expect(bitDepth, 8, reason: '$path 应为 8-bit PNG');
  expect(interlace, 0, reason: '$path 不应隔行');
  final bpp = switch (colorType) {
    6 => 4, // RGBA
    2 => 3, // RGB（alpha 恒 255）
    _ => fail('$path 不支持的 colorType=$colorType'),
  };

  final idat = BytesBuilder();
  var off = 8;
  while (off + 12 <= bytes.length) {
    final len = _be32(bytes, off);
    final type = String.fromCharCodes(bytes.sublist(off + 4, off + 8));
    if (type == 'IDAT') {
      idat.add(bytes.sublist(off + 8, off + 8 + len));
    } else if (type == 'IEND') {
      break;
    }
    off += 12 + len;
  }
  final raw = zlib.decode(idat.takeBytes());
  final stride = width * bpp;
  final out = Uint8List(height * stride);
  var pos = 0;
  for (var y = 0; y < height; y++) {
    final filter = raw[pos++];
    final rowStart = y * stride;
    final prevStart = (y - 1) * stride;
    for (var i = 0; i < stride; i++) {
      final x = raw[pos++];
      final a = i >= bpp ? out[rowStart + i - bpp] : 0;
      final b = y > 0 ? out[prevStart + i] : 0;
      final c = (y > 0 && i >= bpp) ? out[prevStart + i - bpp] : 0;
      final recon = switch (filter) {
        0 => x,
        1 => (x + a) & 0xff,
        2 => (x + b) & 0xff,
        3 => (x + ((a + b) >> 1)) & 0xff,
        4 => (x + _paeth(a, b, c)) & 0xff,
        _ => fail('$path 未知 PNG filter=$filter'),
      };
      out[rowStart + i] = recon;
    }
  }

  int alphaAt(int x, int y) =>
      bpp == 4 ? out[y * stride + x * 4 + 3] : 255;
  var minX = width, minY = height, maxX = 0, maxY = 0;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (alphaAt(x, y) >= 64) {
        if (x < minX) minX = x;
        if (x > maxX) maxX = x;
        if (y < minY) minY = y;
        if (y > maxY) maxY = y;
      }
    }
  }
  return _PngInfo(
    width,
    height,
    minX,
    minY,
    maxX + 1,
    maxY + 1,
    [
      alphaAt(0, 0),
      alphaAt(width - 1, 0),
      alphaAt(0, height - 1),
      alphaAt(width - 1, height - 1),
    ],
  );
}

int _be32(List<int> b, int o) =>
    (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];

int _paeth(int a, int b, int c) {
  final p = a + b - c;
  final pa = (p - a).abs();
  final pb = (p - b).abs();
  final pc = (p - c).abs();
  if (pa <= pb && pa <= pc) return a;
  return pb <= pc ? b : c;
}
