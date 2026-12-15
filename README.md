<p align="center">
  <img src="assets/launch_logo.png" width="88" alt="Memo 应用图标">
</p>

<h1 align="center">Memo 待办</h1>

<p align="center">把今天要做的事，放进今天的时间里。</p>

<p align="center">
  <a href="https://github.com/mtl2070/memo/releases/latest">下载 Android 版</a> ·
  <a href="docs/guide.md">使用指南</a> ·
  <a href="CONTRIBUTING.md">参与开发</a> ·
  <a href="LICENSE">MIT 许可</a>
</p>

Memo 是一款可以离线使用的待办应用。你可以先记下要做的事，等时间确定了，再把它拖进时间表。清单和时间表共用同一条记录，在一处勾选，另一处也会更新。

不用注册账号，日常记录保存在本机。换手机时，可以自己导出备份，再导入新设备。

| 今日待办 | 时间规划 | 番茄时钟 | 长期目标 |
| :---: | :---: | :---: | :---: |
| [![今日待办和习惯](docs/screenshots/today.png)](docs/screenshots/today.png) | [![按时间段安排事项](docs/screenshots/planner.png)](docs/screenshots/planner.png) | [![关联阅读习惯的专注倒计时](docs/screenshots/focus.png)](docs/screenshots/focus.png) | [![按阶段或打卡率查看目标进度](docs/screenshots/goals.png)](docs/screenshots/goals.png) |

## 从「每月读完一本书」开始

1. **定下目标。** 在「目标」里建一个阅读目标，给它加上「读《小王子》两章」的习惯。到了打卡日，它就会出现在「今日」。
2. **留出时间。** 切到「规划」，把阅读拖到午休的空档。午饭吃得晚了，长按时间段就能往后挪。
3. **开始专注。** 在「专注」里关联这条习惯，开始一轮番茄钟。计时结束后，由你决定是否打卡。
4. **回顾这一周。** 在「专注记录」里查看每天的阅读时长，在「统计」的日历里查看完成和打卡情况。

临时想起要还书？在「今日」只填标题就能记下。没做完的待办会留到下一天，设了开始日期的事项则等到那天再出现。

## 下载和备份

前往 [GitHub Releases](https://github.com/mtl2070/memo/releases/latest)，在 **Assets** 中下载文件名以 `-arm64.apk` 结尾的安装包。当前提供 Android 7.0 及以上、`arm64-v8a` 架构的版本。

Memo 没有账号同步功能。换机或卸载前，请在「设置 → 导出备份」保存一份 JSON 文件，并把它放到设备以外的安全位置。**备份是明文，包含回收站记录，请勿上传到公开的 Issue。** [查看恢复步骤](docs/guide.md#备份和恢复)

## 从源码运行

项目使用 Flutter、Riverpod 和 SQLite。仓库包含 Android、iOS 和 Windows 工程，当前仅提供 Android 安装包。

```sh
git clone https://github.com/mtl2070/memo.git
cd memo
flutter pub get --enforce-lockfile
flutter run
```

开发环境、测试和自行签名的步骤见[贡献指南](CONTRIBUTING.md)。遇到问题可以[提交反馈](https://github.com/mtl2070/memo/issues/new/choose)，请使用虚构的待办内容复现。

## 许可

Memo 的原创代码按 [MIT 许可证](LICENSE) 发布。第三方依赖保留各自的许可。
