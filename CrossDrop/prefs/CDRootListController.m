#import <Preferences/PSListController.h>
#import <Preferences/PSSpecifier.h>
#import <Foundation/Foundation.h>
#include "DTWCfg.h"
@interface UIImage (CDIcon)
+ (UIImage *)_applicationIconImageForBundleIdentifier:(NSString *)b format:(int)f scale:(CGFloat)s;
@end
#include <roothide.h>
// 设置项的 key → 对应 App 的图标（src_<bundle> / dock_<bundle> / pos_dock_<bundle>，收藏/微盘单独处理）
static UIImage *CDIconForKey(NSString *key) {
    if ([key hasPrefix:@"pos_"]) key = [key substringFromIndex:4];
    UIImage *im = nil;
    if ([key isEqualToString:@"src___wwfav"]) key = @"dock__wwfav";
    if ([key isEqualToString:@"dock__wwfav"]) im = [UIImage imageWithContentsOfFile:jbroot(@"/Library/Application Support/CrossDrop/fav.png")];
    else if ([key isEqualToString:@"dock__wwdisk"]) im = [[UIImage systemImageNamed:@"externaldrive.fill"] imageWithTintColor:UIColor.systemBlueColor renderingMode:UIImageRenderingModeAlwaysOriginal];
    else {
        NSString *bid = [key hasPrefix:@"src_"] ? [key substringFromIndex:4] : ([key hasPrefix:@"dock_"] ? [key substringFromIndex:5] : nil);
        if (bid && [UIImage respondsToSelector:@selector(_applicationIconImageForBundleIdentifier:format:scale:)])
            im = [UIImage _applicationIconImageForBundleIdentifier:bid format:0 scale:UIScreen.mainScreen.scale];
    }
    if (!im) return nil;
    UIGraphicsImageRenderer *r = [[UIGraphicsImageRenderer alloc] initWithSize:CGSizeMake(29, 29)];
    return [r imageWithActions:^(UIGraphicsImageRendererContext *c) {
        [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(0, 0, 29, 29) cornerRadius:6.5] addClip];
        [im drawInRect:CGRectMake(0, 0, 29, 29)];
    }];
}
@interface CDBaseListController : PSListController
- (NSString *)cdPlist;
@end
@implementation CDBaseListController
- (NSString *)cdPlist { return @"Root"; }
- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:[self cdPlist] target:self];
        for (PSSpecifier *sp in _specifiers) { // 开关前面带上 App 图标
            NSString *k = [sp propertyForKey:@"key"];
            if (![k hasPrefix:@"src_"] && ![k hasPrefix:@"dock"]) continue;
            UIImage *ic = CDIconForKey(k); if (ic) [sp setProperty:ic forKey:@"iconImage"];
        }
    }
    return _specifiers;
}
// 读全部页面的设置值，压进系统通知状态，各 App 下次拖拽就生效（不依赖桌面）
- (void)cdPush {
    // loadSpecifiersFromPlistName 会顺手把页面标题改成那个 plist 的标题，读完要还原（否则「图标顺序」顶栏会显示别的页名）
    NSString *keepTitle = self.title, *keepNav = self.navigationItem.title;
    NSMutableDictionary *vals = [NSMutableDictionary dictionary];
    for (NSString *pl in @[@"Root", @"Sources", @"Icons", @"Order", @"Timing"]) {
        NSArray *sps = [pl isEqualToString:[self cdPlist]] ? [self specifiers] : [self loadSpecifiersFromPlistName:pl target:self];
        for (PSSpecifier *sp in sps) {
            NSString *k = [sp propertyForKey:@"key"]; if (!k) continue;
            id v = [self readPreferenceValue:sp];
            if (v) vals[k] = v;
        }
    }
    DTWCfgPush(^id(NSString *k) { return vals[k]; });
    self.title = keepTitle; self.navigationItem.title = keepNav ?: keepTitle;
}
- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    [super setPreferenceValue:value specifier:specifier];
    [self cdPush];
}
- (void)viewWillAppear:(BOOL)a { [super viewWillAppear:a]; [self reloadSpecifiers]; [self cdPush]; }
- (void)respring { notify_post("com.hark.dragtowechat/respring"); }
@end
@interface CDRootListController : CDBaseListController
@end
@implementation CDRootListController
@end
@interface CDSubListController : CDBaseListController
@end
@implementation CDSubListController
- (NSString *)cdPlist { return [self.specifier propertyForKey:@"plist"] ?: @"Root"; }
@end

