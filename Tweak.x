// TopCenters — iOS 16 风格的四角手势（适配无刘海 / Touch ID 机型，iOS 15）
//
// 目标行为：
//   · 屏幕顶部左侧 / 中间 向下拉 → 通知中心（系统原有行为，不动）
//   · 屏幕顶部右侧        向下拉 → 控制中心（本插件接管）
//   · 屏幕底部上拉         → 不再弹出控制中心（屏蔽系统的 grabber tongue 手势）
//
// hook 依据：iOS 15 SpringBoard 头文件
//   - SBCoverSheetSystemGesturesDelegate  : -gestureRecognizerShouldBegin:（通知中心下拉手势的 delegate）
//   - SBCoverSheetSlidingViewController   : -_handlePresentGesture:（兜底：下拉手势的 target-action）
//   - SBControlCenterController           : -grabberTongue:shouldReceiveTouch: /
//                                           -grabberTongueOrPullEnabled:forGestureRecognizer:（底部上拉）
//
// 所有 SpringBoard 私有类都通过 objc_getClass / objc_msgSend 动态调用，不链接 SpringBoard 框架。

#import <UIKit/UIKit.h>
#import <CoreGraphics/CoreGraphics.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <substrate.h>

// MARK: - SpringBoard 私有类的最小声明（来自 iOS 15.5 头文件转储）

@interface SBCoverSheetPresentationManager : NSObject
+ (id)sharedInstance;
+ (id)sharedInstanceIfExists;
@property(readonly, nonatomic, getter=isPresented) BOOL presented;
@end

@interface SBControlCenterController : NSObject
+ (id)sharedInstance;
+ (id)sharedInstanceIfExists;
- (void)presentAnimated:(BOOL)animated completion:(void (^)(void))completion;
- (void)dismissAnimated:(BOOL)animated completion:(void (^)(void))completion;
@property(readonly, nonatomic, getter=isPresented) BOOL presented;
@property(readonly, nonatomic, getter=isVisible) BOOL visible;
@end

@interface SBCoverSheetSystemGesturesDelegate : NSObject
@property(retain, nonatomic) UIPanGestureRecognizer *presentGestureRecognizer;
- (id)presentGestures;
- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)arg1;
@end

@interface SBCoverSheetSlidingViewController : UIViewController
- (void)_handlePresentGesture:(UIGestureRecognizer *)arg1;
@end

static void TCLog(NSString *format, ...) {
    va_list args;
    va_start(args, format);
    NSString *msg = [[NSString alloc] initWithFormat:format arguments:args];
    va_end(args);
    NSLog(@"[TopCenters] %@", msg);
    // 方便无 syslog 时排查：/var/mobile/Library/Caches/TopCenters.log
    NSString *logPath = @"/var/mobile/Library/Caches/TopCenters.log";
    NSFileManager *fm = [NSFileManager defaultManager];
    if (![fm fileExistsAtPath:logPath]) {
        [fm createFileAtPath:logPath contents:nil attributes:nil];
        [fm setAttributes:@{NSFilePosixPermissions: @0644} ofItemAtPath:logPath error:nil];
    }
    NSFileHandle *fh = [NSFileHandle fileHandleForWritingAtPath:logPath];
    if (fh) {
        [fh seekToEndOfFile];
        NSDateFormatter *df = [[NSDateFormatter alloc] init];
        df.dateFormat = @"HH:mm:ss";
        NSString *line = [NSString stringWithFormat:@"%@ %@\n", [df stringFromDate:[NSDate date]], msg];
        [fh writeData:[line dataUsingEncoding:NSUTF8StringEncoding]];
        [fh closeFile];
    }
}

static void TCForceStatusBarProviderOnExistingVC(void);

%ctor {
    TCLog(@"loaded (constructor) ccOverlayCls=%p statusBarProvCls=%p slideProvCls=%p",
          objc_getClass("CCUIModularControlCenterOverlayViewController"),
          objc_getClass("CCUIOverlayStatusBarPresentationProvider"),
          objc_getClass("CCUIOverlaySlideUpPresentationProvider"));
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TCForceStatusBarProviderOnExistingVC();
    });
#if TC_SELFTEST
    // 自检：SpringBoard 启动 5 秒后程序化弹出一次控制中心，确认私有 API 可用后自动收起。
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        TCLog(@"selftest: coverSheetPresented=%d controlCenterPresented(before)=%d",
              TCCoverSheetIsPresented(), TCControlCenterIsPresented());
        TCPresentControlCenter();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            TCLog(@"selftest: controlCenterPresented(after)=%d", TCControlCenterIsPresented());
            id cc = TCSharedInstanceIfExists("SBControlCenterController", NO);
            if (cc) {
                ((void (*)(id, SEL, BOOL))objc_msgSend)(cc, sel_registerName("dismissAnimated:"), YES);
                TCLog(@"selftest: dismissAnimated called");
            }
        });
    });
