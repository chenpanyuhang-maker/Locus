# Locus · 计步行走

适用上游 [ChrisMack32/Locus，bd0c1c3](https://github.com/ChrisMack32/Locus/tree/bd0c1c39509ddc76ffe2c295624df903132b556f)。只在自己的设备上测试。启动模拟会影响系统位置，测试结束用地图底部 **Stop**，在苹果地图核对位置恢复情况。

## 从 Windows 到 iPhone

1. 打开 [Fork 页面](https://github.com/ChrisMack32/Locus/fork)，保留仓库名 Locus。在自己的 Fork 打开 **Actions**，如果出现确认按钮，启用工作流。公开 Fork 的代码及工作流日志可公开查看。不要上传配对文件、证书、Apple ID 或私人 GPX。
2. 在 **Locus-Walk.patch 所在目录**（`outputs` 子目录内）打开 PowerShell。将示例中的 YOUR_NAME 替换成 GitHub 用户名。以下命令使用新的 Locus-fork 文件夹，补丁只需应用一次。如果某行失败，先解决报错再往下执行。

```powershell
git clone https://github.com/YOUR_NAME/Locus.git Locus-fork
Set-Location .\Locus-fork
git apply --check ..\Locus-Walk.patch
git apply --index ..\Locus-Walk.patch
git diff --cached --stat
git commit -m "Drive Locus with Core Motion and build unsigned IPA"
git push origin main
```

若上游已变、补丁检查失败，可在刚克隆的干净仓库中执行 `git switch -c walk-drive bd0c1c39509ddc76ffe2c295624df903132b556f`，重新检查并应用、提交补丁，再执行 `git push -u origin walk-drive`。该分支也触发构建。不要对已有改动的目录强制重置。

3. 进入 Fork 的 **Actions → Build unsigned Locus IPA**，打开对应提交的绿色运行记录。在 **Artifacts** 下载 **Locus-Walk-unsigned.ipa**，保留 7 天。若首次推送时 Actions 未启用，启用后在 main 上选择 **Run workflow**。也可在 main 重新运行。这里使用 upload-artifact v7 单文件上传，下载后保留 .ipa 后缀。
4. 先在已配置好的 SideStore 或 AltStore 的 My Apps 点 **+** 选择 IPA 并重签。也可在 Windows 用 Sideloadly 选择连接的手机和 IPA 完成签名安装。LiveContainer 可以导入测试，容器权限和文件选择器需单独验证。首次测试建议独立安装。保留上游 Bundle ID，若已有 Locus，先备份重要数据，重签时注意是否覆盖原有安装。
5. 在手机启用开发者模式，按 [上游 SETUP.md](SETUP.md) 完成配对。iOS 18–26 用 Windows 上的 [idevice_pair](https://github.com/jkcoxson/idevice_pair/releases) 生成 **RPPairing**，导入 Locus。普通 SideStore lockdown 配对文件用途不同。iOS 27 按 **Settings → Pair on this iPhone** 的提示在系统开发者模式中完成 6 位码配对。接通 [LocalDevVPN](https://apps.apple.com/us/app/localdevvpn/id6755608044)，首次在 Wi-Fi 下测试。签名和设备配对都在本地完成。
6. 地图选点 → **Teleport**，确认基础定位会话正常。可先按 **Stop** 清除，然后按下节测试。第一次开始计步时允许“运动与健身”。系统拒绝权限时，去“设置 → 隐私与安全性 → 运动与健身”检查。

完整源码目录已经包含所有改动和静态库。选择完整源码阅读或自行构建时不需要再套补丁。补丁针对干净 Fork，不包含 95 MB 静态库的副本。

## 第一次室内测试

1. 点地图铅笔，在同一条路上点两个相距约 20 米的位置。保留绘制状态，点 **计步行走 → 沿路线 → 往返 → 开始计步**。也可以用路线菜单的 **Use drawn path from map** 先保存画线。已画出至少两个点时优先使用当前草图。
2. 把手机放裤袋，连续走 20–30 步。先看面板步数有没有增加，再看平滑速度和已推进米数。人转身时仍应沿屏幕路线前进。点 **查看地图** 关闭面板，计步继续。点击地图上的计步条可重新打开。
3. 停 10 秒，观察末批步数消化后速度回零、里程不再增加。停下时仍可能收到上一批数据。系统没有上报步数时，手机摇晃、跑步机运动或原地踏步本身都不会让坐标前进。手机放在扶手上通常无法准确计步。
4. **结束计步，保持当前位置** 仅停止传感器和推进。自由模式从当前模拟位置或地图选点继续。选择 **锁定朝向 → 90°**，再次踏步，应该向东移动。解锁后让手机平放，等待磁北校准，再锁定当前朝向。磁北存在磁偏角，室内金属会干扰航向。路线模式不读磁北。
5. **停止模拟，恢复系统定位** 或底部 **Stop** 会通过原有通道请求清除定位。检查错误提示，断线时先恢复 VPN 和配对连接，再验证定位是否恢复。

### MapKit、GPX 和终点

- MapKit 步行路线先选底部步行图标，点起点 → 路线菜单 → Use current pin / spoof as start → Done。点终点 → 路线菜单 → Use current pin as end → Build walk/drive route on roads → Done。打开 **计步行走**。原 **Follow route** 仍是自动播放，和计步、摇杆互斥。
- GPX 在路线菜单选 **Import GPX**，选文件后打开 **计步行走**。沿用上游 GPX 解析器，建议使用单段、按顺序的标准轨迹点。多段不连续轨迹可能被直线相连。
- 往返到终点自动折返。循环用直线闭合首尾，建议输入闭合轨迹，避免穿越街区。停止会停在路线末端并保留模拟位置。重新开始沿路线会回到路线起点。

## 代码与限制

| 文件 | 职责 |
| --- | --- |
| Locus/Engine/PedometerDriveEngine.swift | 累计量差分、室内单步过滤、里程缓冲、路线采样、航向和传感器生命周期 |
| Locus/Engine/SpoofSession.swift | 互斥控制、取消检查、apply 写入、8 秒重发和 12 秒健康检查 |
| Locus/Features/Map/RootView.swift、MapHomeView.swift、WalkDriveSheet.swift | 会话注入、地图计步条、路线选择和实时面板 |
| Locus/Resources/Info.plist | NSMotionUsageDescription |
| project.yml、Locus.xcodeproj/project.pbxproj | CoreMotion.framework 和 Swift 源文件。XcodeGen 通过 Locus 目录自动收集源文件 |
| Tests/WalkReplay.swift | macOS 命令行回放，不链接设备专用静态库 |
| .github/workflows/build-ipa.yml | macos-latest、iOS 26+ SDK、真机 arm64 Release、未签名 Payload 打包 |

- 每 0.25 秒最多推进 1.375 米。追赶窗口 2.2 秒，速度阻尼时间常数 0.35 秒，磁北角按最短圆弧滤波，时间常数 0.75 秒。无新步数超过 4.2 秒会加快减速。没有待消化里程就不会继续推新坐标。静止后的第一步等待第二步确认，面板仍显示系统原始步数。
- 系统里程缺失、为零或平均每步超出 0.15–1.8 米时使用备用步长，默认 0.72 米，可调。累计值回退或乱序样本会忽略。队列上限 23.1 米，过期尾量和无可靠方向时的待处理里程会丢弃，不能用作精确测距。
- 保持原定位会话、后台定位和重连逻辑。计步不读取真实 GPS。上游静音音频只在设备配对时启用，行走不另启静音播放。iOS 挂起后传感器和计时器可能暂停；恢复后会自动软恢复并重新建立步数基线（不停止会话、也不瞬移补走挂起期间的历史步数），下一步走动即可无缝续接。坐标写入采用异步单飞（`LocationEngine.enqueueSet` + 统一串行仲裁与会话代次隔离），隧道卡顿时不会阻塞主线程或堆积重复请求。网络写入失败后，健康检查可恢复最后位置，需手动重新开始计步。
- CI 使用 `macos-26` 并自动扫描切换到最高兼容的 Xcode 26+ 工具链，直接使用已更新的 xcodeproj，不要求 Windows 安装 XcodeGen。静态库用上游已有的 -lidevice_ffi、搜索路径和模块映射链接，无需拷入 Payload。若有意更新 Vendor，核对来源后同时更新 CI 中的 SHA-256。产物不带签名，重签后才可安装。
- 传感器行为参考 Apple 的 [CMPedometer](https://developer.apple.com/documentation/coremotion/cmpedometer)、[更新回调](https://developer.apple.com/documentation/coremotion/cmpedometer/startupdates(from:withhandler:)) 和 [磁北航向](https://developer.apple.com/documentation/coremotion/cmdevicemotion/heading)。
