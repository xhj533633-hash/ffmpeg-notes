#import "RootViewController.h"
#import <QuartzCore/QuartzCore.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

static NSString * const kStoreKeyV1 = @"ffmpeg_operations_v1";
static NSString * const kStoreKeyV2 = @"ffmpeg_operations_pages_v2";
static NSString * const kStoreKeyV3 = @"ffmpeg_tabs_v3";
static NSString * const kLastPageKey = @"ffmpeg_notes_last_page";
static NSString * const kLastTabKey = @"ffmpeg_notes_last_tab";
static NSString * const kSyncBookmarkKey = @"ffmpeg_sync_bookmark";
static NSString * const kSyncIsFolderKey = @"ffmpeg_sync_is_folder";
static NSString * const kUpdatedAtKey = @"ffmpeg_tabs_updated_at";
static NSString * const kSyncFileName = @"FFmpegNotes.json";
static NSString * const kRecoveredV2Key = @"ffmpeg_recovered_from_v2";
static const CGFloat kCardHeight = 143.0;
static const CGFloat kCodeHeight = 80.0;
static const CGFloat kTabBarHeight = 60.0;

@interface RootViewController () <UITextFieldDelegate, UITextViewDelegate, UIContextMenuInteractionDelegate, UIDocumentPickerDelegate, UIGestureRecognizerDelegate, UIScrollViewDelegate>
@property (strong, nonatomic) UIScrollView *scrollView;
@property (strong, nonatomic) UIView *tabBar;
@property (strong, nonatomic) UIScrollView *tabScroll;
@property (strong, nonatomic) UIVisualEffectView *glassContainer;
@property (strong, nonatomic) UIVisualEffectView *capsuleGlass;
@property (strong, nonatomic) UIVisualEffectView *pillGlass;
@property (assign, nonatomic) BOOL pillAnimating;
@property (strong, nonatomic) NSMutableArray<NSMutableDictionary *> *tabs;
@property (assign, nonatomic) NSInteger tab;
@property (assign, nonatomic) CGFloat lastWidth;
@property (assign, nonatomic) BOOL keyboardUp;
@property (assign, nonatomic) BOOL applyingRemote;
@property (assign, nonatomic) BOOL dataLoaded;
@property (strong, nonatomic) NSError *lastBookmarkError;
@property (assign, nonatomic) NSInteger syncPickerMode; // 1 = export, 2 = import
@property (assign, nonatomic) BOOL didInitialPull;
@property (strong, nonatomic) dispatch_queue_t syncQueue;
@property (strong, nonatomic) NSMutableArray<UIView *> *cardViews;
@property (weak, nonatomic) UIView *draggingCard;
@property (assign, nonatomic) NSInteger draggingIndex;
@property (assign, nonatomic) CGFloat dragGrabOffsetY;
@property (assign, nonatomic) CGPoint dragTouchInView;
@property (strong, nonatomic) NSTimer *dragScrollTimer;
@end

@implementation RootViewController

- (UIColor *)pageBackgroundColor {
    if (@available(iOS 13.0, *)) {
        return [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithRed:0.106 green:0.114 blue:0.098 alpha:1.0];
            }
            return [UIColor colorWithRed:0.949 green:0.949 blue:0.969 alpha:1.0]; // #F2F2F7, Safari-style (v2.9, matched to iPass)
        }];
    }
    return [UIColor colorWithRed:0.949 green:0.949 blue:0.969 alpha:1.0];
}

- (UIColor *)tabBarBackgroundColor {
    // transparent now; the white capsule inside carries the bar (v2.9, matched to iPass)
    return [UIColor clearColor];
}

- (UIColor *)copyGreenColor {
    return [UIColor colorWithRed:0.082 green:0.451 blue:0.278 alpha:1.0]; // #157347
}

- (UIColor *)capsuleColor {
    if (@available(iOS 13.0, *)) {
        return [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithRed:0.16 green:0.16 blue:0.17 alpha:1.0];
            }
            return [UIColor whiteColor];
        }];
    }
    return [UIColor whiteColor];
}

- (UIColor *)selectedTabPillColor {
    if (@available(iOS 13.0, *)) {
        return [UIColor colorWithDynamicProvider:^UIColor * _Nonnull(UITraitCollection * _Nonnull tc) {
            if (tc.userInterfaceStyle == UIUserInterfaceStyleDark) {
                return [UIColor colorWithWhite:1.0 alpha:0.14];
            }
            return [UIColor colorWithRed:0.890 green:0.890 blue:0.902 alpha:1.0]; // #E3E3E6
        }];
    }
    return [UIColor colorWithRed:0.890 green:0.890 blue:0.902 alpha:1.0];
}


#pragma mark - Liquid Glass (v3.4)

// Native glass via runtime reflection: UIGlassEffect / UIGlassContainerEffect
// exist on iOS 26+ (cloud build uses the official SDK so they render natively);
// older systems fall back to ultra-thin material. No fake tint/border/highlight
// is layered on top — that kills the refraction (TextMark v5.16 lesson).
- (UIVisualEffectView *)glassViewWithRadius:(CGFloat)radius interactive:(BOOL)interactive {
    UIVisualEffect *effect = nil;
    Class glassCls = NSClassFromString(@"UIGlassEffect");
    if (glassCls && !UIAccessibilityIsReduceTransparencyEnabled()) {
        id glass = [[glassCls alloc] init];
        [glass setValue:@0 forKey:@"style"]; // 0 = regular
        [glass setValue:@(interactive) forKey:@"interactive"];
        [glass setValue:[UIColor colorWithWhite:1 alpha:0.06] forKey:@"tintColor"];
        effect = glass;
    } else if (UIAccessibilityIsReduceTransparencyEnabled()) {
        UIVisualEffectView *solid = [[UIVisualEffectView alloc] initWithEffect:nil];
        solid.backgroundColor = [self capsuleColor];
        solid.layer.cornerRadius = radius;
        solid.layer.cornerCurve = kCACornerCurveContinuous;
        solid.clipsToBounds = YES;
        return solid;
    } else {
        effect = [UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemUltraThinMaterial];
    }
    UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:effect];
    v.layer.cornerRadius = radius;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.clipsToBounds = YES;
    v.userInteractionEnabled = NO;
    return v;
}

- (UIVisualEffectView *)glassContainerViewWithRadius:(CGFloat)radius {
    Class containerCls = NSClassFromString(@"UIGlassContainerEffect");
    UIVisualEffect *effect = nil;
    if (containerCls && !UIAccessibilityIsReduceTransparencyEnabled()) {
        id container = [[containerCls alloc] init];
        [container setValue:@16.0 forKey:@"spacing"]; // merge distance for capsule + pill
        effect = container;
    }
    UIVisualEffectView *v = [[UIVisualEffectView alloc] initWithEffect:effect];
    v.layer.cornerRadius = radius;
    v.layer.cornerCurve = kCACornerCurveContinuous;
    v.clipsToBounds = YES;
    v.userInteractionEnabled = NO;
    // weak shadow only; the glass edge itself carries the shape
    v.layer.shadowColor = [UIColor blackColor].CGColor;
    v.layer.shadowOpacity = 0.08;
    v.layer.shadowRadius = 8;
    v.layer.shadowOffset = CGSizeMake(0, 2);
    return v;
}

// Pill lives in the glass container (so it morphs/fuses with the capsule);
// its frame tracks the selected tab button's visible position.
- (void)updatePillFrameAnimated:(BOOL)animated {
    if (!self.pillGlass) { return; }
    UIButton *selectedBtn = nil;
    for (UIView *sub in self.tabScroll.subviews) {
        if ([sub isKindOfClass:[UIButton class]] && sub.tag == self.tab) { selectedBtn = (UIButton *)sub; break; }
    }
    if (!selectedBtn) { self.pillGlass.hidden = YES; return; }
    self.pillGlass.hidden = NO;
    CGRect f = selectedBtn.frame;
    f.origin.x -= self.tabScroll.contentOffset.x;
    self.pillGlass.layer.cornerRadius = f.size.height / 2.0;
    if (animated && !UIAccessibilityIsReduceMotionEnabled()) {
        self.pillAnimating = YES;
        [UIView animateWithDuration:0.45
                              delay:0
             usingSpringWithDamping:0.82
              initialSpringVelocity:0.6
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:^{ self.pillGlass.frame = f; }
                         completion:^(BOOL finished) { self.pillAnimating = NO; [self updatePillFrameAnimated:NO]; }];
    } else {
        self.pillGlass.frame = f;
    }
}

- (void)scrollViewDidScroll:(UIScrollView *)scrollView {
    if (scrollView == self.tabScroll && !self.pillAnimating) {
        [self updatePillFrameAnimated:NO];
    }
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"FFmpeg 快捷操作";
    self.view.backgroundColor = [self pageBackgroundColor];

    [self loadTabs];

    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                             target:self
                             action:@selector(onAdd)];

    // sync feature removed in v2.8 at the user's request: no sync button,
    // no file import/export, no "open in" handling. The sync code below is
    // disconnected and unreachable; local tabs data is untouched.
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(onAppBecameActive)
                                                 name:UIApplicationDidBecomeActiveNotification
                                               object:nil];

    // ---- top tab bar (Telegram-folder style) ----
    self.tabBar = [[UIView alloc] init];
    self.tabBar.backgroundColor = [self tabBarBackgroundColor];
    [self.view addSubview:self.tabBar];

    UIView *hairline = [[UIView alloc] init];
    hairline.backgroundColor = [UIColor separatorColor];
    hairline.tag = 7001;
    hairline.hidden = YES;
    [self.tabBar addSubview:hairline];

    // Liquid Glass capsule carrying the tabs (v3.4): container + capsule
    // glass + selection pill glass morph together natively on iOS 26+.
    // Tabs are user-created/dynamic, so no UITabBar — scrolling capsule stays.
    self.glassContainer = [self glassContainerViewWithRadius:(kTabBarHeight - 14) / 2.0];
    [self.tabBar addSubview:self.glassContainer];
    self.capsuleGlass = [self glassViewWithRadius:(kTabBarHeight - 14) / 2.0 interactive:YES];
    [self.glassContainer.contentView addSubview:self.capsuleGlass];
    self.pillGlass = [self glassViewWithRadius:17 interactive:YES];
    [self.glassContainer.contentView addSubview:self.pillGlass];

    self.tabScroll = [[UIScrollView alloc] init];
    self.tabScroll.clipsToBounds = YES;
    self.tabScroll.showsHorizontalScrollIndicator = NO;
    self.tabScroll.showsVerticalScrollIndicator = NO;
    self.tabScroll.alwaysBounceHorizontal = YES;
    self.tabScroll.delegate = self;
    self.tabScroll.backgroundColor = [UIColor clearColor];
    [self.tabBar addSubview:self.tabScroll];

    // no visible "+ 新标签" button (removed v3.1): creating a tab lives in
    // the long-press menu on any tab — and, since v3.2, long-pressing the
    // bar's blank area pops the same entry up too
    UILongPressGestureRecognizer *barLong = [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                                                          action:@selector(onTabBarLongPress:)];
    barLong.minimumPressDuration = 0.4;
    barLong.delegate = self;
    [self.tabBar addGestureRecognizer:barLong];

    // ---- main list ----
    self.scrollView = [[UIScrollView alloc] init];
    self.scrollView.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever;
    self.scrollView.keyboardDismissMode = UIScrollViewKeyboardDismissModeOnDrag;
    self.scrollView.alwaysBounceVertical = YES;
    [self.view addSubview:self.scrollView];

    // ---- keyboard ----
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillShow:)
                                                 name:UIKeyboardWillShowNotification
                                               object:nil];
    [[NSNotificationCenter defaultCenter] addObserver:self
                                             selector:@selector(keyboardWillHide:)
                                                 name:UIKeyboardWillHideNotification
                                               object:nil];
}