#endif
}

// MARK: - 可调参数

// 控制中心区域：屏幕宽度从该比例起往右的部分算作“右上角”。
// 0.60 → 右侧 40%。想更像 iOS 16 的“小区域”可以改到 0.70~0.75。
static const CGFloat kTCControlCenterRegionMinX = 0.60;

// MARK: - 运行时工具

static inline id TCMsgSendObj(id obj, const char *selName, id arg) {
    return ((id (*)(id, SEL, id))objc_msgSend)(obj, sel_registerName(selName), arg);
}

static inline BOOL TCMsgSendBool(id obj, const char *selName) {
    return ((BOOL (*)(id, SEL))objc_msgSend)(obj, sel_registerName(selName));
}

static id TCSharedInstanceIfExists(const char *className, BOOL createIfNeeded) {
    Class cls = objc_getClass(className);
    if (!cls) return nil;
    SEL sel = sel_registerName(createIfNeeded ? "sharedInstance" : "sharedInstanceIfExists");
    if (!class_respondsToSelector(object_getClass(cls), sel)) return nil;
    return ((id (*)(id, SEL))objc_msgSend)(cls, sel);
}

static BOOL TCControlCenterIsPresented(void) {
    id cc = TCSharedInstanceIfExists("SBControlCenterController", NO);
    if (!cc) return NO;
    // @property(readonly, getter=isPresented) BOOL presented;
    return TCMsgSendBool(cc, "isPresented");
}

static BOOL TCCoverSheetIsPresented(void) {
    id pm = TCSharedInstanceIfExists("SBCoverSheetPresentationManager", NO);
    if (!pm) return NO;
    return TCMsgSendBool(pm, "isPresented");
}

// MARK: - 触发控制中心

static NSTimeInterval gTCLastTriggerTime = 0;

static void TCPresentControlCenter(void) {
    id cc = TCSharedInstanceIfExists("SBControlCenterController", YES);
    if (!cc) {
        TCLog(@"SBControlCenterController not found");
        return;
    }
    gTCLastTriggerTime = CACurrentMediaTime();
    TCLog(@"present Control Center (%@)", cc);
    ((void (*)(id, SEL, BOOL, id))objc_msgSend)(cc, sel_registerName("presentAnimated:completion:"), YES, nil);
}

// 判断某次下拉是否应该被劫持为控制中心
static BOOL TCShouldHijackPresentGesture(UIGestureRecognizer *recognizer) {
    if (!recognizer) return NO;
    if (TCControlCenterIsPresented()) return NO;   // 控制中心已经出来了
    if (TCCoverSheetIsPresented()) return NO;      // 锁屏 / 通知中心已展开：维持系统默认

    UIView *view = recognizer.view;
    CGPoint loc = [recognizer locationInView:view];
    CGFloat width = view ? view.bounds.size.width : UIScreen.mainScreen.bounds.size.width;
    if (width <= 0.0) return NO;

    // 只有在“顶部区域”起手才接管（系统下拉手势本身通常就是从顶部开始的，这里再加一层保险）
    CGFloat height = view ? view.bounds.size.height : UIScreen.mainScreen.bounds.size.height;
    CGFloat topLimit = MIN(height * 0.12, 44.0);
    BOOL fromTop = (loc.y <= topLimit);
    BOOL inRight = (loc.x >= width * kTCControlCenterRegionMinX);
    return fromTop && inRight;
}

// MARK: - Hook：通知中心下拉手势的 delegate

%hook SBCoverSheetSystemGesturesDelegate

