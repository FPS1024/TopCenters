# TopCenters

iOS 16 风格的顶部双下拉手势，为**无刘海 / Touch ID 机型的 iOS 15** 补上刘海机型的交互方式。

## 功能

- 屏幕**顶部左侧 / 中间**向下拉 → 通知中心（系统原有行为）
- 屏幕**顶部右侧**向下拉 → 控制中心，并且以刘海机型（Face ID）的 **StatusBar 风格从顶部下拉展开**，而不是系统默认的从底部滑上来
- **底部上拉**不再弹出控制中心（Touch ID 机型原生入口被屏蔽）
- 收起控制中心时，自绘状态栏与系统状态栏不会重叠（等控制中心完全离屏后再切回系统状态栏）

## 原理

全部通过 hook SpringBoard / ControlCenterUI 的私有类实现（运行时 `objc_getClass` + `objc_msgSend` 动态调用）：

| 目标 | 作用 |
| --- | --- |
| `SBCoverSheetSystemGesturesDelegate -gestureRecognizerShouldBegin:` | 识别右上角下拉，劫持为控制中心 |
| `SBCoverSheetSlidingViewController -_handlePresentGesture:` | 兜底吞掉该手势后续回调，避免通知中心被拉出 |
| `CCUIModularControlCenterOverlayViewController +_presentationProviderForDevice` | 强制返回 `CCUIOverlayStatusBarPresentationProvider`（刘海机型用的“从顶部下来”呈现方案），替换默认的 `CCUIOverlaySlideUpPresentationProvider`（从底部滑上来） |
| `CCUIModularControlCenterOverlayViewController -setOverlayStatusBarHidden:` | 收起时推迟切回系统状态栏，避免两套状态栏图标重叠 |
| `SBControlCenterController -grabberTongue:shouldReceiveTouch:` / `-grabberTongueOrPullEnabled:forGestureRecognizer:` | 屏蔽底部上拉控制中心 |

## 兼容性

- 在 iPhone 6s Plus（iPhone8,2），iOS 15.8.8，palera1n rootless + ElleKit 1.2 上测试通过
- 仅 rootless 越狱（`/var/jb`，Architecture `iphoneos-arm64`）
- 依赖 `mobilesubstrate`（ElleKit 提供）

## 安装

从 [Releases](../../releases) 下载 `.deb`，SSH 到手机安装：

```bash
scp com.ceaser.topcenters_*.deb root@<iPhone-IP>:/tmp/TopCenters.deb
ssh root@<iPhone-IP>
dpkg -i /tmp/TopCenters.deb
chmod 644 /var/jb/usr/lib/TweakInject/TopCenters.*
killall -9 SpringBoard
```

> 注意：`chmod 644` 很重要。SpringBoard 以 `mobile` 用户运行，若 plist/dylib 权限为 600 会加载不到。

## 从源码构建

需要 [Theos](https://theos.dev)（含 Linux 工具链）。

```bash
export THEOS=$HOME/theos
make package
```

或使用脚本（可选自动安装，需要 `sshpass`）：

```bash
./build.sh
IPHONE_IP=192.168.1.10 ./build.sh install
```

## 调试日志

运行日志写在设备上的 `/var/mobile/Library/Caches/TopCenters.log`。

## 说明

- 代码为自用原创，基于对 iOS 15 SpringBoard / ControlCenterUI 私有实现的反向分析
- 使用了大量未公开私有 API，仅供个人越狱设备自用，请勿用于 App Store 或商业分发
