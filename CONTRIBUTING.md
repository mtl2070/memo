# 参与 Memo

欢迎提交可复现的问题、使用建议、文档改进和代码。涉及备份格式、数据库迁移或大范围交互调整时，建议先开一个 [Issue](https://github.com/mtl2070/memo/issues) 讨论。

请用示例数据复现问题。提交前检查截图、日志和文件列表，移除真实待办、备份、设备标识和签名配置。

## 本地运行

测试环境使用 Flutter 3.47.8 stable 和 Dart 3.13.7。SDK 约束见 [pubspec.yaml](pubspec.yaml)，依赖版本由 [pubspec.lock](pubspec.lock) 固定。

1. [安装 Flutter](https://docs.flutter.dev/get-started/install)，按目标平台配好工具链。Android 需要 Android SDK、JDK 17 和对应的构建工具，工程指定了 NDK 28.2.13676358。
2. 在仓库根目录运行以下命令。调试版不需要正式签名文件。建议使用模拟器或独立测试设备，避免与同包名、不同签名的已安装版本冲突。

```sh
flutter doctor
flutter pub get --enforce-lockfile
flutter devices
flutter run
```

Windows 开发者可用 `flutter run -d windows`。升级旧版前请先读[旧版数据迁移](docs/guide.md#windows-旧版数据迁移)。

## 修改与验证

- 页面放在 `lib/screens/`，通用控件放在 `lib/widgets/`。日期和时间选择沿用 [Memo 滚轮选择器](lib/widgets/memo_picker.dart)，确认后生效，取消保持原值。
- 数据读写在 `lib/database/` 和 `lib/repositories/`，业务逻辑在 `lib/services/`。修改迁移或备份时，覆盖旧数据读取、异常输入和失败后的数据保护。
- 在 `test/` 补充对应测试。提交时在 PR 中写明要解决的问题、改动和验证结果。界面改动可附示例截图。

```sh
flutter analyze --no-pub
flutter test --no-pub
```

Windows 下还可以在 PowerShell 7 运行 `./test/install_android_release_test.ps1`。测试使用临时文件和模拟的 Android SDK，不连接手机。

## 自行构建 Android 正式包

用自己的签名材料配置 [android/key.properties.example](android/key.properties.example) 的本地副本 `android/key.properties`。相对密钥库路径从 `android/` 解析。也可以设置 `ANDROID_KEYSTORE_PATH`、`ANDROID_KEYSTORE_PASSWORD`、`ANDROID_KEY_ALIAS` 和 `ANDROID_KEY_PASSWORD`。请勿提交密钥库、密码或真实配置。

```sh
flutter build apk --release --target-platform android-arm64
```

生成文件在 `build/app/outputs/flutter-apk/app-release.apk`。Windows 正式构建会额外将文件归档到 `releases/` 并核对 SHA-256。归档脚本按内部版本号保留最近两个版本，更早的匹配归档移到回收站。请把需要长期保存的安装包放在别处。

### 安装已归档的 Android 正式包

需要安装时，使用已核对过的路径和构建时记录的 SHA-256，替换下面的示例值。多台设备连接时，先用 `adb devices` 确认序列号，再加上 `-DeviceId '目标序列号'`。

```powershell
./scripts/install-android-release.ps1 -ApkPath './releases/Memo-1.0.12+13-arm64.apk' -Sha256 '构建时记录的64位哈希'
```

脚本检查包名、版本、架构和设备状态，再通过 `adb install -r` 安装指定的归档文件。它不会重新构建应用。