- (BOOL)gestureRecognizerShouldBegin:(UIGestureRecognizer *)recognizer {
    // 只关心“下拉出 cover sheet”的那个 pan 手势
    UIPanGestureRecognizer *present = [(id)self presentGestureRecognizer];
    BOOL isPresent = (present != nil && recognizer == (UIGestureRecognizer *)present);
    if (!isPresent) {
        id presentGestures = [(id)self presentGestures];
        if (presentGestures &&
            ([presentGestures isKindOfClass:[NSArray class]] || [presentGestures isKindOfClass:[NSSet class]])) {
            isPresent = [presentGestures containsObject:recognizer];
        }
    }
    if (!isPresent) {
        return %orig;
    }

    {
        UIView *v = recognizer.view;
        CGPoint loc = [recognizer locationInView:v];
        TCLog(@"shouldBegin: present rec=%p state=%ld loc=(%.1f,%.1f) vbounds=%@ ccPres=%d csPres=%d",
              recognizer, (long)recognizer.state, loc.x, loc.y,
              v ? NSStringFromCGRect(v.bounds) : @"(nil)",
              TCControlCenterIsPresented(), TCCoverSheetIsPresented());
    }

    if (TCShouldHijackPresentGesture(recognizer)) {
        TCLog(@"shouldBegin: hijack -> CC");
        TCPresentControlCenter();
        return NO;   // 让通知中心的手势识别失败，避免两者同时触发
    }
    return %orig;
}

%end

// MARK: - Hook：下拉手势的 target-action（兜底）

static __weak UIGestureRecognizer *gTCSwallowRecognizer = nil;

%hook SBCoverSheetSlidingViewController

- (void)_handlePresentGesture:(UIGestureRecognizer *)recognizer {
    UIGestureRecognizerState state = recognizer.state;
    {
        UIView *v = recognizer.view;
        CGPoint loc = [recognizer locationInView:v];
        TCLog(@"handlePresent: rec=%p state=%ld loc=(%.1f,%.1f) vbounds=%@ ccPres=%d csPres=%d swallow=%d",
              recognizer, (long)state, loc.x, loc.y,
              v ? NSStringFromCGRect(v.bounds) : @"(nil)",
              TCControlCenterIsPresented(), TCCoverSheetIsPresented(), (gTCSwallowRecognizer == recognizer));
    }

    if (gTCSwallowRecognizer == recognizer) {
        if (state == UIGestureRecognizerStateEnded ||
            state == UIGestureRecognizerStateCancelled ||
            state == UIGestureRecognizerStateFailed ||
            state == UIGestureRecognizerStatePossible) {
            gTCSwallowRecognizer = nil;
        }
        return;   // 这次手势已被接管，吞掉后续回调
    }

    if (state == UIGestureRecognizerStateBegan) {
        if (CACurrentMediaTime() - gTCLastTriggerTime < 0.5) {
            // delegate 的 shouldBegin 那一路刚刚已经触发过了
            gTCSwallowRecognizer = recognizer;
            return;
        }
        if (TCShouldHijackPresentGesture(recognizer)) {
            gTCSwallowRecognizer = recognizer;
            TCPresentControlCenter();
            // 取消这次下拉手势，让它不要再驱动通知中心
            recognizer.enabled = NO;
            recognizer.enabled = YES;
            if (recognizer.state == UIGestureRecognizerStatePossible) {
                gTCSwallowRecognizer = nil;
            }
            return;
        }
    }

    %orig;
}

%end

// MARK: - Hook：把控制中心的呈现方式改成“从顶部下来”（刘海机型用的 status bar 风格）
// iOS 15 的 CCUIModularControlCenterOverlayViewController 自带两种 presentation provider：
//   · CCUIOverlaySlideUpPresentationProvider      — Touch ID 机型默认（从底部滑上来）
//   · CCUIOverlayStatusBarPresentationProvider    — Face ID 机型默认（随状态栏 / 顶部下拉展开）
// 系统通过 +_presentationProviderForDevice 里读取 CCSControlCenterDefaults.presentationGesture 来选择，
// 我们直接把返回值强制换成 StatusBar 版本。

@interface CCUIModularControlCenterOverlayViewController : UIViewController
+ (id)_presentationProviderForDevice;
- (void)setOverlayStatusBarHidden:(BOOL)hidden;
@end

static __weak id gTCStatusBarOverlayVC = nil;
static BOOL gTCPendingHostStatusBarReveal = NO;
static void TCApplyPendingHostStatusBarReveal(void);

static BOOL TCCControlCenterOnScreen(void) {
    id cc = TCSharedInstanceIfExists("SBControlCenterController", NO);
    if (!cc) return NO;
    SEL sel = sel_registerName("isPresentedOrDismissing");
    if ([cc respondsToSelector:sel]) {
        return ((BOOL (*)(id, SEL))objc_msgSend)(cc, sel);
    }
    return TCControlCenterIsPresented();
}

static void TCApplyPendingHostStatusBarReveal(void) {
    if (!gTCPendingHostStatusBarReveal) return;
    if (TCCControlCenterOnScreen()) {
        // 收起动画还没结束，等下一帧再检查
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.1 * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            TCApplyPendingHostStatusBarReveal();
        });
        return;
    }
    gTCPendingHostStatusBarReveal = NO;
    id vc = gTCStatusBarOverlayVC;
    if (vc) {
        TCLog(@"CC off-screen -> now show host status bar (setOverlayStatusBarHidden:YES)");
        ((void (*)(id, SEL, BOOL))objc_msgSend)(vc, sel_registerName("setOverlayStatusBarHidden:"), YES);
    }
}