// 图标顺序：直接拖动排序（按住右边的 ≡）
@interface CDOrderController : CDBaseListController
@end
@implementation CDOrderController
- (NSString *)cdPlist { return @"OrderDyn"; }
- (NSArray *)cdRows { // Order.plist 里的 PSLinkListCell 就是每个图标的 key、名字和默认位次
    NSMutableArray *rows = [NSMutableArray array];
    NSString *keep = self.title;
    for (PSSpecifier *sp in [self loadSpecifiersFromPlistName:@"Order" target:self]) if ([sp propertyForKey:@"key"]) [rows addObject:sp];
    self.title = keep ?: @"图标顺序";
    return rows;
}
- (NSArray *)specifiers {
    if (!_specifiers) {
        NSMutableArray *a = [NSMutableArray array];
        PSSpecifier *g = [PSSpecifier groupSpecifierWithName:nil];
        [g setProperty:@"按住右边的 ≡ 上下拖动排序。最上面的排在图标栏最左边。" forKey:@"footerText"];
        [a addObject:g];
        NSArray *rows = [self cdRows];
        NSMutableArray *sorted = [NSMutableArray array];
        for (NSUInteger i = 0; i < rows.count; i++) {
            PSSpecifier *src = rows[i];
            int p = [[self readPreferenceValue:src] intValue]; if (p <= 0) p = (int)i + 1;
            PSSpecifier *s = [PSSpecifier preferenceSpecifierNamed:src.name target:self set:nil get:nil detail:nil cell:PSStaticTextCell edit:nil];
            for (NSString *k in @[@"key", @"defaults", @"default", @"PostNotification"]) { id v = [src propertyForKey:k]; if (v) [s setProperty:v forKey:k]; }
            UIImage *ic = CDIconForKey([src propertyForKey:@"key"]); if (ic) [s setProperty:ic forKey:@"iconImage"];
            [s setProperty:@(p * 100 + (int)i) forKey:@"cdSort"];
            [sorted addObject:s];
        }
        [sorted sortUsingComparator:^NSComparisonResult(PSSpecifier *l, PSSpecifier *r) { return [[l propertyForKey:@"cdSort"] compare:[r propertyForKey:@"cdSort"]]; }];
        [a addObjectsFromArray:sorted];
        _specifiers = a;
    }
    return _specifiers;
}
- (void)viewDidLoad { [super viewDidLoad]; self.title = @"图标顺序"; }
- (void)viewDidAppear:(BOOL)an { [super viewDidAppear:an]; self.title = @"图标顺序"; self.navigationItem.title = @"图标顺序"; }
- (void)viewWillAppear:(BOOL)an { [super viewWillAppear:an]; [self.table setEditing:YES animated:NO]; self.table.allowsSelectionDuringEditing = NO; }
- (UITableViewCellEditingStyle)tableView:(UITableView *)tv editingStyleForRowAtIndexPath:(NSIndexPath *)ip { return UITableViewCellEditingStyleNone; }
- (BOOL)tableView:(UITableView *)tv shouldIndentWhileEditingRowAtIndexPath:(NSIndexPath *)ip { return NO; }
- (BOOL)tableView:(UITableView *)tv canMoveRowAtIndexPath:(NSIndexPath *)ip { return YES; }
- (NSIndexPath *)tableView:(UITableView *)tv targetIndexPathForMoveFromRowAtIndexPath:(NSIndexPath *)from toProposedIndexPath:(NSIndexPath *)to {
    return to.section == from.section ? to : from;
}
- (void)tableView:(UITableView *)tv moveRowAtIndexPath:(NSIndexPath *)from toIndexPath:(NSIndexPath *)to {
    NSMutableArray *a = [_specifiers mutableCopy];
    NSUInteger f = from.row + 1, t = to.row + 1; // 第 0 个是分组
    PSSpecifier *s = a[f]; [a removeObjectAtIndex:f]; [a insertObject:s atIndex:t];
    _specifiers = a;
    for (NSUInteger i = 1; i < a.count; i++) [super setPreferenceValue:@((int)i) specifier:a[i]]; // 写新位次
    [self cdPush];
    notify_post("com.hark.dragtowechat/changed");
}
@end
