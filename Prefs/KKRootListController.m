// KeyKit 设置页（模块首页 + 顶栏 / 滑键 / 底栏 / 键盘配色 子页）
#import "vendor/include/Preferences/PSListController.h"
#import "vendor/include/Preferences/PSSpecifier.h"
#import <notify.h>
#import <spawn.h>
#import <roothide.h>
#import <PhotosUI/PhotosUI.h>
#import <sys/stat.h>
#import "Shared/KKShared.h"

@interface PSListController (KKPrivate)
- (NSInteger)indexForIndexPath:(NSIndexPath *)ip;
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip;
- (void)reloadSpecifiers;
@end

#define KKAccent [UIColor colorWithRed:0.36 green:0.33 blue:0.93 alpha:1]

static UIColor *KKHex(NSString *h) {
    if (![h isKindOfClass:NSString.class] || !h.length) return nil;
    NSString *x = [h stringByTrimmingCharactersInSet:[NSCharacterSet characterSetWithCharactersInString:@"# "]];
    unsigned long long v = 0;
    if (![[NSScanner scannerWithString:x] scanHexLongLong:&v]) return nil;
    if (x.length == 6) v = (v << 8) | 0xFF; else if (x.length != 8) return nil;
    return [UIColor colorWithRed:((v >> 24) & 255) / 255.0 green:((v >> 16) & 255) / 255.0 blue:((v >> 8) & 255) / 255.0 alpha:(v & 255) / 255.0];
}
static NSString *KKHexString(UIColor *c) {
    CGFloat r = 0, g = 0, b = 0, a = 1;
    [c getRed:&r green:&g blue:&b alpha:&a];
    return [NSString stringWithFormat:@"#%02X%02X%02X%02X", (int)lround(r * 255), (int)lround(g * 255), (int)lround(b * 255), (int)lround(a * 255)];
}
static UIImage *KKCellIcon(NSString *sym, UIColor *bg) {
    UIImage *g = [[UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:14 weight:UIImageSymbolWeightSemibold]] imageWithTintColor:bg renderingMode:UIImageRenderingModeAlwaysOriginal];
    UIImage *img = [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(29, 29)] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [[bg colorWithAlphaComponent:0.15] setFill]; [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 29, 29) cornerRadius:8] fill];
        if (g) [g drawInRect:CGRectMake((29 - g.size.width) / 2, (29 - g.size.height) / 2, g.size.width, g.size.height)];
    }];
    return [img imageWithRenderingMode:UIImageRenderingModeAlwaysOriginal];
}
static UIImage *KKBigIcon(NSString *sym, UIColor *c1, UIColor *c2, CGFloat s) {
    return [[[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(s, s)] imageWithActions:^(UIGraphicsImageRendererContext *ctx) {
        UIBezierPath *p = [UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, s, s) cornerRadius:s * 0.24];
        CGContextSaveGState(ctx.CGContext); [p addClip];
        CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
        CGGradientRef gr = CGGradientCreateWithColors(cs, (__bridge CFArrayRef)@[(id)c1.CGColor, (id)c2.CGColor], NULL);
        CGContextDrawLinearGradient(ctx.CGContext, gr, CGPointZero, CGPointMake(s, s), 0);
        CGGradientRelease(gr); CGColorSpaceRelease(cs);
        CGContextRestoreGState(ctx.CGContext);
        UIImage *g = [[UIImage systemImageNamed:sym withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:s * 0.42 weight:UIImageSymbolWeightSemibold]] imageWithTintColor:UIColor.whiteColor renderingMode:UIImageRenderingModeAlwaysOriginal];
        [g drawInRect:CGRectMake((s - g.size.width) / 2, (s - g.size.height) / 2, g.size.width, g.size.height)];
    }];
}

#pragma mark - 读写

// 设置写进 cfprefsd 后，同时把设置镜像到 jbroot 文件：沙盒 App 读不到 cfprefsd，只能读文件。
// 公共镜像（0644）不含 AIKey / Script，它们单独写进 0600 的密钥文件。先写完文件再发通知，App 不会读到旧镜像
static NSDictionary *KKAllStored(void);
static NSDictionary *gLastCommitted;
static void KKCommit(void) {
    CFPreferencesAppSynchronize(KKDOMAIN);
    KKWriteMirrors(KKAllStored());
    notify_post(KKNOTIFY);
    gLastCommitted = [KKAllStored() copy];
}
// 开关 / 滑块 / 列表改值：合并 0.15 秒内的连续改动，只写一次文件、发一次通知
static BOOL gCommitPending;
static void KKCommitSoon(void) {
    if (gCommitPending) return;
    gCommitPending = YES;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ gCommitPending = NO; KKCommit(); });
}

// 兜底：任何入口（列表子页、自定义页面、PS 自己写的）改了设置都要同步镜像 + 通知。按内容指纹判断有没有变
static void KKCommitIfChanged(void) {
    NSDictionary *now = KKAllStored();
    if (gLastCommitted && [now isEqualToDictionary:gLastCommitted]) return;
    KKCommit();
}

static id KKGet(NSString *k) {
    CFPreferencesAppSynchronize(KKDOMAIN);
    id v = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)k, KKDOMAIN));
    return v ?: KKDefaults()[k];
}
static void KKSet(NSString *k, id v) {
    CFPreferencesSetAppValue((__bridge CFStringRef)k, (__bridge CFPropertyListRef)v, KKDOMAIN);
    KKCommit();
}
static NSDictionary *KKAllStored(void) {
    CFPreferencesAppSynchronize(KKDOMAIN);
    CFArrayRef keys = CFPreferencesCopyKeyList(KKDOMAIN, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    if (!keys) return @{};
    CFDictionaryRef d = CFPreferencesCopyMultiple(keys, KKDOMAIN, kCFPreferencesCurrentUser, kCFPreferencesAnyHost);
    CFRelease(keys);
    return d ? CFBridgingRelease(d) : @{};
}
static BOOL KKKeyMatches(NSString *k, NSArray *prefixes) {
    if (!prefixes) return YES;
    for (NSString *p in prefixes) if ([k hasPrefix:p]) return YES;
    return NO;
}
static BOOL KKOnKey(NSString *k) { return [KKGet(k) boolValue]; }

#pragma mark - 动作选择

@interface KKActionPicker : UITableViewController
@property (copy) NSString *current;
@property BOOL allowNone, allowText;
@property (copy) void (^onPick)(NSString *aid);
@end
@implementation KKActionPicker
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"选择动作"; }
- (NSArray *)extras {
    NSMutableArray *a = [NSMutableArray array];
    if (self.allowNone) [a addObject:@[@"", @"无", @"nosign"]];
    if (self.allowText) [a addObject:@[@"txt:", [self.current hasPrefix:@"txt:"] ? [NSString stringWithFormat:@"输入文字：%@", [self.current substringFromIndex:4]] : @"输入文字…", @"character.cursor.ibeam"]];
    return a;
}
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return [self extras].count ? 2 : 1; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return ([self extras].count && s == 0) ? [self extras].count : KKAllActions().count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"a"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"a"];
    NSArray *it = ([self extras].count && ip.section == 0) ? [self extras][ip.row] : KKAllActions()[ip.row];
    c.textLabel.text = it[1];
    c.imageView.image = [UIImage systemImageNamed:it[2]];
    c.imageView.tintColor = UIColor.systemOrangeColor;
    BOOL sel = [it[0] isEqualToString:@"txt:"] ? [self.current hasPrefix:@"txt:"] : ([it[0] length] ? [self.current isEqualToString:it[0]] : !self.current.length);
    c.accessoryType = sel ? UITableViewCellAccessoryCheckmark : UITableViewCellAccessoryNone;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    NSString *aid = ([self extras].count && ip.section == 0) ? [self extras][ip.row][0] : KKAllActions()[ip.row][0];
    if ([aid isEqualToString:@"txt:"]) {
        UIAlertController *a = [UIAlertController alertControllerWithTitle:@"输入文字" message:@"滑动时插入这段文字" preferredStyle:UIAlertControllerStyleAlert];
        [a addTextFieldWithConfigurationHandler:^(UITextField *f) { f.text = [self.current hasPrefix:@"txt:"] ? [self.current substringFromIndex:4] : @""; }];
        [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:^(UIAlertAction *x) { [tv deselectRowAtIndexPath:ip animated:YES]; }]];
        [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            NSString *t = a.textFields.firstObject.text;
            if (self.onPick) self.onPick(t.length ? [@"txt:" stringByAppendingString:t] : @"");
            [self.navigationController popViewControllerAnimated:YES];
        }]];
        [self presentViewController:a animated:YES completion:nil];
        return;
    }
    if (self.onPick) self.onPick(aid);
    [self.navigationController popViewControllerAnimated:YES];
}
@end

static NSString *KKAidTitle(NSString *aid) {
    if ([aid hasPrefix:@"txt:"]) return [NSString stringWithFormat:@"「%@」", [aid substringFromIndex:4]];
    return KKActionTitle(aid);
}

#pragma mark - 动作列表（顶栏 / 底栏 / 菜单）