- (void)dealloc {
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGFloat w = self.view.bounds.size.width;
    CGFloat h = self.view.bounds.size.height;
    CGFloat top = 0;
    if (@available(iOS 11.0, *)) {
        top = self.view.safeAreaInsets.top;
    }

    self.tabBar.frame = CGRectMake(0, top, w, kTabBarHeight);
    CGRect capsuleFrame = CGRectMake(12, 7, w - 24, kTabBarHeight - 14);
    self.glassContainer.frame = capsuleFrame;
    self.glassContainer.layer.cornerRadius = capsuleFrame.size.height / 2.0;
    self.capsuleGlass.frame = self.glassContainer.bounds;
    self.capsuleGlass.layer.cornerRadius = capsuleFrame.size.height / 2.0;
    self.tabScroll.frame = capsuleFrame;
    self.tabScroll.layer.cornerRadius = capsuleFrame.size.height / 2.0;
    UIView *hairline = [self.tabBar viewWithTag:7001];
    hairline.frame = CGRectMake(0, kTabBarHeight - 0.5, w, 0.5);

    // list extends under the glass capsule; inset keeps the first card clear
    // at rest while scrolling content peeks through the glass (HIG layering)
    self.scrollView.frame = CGRectMake(0, top, w, h - top);
    if (!self.keyboardUp) {
        CGFloat bottomSafe = 0;
        if (@available(iOS 11.0, *)) { bottomSafe = self.view.safeAreaInsets.bottom; }
        UIEdgeInsets insets = UIEdgeInsetsMake(kTabBarHeight, 0, 18.0 + bottomSafe, 0);
        self.scrollView.contentInset = insets;
        self.scrollView.scrollIndicatorInsets = insets;
    }
    [self.view bringSubviewToFront:self.tabBar];

    if (fabs(w - self.lastWidth) > 0.5) {
        self.lastWidth = w;
        [self rebuildTabs];
        [self rebuildCards];
    }
}

#pragma mark - Data (tabs v3, migrated from pages v2 / flat v1)

- (NSMutableDictionary *)sanitizedItem:(id)entry {
    if (![entry isKindOfClass:[NSDictionary class]]) { return nil; }
    NSMutableDictionary *d = [entry mutableCopy];
    if (![d[@"name"] isKindOfClass:[NSString class]]) d[@"name"] = @"";
    if (![d[@"code"] isKindOfClass:[NSString class]]) d[@"code"] = @"";
    return d;
}

- (NSMutableDictionary *)makeTabWithName:(NSString *)name items:(NSMutableArray *)items {
    return [@{@"name": name ?: @"", @"items": items ?: [NSMutableArray array]} mutableCopy];
}

- (void)loadTabs {
    self.tabs = [NSMutableArray array];
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];

    NSArray *savedTabs = [defaults arrayForKey:kStoreKeyV3];
    if ([savedTabs isKindOfClass:[NSArray class]] && savedTabs.count > 0) {
        for (id tabEntry in savedTabs) {
            if (![tabEntry isKindOfClass:[NSDictionary class]]) { continue; }
            NSString *name = [tabEntry[@"name"] isKindOfClass:[NSString class]] ? tabEntry[@"name"] : @"";
            NSMutableArray *items = [NSMutableArray array];
            if ([tabEntry[@"items"] isKindOfClass:[NSArray class]]) {
                for (id entry in tabEntry[@"items"]) {
                    NSMutableDictionary *d = [self sanitizedItem:entry];
                    if (d) { [items addObject:d]; }
                }
            }
            [self.tabs addObject:[self makeTabWithName:name items:items]];
        }
    } else {
        NSArray *savedPages = [defaults arrayForKey:kStoreKeyV2];
        if ([savedPages isKindOfClass:[NSArray class]] && savedPages.count > 0) {
            // each old page becomes a tab named 第N页; the user can rename it
            NSInteger n = 1;
            for (id pageEntry in savedPages) {
                if (![pageEntry isKindOfClass:[NSArray class]]) { continue; }
                NSMutableArray *items = [NSMutableArray array];
                for (id entry in pageEntry) {
                    NSMutableDictionary *d = [self sanitizedItem:entry];
                    if (d) { [items addObject:d]; }
                }
                NSString *name = [NSString stringWithFormat:@"第%ld页", (long)n++];
                [self.tabs addObject:[self makeTabWithName:name items:items]];
            }
        } else {
            // oldest flat list: everything into one tab
            NSMutableArray *items = [NSMutableArray array];
            NSArray *savedFlat = [defaults arrayForKey:kStoreKeyV1];
            for (id entry in savedFlat) {
                NSMutableDictionary *d = [self sanitizedItem:entry];
                if (d) { [items addObject:d]; }
            }
            [self.tabs addObject:[self makeTabWithName:@"常用" items:items]];
        }
        [self saveTabs];
    }

    // one-time disaster recovery: if the current tabs are completely empty
    // (e.g. an empty sync file overwrote them) but the pre-tabs v2 pages still
    // hold operations, restore from those pages once
    if ([self totalItemCountInTabs:self.tabs] == 0 && ![defaults boolForKey:kRecoveredV2Key]) {
        NSArray *savedPages = [defaults arrayForKey:kStoreKeyV2];
        NSInteger v2Total = 0;
        if ([savedPages isKindOfClass:[NSArray class]]) {
            for (id pageEntry in savedPages) {
                if ([pageEntry isKindOfClass:[NSArray class]]) { v2Total += (NSInteger)[(NSArray *)pageEntry count]; }
            }
        }
        if (v2Total > 0) {
            NSMutableArray *restored = [NSMutableArray array];
            NSInteger n = 1;
            for (id pageEntry in savedPages) {
                if (![pageEntry isKindOfClass:[NSArray class]]) { continue; }
                NSMutableArray *items = [NSMutableArray array];
                for (id entry in pageEntry) {
                    NSMutableDictionary *d = [self sanitizedItem:entry];
                    if (d) { [items addObject:d]; }
                }
                [restored addObject:[self makeTabWithName:[NSString stringWithFormat:@"第%ld页", (long)n++] items:items]];
            }
            if (restored.count > 0) {
                self.tabs = restored;
                [defaults setBool:YES forKey:kRecoveredV2Key];
                [self saveTabs];
            }
        }
    }

    if (self.tabs.count == 0) {
        [self.tabs addObject:[self makeTabWithName:@"常用" items:[NSMutableArray array]]];
        [self saveTabs];
    }

    NSInteger last = [defaults integerForKey:kLastTabKey];
    if (![defaults objectForKey:kLastTabKey]) {
        last = [defaults integerForKey:kLastPageKey];
    }
    self.tab = MAX(0, MIN(last, (NSInteger)self.tabs.count - 1));
    self.dataLoaded = YES;
}

- (NSInteger)totalItemCountInTabs:(NSArray *)tabs {
    NSInteger total = 0;
    for (id tabEntry in tabs) {
        if ([tabEntry isKindOfClass:[NSDictionary class]] && [tabEntry[@"items"] isKindOfClass:[NSArray class]]) {
            total += (NSInteger)[tabEntry[@"items"] count];
        }
    }
    return total;
}

- (void)saveTabs {
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:self.tabs forKey:kStoreKeyV3];
    // only stamp a sync time once real data is loaded and changed by the user;
    // a fresh install must not claim "now" or it would outrank the other phone's file
    if (!self.applyingRemote && self.dataLoaded) {
        [defaults setDouble:[[NSDate date] timeIntervalSince1970] forKey:kUpdatedAtKey];
    }
}

- (double)localUpdatedAt {
    return [[NSUserDefaults standardUserDefaults] doubleForKey:kUpdatedAtKey];
}

- (void)saveLastTab {
    [[NSUserDefaults standardUserDefaults] setInteger:self.tab forKey:kLastTabKey];
}

- (NSMutableArray<NSMutableDictionary *> *)currentItems {
    if (self.tab < 0 || self.tab >= (NSInteger)self.tabs.count) {
        return [NSMutableArray array];
    }
    NSMutableArray *items = self.tabs[self.tab][@"items"];
    if (![items isKindOfClass:[NSMutableArray class]]) {
        items = [items mutableCopy];
        self.tabs[self.tab][@"items"] = items;
    }
    return items;
}

- (NSString *)tabNameAtIndex:(NSInteger)index {
    NSString *name = self.tabs[index][@"name"];
    return name.length > 0 ? name : @"未命名";
}

#pragma mark - iCloud Drive file sync

