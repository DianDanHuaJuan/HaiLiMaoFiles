# 海狸猫文件

局域网 P2P 对等文件互传与 NAS（Flutter / Android）。

| 项 | 值 |
|----|-----|
| 产品名 | 海狸猫文件 |
| applicationId | **`com.hailimaofiles`** |
| 版本 | 见 `pubspec.yaml`（当前目标 2.0.0） |
| 默认共享目录 | `Download/HaiLiMaoFiles` |

品牌与包名、**签名密钥待办**见 [docs/品牌与包名字典.md](docs/品牌与包名字典.md)。

## 快速开始

```bash
flutter pub get
flutter run
```

Release 签名：复制 `android/key.properties.example` → `android/key.properties`，配置本机 keystore（**勿提交**）。

## 开发文档

内部施工文档在 `docs/`（含架构说明）。对外开源时可能精简；包名以「品牌与包名字典」为准。