@interface KKOrderController : UITableViewController
@property (copy) NSString *key;
@property (copy) NSString *longKey;   // 底栏：每个快捷方式的长按动作
@property (strong) NSMutableArray *items;
@end
@implementation KKOrderController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    NSArray *v = KKGet(self.key);
    self.items = [NSMutableArray array];
    for (id a in ([v isKindOfClass:NSArray.class] ? v : @[])) if (KKActionMap()[a]) [self.items addObject:a];
    self.tableView.editing = YES;
    self.tableView.allowsSelectionDuringEditing = YES;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"重置设置" style:UIBarButtonItemStylePlain target:self action:@selector(reset)];
}
- (void)save { KKSet(self.key, self.items.copy); }
- (void)reset {
    self.items = [KKDefaults()[self.key] mutableCopy];
    [self save];
    if (self.longKey) KKSet(self.longKey, KKDefaults()[self.longKey]);
    [self.tableView reloadData];
}
- (NSDictionary *)longMap { id m = self.longKey ? KKGet(self.longKey) : nil; return [m isKindOfClass:NSDictionary.class] ? m : @{}; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return s == 0 ? @"启用的快捷方式" : @"禁用的快捷方式"; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    if (s != 0) return nil;
    return self.longKey ? @"拖动右侧把手排序。点任意一项可设置它的长按动作。" : @"拖动右侧把手排序。按钮长按：光标/删除类会连续执行，其他按钮长按弹出动作菜单。";
}
- (NSArray *)available {
    NSMutableArray *a = [NSMutableArray array];
    for (NSArray *it in KKAllActions()) if (![self.items containsObject:it[0]]) [a addObject:it];
    return a;
}
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? self.items.count : [self available].count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"o"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"o"];
    NSArray *it = ip.section == 0 ? KKActionMap()[self.items[ip.row]] : [self available][ip.row];
    c.textLabel.text = it[1];
    NSString *lp = ip.section == 0 ? [self longMap][it[0]] : nil;
    c.detailTextLabel.text = lp.length ? [@"长按：" stringByAppendingString:KKAidTitle(lp)] : nil;
    c.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    c.imageView.image = [UIImage systemImageNamed:it[2]];
    c.imageView.tintColor = UIColor.systemOrangeColor;
    return c;
}
- (UITableViewCellEditingStyle)tableView:(UITableView *)tv editingStyleForRowAtIndexPath:(NSIndexPath *)ip {
    return ip.section == 0 ? UITableViewCellEditingStyleDelete : UITableViewCellEditingStyleInsert;
}
- (void)tableView:(UITableView *)tv commitEditingStyle:(UITableViewCellEditingStyle)st forRowAtIndexPath:(NSIndexPath *)ip {
    if (ip.section == 0) [self.items removeObjectAtIndex:ip.row];
    else [self.items addObject:[self available][ip.row][0]];
    [self save];
    [tv reloadData];
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 1) { [self tableView:tv commitEditingStyle:UITableViewCellEditingStyleInsert forRowAtIndexPath:ip]; return; }
    if (!self.longKey) return;
    NSString *aid = self.items[ip.row];
    KKActionPicker *p = [KKActionPicker new];
    p.title = [NSString stringWithFormat:@"%@ · 长按", KKActionTitle(aid)];
    p.allowNone = YES; p.allowText = YES;
    p.current = [self longMap][aid];
    NSString *lk = self.longKey;
    p.onPick = ^(NSString *x) {
        NSMutableDictionary *m = [KKGet(lk) isKindOfClass:NSDictionary.class] ? [KKGet(lk) mutableCopy] : [NSMutableDictionary dictionary];
        if (x.length) m[aid] = x; else [m removeObjectForKey:aid];
        KKSet(lk, m);
    };
    [self.navigationController pushViewController:p animated:YES];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }
- (BOOL)tableView:(UITableView *)tv canMoveRowAtIndexPath:(NSIndexPath *)ip { return ip.section == 0; }
- (NSIndexPath *)tableView:(UITableView *)tv targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to {
    if (to.section != 0) return [NSIndexPath indexPathForRow:self.items.count - 1 inSection:0];
    return to;
}
- (void)tableView:(UITableView *)tv moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    id x = self.items[from.row];
    [self.items removeObjectAtIndex:from.row];
    [self.items insertObject:x atIndex:to.row];
    [self save];
}
@end

#pragma mark - 编辑按键（滑键）

static NSMutableDictionary *KKSwipeMap(void) {
    NSDictionary *m = KKGet(@"SwipeMap");
    NSMutableDictionary *r = [NSMutableDictionary dictionary];
    if ([m isKindOfClass:NSDictionary.class]) for (NSString *k in m) r[k] = [m[k] mutableCopy];
    return r;
}
static NSString *KKSwipeSummary(NSDictionary *m) {
    NSMutableArray *a = [NSMutableArray array];
    for (NSString *d in KKDirections()) if ([m[d] length]) [a addObject:[NSString stringWithFormat:@"%@%@", @{@"up": @"↑", @"down": @"↓", @"left": @"←", @"right": @"→", @"long": @"●"}[d], KKAidTitle(m[d])]];
    return [a componentsJoinedByString:@" "];
}

@interface KKKeyController : UITableViewController
@property (copy) NSString *keyID;
@property (copy) NSString *keyTitle;
@end
@implementation KKKeyController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = self.keyTitle; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return KKDirections().count; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s { return @"在这个键上往对应方向滑或长按，执行动作或输入文字。没设置的方向保持系统原样。"; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"k"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"k"];
    NSString *d = KKDirections()[ip.row];
    c.textLabel.text = KKDirTitle(d);
    c.imageView.image = [UIImage systemImageNamed:@{@"up": @"arrow.up", @"down": @"arrow.down", @"left": @"arrow.left", @"right": @"arrow.right", @"long": @"hand.point.up.left"}[d]];
    c.imageView.tintColor = KKAccent;
    NSString *aid = KKSwipeMap()[self.keyID][d];
    c.detailTextLabel.text = aid.length ? KKAidTitle(aid) : @"无";
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSString *d = KKDirections()[ip.row];
    KKActionPicker *p = [KKActionPicker new];
    p.allowNone = YES; p.allowText = YES;
    p.current = KKSwipeMap()[self.keyID][d];
    NSString *kid = self.keyID;
    p.onPick = ^(NSString *aid) {
        NSMutableDictionary *all = KKSwipeMap();
        NSMutableDictionary *m = all[kid] ?: [NSMutableDictionary dictionary];
        if (aid.length) m[d] = aid; else [m removeObjectForKey:d];
        if (m.count) all[kid] = m; else [all removeObjectForKey:kid];
        KKSet(@"SwipeMap", all);
    };
    [self.navigationController pushViewController:p animated:YES];
}
@end

@interface KKSwipeController : UITableViewController
@end
@implementation KKSwipeController
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"编辑按键";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"重置设置" style:UIBarButtonItemStylePlain target:self action:@selector(reset)];
}
- (void)reset { KKSet(@"SwipeMap", KKDefaults()[@"SwipeMap"]); [self.tableView reloadData]; }
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 3; }
- (NSArray *)keysInSection:(NSInteger)s {
    NSArray *all = KKAllKeys();
    if (s == 0) return [all subarrayWithRange:NSMakeRange(0, 26)];
    if (s == 1) return [all subarrayWithRange:NSMakeRange(26, 10)];
    return [all subarrayWithRange:NSMakeRange(36, all.count - 36)];
}
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return @[@"字母键", @"数字键", @"功能键"][s]; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s { return s == 2 ? @"删除键按下时系统就会删一个字，所以删除键上的手势会先删一个字再执行。用滑键时建议在系统设置里关掉「滑行键入」。" : nil; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return [self keysInSection:s].count; }
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"s"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"s"];
    NSArray *k = [self keysInSection:ip.section][ip.row];
    c.textLabel.text = k[1];
    c.detailTextLabel.text = KKSwipeSummary(KKSwipeMap()[k[0]]);
    c.detailTextLabel.font = [UIFont systemFontOfSize:13];
    c.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    NSArray *k = [self keysInSection:ip.section][ip.row];
    KKKeyController *kc = [KKKeyController new];
    kc.keyID = k[0]; kc.keyTitle = k[1];
    [self.navigationController pushViewController:kc animated:YES];
}
@end

#pragma mark - 多行文本编辑

@interface KKTextController : UIViewController
@property (copy) NSString *key;
@property (copy) NSString *hint;
@property (strong) UITextView *tv;
@end
@implementation KKTextController
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    UILabel *h = [UILabel new];
    h.text = self.hint; h.numberOfLines = 0; h.font = [UIFont systemFontOfSize:13]; h.textColor = UIColor.secondaryLabelColor;
    h.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:h];
    self.tv = [UITextView new];
    self.tv.font = [self.key isEqualToString:@"Script"] ? [UIFont monospacedSystemFontOfSize:14 weight:UIFontWeightRegular] : [UIFont systemFontOfSize:16];
    self.tv.layer.cornerRadius = 12;
    self.tv.textContainerInset = UIEdgeInsetsMake(10, 8, 10, 8);
    self.tv.autocorrectionType = UITextAutocorrectionTypeNo;
    self.tv.autocapitalizationType = UITextAutocapitalizationTypeNone;
    self.tv.smartQuotesType = UITextSmartQuotesTypeNo;
    self.tv.smartDashesType = UITextSmartDashesTypeNo;
    id v = KKGet(self.key);
    self.tv.text = [v isKindOfClass:NSString.class] ? v : @"";
    self.tv.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:self.tv];
    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [h.topAnchor constraintEqualToAnchor:g.topAnchor constant:12],
        [h.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:20],
        [h.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-20],
        [self.tv.topAnchor constraintEqualToAnchor:h.bottomAnchor constant:10],
        [self.tv.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
        [self.tv.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
        [self.tv.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor constant:-12],
    ]];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemSave target:self action:@selector(save)];
}
- (void)save { KKSet(self.key, self.tv.text ?: @""); [self.navigationController popViewControllerAnimated:YES]; }
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; KKSet(self.key, self.tv.text ?: @""); }
@end

#pragma mark - 主题（图片主题 + 自定义背景图）