%hook CCUIModularControlCenterOverlayViewController

+ (id)_presentationProviderForDevice {
    Class cls = objc_getClass("CCUIOverlayStatusBarPresentationProvider");
    if (cls) {
        id p = [[cls alloc] init];
        TCLog(@"_presentationProviderForDevice -> forced %@", NSStringFromClass(cls));
        return p;
    }
    TCLog(@"_presentationProviderForDevice: StatusBar provider class NOT found, fallback");
    return %orig;
}

- (id)_initWithSystemAgent:(id)agent presentationProvider:(id)provider {
    id vc = %orig;
    TCLog(@"_initWithSystemAgent:presentationProvider: provider=%@ vc=%@",
          NSStringFromClass([provider class]), vc);
    return vc;
}

// 无刘海机型上 CC 自绘状态栏和系统状态栏布局不同，收起瞬间两套同时可见会重叠。
// · hidden == NO（展开开始）：走原逻辑 —— 隐藏系统状态栏、显示 CC 自绘状态栏
// · hidden == YES（收起开始）：此时先不让系统状态栏出来，等 CC 完全离屏后再切回系统状态栏
- (void)setOverlayStatusBarHidden:(BOOL)hidden {
    if (hidden == YES) {
        if (TCCControlCenterOnScreen()) {
            gTCPendingHostStatusBarReveal = YES;
            gTCStatusBarOverlayVC = self;
            TCLog(@"setOverlayStatusBarHidden:YES deferred until CC is off-screen");
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)),
                           dispatch_get_main_queue(), ^{
                TCApplyPendingHostStatusBarReveal();
            });
            return;
        }
        gTCPendingHostStatusBarReveal = NO;
        TCLog(@"setOverlayStatusBarHidden:YES -> orig (CC off-screen)");
        %orig(YES);
        return;
    }
    gTCPendingHostStatusBarReveal = NO;
    TCLog(@"setOverlayStatusBarHidden:NO -> orig (CC presenting/presented)");
    %orig(NO);
}

%end

// 兜底：如果 overlay VC 在我们的 hook 安装之前就已经被创建，把它的 _presentationProvider 换掉
static void TCForceStatusBarProviderOnExistingVC(void) {
    Class provCls = objc_getClass("CCUIOverlayStatusBarPresentationProvider");
    if (!provCls) {
        TCLog(@"swap-check: CCUIOverlayStatusBarPresentationProvider class missing");
        return;
    }
    id cc = TCSharedInstanceIfExists("SBControlCenterController", NO);
    if (!cc) {
        TCLog(@"swap-check: SBControlCenterController not created yet (hook will handle)");
        return;
    }
    id vc = [cc valueForKey:@"viewController"];
    if (!vc) {
        TCLog(@"swap-check: viewController nil (hook will handle)");
        return;
    }
    id oldProv = [vc valueForKey:@"presentationProvider"];
    TCLog(@"swap-check: vc=%p oldProvider=%@", vc, oldProv ? NSStringFromClass([oldProv class]) : @"(nil)");
    if (oldProv && [oldProv isKindOfClass:provCls]) {
        TCLog(@"swap-check: already StatusBar provider");
        return;
    }
    id newProv = [[provCls alloc] init];
    [newProv setValue:vc forKey:@"metricsProvider"];
    [newProv setValue:vc forKey:@"viewProvider"];
    [vc setValue:newProv forKey:@"presentationProvider"];
    TCLog(@"swap-check: swapped to %@", newProv);
}

// MARK: - Hook：屏蔽底部上拉控制中心（grabber tongue）

%hook SBControlCenterController

// 底部边缘的抓起手势不接收触摸 → 从底部上拉不再弹出控制中心
- (BOOL)grabberTongue:(id)tongue shouldReceiveTouch:(id)touch {
    return NO;
}

- (BOOL)grabberTongueOrPullEnabled:(id)tongue forGestureRecognizer:(id)recognizer {
    return NO;
}

// 仅用于观察：确认系统状态栏没有被 CC 请求隐藏
- (void)controlCenterViewController:(id)vc wantsHostStatusBarHidden:(BOOL)hidden {
    TCLog(@"wantsHostStatusBarHidden:%d", hidden);
    %orig;
}

%end