- (BOOL)syncConfigured {
    return [[NSUserDefaults standardUserDefaults] dataForKey:kSyncBookmarkKey] != nil;
}

- (void)refreshSyncButton {
    UIBarButtonItem *btn = [[UIBarButtonItem alloc] initWithTitle:@"同步"
                                                            style:UIBarButtonItemStylePlain
                                                           target:self
                                                           action:@selector(onSyncTap)];
    btn.tintColor = [self copyGreenColor];
    self.navigationItem.leftBarButtonItem = btn;
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    self.didInitialPull = YES;
}

- (void)onAppBecameActive {
    // sync is manual since v2.6 (iOS revokes stored file access for
    // re-signed apps), so nothing happens automatically here
}

- (void)showSyncMessage:(NSString *)message {
    [self presentSyncMessage:message attempts:0];
}

- (void)presentSyncMessage:(NSString *)message attempts:(NSInteger)attempts {
    // never present on top of a view controller that is still dismissing
    // (e.g. the document picker right after a folder was picked)
    if (self.presentedViewController && attempts < 6) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.35 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self presentSyncMessage:message attempts:attempts + 1];
        });
        return;
    }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"iCloud Drive 同步"
                                                                   message:message
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)onSyncTap {
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"手动同步"
                                                                   message:@"在一台手机导出成 FFmpegNotes.json（存 iCloud 云盘或隔空投送都行），另一台手机再导入。每次当场选文件、当场读写，不保存通行证——自签 App 重装后系统会作废存下的文件权限，自动同步在这种环境下靠不住。"
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"发送数据（隔空投送 / 分享）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self presentSyncShareSheet];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"导出本机数据（存成文件）" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self presentSyncExportPicker];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"从文件导入数据" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self presentSyncOpenFilePicker];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.barButtonItem = self.navigationItem.leftBarButtonItem;
    [self presentViewController:sheet animated:YES completion:nil];
}

- (NSData *)currentSyncPayloadData {
    if ([self localUpdatedAt] <= 0) {
        [[NSUserDefaults standardUserDefaults] setDouble:[[NSDate date] timeIntervalSince1970] forKey:kUpdatedAtKey];
    }
    double stamp = [self localUpdatedAt];
    NSData *tabsData = [NSJSONSerialization dataWithJSONObject:self.tabs options:0 error:nil];
    NSArray *tabsSnapshot = tabsData ? [NSJSONSerialization JSONObjectWithData:tabsData options:0 error:nil] : @[];
    NSDictionary *payload = @{@"format": @3, @"updatedAt": @(stamp), @"tabs": tabsSnapshot ?: @[]};
    return [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingPrettyPrinted error:nil];
}

// send the data file straight to the other phone via the share sheet
// (AirDrop etc.); the receiving phone opens it in this app, which imports it
- (void)presentSyncShareSheet {
    NSData *data = [self currentSyncPayloadData];
    if (!data) {
        [self showSyncMessage:@"本机数据打包失败，先随便改动一条操作再试。"];
        return;
    }
    NSURL *tempURL = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:kSyncFileName]];
    [[NSFileManager defaultManager] removeItemAtURL:tempURL error:nil];
    if (![data writeToURL:tempURL options:NSDataWritingAtomic error:nil]) {
        [self showSyncMessage:@"临时同步文件写不出来，重启 App 再试。"];
        return;
    }
    UIActivityViewController *activity = [[UIActivityViewController alloc] initWithActivityItems:@[tempURL] applicationActivities:nil];
    activity.popoverPresentationController.barButtonItem = self.navigationItem.leftBarButtonItem;
    [self presentViewController:activity animated:YES completion:nil];
}

- (void)presentSyncExportPicker {
    // first device: export a fresh FFmpegNotes.json into iCloud Drive.
    // The system save dialog ("存储") is unambiguous, unlike folder picking,
    // where tapping a folder only navigates into it and "打开" can no-op.
    NSData *data = [self currentSyncPayloadData];
    if (!data) {
        [self showSyncMessage:@"本机数据打包失败，先随便改动一条操作再试。"];
        return;
    }
    NSURL *tempURL = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:kSyncFileName]];
    [[NSFileManager defaultManager] removeItemAtURL:tempURL error:nil];
    if (![data writeToURL:tempURL options:NSDataWritingAtomic error:nil]) {
        [self showSyncMessage:@"临时同步文件写不出来，重启 App 再试。"];
        return;
    }
    self.syncPickerMode = 1;
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForExportingURLs:@[tempURL] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)presentSyncOpenFilePicker {
    // second device (or re-link): pick the existing FFmpegNotes.json file itself
    self.syncPickerMode = 2;
    UTType *jsonType = [UTType typeWithIdentifier:@"public.json"];
    UTType *dataType = [UTType typeWithIdentifier:@"public.data"];
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[jsonType, dataType] asCopy:NO];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    NSURL *picked = urls.firstObject;
    if (!picked) { return; }
    if (self.syncPickerMode == 1) {
        // export: the system has already copied our data file to the picked
        // destination. No bookmark is stored any more: iOS hands re-signed
        // apps a "you don't have permission" error when they try to reuse a
        // saved file bookmark, which is what kept breaking automatic sync.
        [self showSyncMessage:@"已把本机数据存到所选位置。\n另一台手机：打开 App → 同步 → 从文件导入数据 → 选这个 FFmpegNotes.json。"];
        return;
    }
    [self importFromPickedURL:picked];
}

- (void)applyRemoteTabs:(NSMutableArray *)remoteTabs stamp:(double)stamp {
    self.applyingRemote = YES;
    self.tabs = remoteTabs;
    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    [defaults setObject:self.tabs forKey:kStoreKeyV3];
    [defaults setDouble:stamp forKey:kUpdatedAtKey];
    self.applyingRemote = NO;
    if (self.tab >= (NSInteger)self.tabs.count) {
        self.tab = (NSInteger)self.tabs.count - 1;
    }
    [self saveLastTab];
    [self rebuildTabs];
    [self rebuildCards];
}

// manual import: read the file the user just picked (live picker access),
// waiting a while if iCloud has not downloaded it to this device yet
- (void)importFromPickedURL:(NSURL *)picked {
    dispatch_async(self.syncQueue, ^{
        BOOL scoped = [picked startAccessingSecurityScopedResource];
        NSFileManager *fm = [NSFileManager defaultManager];
        BOOL exists = [fm fileExistsAtPath:picked.path];
        if (!exists) {
            [fm startDownloadingUbiquitousItemAtURL:picked error:nil];
            for (NSInteger i = 0; i < 20 && !exists; i++) {
                [NSThread sleepForTimeInterval:1.0];
                exists = [fm fileExistsAtPath:picked.path];
            }
        }
        if (!exists) {
            if (scoped) { [picked stopAccessingSecurityScopedResource]; }
            dispatch_async(dispatch_get_main_queue(), ^{
                [self showSyncMessage:@"文件还没下载到这台手机。先在「文件」App 里点一下那个 FFmpegNotes.json，等它下载完再导入一次；或者用隔空投送把文件发过来（本地文件不用等下载）。"];
            });
            return;
        }
        NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
        NSError *coordError = nil;
        __block NSData *data = nil;
        __block NSError *readError = nil;
        [coordinator coordinateReadingItemAtURL:picked options:0 error:&coordError byAccessor:^(NSURL * _Nonnull newURL) {
            data = [NSData dataWithContentsOfURL:newURL options:0 error:&readError];
        }];
        if (scoped) { [picked stopAccessingSecurityScopedResource]; }
        if (data && [picked.path containsString:@"/Inbox/"]) {
            // our own copy delivered via "Open in": clean it up after reading
            [fm removeItemAtURL:picked error:nil];
        }
        if (!data) {
            NSError *err = readError ?: coordError;
            dispatch_async(dispatch_get_main_queue(), ^{
                [self showSyncMessage:[NSString stringWithFormat:@"文件读不出来（%@）。", err.localizedDescription ?: @"未知错误"]];
            });
            return;
        }
        NSDictionary *payload = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        NSMutableArray *remoteTabs = nil;
        double remoteStamp = 0;
        if ([payload isKindOfClass:[NSDictionary class]]) {
            remoteStamp = [payload[@"updatedAt"] doubleValue];
            remoteTabs = [self sanitizedTabsFromArray:payload[@"tabs"]];
        }
        NSInteger remoteTotal = remoteTabs ? [self totalItemCountInTabs:remoteTabs] : 0;
        if (!remoteTabs || remoteTotal == 0) {
            dispatch_async(dispatch_get_main_queue(), ^{
                [self showSyncMessage:@"这个文件里没有数据，可能是空文件或选错文件了。"];
            });
            return;
        }
        NSInteger localTotal = [self totalItemCountInTabs:self.tabs];
        double localStamp = [self localUpdatedAt];
        dispatch_async(dispatch_get_main_queue(), ^{
            if (localTotal == 0 || remoteStamp >= localStamp - 0.5) {
                [self applyRemoteTabs:remoteTabs stamp:remoteStamp];
                [self showSyncMessage:[NSString stringWithFormat:@"导入完成：%ld 个标签，%ld 条操作。", (long)remoteTabs.count, (long)remoteTotal]];
            } else {
                UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"文件里的数据比较旧"
                                                                               message:[NSString stringWithFormat:@"文件：%ld 个标签，%ld 条操作（%@）\n本机：%ld 条操作（%@）\n要用文件里的数据覆盖本机吗？", (long)remoteTabs.count, (long)remoteTotal, [self stampString:remoteStamp], (long)localTotal, [self stampString:localStamp]]
                                                                        preferredStyle:UIAlertControllerStyleAlert];
                [alert addAction:[UIAlertAction actionWithTitle:@"用文件覆盖本机" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
                    [self applyRemoteTabs:remoteTabs stamp:remoteStamp];
                    [self showSyncMessage:@"已按文件内容更新本机。"];
                }]];
                [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
                [self presentViewController:alert animated:YES completion:nil];
            }
        });
    });
}

