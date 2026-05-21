# 量化培训大师 - 端侧 A 股量化教学 Agent

量化培训大师是一款面向 A 股量化学习与策略研究的手机端智能答疑 App。项目以 Flutter 构建跨平台界面，以 C++ FFI 接入 MNN 本地推理运行时，在 Android 真机上加载 Qwen3.5-4B-MNN 文本模型，提供量化教学问答、策略解释、回测结果分析、长期记忆和 AGENTS.md 规则约束能力。

本仓库用于参赛源码公开。大模型权重不提交到 Git 仓库，离线模型包通过 GitHub Release 资产提供。

## 核心能力

- 端侧本地模型：Android 设备本地加载 Qwen3.5-4B-MNN 文本模型。
- 量化教学答疑：围绕 A 股策略、因子、回测、风控和交易计划进行解释。
- 隐私保护：原创策略、敏感参数和长期记忆优先在本地模型侧处理。
- AGENTS.md 约束：用户可编辑本地规则文件，约束 Agent 的回答边界和风格。
- 长期记忆：跨会话保存用户偏好、策略边界和项目规则。
- 按需执行器：只有用户明确要求运行、复现或回测时，才触发 Android 内置 Python 执行器。
- 低内存保护：执行器启动前检查可用内存，避免 4B 本地模型加载后再跑重计算导致闪退。
- 图表页：读取执行器生成的 `equity_curve.csv` 和 `backtest_result.json` 展示回测结果。

## 技术架构

```text
Flutter UI
  -> Dart 状态管理、长期记忆、AGENTS.md
  -> FFI / MethodChannel
  -> C++ MNN 本地模型运行时
  -> Android Chaquopy Python 执行器
  -> 手机本地模型目录、记忆文件、回测产物
```

## 模型与离线包

模型默认目录：

```text
/sdcard/QuantClassAgent/models/Qwen3.5-4B-MNN
```

参赛离线包包含：

- `QuantClassAgent.apk`
- `models/Qwen3.5-4B-MNN`
- `install_windows.bat`
- `install_windows.ps1`
- `manifest.sha256`

模型包不放入 Git 仓库。请在 GitHub Release 中下载 `QuantClassAgent_Offline.7z.*` 分卷，全部下载到同一目录后解压，再运行 `install_windows.bat`。

如果 Release 提供的是 `.part01`、`.part02` 这类原始分卷，请先下载 `merge_release_asset.ps1`，在同一目录执行合并脚本生成 `QuantClassAgent_Offline.7z`，再解压安装。

## Android 构建前置条件

- Flutter SDK 3.12 或兼容版本。
- Android Studio / Android SDK / Android NDK。
- MNN 源码树，用于 C++ 头文件和 LLM Runtime 头文件。
- 预编译 `libMNN.so`，放在：

```text
android/app/src/main/jniLibs/arm64-v8a/libMNN.so
```

配置 MNN 源码目录有两种方式。

方式一：设置环境变量：

```powershell
$env:MNN_SOURCE_DIR="<你的 MNN 源码目录>"
```

方式二：在 `android/local.properties` 中加入：

```properties
mnn.source.dir=<你的 MNN 源码目录，Windows 反斜杠请写成双反斜杠>
```

`android/local.properties` 是本地文件，不应提交到 Git。

## 常用命令

获取依赖：

```powershell
flutter pub get
```

静态分析：

```powershell
flutter analyze
```

运行测试：

```powershell
flutter test
```

构建 Android Debug APK：

```powershell
flutter build apk --debug
```

生成参赛离线包：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tools\offline\build_offline_package.ps1
```

## 文档

- `docs/creative_proposal.md`：创意方案。
- `docs/key_code_snippets.md`：关键代码片段说明。
- `docs/technical_challenges.md`：技术难点与解决方案。
- `docs/supplementary_notes.md`：参赛补充说明。
- `output/doc/量化培训大师手机App创意方案.docx`：Word 版创意方案。

## 开源协议与第三方组件

本仓库源码使用 Apache License 2.0。模型权重、MNN Runtime、Flutter 和 Dart 依赖遵循各自上游许可证，详见 `THIRD_PARTY_NOTICES.md`。

## 说明

当前版本以 Android 真机演示为主。iOS、macOS、Windows 和 Linux 目录保留为 Flutter 跨平台壳层基础，核心端侧 MNN 推理链路优先在 Android 上验证。
