# QuantClass Agent Offline Demo v1.0.0

本版本用于参赛演示，包含公开源码、Android APK、Qwen3.5-4B-MNN 端侧模型离线包和 Windows 一键安装脚本。

## Release 资产

- `QuantClassAgent_Offline.7z.part01`
- `QuantClassAgent_Offline.7z.part02`
- `QuantClassAgent_Offline.7z.parts.sha256`
- `merge_release_asset.ps1`
- `QuantClassAgent.apk`
- `manifest.sha256`

## Windows 下载后使用

把 `QuantClassAgent_Offline.7z.part01`、`QuantClassAgent_Offline.7z.part02` 和 `merge_release_asset.ps1` 下载到同一个目录。

在该目录打开 PowerShell，执行：

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\merge_release_asset.ps1
```

成功后会生成：

```text
QuantClassAgent_Offline.7z
```

期望 SHA256：

```text
e573264e14474dfe5784fee997a3d39458372b66d4dfe121baaf96e7c2013208
```

然后用 7-Zip 解压 `QuantClassAgent_Offline.7z`，进入解压目录，双击：

```text
install_windows.bat
```

脚本会安装 APK，并把模型推送到手机：

```text
/sdcard/QuantClassAgent/models/Qwen3.5-4B-MNN
```

## 成功标志

手机打开“量化培训大师”，点击顶部“启动”后，本地 Qwen3.5-4B-MNN 文本模型进入就绪状态，可以进行 A 股量化教学问答。

## 验证记录

- `flutter analyze`：通过。
- `flutter test`：4 个测试通过。
- Android debug APK 构建：通过。
- 离线包 7-Zip 完整性测试：通过。