- (BOOL)resolveContainerURL:(NSURL **)outContainer fileURL:(NSURL **)outFile {
    NSData *bookmark = [[NSUserDefaults standardUserDefaults] dataForKey:kSyncBookmarkKey];
    if (!bookmark) { return NO; }
    BOOL stale = NO;
    NSError *error = nil;
    NSURL *container = [NSURL URLByResolvingBookmarkData:bookmark
                                                   options:0
                                             relativeToURL:nil
                                       bookmarkDataIsStale:&stale
                                                     error:&error];
    if (!container) {
        self.lastBookmarkError = error;
        return NO;
    }
    self.lastBookmarkError = nil;
    if (stale) {
        BOOL scoped = [container startAccessingSecurityScopedResource];
        NSData *fresh = [container bookmarkDataWithOptions:NSURLBookmarkCreationMinimalBookmark
                             includingResourceValuesForKeys:nil
                                              relativeToURL:nil
                                                      error:nil];
        if (scoped) { [container stopAccessingSecurityScopedResource]; }
        if (fresh) {
            [[NSUserDefaults standardUserDefaults] setObject:fresh forKey:kSyncBookmarkKey];
        }
    }
    BOOL folder = [[NSUserDefaults standardUserDefaults] boolForKey:kSyncIsFolderKey];
    if (outContainer) { *outContainer = container; }
    if (outFile) { *outFile = folder ? [container URLByAppendingPathComponent:kSyncFileName] : container; }
    return YES;
}

- (NSMutableArray *)sanitizedTabsFromArray:(id)array {
    if (![array isKindOfClass:[NSArray class]]) { return nil; }
    NSMutableArray *tabs = [NSMutableArray array];
    for (id tabEntry in (NSArray *)array) {
        if (![tabEntry isKindOfClass:[NSDictionary class]]) { continue; }
        NSString *name = [tabEntry[@"name"] isKindOfClass:[NSString class]] ? tabEntry[@"name"] : @"";
        NSMutableArray *items = [NSMutableArray array];
        if ([tabEntry[@"items"] isKindOfClass:[NSArray class]]) {
            for (id entry in tabEntry[@"items"]) {
                NSMutableDictionary *d = [self sanitizedItem:entry];
                if (d) { [items addObject:d]; }
            }
        }
        [tabs addObject:[self makeTabWithName:name items:items]];
    }
    return tabs.count > 0 ? tabs : nil;
}

- (NSData *)buildSyncData {
    if ([self localUpdatedAt] <= 0) {
        [[NSUserDefaults standardUserDefaults] setDouble:[[NSDate date] timeIntervalSince1970] forKey:kUpdatedAtKey];
    }
    double stamp = [self localUpdatedAt];
    NSData *tabsData = [NSJSONSerialization dataWithJSONObject:self.tabs options:0 error:nil];
    NSArray *tabsSnapshot = tabsData ? [NSJSONSerialization JSONObjectWithData:tabsData options:0 error:nil] : @[];
    NSDictionary *payload = @{@"format": @3, @"updatedAt": @(stamp), @"tabs": tabsSnapshot ?: @[]};
    return [NSJSONSerialization dataWithJSONObject:payload options:NSJSONWritingPrettyPrinted error:nil];
}

// runs on the sync queue
- (void)writeSyncDataNow:(NSData *)data container:(NSURL *)container fileURL:(NSURL *)fileURL completion:(void (^)(BOOL ok))completion {
    BOOL scoped = [container startAccessingSecurityScopedResource];
    NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
    NSError *coordError = nil;
    __block BOOL ok = NO;
    // WritingForReplacing fails when the file does not exist yet;
    // use plain coordinated writing in that case so the file gets created
    BOOL fileExists = [[NSFileManager defaultManager] fileExistsAtPath:fileURL.path];
    NSFileCoordinatorWritingOptions writeOptions = fileExists ? NSFileCoordinatorWritingForReplacing : 0;
    [coordinator coordinateWritingItemAtURL:fileURL
                                    options:writeOptions
                                      error:&coordError
                                 byAccessor:^(NSURL * _Nonnull newURL) {
        NSError *writeError = nil;
        ok = [data writeToURL:newURL options:NSDataWritingAtomic error:&writeError];
    }];
    if (scoped) { [container stopAccessingSecurityScopedResource]; }
    if (completion) { dispatch_async(dispatch_get_main_queue(), ^{ completion(ok); }); }
}

- (void)pushSyncFileWithCompletion:(void (^)(BOOL ok))completion {
    if (!self.syncQueue || ![self syncConfigured]) {
        if (completion) { completion(NO); }
        return;
    }
    NSData *data = [self buildSyncData];
    if (!data) {
        if (completion) { completion(NO); }
        return;
    }
    dispatch_async(self.syncQueue, ^{
        NSURL *container = nil;
        NSURL *fileURL = nil;
        if (![self resolveContainerURL:&container fileURL:&fileURL]) {
            if (completion) { dispatch_async(dispatch_get_main_queue(), ^{ completion(NO); }); }
            return;
        }
        [self writeSyncDataNow:data container:container fileURL:fileURL completion:completion];
    });
}

// push using an explicit URL (e.g. the one the document picker just handed us,
// whose access is live right now and does not depend on any stored bookmark)
- (void)pushSyncFileToContainer:(NSURL *)container fileURL:(NSURL *)fileURL completion:(void (^)(BOOL ok))completion {
    if (!self.syncQueue) {
        if (completion) { completion(NO); }
        return;
    }
    NSData *data = [self buildSyncData];
    if (!data) {
        if (completion) { completion(NO); }
        return;
    }
    dispatch_async(self.syncQueue, ^{
        [self writeSyncDataNow:data container:container fileURL:fileURL completion:completion];
    });
}

// result: 0 = no file / failed, 1 = remote applied, 2 = local is up to date or newer, 3 = still downloading from iCloud
- (void)pullSyncWithCompletion:(void (^)(NSInteger result))completion {
    if (!self.syncQueue || ![self syncConfigured]) {
        if (completion) { completion(0); }
        return;
    }
    dispatch_async(self.syncQueue, ^{
        NSURL *container = nil;
        NSURL *fileURL = nil;
        if (![self resolveContainerURL:&container fileURL:&fileURL]) {
            if (completion) { dispatch_async(dispatch_get_main_queue(), ^{ completion(0); }); }
            return;
        }
        [self pullNowFromContainer:container fileURL:fileURL completion:completion];
    });
}

// pull using an explicit URL (picker-granted, live access, no bookmark needed)
- (void)pullFromContainer:(NSURL *)container fileURL:(NSURL *)fileURL completion:(void (^)(NSInteger result))completion {
    if (!self.syncQueue) {
        if (completion) { completion(0); }
        return;
    }
    dispatch_async(self.syncQueue, ^{
        [self pullNowFromContainer:container fileURL:fileURL completion:completion];
    });
}

// runs on the sync queue
- (void)pullNowFromContainer:(NSURL *)container fileURL:(NSURL *)fileURL completion:(void (^)(NSInteger result))completion {
        BOOL scoped = [container startAccessingSecurityScopedResource];
        NSFileManager *fm = [NSFileManager defaultManager];
        __block NSInteger result = 0;
        if (![fm fileExistsAtPath:fileURL.path]) {
            // iCloud placeholder: .FFmpegNotes.json.icloud in the same folder
            NSString *placeholder = [fileURL.URLByDeletingLastPathComponent.path
                stringByAppendingPathComponent:[@"." stringByAppendingString:[kSyncFileName stringByAppendingString:@".icloud"]]];
            if ([fm fileExistsAtPath:placeholder]) {
                [fm startDownloadingUbiquitousItemAtURL:fileURL error:nil];
                result = 3;
            }
            if (scoped) { [container stopAccessingSecurityScopedResource]; }
            if (completion) { dispatch_async(dispatch_get_main_queue(), ^{ completion(result); }); }
            return;
        }
        [fm startDownloadingUbiquitousItemAtURL:fileURL error:nil];
        NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
        NSError *coordError = nil;
        __block NSData *data = nil;
        [coordinator coordinateReadingItemAtURL:fileURL
                                        options:0
                                          error:&coordError
                                     byAccessor:^(NSURL * _Nonnull newURL) {
            data = [NSData dataWithContentsOfURL:newURL];
        }];
        if (scoped) { [container stopAccessingSecurityScopedResource]; }

        if (data) {
            NSDictionary *payload = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([payload isKindOfClass:[NSDictionary class]]) {
                double remoteStamp = [payload[@"updatedAt"] doubleValue];
                NSMutableArray *remoteTabs = [self sanitizedTabsFromArray:payload[@"tabs"]];
                NSInteger remoteTotal = remoteTabs ? [self totalItemCountInTabs:remoteTabs] : 0;
                NSInteger localTotal = [self totalItemCountInTabs:self.tabs];
                BOOL stampNewer = remoteStamp > [self localUpdatedAt] + 0.5;
                // safety rules that outrank the clock:
                // - an empty local side always takes a non-empty remote (fresh install)
                // - an empty remote never wipes a non-empty local side
                BOOL shouldApply = remoteTabs && (stampNewer || (localTotal == 0 && remoteTotal > 0))
                                   && !(remoteTotal == 0 && localTotal > 0);
                if (shouldApply) {
                    dispatch_async(dispatch_get_main_queue(), ^{
                        self.applyingRemote = YES;
                        self.tabs = remoteTabs;
                        NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
                        [defaults setObject:self.tabs forKey:kStoreKeyV3];
                        [defaults setDouble:remoteStamp forKey:kUpdatedAtKey];
                        self.applyingRemote = NO;
                        if (self.tab >= (NSInteger)self.tabs.count) {
                            self.tab = (NSInteger)self.tabs.count - 1;
                        }
                        [self saveLastTab];
                        [self rebuildTabs];
                        [self rebuildCards];
                    });
                    result = 1;
                } else {
                    result = 2;
                }
            }
        }
        if (completion) { dispatch_async(dispatch_get_main_queue(), ^{ completion(result); }); }
}

- (void)manualSync {
    [self runSyncDiagnosticForce:NO];
}

- (NSString *)stampString:(double)stamp {
    if (stamp <= 0) { return @"无"; }
    NSDateFormatter *fmt = [[NSDateFormatter alloc] init];
    fmt.dateFormat = @"MM-dd HH:mm:ss";
    return [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:stamp]];
}

