# 量化培训大师离线参赛包

## 里面有什么

- `QuantClassAgent.apk`：安卓应用安装包。
- `models/Qwen3.5-4B-MNN`：端侧本地 Qwen3.5-4B-MNN 文本模型文件。
- `install_windows.bat`：Windows 一键安装脚本。
- `install_windows.ps1`：实际执行安装、模型推送和启动验证的 PowerShell 脚本。
- `manifest.sha256`：文件完整性校验清单。

## 安装前准备

1. Windows 电脑已安装 Android Studio，或至少安装 Android SDK platform-tools。
2. 安卓手机已开启开发者模式和 USB 调试。
3. 手机用数据线连接电脑后，手机弹出的 USB 调试授权窗口选择“允许”。
4. 手机剩余存储建议不少于 8GB。

## 一键安装

在本目录双击：

```text
install_windows.bat
```

如果电脑连接了多台安卓设备，请在 PowerShell 中执行：

```powershell
.\install_windows.bat -DeviceSerial 你的设备序列号
```

设备序列号可以用下面命令查看：

```powershell
adb devices
```

## 成功标志

脚本最后出现：

```text
安装完成。手机上打开“量化培训大师”，点击顶部“启动”即可加载本地 Qwen3.5-4B-MNN 文本模型。
```

手机 App 顶部点击“启动”后，应显示本地模型已启动。

## 常见问题

- `没有找到 adb.exe`：请安装 Android Studio，或把 Android SDK 的 `platform-tools` 加入 PATH。
- `没有找到已授权设备`：请检查数据线、USB 调试开关，并确认手机授权弹窗已点允许。
- 模型推送很慢：这是正常现象，模型文件接近 3GB，首次安装需要等待。
- App 提示模型目录不可用：重新运行 `install_windows.bat`，确认模型被推送到 `/sdcard/QuantClassAgent/models/Qwen3.5-4B-MNN`。