// 旧版纯色主题值（1~10）不再存在：一律改回默认
static BOOL KKThemeValid(NSInteger v) {
    if (v == 0 || v == 200) return YES;
    for (NSArray *e in KKPicThemes()) if ([e[0] integerValue] == v) return YES;
    return NO;
}
static void KKMigrateTheme(void) {
    NSInteger th = [KKGet(@"Theme") integerValue];
    if (!KKThemeValid(th)) KKSet(@"Theme", @0);
}

@interface KKThemePicker : UITableViewController <PHPickerViewControllerDelegate>
@property (strong) NSMutableDictionary *thumbs;
@end
@implementation KKThemePicker
- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"主题";
    self.thumbs = [NSMutableDictionary dictionary];
    self.tableView.rowHeight = 64;
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self.tableView reloadData]; }
- (NSInteger)numberOfSectionsInTableView:(UITableView *)tv { return 2; }
- (NSInteger)tableView:(UITableView *)tv numberOfRowsInSection:(NSInteger)s { return s == 0 ? 1 + KKPicThemes().count : 2; }
- (NSString *)tableView:(UITableView *)tv titleForHeaderInSection:(NSInteger)s { return s == 0 ? @"内置主题" : @"自定义背景图"; }
- (NSString *)tableView:(UITableView *)tv titleForFooterInSection:(NSInteger)s {
    return s == 0 ? @"默认 = iOS 26 风格（浅灰底、白色按键，无背景图）。图片主题：图片铺满键盘和候选栏，按键变成玻璃质感，深色图片用白字。"
                  : @"从相册选一张图作为键盘背景。可在上一页调「背景图不透明度」「背景图模糊」。";
}
// 缩略图：64x40 圆角
static UIImage *KKThumb(UIImage *src) {
    CGSize sz = CGSizeMake(64, 40);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:sz] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, sz.width, sz.height) cornerRadius:7] addClip];
        if (src) {
            CGFloat s = MAX(sz.width / src.size.width, sz.height / src.size.height);
            CGFloat w = src.size.width * s, h = src.size.height * s;
            [src drawInRect:CGRectMake((sz.width - w) / 2, (sz.height - h) / 2, w, h)];
        } else {
            [[UIColor colorWithRed:0xDE / 255.0 green:0xDF / 255.0 blue:0xE4 / 255.0 alpha:1] setFill]; UIRectFill(CGRectMake(0, 0, sz.width, sz.height));
        }
        // 画一排小按键示意
        BOOL dark = NO;
        if (src) { // 粗判深浅
            CGFloat r = 0, g = 0, b = 0, a = 1;
            UIGraphicsImageRenderer *one = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(1, 1)];
            UIImage *px = [one imageWithActions:^(UIGraphicsImageRendererContext *cc) { [src drawInRect:CGRectMake(0, 0, 1, 1)]; }];
            CGImageRef ci = px.CGImage; unsigned char d[4] = {0};
            CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            CGContextRef ctx = CGBitmapContextCreate(d, 1, 1, 8, 4, cs, kCGImageAlphaPremultipliedLast);
            if (ctx && ci) { CGContextDrawImage(ctx, CGRectMake(0, 0, 1, 1), ci); r = d[0] / 255.0; g = d[1] / 255.0; b = d[2] / 255.0; }
            if (ctx) CGContextRelease(ctx); CGColorSpaceRelease(cs); (void)a;
            dark = (0.2126 * r + 0.7152 * g + 0.0722 * b) < 0.55;
        }
        UIColor *key = src ? [UIColor colorWithWhite:1 alpha:dark ? 0.28 : 0.65] : UIColor.whiteColor;
        [key setFill];
        for (int row = 0; row < 2; row++) for (int i = 0; i < 6; i++)
            [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(4 + i * 9.8, 9 + row * 13, 8, 10) cornerRadius:2.2] fill];
    }];
}
- (UIImage *)thumbFor:(NSString *)path {
    if (!path) return KKThumb(nil);
    NSDictionary *attr = [[NSFileManager defaultManager] attributesOfItemAtPath:path error:nil];
    NSString *k = [NSString stringWithFormat:@"%@|%@", path, attr.fileModificationDate];
    UIImage *t = self.thumbs[k];
    if (!t) {
        UIImage *src = [UIImage imageWithContentsOfFile:path];
        if (!src) return nil;
        t = KKThumb(src);
        self.thumbs[k] = t;
    }
    return t;
}
- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [tv dequeueReusableCellWithIdentifier:@"t"] ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"t"];
    NSInteger cur = [KKGet(@"Theme") integerValue];
    if (!KKThemeValid(cur)) cur = 0;
    c.accessoryType = UITableViewCellAccessoryNone;
    c.detailTextLabel.text = nil;
    c.textLabel.textColor = UIColor.labelColor;
    if (ip.section == 0) {
        if (ip.row == 0) {
            c.textLabel.text = @"默认（iOS 26 风格）";
            c.detailTextLabel.text = @"浅灰毛玻璃底 · 白色按键";
            c.imageView.image = [self thumbFor:nil];
            if (cur == 0) c.accessoryType = UITableViewCellAccessoryCheckmark;
        } else {
            NSArray *e = KKPicThemes()[ip.row - 1];
            c.textLabel.text = e[1];
            c.detailTextLabel.text = [e[3] boolValue] ? @"深色玻璃 · 白字" : @"浅色玻璃 · 深字";
            c.imageView.image = [self thumbFor:jbroot([NSString stringWithFormat:@"%@/%@.jpg", KKTHEMEDIR, e[2]])];
            if (cur == [e[0] integerValue]) c.accessoryType = UITableViewCellAccessoryCheckmark;
        }
    } else {
        NSString *bg = jbroot(KKBGFILE);
        BOOL has = [[NSFileManager defaultManager] fileExistsAtPath:bg];
        if (ip.row == 0) {
            c.textLabel.text = @"使用自定义背景图";
            c.detailTextLabel.text = has ? @"已选好图片" : @"还没有图片，点这里从相册选";
            c.imageView.image = has ? [self thumbFor:bg] : [UIImage systemImageNamed:@"photo"];
            if (cur == 200) c.accessoryType = UITableViewCellAccessoryCheckmark;
        } else {
            c.textLabel.text = @"从相册选择图片…";
            c.textLabel.textColor = KKAccent;
            c.imageView.image = [UIImage systemImageNamed:@"photo.on.rectangle"];
        }
    }
    return c;
}
- (void)tableView:(UITableView *)tv didSelectRowAtIndexPath:(NSIndexPath *)ip {
    [tv deselectRowAtIndexPath:ip animated:YES];
    if (ip.section == 0) {
        KKSet(@"Theme", ip.row == 0 ? @0 : KKPicThemes()[ip.row - 1][0]);
        [tv reloadData];
        return;
    }
    BOOL has = [[NSFileManager defaultManager] fileExistsAtPath:jbroot(KKBGFILE)];
    if (ip.row == 0 && has) { KKSet(@"Theme", @200); [tv reloadData]; return; }
    PHPickerConfiguration *cfg = [PHPickerConfiguration new];
    cfg.filter = [PHPickerFilter imagesFilter];
    cfg.selectionLimit = 1;
    PHPickerViewController *pk = [[PHPickerViewController alloc] initWithConfiguration:cfg];
    pk.delegate = self;
    [self presentViewController:pk animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSItemProvider *ip = results.firstObject.itemProvider;
    if (![ip canLoadObjectOfClass:UIImage.class]) return;
    __weak typeof(self) ws = self;
    [ip loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> obj, NSError *err) {
        UIImage *img = [(NSObject *)obj isKindOfClass:UIImage.class] ? (UIImage *)obj : nil;
        if (!img) return;
        // 缩到最宽 1179 像素、方向摆正，存成 JPEG（App 进程直接读 jbroot 下的文件）
        CGFloat sc = MIN(1.0, 1179.0 / MAX(img.size.width * img.scale, 1));
        CGSize sz = CGSizeMake(round(img.size.width * img.scale * sc), round(img.size.height * img.scale * sc));
        UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat]; fmt.scale = 1; fmt.opaque = YES;
        UIImage *out = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *c) { [img drawInRect:CGRectMake(0, 0, sz.width, sz.height)]; }];
        NSData *jpg = UIImageJPEGRepresentation(out, 0.85);
        NSString *path = jbroot(KKBGFILE);
        BOOL ok = jpg && [jpg writeToFile:path atomically:YES];
        if (ok) chmod(path.fileSystemRepresentation, 0644);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!ok) {
                UIAlertController *a = [UIAlertController alertControllerWithTitle:@"保存失败" message:@"无法写入背景图文件。" preferredStyle:UIAlertControllerStyleAlert];
                [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
                [ws presentViewController:a animated:YES completion:nil];
                return;
            }
            CFPreferencesSetAppValue(CFSTR("BgStamp"), (__bridge CFPropertyListRef)@((long long)[NSDate date].timeIntervalSince1970), KKDOMAIN);
            KKSet(@"Theme", @200);
            [ws.thumbs removeAllObjects];
            [ws.tableView reloadData];
        });
    }];
}
@end

#pragma mark - 页面基类

@interface KKPage : PSListController <UIColorPickerViewControllerDelegate, UIDocumentPickerDelegate, UITextFieldDelegate>
@property (copy) NSString *pickingColorKey;
@property (copy) NSArray *importPrefixes;
@property BOOL importing;
@property (strong) UIColor *savedTint;
- (NSString *)plistName;
- (NSDictionary *)meta;
- (void)kkColorChanged;
@end