// step-by-step sync check that reports exactly which step fails;
// with force=YES it applies the file's contents to this device regardless of timestamps
- (void)runSyncDiagnosticForce:(BOOL)force {
    if (![self syncConfigured]) {
        [self showSyncMessage:@"同步还没开启。"];
        return;
    }
    NSData *payload = [self currentSyncPayloadData];
    dispatch_async(self.syncQueue, ^{
        NSMutableArray<NSString *> *lines = [NSMutableArray array];
        NSURL *container = nil;
        NSURL *fileURL = nil;
        if (![self resolveContainerURL:&container fileURL:&fileURL]) {
            [lines addObject:[NSString stringWithFormat:@"书签解析：失败（%@）", self.lastBookmarkError.localizedDescription ?: @"之前选的位置已失效"]];
            [lines addObject:@"结论：点「重新选择已有同步文件」或「重新新建同步文件」。"];
            NSString *report = [lines componentsJoinedByString:@"\n"];
            dispatch_async(dispatch_get_main_queue(), ^{ [self showSyncMessage:report]; });
            return;
        }
        BOOL isFolder = [[NSUserDefaults standardUserDefaults] boolForKey:kSyncIsFolderKey];
        [lines addObject:@"书签解析：成功"];
        [lines addObject:isFolder ? [NSString stringWithFormat:@"指向：某个文件夹里的 %@", kSyncFileName]
                                  : [NSString stringWithFormat:@"指向：文件 %@", fileURL.lastPathComponent ?: @""]];

        BOOL scoped = [container startAccessingSecurityScopedResource];
        NSFileManager *fm = [NSFileManager defaultManager];
        BOOL exists = [fm fileExistsAtPath:fileURL.path];
        NSString *placeholderPath = [fileURL.URLByDeletingLastPathComponent.path
            stringByAppendingPathComponent:[@"." stringByAppendingString:[kSyncFileName stringByAppendingString:@".icloud"]]];
        BOOL hasPlaceholder = [fm fileExistsAtPath:placeholderPath];
        [lines addObject:exists ? @"文件存在：是" : (hasPlaceholder ? @"文件存在：还没下载到本机" : @"文件存在：否")];

        if (!exists && hasPlaceholder) {
            [fm startDownloadingUbiquitousItemAtURL:fileURL error:nil];
            [NSThread sleepForTimeInterval:3.0];
            exists = [fm fileExistsAtPath:fileURL.path];
            [lines addObject:exists ? @"等待下载：已下载下来" : @"等待下载：3 秒后仍没下来"];
        }

        NSData *data = nil;
        NSError *readError = nil;
        NSInteger remoteTabsCount = 0;
        NSInteger remoteTotal = -1;
        double remoteStamp = 0;
        NSMutableArray *remoteTabs = nil;
        if (exists) {
            NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
            NSError *coordError = nil;
            __block NSData *readData = nil;
            __block NSError *innerError = nil;
            [coordinator coordinateReadingItemAtURL:fileURL
                                            options:0
                                              error:&coordError
                                         byAccessor:^(NSURL * _Nonnull newURL) {
                readData = [NSData dataWithContentsOfURL:newURL options:0 error:&innerError];
            }];
            data = readData;
            readError = innerError ?: coordError;
            if (data) {
                [lines addObject:[NSString stringWithFormat:@"读取文件：成功（%lu 字节）", (unsigned long)data.length]];
                NSDictionary *parsed = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
                if ([parsed isKindOfClass:[NSDictionary class]]) {
                    remoteStamp = [parsed[@"updatedAt"] doubleValue];
                    remoteTabs = [self sanitizedTabsFromArray:parsed[@"tabs"]];
                    if (remoteTabs) {
                        remoteTabsCount = (NSInteger)remoteTabs.count;
                        remoteTotal = [self totalItemCountInTabs:remoteTabs];
                        [lines addObject:[NSString stringWithFormat:@"文件内容：%ld 个标签，%ld 条操作", (long)remoteTabsCount, (long)remoteTotal]];
                        [lines addObject:[NSString stringWithFormat:@"文件时间：%@", [self stampString:remoteStamp]]];
                    } else {
                        [lines addObject:@"文件内容：格式不对（里面没有标签数据）"];
                    }
                } else {
                    [lines addObject:@"文件内容：不是同步文件（解析不了）"];
                }
            } else {
                [lines addObject:[NSString stringWithFormat:@"读取文件：失败（%@）", readError.localizedDescription ?: @"未知错误"]];
            }
        }

        NSInteger localTotal = [self totalItemCountInTabs:self.tabs];
        [lines addObject:[NSString stringWithFormat:@"本机内容：%ld 个标签，%ld 条操作", (long)self.tabs.count, (long)localTotal]];
        [lines addObject:[NSString stringWithFormat:@"本机时间：%@", [self stampString:[self localUpdatedAt]]]];

        BOOL applied = NO;
        if (remoteTabs && remoteTotal > 0) {
            BOOL stampNewer = remoteStamp > [self localUpdatedAt] + 0.5;
            if (force || stampNewer || localTotal == 0) {
                dispatch_sync(dispatch_get_main_queue(), ^{
                    self.applyingRemote = YES;
                    self.tabs = remoteTabs;
                    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
                    [defaults setObject:self.tabs forKey:kStoreKeyV3];
                    [defaults setDouble:remoteStamp forKey:kUpdatedAtKey];
                    self.applyingRemote = NO;
                    if (self.tab >= (NSInteger)self.tabs.count) {
                        self.tab = (NSInteger)self.tabs.count - 1;
                    }
                    [self saveLastTab];
                    [self rebuildTabs];
                    [self rebuildCards];
                });
                applied = YES;
                [lines addObject:force ? @"结论：已强制按文件内容更新本机 ✅" : @"结论：已按文件内容更新本机 ✅"];
            }
        }

        if (!applied) {
            // write test with the current payload (also creates the file when missing)
            NSFileCoordinator *coordinator = [[NSFileCoordinator alloc] initWithFilePresenter:nil];
            NSError *coordError = nil;
            __block BOOL writeOK = NO;
            __block NSError *writeError = nil;
            NSFileCoordinatorWritingOptions writeOptions = exists ? NSFileCoordinatorWritingForReplacing : 0;
            [coordinator coordinateWritingItemAtURL:fileURL
                                            options:writeOptions
                                              error:&coordError
                                         byAccessor:^(NSURL * _Nonnull newURL) {
                writeOK = [payload writeToURL:newURL options:NSDataWritingAtomic error:&writeError];
            }];
            if (coordError && !writeOK) { writeError = coordError; }
            if (writeOK) {
                [lines addObject:@"写入文件：成功"];
                [lines addObject:@"结论：本机数据已写入同步文件 ✅"];
            } else {
                [lines addObject:[NSString stringWithFormat:@"写入文件：失败（%@）", writeError.localizedDescription ?: @"未知错误"]];
                [lines addObject:@"结论：读写都没通，把这张报告截图发我。"];
            }
        }

        if (scoped) { [container stopAccessingSecurityScopedResource]; }
        NSString *report = [lines componentsJoinedByString:@"\n"];
        dispatch_async(dispatch_get_main_queue(), ^{ [self showSyncMessage:report]; });
    });
}

#pragma mark - Tab bar

- (void)rebuildTabs {
    for (UIView *sub in [self.tabScroll.subviews copy]) {
        [sub removeFromSuperview];
    }
    CGFloat x = 6;
    CGFloat btnH = 34;
    CGFloat barH = self.tabScroll.bounds.size.height > 0 ? self.tabScroll.bounds.size.height : (kTabBarHeight - 14);
    CGFloat btnY = (barH - btnH) / 2.0;
    UIButton *selectedBtn = nil;

    for (NSInteger i = 0; i < (NSInteger)self.tabs.count; i++) {
        BOOL selected = (i == self.tab);
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeCustom];
        [btn setTitle:[self tabNameAtIndex:i] forState:UIControlStateNormal];
        btn.titleLabel.font = selected ? [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]
                                       : [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
        [btn setTitleColor:selected ? [UIColor labelColor] : [UIColor secondaryLabelColor]
                  forState:UIControlStateNormal];
        btn.backgroundColor = [UIColor clearColor]; // selection is shown by the sliding pill behind the buttons
        btn.layer.cornerRadius = btnH / 2.0;
        btn.tag = i;
        [btn addTarget:self action:@selector(onTabTap:) forControlEvents:UIControlEventTouchUpInside];

        CGSize sz = [btn.titleLabel.text sizeWithAttributes:@{NSFontAttributeName: btn.titleLabel.font}];
        CGFloat bw = ceil(sz.width) + 32;
        btn.frame = CGRectMake(x, btnY, bw, btnH);
        [self.tabScroll addSubview:btn];

        UIContextMenuInteraction *menu = [[UIContextMenuInteraction alloc] initWithDelegate:self];
        [btn addInteraction:menu];

        if (selected) {
            selectedBtn = btn;
        }
        x += bw + 6;
    }

    // selection pill is the glass pill in the container (v3.4), positioned below

    x += 6; // trailing padding; "+ 新标签" is pinned outside the scroll area now (v3.0)

    self.tabScroll.contentSize = CGSizeMake(x, barH);
    if (selectedBtn) {
        [self.tabScroll scrollRectToVisible:CGRectInset(selectedBtn.frame, -24, 0) animated:NO];
    }
    [self updatePillFrameAnimated:NO];
}

