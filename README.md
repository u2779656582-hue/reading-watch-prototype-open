# 接着读 · iPhone 和 Apple Watch

目标是帮人在读纸书时察觉注意力离开了任务，再接回原先那一步。两个原生 App 共用 Swift 逻辑和本地数据模型。提醒按随机时间发送。研究采集需要另行开启，当前不会用生理数据自动发出提醒。

## 从 Windows 下载安装包

1. 在 GitHub 私有仓库的 **Actions → iPhone and Apple Watch IPA → Run workflow** 选 `Smoke`。先确认免费 Actions 额度可用，且 GitHub 账号的超额 Actions 支出关闭。工作流使用标准 macOS runner，以及 Xcode 16.4 编译兼容 watchOS 10 的 `Watch/*.app` 包布局。
2. 打开成功的运行，在 **Artifacts** 下载 `BackToReading-Smoke`，解压后得到 `.ipa` 和 `.sha256`。可在 PowerShell 用 `Get-FileHash -Algorithm SHA256 <ipa路径>` 核对。
3. iPhone 与手表先在 Apple Watch App 中配对。Windows 安装 Apple Devices 或 iTunes 提供的驱动。解锁 iPhone，用 USB 连接并确认信任电脑。
4. 从 [WatchBridge Releases](https://github.com/AdminZachary/WatchBridge/releases/latest) 下载 Windows 文件。按工具说明识别手机和手表，在设备上自行确认开发者模式、重启和信任。在你的 Windows 上使用免费 Apple 账号签名，选择解压得到的 `.ipa`。请保留当前能工作的 iOS、watchOS 和 WatchBridge 版本。免费开发描述文件 7 天到期，届时用同一账号重签同一应用。
5. 打开两端 App，先从手表开始 **90 秒测试**。约 12 秒时应收到本地通知。开启手表静音模式时测试腕上轻震。点通知或回到 App 点「回答刚才的提醒」，选「刚才走神」，验证下一步文字显示。点结束后，在 iPhone「会话记录」里看到一条来源为 Apple Watch 的记录。

`Release` 是 25 分钟功能版，包含动作摘要开关。`Research` 在功能版上加可选心率和 HRV。Research 的暂存签名仅携带所请求的权限，设备安装仍由 WatchBridge 本地重新签名。不同版本复用一组 App ID，切换前关闭在进行的会话。切换签名或出现安装冲突前先导出重要记录。

## 真机验收

- 手机和手表分别发起一场。每场由发起设备安排本地提醒，对方只收会话记录。手机发起时，Apple 自己的通知转发设置仍可能让提醒在手表上出现。
- 手表抬腕、息屏、切换 App、开启静音和专注模式分别测试。标注「收到通知」「触感实际可察觉」和「是否有声音」。系统通知权限、静音与专注模式会影响表现。
- 提醒前暂停并等待原触发时间，确认旧提醒没有出现。继续时验证剩余活跃时间。提前结束后确认没有后续提醒。
- 断开手机连接，在手表完成一场。重新连接并分别打开两端，等系统交付记录，确认 iPhone 历史里该会话只出现一次。
- Research 关闭或拒绝健康读取时，验证仍可计时和自查。有授权时从 iPhone 导出 JSON，检查采样时间、读取时间和缺失情况。设备未提供样本时保留空数组或缺失值。

## 本地开发与备选路径

- GitHub 免费额度无法确认时，也可在 [Codemagic 个人免费方案](https://docs.codemagic.io/billing/pricing/#1-free-plan)保留计费关闭，授权这一私有仓库。仓库的 `codemagic.yaml` 提供手动运行的 `paired-smoke-ipa` 工作流，使用免费方案适用的 M2 构建机。请勿上传 Apple 签名账号或凭据。尚未在该服务上实测此工作流。
- Mac 上安装 Xcode 16.4 和 [XcodeGen](https://github.com/yonaskolb/XcodeGen)，运行 `xcodegen generate`，打开生成的项目。手机与手表两目标用同一 Personal Team，保留 Watch Bundle ID 以手机 Bundle ID 为前缀，并使 `WKCompanionAppBundleIdentifier` 对应实际手机 ID。选择手机运行 iPhone scheme，再选择配对手表验证 Watch scheme。
- 如果 Windows 工具装不上，运行 `node web/server.mjs`，在同一 Wi-Fi 的 iPhone Safari 打开终端显示的局域网地址。网页用于测试计时与反馈。手表可同时用 Apple 自带 15 分钟提示做体验对照。保持网页前台可看到网页自查，局域网网页没有原生手表连接。

## 研究口径

每场随机在第 6–10 和第 16–21 分钟各安排一次。问题针对**提醒前**那一刻。走神、在任务上、脑子空白、被打断、休息、不确定分别保存；漏答保留为空。计划时间和实际可观察的送达时间分别保存。腕部摘要用实际送达前 60 秒，因 watchOS 暂停或重启而丢失的数据体现在 coverage 中。HealthKit 样本按测量时间和实际读取时间记录。只有留出的会话在相同提醒预算下，比随机对照多确认至少 10 个百分点的走神，而且用户报告的无效打扰没有增加，才考虑小范围自动选时试用。

每位参与者保留一份最新导出。在 Windows 或 Mac 上运行 `python scripts/compare-prompt-timing.py participant-a.json participant-b.json`。脚本将每人后约 30% 的会话留出，比较单用会话时间、加入动作、再加入提醒时已被 App 读取的心率。输出包含同预算对照、可用样本数和打扰反馈。它衡量抽样时刻上的相对表现。进入小范围自动选时前还需要做同等预算的前瞻随机对照。
