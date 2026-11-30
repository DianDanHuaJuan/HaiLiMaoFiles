import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 主要厂商识别（doc/后台保活改进优化方案.md §4.4/§4.5）。
enum AndroidVendor { honor, huawei, xiaomi, oppo, vivo, samsung, other }

/// 一次读取的原生设备信息快照。
class VendorInfo {
  const VendorInfo({
    required this.manufacturer,
    required this.brand,
    required this.model,
    required this.vendor,
  });

  final String manufacturer;
  final String brand;
  final String model;
  final AndroidVendor vendor;

  /// 展示名（引导页用）。
  String get displayName {
    switch (vendor) {
      case AndroidVendor.honor:
        return '荣耀';
      case AndroidVendor.huawei:
        return '华为';
      case AndroidVendor.xiaomi:
        return '小米 / 红米';
      case AndroidVendor.oppo:
        return 'OPPO / 一加 / realme';
      case AndroidVendor.vivo:
        return 'vivo / iQOO';
      case AndroidVendor.samsung:
        return '三星';
      case AndroidVendor.other:
        return '通用';
    }
  }

  /// 从原生读取（非 Android / 失败回退 other）。
  static Future<VendorInfo> load() async {
    if (kIsWeb || !Platform.isAndroid) return empty;
    try {
      final raw = await const MethodChannel('com.hailimaofiles/vendor_info')
          .invokeMethod<Map<Object?, Object?>>('get');
      final manufacturer = '${raw?['manufacturer'] ?? ''}'.toLowerCase();
      final brand = '${raw?['brand'] ?? ''}'.toLowerCase();
      final model = '${raw?['model'] ?? ''}';
      return VendorInfo(
        manufacturer: manufacturer,
        brand: brand,
        model: model,
        vendor: detect('$manufacturer $brand'),
      );
    } on PlatformException {
      return empty;
    }
  }

  static const empty = VendorInfo(
    manufacturer: '',
    brand: '',
    model: '',
    vendor: AndroidVendor.other,
  );

  static AndroidVendor detect(String text) {
    if (text.contains('honor')) return AndroidVendor.honor;
    if (text.contains('huawei')) return AndroidVendor.huawei;
    if (text.contains('xiaomi') ||
        text.contains('redmi') ||
        text.contains('poco')) {
      return AndroidVendor.xiaomi;
    }
    if (text.contains('oppo') ||
        text.contains('realme') ||
        text.contains('oneplus')) {
      return AndroidVendor.oppo;
    }
    if (text.contains('vivo') || text.contains('iqoo')) {
      return AndroidVendor.vivo;
    }
    if (text.contains('samsung')) return AndroidVendor.samsung;
    return AndroidVendor.other;
  }
}

/// 厂商针对性省电设置步骤（标题 + 编号步骤）。
class VendorPowerGuide {
  const VendorPowerGuide(this.title, this.steps);

  final String title;
  final List<String> steps;
}

/// 按厂商分发引导（内容口径：厂商官方支持文档 + dontkillmyapp）。
List<VendorPowerGuide> vendorPowerGuides(AndroidVendor vendor) {
  switch (vendor) {
    case AndroidVendor.honor:
    case AndroidVendor.huawei:
      return const [
        VendorPowerGuide('熄屏断链修复（荣耀/华为必做）', [
          '设置 > 电池 > 更多电池设置，打开「休眠时始终保持网络连接」',
          '部分老机型：设置 > WLAN > 高级，「在休眠状态下保持 WLAN 连接」选「始终」',
          'HarmonyOS 5 及以上：设置 > 电池，打开「允许休眠时通知」',
        ]),
        VendorPowerGuide('允许后台运行', [
          '设置 > 应用 > 海狸猫文件 > 启动管理，改为「手动管理」',
          '允许自启动、关联启动、后台活动三项全开',
        ]),
      ];
    case AndroidVendor.xiaomi:
      return const [
        VendorPowerGuide('省电策略（小米 / 红米）', [
          '设置 > 应用设置 > 应用管理 > 海狸猫文件 > 省电策略，选「无限制」',
          '同页打开「自启动」开关',
        ]),
      ];
    case AndroidVendor.oppo:
      return const [
        VendorPowerGuide('后台运行（OPPO / 一加 / realme）', [
          '设置 > 电池 > 应用耗电管理 > 海狸猫文件，允许完全后台行为',
          '最近任务中下拉锁定海狸猫文件卡片',
        ]),
      ];
    case AndroidVendor.vivo:
      return const [
        VendorPowerGuide('后台高耗电（vivo / iQOO）', [
          '设置 > 电池 > 后台耗电 > 海狸猫文件，允许后台高耗电',
          '设置 > 电池，允许海狸猫文件后台弹出界面',
        ]),
      ];
    case AndroidVendor.samsung:
      return const [
        VendorPowerGuide('后台限制（三星）', [
          '设置 > 电池 > 后台使用限制，确认海狸猫文件不在「深度休眠应用」列表',
          '应用电池设置选「不受限」',
        ]),
      ];
    case AndroidVendor.other:
      return const [
        VendorPowerGuide('通用设置', [
          '系统设置中对海狸猫文件选择「不限制后台 / 允许后台运行」',
          '部分机型建议在电池设置中将其加入省电白名单',
        ]),
      ];
  }
}