- (void)onTabTap:(UIButton *)sender {
    NSInteger target = sender.tag;
    if (target == self.tab || target < 0 || target >= (NSInteger)self.tabs.count) { return; }
    [self.view endEditing:YES];
    NSInteger old = self.tab;
    self.tab = target;
    [self saveLastTab];

    // flowing glass pill glides to the new tab (v3.4)
    UIButton *targetBtn = nil;
    for (UIView *sub in self.tabScroll.subviews) {
        if (![sub isKindOfClass:[UIButton class]]) { continue; }
        UIButton *btn = (UIButton *)sub;
        BOOL isTabBtn = (btn.tag >= 0 && btn.tag < (NSInteger)self.tabs.count &&
                         [btn.titleLabel.text isEqualToString:[self tabNameAtIndex:btn.tag]]);
        if (!isTabBtn) { continue; }
        BOOL selected = (btn.tag == target);
        btn.titleLabel.font = selected ? [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold]
                                       : [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
        [btn setTitleColor:selected ? [UIColor labelColor] : [UIColor secondaryLabelColor]
                  forState:UIControlStateNormal];
        if (selected) { targetBtn = btn; }
    }
    if (targetBtn) {
        [self.tabScroll scrollRectToVisible:CGRectInset(targetBtn.frame, -24, 0) animated:NO];
        [self updatePillFrameAnimated:YES];
    } else {
        [self rebuildTabs];
    }

    [self rebuildCards];
    [self.scrollView setContentOffset:CGPointMake(0, -self.scrollView.adjustedContentInset.top) animated:NO];
    CGFloat dx = (target > old) ? 16.0 : -16.0;
    self.scrollView.transform = CGAffineTransformMakeTranslation(dx, 0);
    self.scrollView.alpha = 0.35;
    [UIView animateWithDuration:0.32
                          delay:0
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        self.scrollView.transform = CGAffineTransformIdentity;
        self.scrollView.alpha = 1.0;
    } completion:nil];
}

#pragma mark - Tab context menu (long press)

- (UIContextMenuConfiguration *)contextMenuInteraction:(UIContextMenuInteraction *)interaction
                        configurationForMenuAtLocation:(CGPoint)location {
    UIView *view = interaction.view;
    if (![view isKindOfClass:[UIButton class]]) {
        // a card (not a tab button): long-press to move this operation to another tab
        if (view.superview == self.scrollView) {
            return [self cardMenuConfigurationForIndex:view.tag];
        }
        return nil;
    }
    if (view.superview != self.tabScroll) {
        // a button inside a card (the big copy button): same card move menu
        return [self cardMenuConfigurationForIndex:view.tag];
    }
    NSInteger index = view.tag;
    if (index < 0 || index >= (NSInteger)self.tabs.count) { return nil; }

    return [UIContextMenuConfiguration configurationWithIdentifier:nil
                                                   previewProvider:nil
                                                    actionProvider:^UIMenu * _Nullable(NSArray<UIMenuElement *> * _Nonnull suggested) {
        NSMutableArray<UIAction *> *actions = [NSMutableArray array];

        UIAction *rename = [UIAction actionWithTitle:@"重命名标签"
                                               image:[UIImage systemImageNamed:@"pencil"]
                                          identifier:nil
                                             handler:^(__kindof UIAction * _Nonnull action) {
            [self promptRenameTabAtIndex:index];
        }];
        [actions addObject:rename];

        UIAction *create = [UIAction actionWithTitle:@"新建标签"
                                               image:[UIImage systemImageNamed:@"plus.circle"]
                                          identifier:nil
                                             handler:^(__kindof UIAction * _Nonnull action) {
            [self onNewTab];
        }];
        [actions addObject:create];

        if (index > 0) {
            UIAction *left = [UIAction actionWithTitle:@"左移"
                                                 image:[UIImage systemImageNamed:@"arrow.left"]
                                            identifier:nil
                                               handler:^(__kindof UIAction * _Nonnull action) {
                [self moveTabAtIndex:index by:-1];
            }];
            [actions addObject:left];
        }
        if (index < (NSInteger)self.tabs.count - 1) {
            UIAction *right = [UIAction actionWithTitle:@"右移"
                                                  image:[UIImage systemImageNamed:@"arrow.right"]
                                             identifier:nil
                                                handler:^(__kindof UIAction * _Nonnull action) {
                [self moveTabAtIndex:index by:1];
            }];
            [actions addObject:right];
        }

        UIAction *delete = [UIAction actionWithTitle:@"删除标签"
                                               image:[UIImage systemImageNamed:@"trash"]
                                          identifier:nil
                                             handler:^(__kindof UIAction * _Nonnull action) {
            [self confirmDeleteTabAtIndex:index];
        }];
        delete.attributes = UIMenuElementAttributesDestructive;
        [actions addObject:delete];

        return [UIMenu menuWithTitle:[self tabNameAtIndex:index] children:actions];
    }];
}

- (void)moveTabAtIndex:(NSInteger)index by:(NSInteger)delta {
    NSInteger target = index + delta;
    if (index < 0 || index >= (NSInteger)self.tabs.count) { return; }
    if (target < 0 || target >= (NSInteger)self.tabs.count) { return; }
    NSMutableDictionary *moving = self.tabs[index];
    [self.tabs removeObjectAtIndex:index];
    [self.tabs insertObject:moving atIndex:target];
    if (self.tab == index) {
        self.tab = target;
    } else if (self.tab == target) {
        self.tab = index;
    }
    [self saveTabs];
    [self saveLastTab];
    [self rebuildTabs];
}

- (void)promptRenameTabAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.tabs.count) { return; }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"重命名标签"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull textField) {
        textField.text = [self tabNameAtIndex:index];
        textField.placeholder = @"标签名";
        textField.clearButtonMode = UITextFieldViewModeWhileEditing;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"保存" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length > 0) {
            self.tabs[index][@"name"] = name;
            [self saveTabs];
            [self rebuildTabs];
        }
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