@implementation KKPage
- (void)kkColorChanged {}
- (NSString *)plistName { return @"Root"; }
- (NSDictionary *)meta { return @{}; }
- (NSArray *)specifiers {
    if (!_specifiers) _specifiers = [self loadSpecifiersFromPlistName:[self plistName] target:self bundle:[NSBundle bundleForClass:KKPage.class]];
    return _specifiers;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    static dispatch_once_t once; dispatch_once(&once, ^{ KKMigrateTheme(); KKCommit(); });   // 打开设置时补一次镜像，旧版本存的设置也同步到 App
    self.title = [self meta][@"title"] ?: @"KeyKit";
    [self table].tintColor = KKAccent;
    [self rebuildHeader];
}
- (void)viewWillAppear:(BOOL)a {
    [super viewWillAppear:a];
    UINavigationBar *nb = self.navigationController.navigationBar;
    if (!self.savedTint) self.savedTint = nb.tintColor ?: UIColor.systemBlueColor;
    [self rebuildHeader];
    [[self table] reloadData];
}
- (void)viewDidAppear:(BOOL)a { [super viewDidAppear:a]; KKCommitIfChanged(); }   // 从列表子页返回时兜底同步
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; if (gCommitPending) { gCommitPending = NO; KKCommit(); } else KKCommitIfChanged(); }
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)sp {
    [super setPreferenceValue:value specifier:sp];
    KKCommitSoon();   // plist 里不再让 PS 自己发通知：先写镜像再通知
    if ([[sp propertyForKey:@"kkRefresh"] boolValue]) dispatch_async(dispatch_get_main_queue(), ^{ [self rebuildHeader]; });
}
// 顶部卡片
- (void)rebuildHeader {
    NSDictionary *m = [self meta];
    if (!m[@"title"]) return;
    UITableView *tv = [self table];
    CGFloat W = tv.bounds.size.width ?: UIScreen.mainScreen.bounds.size.width;
    BOOL test = [m[@"test"] boolValue];
    CGFloat cardH = 96, H = 12 + cardH + (test ? 56 : 8);
    UIView *wrap = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, H)];
    UIView *card = [[UIView alloc] initWithFrame:CGRectMake(16, 12, W - 32, cardH)];
    card.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    card.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    card.layer.cornerRadius = 16; card.layer.cornerCurve = kCACornerCurveContinuous;
    UIImageView *iv = [[UIImageView alloc] initWithImage:KKBigIcon(m[@"sym"], KKHex(m[@"c1"]), KKHex(m[@"c2"]), 60)];
    iv.frame = CGRectMake(16, (cardH - 60) / 2, 60, 60);
    [card addSubview:iv];
    UILabel *t = [UILabel new];
    t.text = m[@"title"]; t.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    [t sizeToFit];
    t.frame = CGRectMake(90, 16, MIN(t.bounds.size.width, W - 32 - 90 - 70), 26);
    [card addSubview:t];
    UILabel *badge = [UILabel new];
    badge.text = [NSString stringWithFormat:@" %@ ", m[@"badge"]];
    badge.font = [UIFont systemFontOfSize:11 weight:UIFontWeightMedium];
    badge.textColor = KKAccent; badge.backgroundColor = [KKAccent colorWithAlphaComponent:0.12];
    badge.layer.cornerRadius = 5; badge.clipsToBounds = YES;
    [badge sizeToFit];
    badge.frame = CGRectMake(CGRectGetMaxX(t.frame) + 6, 21, badge.bounds.size.width + 4, 17);
    [card addSubview:badge];
    UILabel *st = [UILabel new];
    st.frame = CGRectMake(90, 44, W - 32 - 100, 20);
    st.font = [UIFont systemFontOfSize:15 weight:UIFontWeightMedium];
    NSString *status = m[@"status"];
    BOOL on = YES;
    if ([status isEqualToString:@"count"]) {
        int n = 0; for (NSString *k in @[@"ToolbarEnabled", @"SwipeEnabled", @"DockEnabled"]) n += KKOnKey(k);
        on = KKOnKey(@"Enabled") && n > 0;
        status = KKOnKey(@"Enabled") ? [NSString stringWithFormat:@"%d 个模块已启用", n] : @"总开关已关闭";
    } else if (m[@"onKey"]) {
        on = KKOnKey(m[@"onKey"]);
        status = [NSString stringWithFormat:@"%@%@", m[@"name"], on ? @"已启用" : @"未启用"];
    }
    NSMutableAttributedString *as = [[NSMutableAttributedString alloc] initWithString:@"● " attributes:@{NSForegroundColorAttributeName: on ? UIColor.systemGreenColor : UIColor.systemGrayColor, NSFontAttributeName: [UIFont systemFontOfSize:11]}];
    [as appendAttributedString:[[NSAttributedString alloc] initWithString:status attributes:@{NSForegroundColorAttributeName: UIColor.labelColor}]];
    st.attributedText = as;
    [card addSubview:st];
    UILabel *sub = [[UILabel alloc] initWithFrame:CGRectMake(90, 66, W - 32 - 100, 18)];
    sub.text = m[@"sub"]; sub.font = [UIFont systemFontOfSize:12]; sub.textColor = UIColor.secondaryLabelColor;
    sub.adjustsFontSizeToFitWidth = YES; sub.minimumScaleFactor = 0.8;
    [card addSubview:sub];
    [wrap addSubview:card];
    if (test) {
        // 试用输入框：改完设置直接在这里看效果
        UITextField *f = [[UITextField alloc] initWithFrame:CGRectMake(16, CGRectGetMaxY(card.frame) + 10, W - 32, 38)];
        f.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        f.placeholder = @"在这里试试，看起来怎么样？";
        f.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
        f.layer.cornerRadius = 10;
        f.leftView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"keyboard"]];
        f.leftView.tintColor = UIColor.tertiaryLabelColor;
        f.leftView.frame = CGRectMake(0, 0, 34, 20); f.leftView.contentMode = UIViewContentModeCenter;
        f.leftViewMode = UITextFieldViewModeAlways;
        f.returnKeyType = UIReturnKeyDone;
        f.delegate = self;
        [wrap addSubview:f];
    }
    tv.tableHeaderView = wrap;
}
- (BOOL)textFieldShouldReturn:(UITextField *)f { [f resignFirstResponder]; return YES; }

- (UITableViewCell *)tableView:(UITableView *)tv cellForRowAtIndexPath:(NSIndexPath *)ip {
    UITableViewCell *c = [super tableView:tv cellForRowAtIndexPath:ip];
    PSSpecifier *sp = nil;
    @try { sp = [self specifierAtIndex:[self indexForIndexPath:ip]]; } @catch (NSException *e) {}
    NSString *sym = [sp propertyForKey:@"kkSymbol"];
    if (sym) c.imageView.image = KKCellIcon(sym, KKHex([sp propertyForKey:@"kkColor"]) ?: KKAccent);
    else if (![sp propertyForKey:@"kkColorKey"]) c.imageView.image = nil;   // 2.10.76：无图标的行（复用的 cell 别留上一个图标）
    if ([c respondsToSelector:NSSelectorFromString(@"control")]) {
        id ctl = nil; @try { ctl = [c valueForKey:@"control"]; } @catch (NSException *e) {}
        if ([ctl isKindOfClass:UISwitch.class]) ((UISwitch *)ctl).onTintColor = KKAccent;
        if ([ctl isKindOfClass:UISlider.class]) ((UISlider *)ctl).minimumTrackTintColor = KKAccent;
        if ([ctl isKindOfClass:UISegmentedControl.class]) ((UISegmentedControl *)ctl).selectedSegmentTintColor = UIColor.systemBackgroundColor;
    }
    NSString *module = [sp propertyForKey:@"kkModule"];
    NSString *colorKey = [sp propertyForKey:@"kkColorKey"];
    if (sp.cellType == PSButtonCell) {
        NSString *act = [sp propertyForKey:@"action"];
        BOOL nav = [[sp propertyForKey:@"kkNav"] boolValue] || module || colorKey;
        BOOL danger = [[sp propertyForKey:@"kkDanger"] boolValue];
        c.textLabel.textColor = danger ? UIColor.systemRedColor : (nav ? UIColor.labelColor : KKAccent);
        c.accessoryType = (nav && !colorKey) ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
        c.accessoryView = nil;
        (void)act;
    }
    if (module) {
        BOOL on = KKOnKey(module);
        UILabel *pill = [UILabel new];
        pill.text = on ? @"开" : @"关";
        pill.font = [UIFont systemFontOfSize:12 weight:UIFontWeightSemibold];
        pill.textAlignment = NSTextAlignmentCenter;
        pill.textColor = on ? UIColor.systemGreenColor : UIColor.secondaryLabelColor;
        pill.backgroundColor = [(on ? UIColor.systemGreenColor : UIColor.systemGrayColor) colorWithAlphaComponent:0.14];
        pill.layer.cornerRadius = 11; pill.clipsToBounds = YES;
        pill.frame = CGRectMake(0, 0, 34, 22);
        UIImageView *chev = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"chevron.right" withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:13 weight:UIImageSymbolWeightSemibold]]];
        chev.tintColor = UIColor.tertiaryLabelColor;
        chev.frame = CGRectMake(42, 3, 10, 16); chev.contentMode = UIViewContentModeCenter;
        UIView *acc = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 54, 22)];
        [acc addSubview:pill]; [acc addSubview:chev];
        c.accessoryView = acc;
    }
    if (colorKey) {
        UIColor *col = KKHex(KKGet(colorKey));
        if (col) {
            UIView *sw = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 26, 26)];
            sw.backgroundColor = col; sw.layer.cornerRadius = 13;
            sw.layer.borderWidth = 1; sw.layer.borderColor = [UIColor colorWithWhite:0.5 alpha:0.3].CGColor;
            c.accessoryView = sw;
        } else {
            UILabel *l = [UILabel new]; l.text = @"跟随系统"; l.textColor = UIColor.secondaryLabelColor; l.font = [UIFont systemFontOfSize:16];
            [l sizeToFit]; c.accessoryView = l;
        }
    }
    return c;
}

#pragma mark 导航