// long press on the tab bar's blank area: same "new tab" entry as the tab menu
- (void)onTabBarLongPress:(UILongPressGestureRecognizer *)recognizer {
    if (recognizer.state != UIGestureRecognizerStateBegan) { return; }
    [self.view endEditing:YES];
    UIImpactFeedbackGenerator *feedback = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    [feedback impactOccurred];
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:nil
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleActionSheet];
    [sheet addAction:[UIAlertAction actionWithTitle:@"新建标签" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        [self onNewTab];
    }]];
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)onNewTab {
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"新建标签"
                                                                   message:nil
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull textField) {
        textField.placeholder = @"标签名，比如：压缩转码";
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"创建" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length == 0) { name = @"未命名"; }
        [self.tabs addObject:[self makeTabWithName:name items:[NSMutableArray array]]];
        self.tab = (NSInteger)self.tabs.count - 1;
        [self saveTabs];
        [self saveLastTab];
        [self rebuildTabs];
        [self rebuildCards];
        [self.scrollView setContentOffset:CGPointMake(0, -self.scrollView.adjustedContentInset.top) animated:NO];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)confirmDeleteTabAtIndex:(NSInteger)index {
    if (index < 0 || index >= (NSInteger)self.tabs.count) { return; }
    NSInteger count = (NSInteger)[self.tabs[index][@"items"] count];
    NSString *msg = count > 0
        ? [NSString stringWithFormat:@"这个标签里还有 %ld 条操作，删标签会一起删掉。", (long)count]
        : @"删了就找不回来了。";
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:[NSString stringWithFormat:@"删除标签「%@」？", [self tabNameAtIndex:index]]
                                                                   message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        [self.tabs removeObjectAtIndex:index];
        if (self.tabs.count == 0) {
            [self.tabs addObject:[self makeTabWithName:@"常用" items:[NSMutableArray array]]];
        }
        if (self.tab >= (NSInteger)self.tabs.count) {
            self.tab = (NSInteger)self.tabs.count - 1;
        }
        [self saveTabs];
        [self saveLastTab];
        [self rebuildTabs];
        [self rebuildCards];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Card context menu (long press: move to another tab)

- (UIContextMenuConfiguration *)cardMenuConfigurationForIndex:(NSInteger)index {
    NSMutableArray *items = [self currentItems];
    if (index < 0 || index >= (NSInteger)items.count) { return nil; }
    NSString *itemName = items[index][@"name"];
    NSString *title = itemName.length > 0 ? itemName : @"这个操作";

    return [UIContextMenuConfiguration configurationWithIdentifier:nil
                                                   previewProvider:nil
                                                    actionProvider:^UIMenu * _Nullable(NSArray<UIMenuElement *> * _Nonnull suggested) {
        NSMutableArray<UIAction *> *actions = [NSMutableArray array];
        for (NSInteger i = 0; i < (NSInteger)self.tabs.count; i++) {
            if (i == self.tab) { continue; }
            NSInteger target = i;
            UIAction *move = [UIAction actionWithTitle:[NSString stringWithFormat:@"移到「%@」", [self tabNameAtIndex:i]]
                                                 image:[UIImage systemImageNamed:@"folder"]
                                            identifier:nil
                                               handler:^(__kindof UIAction * _Nonnull action) {
                [self moveItemAtIndex:index toTab:target];
            }];
            [actions addObject:move];
        }
        UIAction *moveNew = [UIAction actionWithTitle:@"移到新标签…"
                                                image:[UIImage systemImageNamed:@"folder.badge.plus"]
                                           identifier:nil
                                              handler:^(__kindof UIAction * _Nonnull action) {
            [self promptMoveItemAtIndex:index toNewTab:YES];
        }];
        [actions addObject:moveNew];

        NSInteger count = (NSInteger)[self currentItems].count;
        if (index > 0) {
            UIAction *up = [UIAction actionWithTitle:@"上移"
                                               image:[UIImage systemImageNamed:@"chevron.up"]
                                          identifier:nil
                                             handler:^(__kindof UIAction * _Nonnull action) {
                [self reorderItemAtIndex:index toIndex:index - 1];
            }];
            [actions addObject:up];
        }
        if (index < count - 1) {
            UIAction *down = [UIAction actionWithTitle:@"下移"
                                                 image:[UIImage systemImageNamed:@"chevron.down"]
                                            identifier:nil
                                               handler:^(__kindof UIAction * _Nonnull action) {
                [self reorderItemAtIndex:index toIndex:index + 1];
            }];
            [actions addObject:down];
        }
        if (index > 1) {
            UIAction *top = [UIAction actionWithTitle:@"置顶"
                                                image:[UIImage systemImageNamed:@"arrow.up.to.line"]
                                           identifier:nil
                                              handler:^(__kindof UIAction * _Nonnull action) {
                [self reorderItemAtIndex:index toIndex:0];
            }];
            [actions addObject:top];
        }
        if (index < count - 2) {
            UIAction *bottom = [UIAction actionWithTitle:@"置底"
                                                   image:[UIImage systemImageNamed:@"arrow.down.to.line"]
                                              identifier:nil
                                                 handler:^(__kindof UIAction * _Nonnull action) {
                [self reorderItemAtIndex:index toIndex:(NSInteger)[self currentItems].count - 1];
            }];
            [actions addObject:bottom];
        }
        return [UIMenu menuWithTitle:title children:actions];
    }];
}

- (NSMutableArray *)itemsOfTabAtIndex:(NSInteger)index {
    NSMutableArray *items = self.tabs[index][@"items"];
    if (![items isKindOfClass:[NSMutableArray class]]) {
        items = [items mutableCopy];
        self.tabs[index][@"items"] = items;
    }
    return items;
}

- (void)moveItemAtIndex:(NSInteger)index toTab:(NSInteger)target {
    if (target == self.tab || target < 0 || target >= (NSInteger)self.tabs.count) { return; }
    [self.view endEditing:YES];
    NSMutableArray *src = [self currentItems];
    if (index < 0 || index >= (NSInteger)src.count) { return; }
    NSMutableDictionary *item = src[index];
    [src removeObjectAtIndex:index];
    [[self itemsOfTabAtIndex:target] addObject:item];
    [self saveTabs];
    [self rebuildCards];
}

- (void)reorderItemAtIndex:(NSInteger)index toIndex:(NSInteger)target {
    NSMutableArray *items = [self currentItems];
    if (index < 0 || index >= (NSInteger)items.count) { return; }
    if (target < 0 || target >= (NSInteger)items.count || target == index) { return; }
    [self.view endEditing:YES];
    NSMutableDictionary *item = items[index];
    [items removeObjectAtIndex:index];
    [items insertObject:item atIndex:target];
    [self saveTabs];
    [self rebuildCards];
}

- (void)promptMoveItemAtIndex:(NSInteger)index toNewTab:(BOOL)toNewTab {
    NSMutableArray *items = [self currentItems];
    if (index < 0 || index >= (NSInteger)items.count) { return; }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"移到新标签"
                                                                   message:@"给新标签起个名字，这条操作会移过去。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull textField) {
        textField.placeholder = @"标签名，比如：YouTube";
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"创建并移过去" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        NSString *name = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (name.length == 0) { name = @"未命名"; }
        [self.tabs addObject:[self makeTabWithName:name items:[NSMutableArray array]]];
        NSInteger target = (NSInteger)self.tabs.count - 1;
        NSMutableArray *src = [self currentItems];
        if (index < (NSInteger)src.count) {
            NSMutableDictionary *item = src[index];
            [src removeObjectAtIndex:index];
            [[self itemsOfTabAtIndex:target] addObject:item];
        }
        [self saveTabs];
        [self rebuildTabs];
        [self rebuildCards];
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Cards

- (void)rebuildCards {
    for (UIView *sub in [self.scrollView.subviews copy]) {
        [sub removeFromSuperview];
    }
    self.cardViews = [NSMutableArray array];

    CGFloat w = self.view.bounds.size.width;
    if (w <= 0) { return; }
    CGFloat cardW = w - 32;
    CGFloat y = 16;

    if (self.tab > (NSInteger)self.tabs.count - 1) { self.tab = (NSInteger)self.tabs.count - 1; }
    if (self.tab < 0) { self.tab = 0; }
    NSMutableArray *items = [self currentItems];

    if (items.count == 0) {
        UILabel *empty = [[UILabel alloc] initWithFrame:CGRectMake(16, 80, cardW, 90)];
        empty.numberOfLines = 0;
        empty.textAlignment = NSTextAlignmentCenter;
        empty.textColor = [UIColor secondaryLabelColor];
        empty.font = [UIFont systemFontOfSize:15];
        empty.text = @"这个标签还没有操作\n点右上角 ＋ 添加";
        [self.scrollView addSubview:empty];
        self.scrollView.contentSize = CGSizeMake(w, 260);
    } else {
        for (NSInteger i = 0; i < (NSInteger)items.count; i++) {
            UIView *card = [self cardForIndex:i width:cardW];
            card.frame = CGRectMake(16, y, cardW, kCardHeight);
            [self.scrollView addSubview:card];
            [self.cardViews addObject:card];
            y += kCardHeight + 14;
        }
        self.scrollView.contentSize = CGSizeMake(w, y + 2);
    }

    [self saveLastTab];
}

- (UIView *)cardForIndex:(NSInteger)index width:(CGFloat)cardW {
    NSMutableDictionary *item = [self currentItems][index];

    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(0, 0, cardW, kCardHeight)];
    card.backgroundColor = [UIColor systemBackgroundColor];
    card.layer.cornerRadius = 20;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.shadowColor = [UIColor blackColor].CGColor;
    card.layer.shadowOpacity = 0.05;
    card.layer.shadowRadius = 6;
    card.layer.shadowOffset = CGSizeMake(0, 2);

    UITextField *nameField = [[UITextField alloc] initWithFrame:CGRectMake(14, 8, cardW - 14 - 52, 34)];
    nameField.font = [UIFont boldSystemFontOfSize:16];
    nameField.placeholder = @"操作名称";
    nameField.text = item[@"name"];
    nameField.tag = index;
    nameField.delegate = self;
    nameField.returnKeyType = UIReturnKeyDone;
    [card addSubview:nameField];

    UIButton *deleteBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    deleteBtn.frame = CGRectMake(cardW - 52, 8, 44, 34);
    [deleteBtn setTitle:@"删除" forState:UIControlStateNormal];
    [deleteBtn setTitleColor:[UIColor secondaryLabelColor] forState:UIControlStateNormal];
    deleteBtn.titleLabel.font = [UIFont systemFontOfSize:14];
    deleteBtn.tag = index;
    [deleteBtn addTarget:self action:@selector(onDelete:) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:deleteBtn];

    UITextView *codeView = [[UITextView alloc] initWithFrame:CGRectMake(12, 50, cardW - 112, kCodeHeight)];
    UIFont *mono = [UIFont fontWithName:@"Menlo" size:14];
    codeView.font = mono ?: [UIFont systemFontOfSize:14];
    codeView.text = item[@"code"];
    codeView.tag = index;
    codeView.delegate = self;
    codeView.backgroundColor = [UIColor secondarySystemBackgroundColor];
    codeView.layer.cornerRadius = 12;
    codeView.layer.cornerCurve = kCACornerCurveContinuous;
    codeView.autocapitalizationType = UITextAutocapitalizationTypeNone;
    codeView.autocorrectionType = UITextAutocorrectionTypeNo;
    [card addSubview:codeView];

    if ([item[@"code"] length] == 0) {
        UILabel *ph = [[UILabel alloc] initWithFrame:CGRectMake(18, 58, 220, 20)];
        ph.text = @"输入 ffmpeg 代码";
        ph.font = codeView.font;
        ph.textColor = [UIColor tertiaryLabelColor];
        ph.tag = 9001;
        [card addSubview:ph];
    }

    card.tag = index;
    // long-press-and-drag on the card itself reorders it; the long-press menu
    // (move to another tab / sort) now lives on the big copy button only,
    // because a card-wide context menu would fight the drag gesture
    UILongPressGestureRecognizer *drag = [[UILongPressGestureRecognizer alloc] initWithTarget:self
                                                                                       action:@selector(onCardLongPress:)];
    drag.minimumPressDuration = 0.3;
    drag.allowableMovement = 10000;
    drag.delegate = self;
    [card addGestureRecognizer:drag];

    UIButton *copyBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    copyBtn.frame = CGRectMake(cardW - 12 - 80, 50, 80, kCodeHeight);
    [copyBtn setTitle:@"复制" forState:UIControlStateNormal];
    [copyBtn setTitleColor:[UIColor labelColor] forState:UIControlStateNormal];
    copyBtn.titleLabel.font = [UIFont boldSystemFontOfSize:16];
    copyBtn.backgroundColor = [UIColor secondarySystemBackgroundColor]; // same light gray as the code box (v3.0)
    copyBtn.layer.cornerRadius = 12;
    copyBtn.layer.cornerCurve = kCACornerCurveContinuous;
    copyBtn.tag = index;
    [copyBtn addTarget:self action:@selector(onCopy:) forControlEvents:UIControlEventTouchUpInside];
    UIContextMenuInteraction *copyMenu = [[UIContextMenuInteraction alloc] initWithDelegate:self];
    [copyBtn addInteraction:copyMenu];
    [card addSubview:copyBtn];

    return card;
}

#pragma mark - Drag to reorder

- (CGFloat)slotYForIndex:(NSInteger)index {
    return 16.0 + index * (kCardHeight + 14.0);
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gestureRecognizer shouldReceiveTouch:(UITouch *)touch {
    if (![gestureRecognizer isKindOfClass:[UILongPressGestureRecognizer class]]) { return YES; }
    UIView *v = touch.view;
    while (v && v != gestureRecognizer.view) {
        if ([v isKindOfClass:[UIButton class]]) { return NO; }
        if (([v isKindOfClass:[UITextField class]] || [v isKindOfClass:[UITextView class]]) && v.isFirstResponder) {
            return NO; // currently editing this text: long press keeps its text behaviour
        }
        v = v.superview;
    }
    return YES;
}

- (void)onCardLongPress:(UILongPressGestureRecognizer *)gesture {
    UIView *card = gesture.view;
    if (!card) { return; }

    if (gesture.state == UIGestureRecognizerStateBegan) {
        if ([self currentItems].count < 2 || self.draggingCard) { return; }
        [self.view endEditing:YES];
        self.draggingCard = card;
        self.draggingIndex = card.tag;
        CGPoint inScroll = [gesture locationInView:self.scrollView];
        self.dragGrabOffsetY = inScroll.y - card.frame.origin.y;
        self.dragTouchInView = [gesture locationInView:self.view];
        self.scrollView.scrollEnabled = NO;
        [self.scrollView bringSubviewToFront:card];
        [UIView animateWithDuration:0.18 animations:^{
            card.transform = CGAffineTransformMakeScale(1.03, 1.03);
            card.layer.shadowOpacity = 0.20;
            card.layer.shadowRadius = 14;
            card.layer.shadowOffset = CGSizeMake(0, 6);
            card.alpha = 0.97;
        }];
        self.dragScrollTimer = [NSTimer scheduledTimerWithTimeInterval:0.016
                                                                target:self
                                                              selector:@selector(onDragScrollTick)
                                                              userInfo:nil
                                                               repeats:YES];
    } else if (gesture.state == UIGestureRecognizerStateChanged) {
        if (self.draggingCard != card) { return; }
        self.dragTouchInView = [gesture locationInView:self.view];
        [self updateDragPosition];
    } else if (gesture.state == UIGestureRecognizerStateEnded ||
               gesture.state == UIGestureRecognizerStateCancelled ||
               gesture.state == UIGestureRecognizerStateFailed) {
        if (self.draggingCard != card) { return; }
        [self.dragScrollTimer invalidate];
        self.dragScrollTimer = nil;
        self.scrollView.scrollEnabled = YES;
        UIView *dragged = self.draggingCard;
        NSInteger finalIndex = self.draggingIndex;
        self.draggingCard = nil;
        [UIView animateWithDuration:0.22 animations:^{
            CGRect f = dragged.frame;
            f.origin.y = [self slotYForIndex:finalIndex];
            dragged.frame = f;
            dragged.transform = CGAffineTransformIdentity;
            dragged.layer.shadowOpacity = 0.05;
            dragged.layer.shadowRadius = 6;
            dragged.layer.shadowOffset = CGSizeMake(0, 2);
            dragged.alpha = 1.0;
        } completion:^(BOOL finished) {
            [self saveTabs];
            [self rebuildCards];
        }];
    }
}

- (void)updateDragPosition {
    UIView *card = self.draggingCard;
    if (!card) { return; }
    NSInteger count = (NSInteger)[self currentItems].count;
    if (count < 2) { return; }
    CGPoint inScroll = [self.scrollView convertPoint:self.dragTouchInView fromView:self.view];
    CGFloat newY = inScroll.y - self.dragGrabOffsetY;
    newY = MAX([self slotYForIndex:0], MIN(newY, [self slotYForIndex:count - 1]));
    CGRect f = card.frame;
    f.origin.y = newY;
    card.frame = f;

    NSInteger target = (NSInteger)llround((newY - 16.0) / (kCardHeight + 14.0));
    target = MAX(0, MIN(target, count - 1));
    if (target == self.draggingIndex) { return; }

    // move the data and the view bookkeeping live, siblings slide out of the way
    NSMutableArray *items = [self currentItems];
    NSMutableDictionary *item = items[self.draggingIndex];
    [items removeObjectAtIndex:self.draggingIndex];
    [items insertObject:item atIndex:target];
    UIView *movedView = self.cardViews[self.draggingIndex];
    [self.cardViews removeObjectAtIndex:self.draggingIndex];
    [self.cardViews insertObject:movedView atIndex:target];
    self.draggingIndex = target;
    card.tag = target;

    [UIView animateWithDuration:0.2 animations:^{
        for (NSInteger p = 0; p < (NSInteger)self.cardViews.count; p++) {
            UIView *sibling = self.cardViews[p];
            sibling.tag = p;
            if (sibling == card) { continue; }
            CGRect sf = sibling.frame;
            sf.origin.y = [self slotYForIndex:p];
            sibling.frame = sf;
        }
    }];
}

- (void)onDragScrollTick {
    if (!self.draggingCard) { return; }
    CGFloat localY = self.dragTouchInView.y - self.scrollView.frame.origin.y;
    CGFloat h = self.scrollView.bounds.size.height;
    CGFloat dy = 0;
    if (localY < 100) { dy = -9; }
    else if (localY > h - 100) { dy = 9; }
    if (dy == 0) { return; }
    CGFloat minOffset = -self.scrollView.adjustedContentInset.top;
    CGFloat maxOffset = MAX(minOffset, self.scrollView.contentSize.height + self.scrollView.adjustedContentInset.bottom - h);
    CGFloat newOffset = MAX(minOffset, MIN(self.scrollView.contentOffset.y + dy, maxOffset));
    if (fabs(newOffset - self.scrollView.contentOffset.y) < 0.5) { return; }
    self.scrollView.contentOffset = CGPointMake(0, newOffset);
    [self updateDragPosition];
}

#pragma mark - Actions

- (void)onAdd {
    [self.view endEditing:YES];
    NSMutableArray *items = [self currentItems];
    [items addObject:[@{@"name": @"", @"code": @""} mutableCopy]];
    [self saveTabs];
    [self rebuildCards];
    UIEdgeInsets adj = self.scrollView.adjustedContentInset;
    CGFloat maxY = MAX(-adj.top, self.scrollView.contentSize.height + adj.bottom - self.scrollView.bounds.size.height);
    [self.scrollView setContentOffset:CGPointMake(0, maxY) animated:YES];
}

- (void)onDelete:(UIButton *)sender {
    NSInteger index = sender.tag;
    NSMutableArray *items = [self currentItems];
    if (index < 0 || index >= (NSInteger)items.count) { return; }
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"删除这条操作？"
                                                                   message:@"删了就找不回来了。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *action) {
        NSMutableArray *tabItems = [self currentItems];
        if (index < (NSInteger)tabItems.count) {
            [tabItems removeObjectAtIndex:index];
            [self saveTabs];
            [self rebuildCards];
        }
    }]];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)onCopy:(UIButton *)sender {
    NSInteger index = sender.tag;
    NSMutableArray *items = [self currentItems];
    if (index < 0 || index >= (NSInteger)items.count) { return; }
    [self.view endEditing:YES];
    NSString *code = items[index][@"code"];
    [UIPasteboard generalPasteboard].string = code ?: @"";
    // smooth feedback (v3.3, same feel as iPass): cross-fade the title to
    // 已复制, ease the background deeper, gentle spring settle, then ease back
    sender.enabled = NO;
    [UIView transitionWithView:sender
                      duration:0.25
                       options:UIViewAnimationOptionTransitionCrossDissolve | UIViewAnimationOptionBeginFromCurrentState
                    animations:^{
        [sender setTitle:@"已复制" forState:UIControlStateNormal];
    } completion:nil];
    [UIView animateWithDuration:0.25
                          delay:0
                        options:UIViewAnimationOptionCurveEaseInOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        sender.backgroundColor = [self selectedTabPillColor];
    } completion:nil];
    [UIView animateWithDuration:0.16
                          delay:0
                        options:UIViewAnimationOptionCurveEaseOut | UIViewAnimationOptionBeginFromCurrentState
                     animations:^{
        sender.transform = CGAffineTransformMakeScale(0.95, 0.95);
    } completion:^(BOOL finished) {
        [UIView animateWithDuration:0.5
                              delay:0
             usingSpringWithDamping:0.55
              initialSpringVelocity:0.8
                            options:UIViewAnimationOptionBeginFromCurrentState
                         animations:^{
            sender.transform = CGAffineTransformIdentity;
        } completion:nil];
    }];
    __weak UIButton *weakBtn = sender;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIButton *btn = weakBtn;
        if (!btn) { return; }
        [UIView transitionWithView:btn
                          duration:0.3
                           options:UIViewAnimationOptionTransitionCrossDissolve
                        animations:^{
            [btn setTitle:@"复制" forState:UIControlStateNormal];
        } completion:nil];
        [UIView animateWithDuration:0.3
                              delay:0
                            options:UIViewAnimationOptionCurveEaseInOut
                         animations:^{
            btn.backgroundColor = [UIColor secondarySystemBackgroundColor];
        } completion:^(BOOL finished) {
            btn.enabled = YES;
        }];
    });
}

#pragma mark - Keyboard avoidance

- (UIView *)firstResponderInView:(UIView *)view {
    if (view.isFirstResponder) { return view; }
    for (UIView *sub in view.subviews) {
        UIView *found = [self firstResponderInView:sub];
        if (found) { return found; }
    }
    return nil;
}

- (void)keyboardWillShow:(NSNotification *)note {
    self.keyboardUp = YES;
    CGRect kbFrame = [note.userInfo[UIKeyboardFrameEndUserInfoKey] CGRectValue];
    NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];

    UIEdgeInsets insets = self.scrollView.contentInset;
    insets.bottom = kbFrame.size.height + 10;
    [UIView animateWithDuration:duration animations:^{
        self.scrollView.contentInset = insets;
        self.scrollView.scrollIndicatorInsets = insets;
    }];

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.05 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIView *responder = [self firstResponderInView:self.view];
        UIView *card = responder;
        while (card && card.superview != self.scrollView) {
            card = card.superview;
        }
        if (card) {
            CGRect target = CGRectInset(card.frame, 0, -10);
            target.size.height += 14;
            [self.scrollView scrollRectToVisible:target animated:YES];
        }
    });
}

- (void)keyboardWillHide:(NSNotification *)note {
    self.keyboardUp = NO;
    NSTimeInterval duration = [note.userInfo[UIKeyboardAnimationDurationUserInfoKey] doubleValue];
    [UIView animateWithDuration:duration animations:^{
        UIEdgeInsets insets = self.scrollView.contentInset;
        CGFloat bottomSafe = 0;
        if (@available(iOS 11.0, *)) { bottomSafe = self.view.safeAreaInsets.bottom; }
        insets.bottom = 18.0 + bottomSafe;
        self.scrollView.contentInset = insets;
        self.scrollView.scrollIndicatorInsets = insets;
    }];
}

#pragma mark - Text delegates

- (BOOL)textFieldShouldReturn:(UITextField *)textField {
    [textField resignFirstResponder];
    return YES;
}

- (void)textFieldDidEndEditing:(UITextField *)textField {
    NSInteger index = textField.tag;
    NSMutableArray *items = [self currentItems];
    if (index >= 0 && index < (NSInteger)items.count) {
        items[index][@"name"] = textField.text ?: @"";
        [self saveTabs];
    }
}

- (void)textViewDidEndEditing:(UITextView *)textView {
    NSInteger index = textView.tag;
    NSMutableArray *items = [self currentItems];
    if (index >= 0 && index < (NSInteger)items.count) {
        items[index][@"code"] = textView.text ?: @"";
        [self saveTabs];
    }
}

- (void)textViewDidChange:(UITextView *)textView {
    UIView *card = textView.superview;
    UILabel *ph = (UILabel *)[card viewWithTag:9001];
    if (ph) {
        ph.hidden = textView.text.length > 0;
    }
}

@end