- (void)push:(UIViewController *)vc title:(NSString *)t { if (t) vc.title = t; [self.navigationController pushViewController:vc animated:YES]; }
- (void)pushPage:(Class)cls { KKPage *p = [cls new]; [self push:p title:nil]; }
- (void)openToolbar { [self pushPage:NSClassFromString(@"KKToolbarPage")]; }
- (void)openSwipe { [self pushPage:NSClassFromString(@"KKSwipePage")]; }
- (void)openDock { [self pushPage:NSClassFromString(@"KKDockPage")]; }
- (void)openColors { [self pushPage:NSClassFromString(@"KKColorsPage")]; }
- (void)openThemes { [self push:[KKThemePicker new] title:@"主题"]; }
- (void)openTranslate { [self pushPage:NSClassFromString(@"KKTranslatePage")]; }
- (void)openLayout { [self pushPage:NSClassFromString(@"KKLayoutPage")]; }
- (void)openKeyboardOpts { [self pushPage:NSClassFromString(@"KKKeyboardOptsPage")]; }
- (void)openLetters { [self pushPage:NSClassFromString(@"KKLettersPage")]; }
- (void)order:(NSString *)key long:(NSString *)lk title:(NSString *)t { KKOrderController *o = [KKOrderController new]; o.key = key; o.longKey = lk; [self push:o title:t]; }
- (void)editToolbar { [self order:@"ToolbarItems" long:nil title:@"动作设置"]; }
- (void)editDock { [self order:@"DockItems" long:@"DockLong" title:@"快捷方式"]; }
- (void)editMenu { [self order:@"MenuItems" long:nil title:@"动作菜单"]; }
- (void)editSwipe { [self push:[KKSwipeController new] title:nil]; }
- (void)text:(NSString *)key title:(NSString *)t hint:(NSString *)h { KKTextController *c = [KKTextController new]; c.key = key; c.hint = h; [self push:c title:t]; }
- (void)editText1 { [self text:@"Text1" title:@"自定义文本1" hint:@"点按钮或手势时插入这段文字，可以多行。"]; }
- (void)editText2 { [self text:@"Text2" title:@"自定义文本2" hint:@"点按钮或手势时插入这段文字，可以多行。"]; }
- (void)editText3 { [self text:@"Text3" title:@"自定义文本3" hint:@"点按钮或手势时插入这段文字，可以多行。"]; }
- (void)editText4 { [self text:@"Text4" title:@"自定义文本4" hint:@"点按钮或手势时插入这段文字，可以多行。"]; }
- (void)editText5 { [self text:@"Text5" title:@"自定义文本5" hint:@"点按钮或手势时插入这段文字，可以多行。"]; }
- (void)editAIPrompt { [self text:@"AIPrompt" title:@"AI 处理提示词" hint:@"「AI 处理」把选中文字（没选就全部）连同这段提示词发给 AI，用结果替换原文。"]; }
- (void)editAI2Prompt { [self text:@"AI2Prompt" title:@"AI 回复提示词" hint:@"「AI 回复」读取选中文字或剪贴板里对方的消息，生成回复插入输入框。"]; }
- (void)editScript { [self text:@"Script" title:@"脚本设置" hint:@"定义 main(text)，返回的字符串替换选中文字（没选就全部）。可用变量 clipboard。"]; }
- (void)importPreset {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"导入预设" message:@"会合并到现有按键设置里，同一方向以预设为准。" preferredStyle:UIAlertControllerStyleActionSheet];
    for (NSArray *p in KKSwipePresets()) {
        [a addAction:[UIAlertAction actionWithTitle:p[0] style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
            NSMutableDictionary *all = KKSwipeMap();
            NSDictionary *pm = p[2];
            for (NSString *k in pm) {
                NSMutableDictionary *m = all[k] ?: [NSMutableDictionary dictionary];
                [m addEntriesFromDictionary:pm[k]];
                all[k] = m;
            }
            KKSet(@"SwipeMap", all);
            [self alert:@"已导入" msg:p[1]];
        }]];
    }
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view;
    a.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2, self.view.bounds.size.height / 2, 1, 1);
    [self presentViewController:a animated:YES completion:nil];
}

#pragma mark 颜色

- (void)pickColor:(PSSpecifier *)sp {
    NSString *key = [sp propertyForKey:@"kkColorKey"];
    if (!key) return;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:sp.name message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    [a addAction:[UIAlertAction actionWithTitle:@"选择颜色" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        self.pickingColorKey = key;
        UIColorPickerViewController *cp = [UIColorPickerViewController new];
        cp.supportsAlpha = YES;
        cp.selectedColor = KKHex(KKGet(key)) ?: UIColor.whiteColor;
        cp.title = sp.name;
        cp.delegate = self;
        [self presentViewController:cp animated:YES completion:nil];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"跟随系统" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        KKSet(key, nil);
        [[self table] reloadData]; [self kkColorChanged];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = self.view;
    a.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2, self.view.bounds.size.height / 2, 1, 1);
    [self presentViewController:a animated:YES completion:nil];
}
- (void)colorPickerViewControllerDidSelectColor:(UIColorPickerViewController *)vc {
    if (self.pickingColorKey) { KKSet(self.pickingColorKey, KKHexString(vc.selectedColor)); [[self table] reloadData]; [self kkColorChanged]; }
}
- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)vc {
    if (self.pickingColorKey) KKSet(self.pickingColorKey, KKHexString(vc.selectedColor));
    self.pickingColorKey = nil;
    [[self table] reloadData]; [self kkColorChanged];
}

#pragma mark 备份

- (NSArray *)backupPrefixes { return [self meta][@"keys"]; }   // nil = 全部
- (NSString *)backupName { return [self meta][@"backup"] ?: @"全部"; }
- (void)alert:(NSString *)t msg:(NSString *)m {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:t message:m preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}
- (NSDictionary *)currentSubset {
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    NSDictionary *all = KKAllStored();
    for (NSString *k in all) if (KKKeyMatches(k, [self backupPrefixes])) d[k] = all[k];
    return d;
}
- (void)autoBackup {
    NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"yyyyMMdd-HHmmss";
    NSString *dir = jbroot(@"/Library/KeyKit/Backups");
    [[NSFileManager defaultManager] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    [KKAllStored() writeToFile:[dir stringByAppendingPathComponent:[NSString stringWithFormat:@"自动备份-%@.plist", [f stringFromDate:[NSDate date]]]] atomically:YES];
}
// 2.10.85：单键图片是 jbroot 里的文件，备份/导入/恢复默认要一起带上
- (BOOL)coversKeyImages { return KKKeyMatches(@"LetImgA", [self backupPrefixes]); }
- (NSDictionary *)keyImagesData {
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    NSString *dir = jbroot(@"/Library/KeyKit");
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil] ?: @[]) {
        if (![f hasPrefix:@"keyimg-"] || ![f hasSuffix:@".jpg"]) continue;
        NSData *d = [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:f]];
        if (d) m[[f substringWithRange:NSMakeRange(7, f.length - 11)]] = d;
    }
    return m;
}
- (void)removeKeyImages {
    NSString *dir = jbroot(@"/Library/KeyKit");
    for (NSString *f in [[NSFileManager defaultManager] contentsOfDirectoryAtPath:dir error:nil] ?: @[])
        if ([f hasPrefix:@"keyimg-"] && [f hasSuffix:@".jpg"]) [[NSFileManager defaultManager] removeItemAtPath:[dir stringByAppendingPathComponent:f] error:nil];
}
- (void)exportConfig {
    NSMutableDictionary *d = [@{@"KeyKitBackup": @1, @"scope": [self backupName], @"prefs": [self currentSubset]} mutableCopy];
    if ([self coversKeyImages]) { NSDictionary *ki = [self keyImagesData]; if (ki.count) d[@"keyImages"] = ki; }
    NSDateFormatter *f = [NSDateFormatter new]; f.dateFormat = @"yyyyMMdd";
    NSURL *url = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:[NSString stringWithFormat:@"KeyKit-%@-%@.plist", [self backupName], [f stringFromDate:[NSDate date]]]]];
    if (![d writeToURL:url atomically:YES]) { [self alert:@"导出失败" msg:nil]; return; }
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initForExportingURLs:@[url] asCopy:YES];
    self.importing = NO;
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}
- (void)importConfig {
    UIDocumentPickerViewController *p = [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"com.apple.property-list", @"public.xml", @"public.data"] inMode:UIDocumentPickerModeImport];
    self.importing = YES;
    p.delegate = self;
    [self presentViewController:p animated:YES completion:nil];
}
- (void)documentPicker:(UIDocumentPickerViewController *)c didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls {
    if (!self.importing) { [self alert:@"已导出" msg:nil]; return; }
    self.importing = NO;
    NSURL *u = urls.firstObject;
    BOOL acc = [u startAccessingSecurityScopedResource];
    NSDictionary *d = [NSDictionary dictionaryWithContentsOfURL:u];
    if (acc) [u stopAccessingSecurityScopedResource];
    NSDictionary *prefs = [d[@"prefs"] isKindOfClass:NSDictionary.class] ? d[@"prefs"] : nil;
    if (!prefs) { [self alert:@"导入失败" msg:@"不是 KeyKit 导出的配置文件。"]; return; }
    [self autoBackup];
    int n = 0;
    for (NSString *k in prefs) if (KKKeyMatches(k, [self backupPrefixes])) { CFPreferencesSetAppValue((__bridge CFStringRef)k, (__bridge CFPropertyListRef)prefs[k], KKDOMAIN); n++; }
    NSDictionary *ki = [d[@"keyImages"] isKindOfClass:NSDictionary.class] ? d[@"keyImages"] : nil;
    if (ki.count && [self coversKeyImages]) {
        for (NSString *k in ki) {
            if (![ki[k] isKindOfClass:NSData.class] || k.length > 12 || [k containsString:@"/"]) continue;
            NSString *path = jbroot([NSString stringWithFormat:@"/Library/KeyKit/keyimg-%@.jpg", k]);
            if ([ki[k] writeToFile:path atomically:YES]) chmod(path.fileSystemRepresentation, 0644);
        }
    }
    KKCommit();
    [self reloadSpecifiers];
    [self rebuildHeader];
    [self alert:@"已导入" msg:[NSString stringWithFormat:@"导入了 %d 项设置，原配置已自动备份。", n]];
}
- (void)resetConfig {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"恢复默认设置？" message:[self backupPrefixes] ? @"只清除这个模块的设置，其他模块不受影响。" : @"清除所有模块已保存的设置。" preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [a addAction:[UIAlertAction actionWithTitle:@"恢复" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [self autoBackup];
        for (NSString *k in KKAllStored()) if (KKKeyMatches(k, [self backupPrefixes])) CFPreferencesSetAppValue((__bridge CFStringRef)k, NULL, KKDOMAIN);
        if ([self coversKeyImages]) [self removeKeyImages];
        KKCommit();
        [self reloadSpecifiers];
        [self rebuildHeader];
    }]];
    [self presentViewController:a animated:YES completion:nil];
}
- (void)respring {
    pid_t pid;
    const char *sb[] = { "sbreload", NULL };
    if (posix_spawn(&pid, jbroot("/usr/bin/sbreload"), NULL, NULL, (char *const *)sb, NULL) != 0) {
        const char *k[] = { "killall", "-9", "SpringBoard", NULL };
        posix_spawn(&pid, jbroot("/usr/bin/killall"), NULL, NULL, (char *const *)k, NULL);
    }
}
@end

#pragma mark - 列表子页（主题、位置等）：选中即写镜像 + 通知

@interface PSListItemsController : PSListController
@end
@interface KKListItemsController : PSListItemsController
@end
@implementation KKListItemsController
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)sp {
    [super setPreferenceValue:value specifier:sp];
    KKCommitSoon();
}
- (void)viewWillDisappear:(BOOL)a { [super viewWillDisappear:a]; if (gCommitPending) gCommitPending = NO; KKCommitIfChanged(); }
@end

#pragma mark - 各页

@interface KKRootListController : KKPage
@end
@implementation KKRootListController
- (NSString *)plistName { return @"Root"; }
- (NSDictionary *)meta {
    NSString *ver = [NSBundle bundleForClass:self.class].infoDictionary[@"CFBundleShortVersionString"] ?: @"";
    return @{@"title": @"KeyKit", @"badge": ver, @"status": @"count", @"sub": @"一个键盘，三重增强。", @"sym": @"keyboard.badge.ellipsis", @"c1": @"6E5BFF", @"c2": @"3F2BD9"};
}
@end

@interface KKToolbarPage : KKPage
@end
@implementation KKToolbarPage
- (NSString *)plistName { return @"Toolbar"; }
- (NSDictionary *)meta {
    return @{@"title": @"顶栏", @"badge": @"SquidExtender 式", @"name": @"顶栏", @"onKey": @"ToolbarEnabled", @"sub": @"键盘上方的快捷动作栏", @"sym": @"menubar.rectangle", @"c1": @"9B7BFF", @"c2": @"6E4BF0", @"test": @YES, @"backup": @"顶栏",
             @"keys": @[@"Toolbar", @"Menu", @"Text", @"DateFormat", @"TimeFormat", @"AI", @"Translate", @"Script", @"Sound", @"ButtonAnim", @"Haptics"]};
}
@end

@interface KKSwipePage : KKPage
@end
@implementation KKSwipePage
- (NSString *)plistName { return @"Swipe"; }
- (NSDictionary *)meta {
    return @{@"title": @"滑键", @"badge": @"SwipeExtenderX 式", @"name": @"滑键", @"onKey": @"SwipeEnabled", @"sub": @"在按键上滑动输入符号或执行动作", @"sym": @"hand.draw.fill", @"c1": @"5AA2FF", @"c2": @"2F6BF0", @"test": @YES, @"backup": @"滑键",
             @"keys": @[@"Swipe", @"LongPressDelay"]};
}
@end

@interface KKDockPage : KKPage
@end
@implementation KKDockPage
- (NSString *)plistName { return @"Dock"; }
- (NSDictionary *)meta {
    return @{@"title": @"底栏", @"badge": @"DockX 式", @"name": @"底栏", @"onKey": @"DockEnabled", @"sub": @"键盘下方的快捷方式栏", @"sym": @"dock.rectangle", @"c1": @"34C79A", @"c2": @"14A37F", @"test": @YES, @"backup": @"底栏",
             @"keys": @[@"Dock"]};
}
@end

@interface KKColorsPage : KKPage
@end
@implementation KKColorsPage
- (NSString *)plistName { return @"Colors"; }
- (NSDictionary *)meta {
    return @{@"title": @"键盘配色", @"badge": @"外观", @"name": @"键盘配色", @"onKey": @"ColorsEnabled", @"sub": @"按键、背景、阴影与描边", @"sym": @"paintpalette.fill", @"c1": @"FFB340", @"c2": @"FF7A2F", @"test": @YES, @"backup": @"配色",
             @"keys": @[@"Colors", @"CharBg", @"CharFg", @"FuncBg", @"FuncFg", @"Shadow", @"Stroke", @"KbBg", @"Tint", @"Let", @"ColorPreset", @"ToolColorIcons", @"GlassKeys"]};
}
@end

@interface KKTranslatePage : KKPage
@end
@implementation KKTranslatePage
- (NSString *)plistName { return @"Translate"; }
- (NSDictionary *)meta { return @{}; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"翻译与 AI"; }
@end

@interface KKLayoutPage : KKPage
@end
@implementation KKLayoutPage
- (NSString *)plistName { return @"Layout"; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"布局设置"; }
@end

// 2.10.80：单键图片裁剪：图片可拖动、双指缩放，中间的框是按键比例，框里的部分就是这个键的图
@interface KKCropVC : UIViewController <UIScrollViewDelegate>
@property (nonatomic, strong) UIImage *image;
@property (nonatomic) CGFloat ratio;
@property (nonatomic, copy) void (^done)(UIImage *out);
@end
@implementation KKCropVC {
    UIScrollView *_sv; UIImageView *_iv; UIView *_mask; CAShapeLayer *_shade; CGRect _crop;
}
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"移动和缩放";
    self.view.backgroundColor = UIColor.blackColor;
    self.navigationItem.leftBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemCancel target:self action:@selector(kkCancel)];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone target:self action:@selector(kkDone)];
    _sv = [UIScrollView new]; _sv.delegate = self; _sv.showsVerticalScrollIndicator = _sv.showsHorizontalScrollIndicator = NO;
    _sv.contentInsetAdjustmentBehavior = UIScrollViewContentInsetAdjustmentNever; _sv.alwaysBounceVertical = _sv.alwaysBounceHorizontal = YES;
    _iv = [[UIImageView alloc] initWithImage:self.image];
    [_sv addSubview:_iv]; [self.view addSubview:_sv];
    _mask = [UIView new]; _mask.userInteractionEnabled = NO;
    _shade = [CAShapeLayer layer]; _shade.fillRule = kCAFillRuleEvenOdd; _shade.fillColor = [UIColor colorWithWhite:0 alpha:0.55].CGColor;
    [_mask.layer addSublayer:_shade]; [self.view addSubview:_mask];
}
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect B = self.view.bounds;
    if (CGRectEqualToRect(_sv.frame, B)) return;
    _sv.frame = B; _mask.frame = B;
    CGFloat r = self.ratio > 0.1 ? self.ratio : 0.74;
    CGFloat w = B.size.width * 0.7, h = w / r;
    CGFloat maxH = B.size.height * 0.6; if (h > maxH) { h = maxH; w = h * r; }
    _crop = CGRectMake((B.size.width - w) / 2, (B.size.height - h) / 2, w, h);
    UIBezierPath *p = [UIBezierPath bezierPathWithRect:B];
    [p appendPath:[UIBezierPath bezierPathWithRoundedRect:_crop cornerRadius:8]];
    _shade.path = p.CGPath; _shade.frame = B;
    CGSize is = self.image.size; if (is.width < 1 || is.height < 1) return;
    _iv.frame = CGRectMake(0, 0, is.width, is.height); _sv.contentSize = is;
    CGFloat mn = MAX(w / is.width, h / is.height);
    _sv.minimumZoomScale = mn; _sv.maximumZoomScale = mn * 6; _sv.zoomScale = mn;
    _sv.contentInset = UIEdgeInsetsMake(_crop.origin.y, _crop.origin.x, B.size.height - CGRectGetMaxY(_crop), B.size.width - CGRectGetMaxX(_crop));
    _sv.contentOffset = CGPointMake((is.width * mn - w) / 2 - _crop.origin.x, (is.height * mn - h) / 2 - _crop.origin.y);
}
- (UIView *)viewForZoomingInScrollView:(UIScrollView *)sv { return _iv; }
- (void)kkCancel { [self dismissViewControllerAnimated:YES completion:nil]; }
- (void)kkDone {
    CGFloat z = _sv.zoomScale; if (z <= 0) return;
    CGRect src = CGRectMake((_sv.contentOffset.x + _crop.origin.x) / z, (_sv.contentOffset.y + _crop.origin.y) / z, _crop.size.width / z, _crop.size.height / z);
    CGSize sz = CGSizeMake(round(240 * _crop.size.width / _crop.size.height), 240);
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat]; fmt.scale = 1; fmt.opaque = YES;
    UIImage *img = self.image;
    UIImage *out = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *c) {
        CGFloat k = sz.width / src.size.width;
        [UIColor.blackColor setFill]; UIRectFill(CGRectMake(0, 0, sz.width, sz.height));
        [img drawInRect:CGRectMake(-src.origin.x * k, -src.origin.y * k, img.size.width * k, img.size.height * k)];
    }];
    void (^d)(UIImage *) = self.done;
    [self dismissViewControllerAnimated:YES completion:^{ if (d) d(out); }];
}
@end

@interface KKLettersPage : KKPage <PHPickerViewControllerDelegate>
- (NSArray<UIButton *> *)kkKeys;
- (BOOL)kkSplitWholeImage:(UIImage *)img;
- (void)kkPickImageFor:(NSString *)ch;
- (BOOL)kkWriteKeyImage:(UIImage *)out key:(NSString *)ch;
@end
@implementation KKLettersPage {
    NSMutableArray<UIButton *> *_keys;
    UIView *_kb;
    NSString *_imgKey;
}
- (NSString *)plistName { return @"Letters"; }
- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"逐个按键颜色";
    _keys = [NSMutableArray array];
    _kb = [UIView new];
    // 2.10.75：功能键也能单独设色/配图（键名 = 设置里 Let<键名>）
    NSArray *ids = @[@"1",@"2",@"3",@"4",@"5",@"6",@"7",@"8",@"9",@"0",
                     @"Q",@"W",@"E",@"R",@"T",@"Y",@"U",@"I",@"O",@"P",
                     @"A",@"S",@"D",@"F",@"G",@"H",@"J",@"K",@"L",
                     @"shift",@"Z",@"X",@"C",@"V",@"B",@"N",@"M",@"delete",
                     @"more",@"globe",@"dictation",@"space",@"return"];
    NSDictionary *titles = @{@"shift": @"⇧", @"delete": @"⌫", @"more": @"123", @"globe": @"🌐", @"dictation": @"🎤", @"space": @"空格", @"return": @"换行"};
    for (NSString *kid in ids) {
            UIButton *b = [UIButton buttonWithType:UIButtonTypeCustom];
            b.accessibilityIdentifier = kid;
            [b setTitle:titles[kid] ?: kid forState:UIControlStateNormal];
            b.titleLabel.font = [UIFont systemFontOfSize:(titles[kid] && kid.length > 4 && ![kid isEqualToString:@"shift"] && ![kid isEqualToString:@"delete"] ? 15 : 20) weight:UIFontWeightRegular];
            b.layer.cornerRadius = 6;
            b.clipsToBounds = NO;
            b.layer.shadowColor = UIColor.blackColor.CGColor; b.layer.shadowOpacity = 0.25;
            b.layer.shadowOffset = CGSizeMake(0, 1); b.layer.shadowRadius = 0;
            [b addTarget:self action:@selector(kkTapKey:) forControlEvents:UIControlEventTouchUpInside];
            [_keys addObject:b]; [_kb addSubview:b];
        }
    _kb.layer.cornerRadius = 12;
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"整图" style:UIBarButtonItemStylePlain target:self action:@selector(kkWholeMenu:)];   // 2.10.80
    [self kkLayoutKeyboard];
    [self kkColorChanged];
}
- (void)viewDidLayoutSubviews { [super viewDidLayoutSubviews]; [self kkLayoutKeyboard]; }
- (void)kkLayoutKeyboard {
    UITableView *t = [self table];
    CGFloat W = t.bounds.size.width; if (W < 100) W = UIScreen.mainScreen.bounds.size.width;
    CGFloat pad = 16, inset = 4, gap = 6, rowGap = 11;
    CGFloat kw = (W - 2 * pad - 2 * inset - 9 * gap) / 10, kh = kw * 1.36;
    CGFloat H = 5 * kh + 4 * rowGap + 2 * 8;
    _kb.frame = CGRectMake(pad, 12, W - 2 * pad, H);
    CGFloat BW = _kb.bounds.size.width;
    NSArray *rows = @[@10, @10, @9]; NSUInteger k = 0;
    for (NSUInteger r = 0; r < 3; r++) {
        NSUInteger n = [rows[r] unsignedIntegerValue];
        CGFloat rw = n * kw + (n - 1) * gap, x = (BW - rw) / 2;
        for (NSUInteger i = 0; i < n; i++, k++) _keys[k].frame = CGRectMake(x + i * (kw + gap), 8 + r * (kh + rowGap), kw, kh);
    }
    if (_keys.count < 43) return;
    // 第 4 排：⇧ + ZXCVBNM + ⌫（像系统键盘，两侧功能键 1.4 宽）
    CGFloat y3 = 8 + 3 * (kh + rowGap), fw = kw * 1.4, lx = inset;
    CGFloat rw7 = 7 * kw + 6 * gap, x7 = (BW - rw7) / 2;
    _keys[k++].frame = CGRectMake(lx, y3, fw, kh);
    for (NSUInteger i = 0; i < 7; i++, k++) _keys[k].frame = CGRectMake(x7 + i * (kw + gap), y3, kw, kh);
    _keys[k++].frame = CGRectMake(BW - inset - fw, y3, fw, kh);
    // 第 5 排：123 🌐 🎤 空格 换行
    CGFloat y4 = 8 + 4 * (kh + rowGap), sw = kw * 1.2, rtw = kw * 2.0;
    CGFloat x = inset;
    for (NSUInteger i = 0; i < 3; i++, k++) { _keys[k].frame = CGRectMake(x, y4, sw, kh); x += sw + gap; }
    CGFloat spw = BW - inset - rtw - gap - x;
    _keys[k++].frame = CGRectMake(x, y4, spw, kh);
    _keys[k++].frame = CGRectMake(BW - inset - rtw, y4, rtw, kh);
    UIView *h = t.tableHeaderView;
    if (!h || h.bounds.size.width != W || h.bounds.size.height != H + 24) {
        h = [[UIView alloc] initWithFrame:CGRectMake(0, 0, W, H + 24)];
        [h addSubview:_kb];
        t.tableHeaderView = h;
    }
}
- (void)kkColorChanged {
    // 2.10.65：在键盘图上设了字母色，就自动把「字母键配色」切到逐个自定义、打开自定义配色（否则设了不生效）
    BOOL any = NO;
    for (UIButton *b in _keys) { NSString *ch = b.accessibilityIdentifier;
        if (KKGet([@"Let" stringByAppendingString:ch]) || KKGet([@"LetFg" stringByAppendingString:ch]) || [KKGet([@"LetImg" stringByAppendingString:ch]) longLongValue] > 0) { any = YES; break; } }
    if (any && _kb.window) {
        if ([KKGet(@"LetterScheme") integerValue] != 7) KKSet(@"LetterScheme", @7);
        if (![KKGet(@"ColorsEnabled") boolValue]) KKSet(@"ColorsEnabled", @YES);
    }
    BOOL dark = self.traitCollection.userInterfaceStyle == UIUserInterfaceStyleDark;
    _kb.backgroundColor = dark ? [UIColor colorWithWhite:0.17 alpha:1] : [UIColor colorWithRed:0.82 green:0.83 blue:0.86 alpha:1];
    UIColor *def = KKHex(KKGet(dark ? @"CharBgD" : @"CharBgL")) ?: (dark ? [UIColor colorWithWhite:0.42 alpha:1] : UIColor.whiteColor);
    for (UIButton *b in _keys) {
        NSString *ch = b.accessibilityIdentifier;
        UIColor *c = KKHex(KKGet([@"Let" stringByAppendingString:ch]));
        UIColor *bg = c ?: def;
        b.backgroundColor = bg;
        CGFloat r = 1, g = 1, bl = 1, a = 1; [bg getRed:&r green:&g blue:&bl alpha:&a];
        BOOL light = (0.299 * r + 0.587 * g + 0.114 * bl) > 0.6 || a < 0.4;
        [b setTitleColor:(light ? (dark && !c ? UIColor.whiteColor : UIColor.blackColor) : UIColor.whiteColor) forState:UIControlStateNormal];
        b.layer.borderWidth = c ? 0 : 0;
        // 2.10.74：设了图片的键显示图片缩略
        UIImageView *iv = (UIImageView *)[b viewWithTag:7401];
        UIImage *img = [KKGet([@"LetImg" stringByAppendingString:ch]) longLongValue] > 0 ? [UIImage imageWithContentsOfFile:jbroot([NSString stringWithFormat:@"/Library/KeyKit/keyimg-%@.jpg", ch])] : nil;
        if (img) {
            if (!iv) { iv = [UIImageView new]; iv.tag = 7401; iv.contentMode = UIViewContentModeScaleAspectFill; iv.clipsToBounds = YES; iv.layer.cornerRadius = 6; iv.userInteractionEnabled = NO; [b insertSubview:iv atIndex:0]; }
            iv.frame = b.bounds; iv.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight; iv.image = img;
            unsigned char px[4] = {0}; CGColorSpaceRef cs = CGColorSpaceCreateDeviceRGB();
            CGContextRef bc = CGBitmapContextCreate(px, 1, 1, 8, 4, cs, kCGImageAlphaPremultipliedLast); CGColorSpaceRelease(cs);
            if (bc && img.CGImage) { CGContextDrawImage(bc, CGRectMake(0, 0, 1, 1), img.CGImage); CGContextRelease(bc); } else if (bc) CGContextRelease(bc);
            BOOL lt = (0.299 * px[0] + 0.587 * px[1] + 0.114 * px[2]) / 255.0 > 0.6;
            [b setTitleColor:(lt ? UIColor.blackColor : UIColor.whiteColor) forState:UIControlStateNormal];
            [b bringSubviewToFront:b.titleLabel];
        } else [iv removeFromSuperview];
        UIColor *uf = KKHex(KKGet([@"LetFg" stringByAppendingString:ch]));   // 2.10.80 单键字色
        if (uf) [b setTitleColor:uf forState:UIControlStateNormal];
    }
}
- (void)traitCollectionDidChange:(UITraitCollection *)p { [super traitCollectionDidChange:p]; [self kkColorChanged]; }
- (void)kkTapKey:(UIButton *)b {
    NSString *ch = b.accessibilityIdentifier;
    BOOL digit = ch.length == 1 && [ch characterAtIndex:0] >= '0' && [ch characterAtIndex:0] <= '9';
    NSDictionary *fn = @{@"shift": @"Shift 键", @"delete": @"删除键", @"more": @"123 键", @"globe": @"地球键", @"dictation": @"听写键", @"space": @"空格键", @"return": @"换行/发送键"};
    NSString *name = fn[ch] ?: [NSString stringWithFormat:@"%@ %@", digit ? @"数字" : @"字母", ch];
    BOOL hasImg = [KKGet([@"LetImg" stringByAppendingString:ch]) longLongValue] > 0;
    UIAlertController *a = [UIAlertController alertControllerWithTitle:name message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:@"设置颜色" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {
        PSSpecifier *sp = [PSSpecifier preferenceSpecifierNamed:name target:ws set:nil get:nil detail:nil cell:PSButtonCell edit:nil];
        [sp setProperty:[@"Let" stringByAppendingString:ch] forKey:@"kkColorKey"];
        [ws pickColor:sp];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"设置字色" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) {   // 2.10.80
        PSSpecifier *sp = [PSSpecifier preferenceSpecifierNamed:[name stringByAppendingString:@" 字色"] target:ws set:nil get:nil detail:nil cell:PSButtonCell edit:nil];
        [sp setProperty:[@"LetFg" stringByAppendingString:ch] forKey:@"kkColorKey"];
        [ws pickColor:sp];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:hasImg ? @"更换图片" : @"设置图片" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [ws kkPickImageFor:ch]; }]];
    if (hasImg) [a addAction:[UIAlertAction actionWithTitle:@"删除图片" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        [[NSFileManager defaultManager] removeItemAtPath:jbroot([NSString stringWithFormat:@"/Library/KeyKit/keyimg-%@.jpg", ch]) error:nil];
        KKSet([@"LetImg" stringByAppendingString:ch], @0);
        [ws kkColorChanged];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.sourceView = b; a.popoverPresentationController.sourceRect = b.bounds;
    [self presentViewController:a animated:YES completion:nil];
}
// 2.10.80：一张大图铺满整个键盘，按页面上每个键的位置切成小图
- (void)kkWholeMenu:(UIBarButtonItem *)bi {
    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"整图" message:@"选一张图铺满整个键盘，每个键切到自己那一块；已设的单键图片会被替换。" preferredStyle:UIAlertControllerStyleActionSheet];
    __weak typeof(self) ws = self;
    [a addAction:[UIAlertAction actionWithTitle:@"选一张图铺满全部按键" style:UIAlertActionStyleDefault handler:^(UIAlertAction *x) { [ws kkPickImageFor:@"*"]; }]];
    [a addAction:[UIAlertAction actionWithTitle:@"清除全部按键图片" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *x) {
        for (UIButton *b in ws.kkKeys) {
            NSString *k = b.accessibilityIdentifier;
            [[NSFileManager defaultManager] removeItemAtPath:jbroot([NSString stringWithFormat:@"/Library/KeyKit/keyimg-%@.jpg", k]) error:nil];
            if ([KKGet([@"LetImg" stringByAppendingString:k]) longLongValue] > 0) KKSet([@"LetImg" stringByAppendingString:k], @0);
        }
        [ws kkColorChanged];
    }]];
    [a addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    a.popoverPresentationController.barButtonItem = bi;
    [self presentViewController:a animated:YES completion:nil];
}
- (NSArray<UIButton *> *)kkKeys { return _keys; }
- (BOOL)kkWriteKeyImage:(UIImage *)out key:(NSString *)ch {
    NSData *jpg = UIImageJPEGRepresentation(out, 0.9);
    NSString *path = jbroot([NSString stringWithFormat:@"/Library/KeyKit/keyimg-%@.jpg", ch]);
    BOOL ok = jpg && [jpg writeToFile:path atomically:YES];
    if (ok) chmod(path.fileSystemRepresentation, 0644);
    return ok;
}
- (BOOL)kkSplitWholeImage:(UIImage *)img {
    // 图等比铺满键盘框（aspect fill），每个键取它在框里那一块
    CGSize B = _kb.bounds.size; if (B.width < 10 || B.height < 10) return NO;
    UIGraphicsImageRendererFormat *fmt = [UIGraphicsImageRendererFormat preferredFormat]; fmt.scale = 1; fmt.opaque = YES;
    CGFloat s0 = MAX(B.width / MAX(img.size.width, 1), B.height / MAX(img.size.height, 1));
    CGSize dsz = CGSizeMake(img.size.width * s0, img.size.height * s0);
    CGPoint o = CGPointMake((B.width - dsz.width) / 2, (B.height - dsz.height) / 2);
    BOOL all = YES;
    for (UIButton *b in _keys) {
        CGRect f = b.frame;
        CGFloat px = 240.0 / MAX(f.size.height, 1);   // 每点多少像素：高 240
        CGSize sz = CGSizeMake(round(f.size.width * px), 240);
        UIImage *out = [[[UIGraphicsImageRenderer alloc] initWithSize:sz format:fmt] imageWithActions:^(UIGraphicsImageRendererContext *c) {
            [img drawInRect:CGRectMake((o.x - f.origin.x) * px, (o.y - f.origin.y) * px, dsz.width * px, dsz.height * px)];
        }];
        if (![self kkWriteKeyImage:out key:b.accessibilityIdentifier]) all = NO;
    }
    return all;
}
- (void)kkPickImageFor:(NSString *)ch {
    _imgKey = ch;
    PHPickerConfiguration *cfg = [PHPickerConfiguration new];
    cfg.filter = [PHPickerFilter imagesFilter];
    cfg.selectionLimit = 1;
    PHPickerViewController *pk = [[PHPickerViewController alloc] initWithConfiguration:cfg];
    pk.delegate = self;
    [self presentViewController:pk animated:YES completion:nil];
}
- (void)picker:(PHPickerViewController *)picker didFinishPicking:(NSArray<PHPickerResult *> *)results {
    [picker dismissViewControllerAnimated:YES completion:nil];
    NSString *ch = _imgKey; if (!ch) return;
    NSItemProvider *ip = results.firstObject.itemProvider;
    if (![ip canLoadObjectOfClass:UIImage.class]) return;
    __weak typeof(self) ws = self;
    [ip loadObjectOfClass:UIImage.class completionHandler:^(id<NSItemProviderReading> obj, NSError *err) {
        UIImage *img = [(NSObject *)obj isKindOfClass:UIImage.class] ? (UIImage *)obj : nil;
        if (!img) return;
        if ([ch isEqualToString:@"*"]) {   // 2.10.80 整图
            dispatch_async(dispatch_get_main_queue(), ^{
                __strong typeof(ws) ss = ws; if (!ss) return;
                BOOL ok = [ss kkSplitWholeImage:img];
                long long st = (long long)([NSDate date].timeIntervalSince1970 * 1000);
                for (UIButton *b in ss.kkKeys) CFPreferencesSetAppValue((__bridge CFStringRef)[@"LetImg" stringByAppendingString:b.accessibilityIdentifier], (__bridge CFPropertyListRef)@(st), KKDOMAIN);
                KKSet(@"LetterScheme", @7);
                [ss kkColorChanged];
                if (!ok) {
                    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"部分保存失败" message:@"有的按键图片没写进去。" preferredStyle:UIAlertControllerStyleAlert];
                    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
                    [ss presentViewController:a animated:YES completion:nil];
                }
            });
            return;
        }
        // 2.10.80：先弹裁剪框，按这个键的比例拖动/缩放选区，再存高 240 像素的 JPEG
        dispatch_async(dispatch_get_main_queue(), ^{
            __strong typeof(ws) ss = ws; if (!ss) return;
            CGFloat ratio = 0.74;
            for (UIButton *b in ss.kkKeys) if ([b.accessibilityIdentifier isEqualToString:ch] && b.bounds.size.height > 1) ratio = b.bounds.size.width / b.bounds.size.height;
            KKCropVC *cv = [KKCropVC new];
            cv.image = img; cv.ratio = ratio;
            cv.done = ^(UIImage *out) {
                __strong typeof(ws) s2 = ws; if (!s2 || !out) return;
                if (![s2 kkWriteKeyImage:out key:ch]) {
                    UIAlertController *a = [UIAlertController alertControllerWithTitle:@"保存失败" message:@"无法写入图片文件。" preferredStyle:UIAlertControllerStyleAlert];
                    [a addAction:[UIAlertAction actionWithTitle:@"好" style:UIAlertActionStyleCancel handler:nil]];
                    [s2 presentViewController:a animated:YES completion:nil];
                    return;
                }
                KKSet([@"LetImg" stringByAppendingString:ch], @((long long)([NSDate date].timeIntervalSince1970 * 1000)));
                [s2 kkColorChanged];
            };
            UINavigationController *nc = [[UINavigationController alloc] initWithRootViewController:cv];
            nc.modalPresentationStyle = UIModalPresentationFullScreen;
            [ss presentViewController:nc animated:YES completion:nil];
        });
    }];
}
@end

@interface KKKeyboardOptsPage : KKPage
@end
@implementation KKKeyboardOptsPage
- (NSString *)plistName { return @"KeyboardOpts"; }
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"键盘设置"; }
@end
