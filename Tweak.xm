#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>

#pragma mark - Settings Keys & Defaults

static NSString *const kXFPrefExperimentalEnabled = @"com.xflags.pref.experimental_enabled";
static NSString *const kXFPrefCountryBadgeEnabled = @"com.xflags.pref.country_badge_enabled";
static NSString *const kXFPrefForceRTLEnabled     = @"com.xflags.pref.force_rtl_enabled";
static NSString *const kXFPrefDefaultCountryCode  = @"com.xflags.pref.default_country_code";

static void XF_RegisterDefaultSettings(void) {
    [[NSUserDefaults standardUserDefaults] registerDefaults:@{
        kXFPrefExperimentalEnabled : @YES,
        kXFPrefCountryBadgeEnabled : @YES,
        kXFPrefForceRTLEnabled     : @YES,
        kXFPrefDefaultCountryCode  : @"SA"
    }];
}

static BOOL XF_IsExperimentalEnabled(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kXFPrefExperimentalEnabled];
}

static BOOL XF_IsCountryBadgeEnabled(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kXFPrefCountryBadgeEnabled];
}

static BOOL XF_IsForceRTLEnabled(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kXFPrefForceRTLEnabled];
}

static NSString *XF_SelectedCountryCode(void) {
    NSString *code = [[NSUserDefaults standardUserDefaults] stringForKey:kXFPrefDefaultCountryCode];
    if (![code isKindOfClass:[NSString class]] || code.length != 2) {
        return @"SA";
    }
    return [code uppercaseStringWithLocale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
}

#pragma mark - Flag & Country Name Helpers (RTL)

static NSString *XF_FlagEmojiFromCountryCode(NSString *countryCode) {
    if (![countryCode isKindOfClass:[NSString class]] || countryCode.length != 2) {
        return @"🌍";
    }
    NSString *code = [countryCode uppercaseStringWithLocale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
    const uint32_t base = 0x1F1E6;
    unichar c0 = [code characterAtIndex:0];
    unichar c1 = [code characterAtIndex:1];
    if (c0 < 'A' || c0 > 'Z' || c1 < 'A' || c1 > 'Z') {
        return @"🌍";
    }
    uint32_t scalars[2] = {
        base + (c0 - 'A'),
        base + (c1 - 'A')
    };
    return [[NSString alloc] initWithBytes:scalars length:sizeof(scalars) encoding:NSUTF32LittleEndianStringEncoding] ?: @"🌍";
}

static NSString *XF_ArabicCountryName(NSString *countryCode) {
    if (![countryCode isKindOfClass:[NSString class]] || countryCode.length == 0) {
        return @"غير محدد";
    }
    NSLocale *arLocale = [NSLocale localeWithLocaleIdentifier:@"ar"];
    NSString *name = [arLocale displayNameForKey:NSLocaleCountryCode value:[countryCode uppercaseString]];
    return (name.length > 0) ? name : [countryCode uppercaseString];
}

static NSString *XF_ExtractCountryCodeFromObject(id obj) {
    if (!obj) return nil;

    NSArray<NSString *> *candidateKeys = @[
        @"countryCode",
        @"country_code",
        @"accountBasedInCountryCode",
        @"locationCountryCode"
    ];

    for (NSString *key in candidateKeys) {
        SEL sel = NSSelectorFromString(key);
        if ([obj respondsToSelector:sel]) {
            @try {
                id val = ((id (*)(id, SEL))objc_msgSend)(obj, sel);
                if ([val isKindOfClass:[NSString class]] && [(NSString *)val length] == 2) {
                    return (NSString *)val;
                }
            } @catch (__unused NSException *e) {}
        }
    }

    if ([obj isKindOfClass:[NSDictionary class]]) {
        NSDictionary *dict = (NSDictionary *)obj;
        for (NSString *key in candidateKeys) {
            id val = dict[key];
            if ([val isKindOfClass:[NSString class]] && [(NSString *)val length] == 2) {
                return (NSString *)val;
            }
        }
    }

    return nil;
}

#pragma mark - Top View Controller & Settings Menu

static UIViewController *XF_TopViewController(UIViewController *root) {
    if (!root) return nil;
    if (root.presentedViewController) {
        return XF_TopViewController(root.presentedViewController);
    }
    if ([root isKindOfClass:[UINavigationController class]]) {
        return XF_TopViewController(((UINavigationController *)root).visibleViewController);
    }
    if ([root isKindOfClass:[UITabBarController class]]) {
        return XF_TopViewController(((UITabBarController *)root).selectedViewController);
    }
    return root;
}

static UIViewController *XF_ActiveViewController(void) {
    UIWindow *targetWindow = nil;
    for (UIWindowScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if ([scene isKindOfClass:[UIWindowScene class]] && scene.activationState == UISceneActivationStateForegroundActive) {
            for (UIWindow *w in scene.windows) {
                if (w.isKeyWindow) {
                    targetWindow = w;
                    break;
                }
            }
            if (!targetWindow) {
                targetWindow = scene.windows.firstObject;
            }
            break;
        }
    }
    if (!targetWindow) {
        targetWindow = [UIApplication sharedApplication].keyWindow;
    }
    return XF_TopViewController(targetWindow.rootViewController);
}

static void XF_RefreshVisibleViews(void) {
    BOOL forceRTL = XF_IsForceRTLEnabled();
    UISemanticContentAttribute attr = forceRTL ? UISemanticContentAttributeForceRightToLeft : UISemanticContentAttributeUnspecified;

    for (UIWindowScene *scene in [UIApplication sharedApplication].connectedScenes) {
        if (![scene isKindOfClass:[UIWindowScene class]]) continue;
        for (UIWindow *win in scene.windows) {
            win.semanticContentAttribute = attr;
            [win setNeedsLayout];
            [win layoutIfNeeded];
        }
    }
}

static void XF_PresentCustomCountryAlert(UIViewController *hostVC) {
    UIAlertController *inputAlert = [UIAlertController alertControllerWithTitle:@"‏تحديد رمز دولة مخصص‏"
                                                                     message:@"‏أدخل رمز الدولة من حرفين (مثال: SA، AE، EG، JO، TR)‏"
                                                              preferredStyle:UIAlertControllerStyleAlert];

    [inputAlert addTextFieldWithConfigurationHandler:^(UITextField * _Nonnull textField) {
        textField.placeholder = @"SA";
        textField.text = XF_SelectedCountryCode();
        textField.autocapitalizationType = UITextAutocapitalizationTypeAllCharacters;
        textField.textAlignment = NSTextAlignmentCenter;
    }];

    [inputAlert addAction:[UIAlertAction actionWithTitle:@"إلغاء" style:UIAlertActionStyleCancel handler:nil]];
    [inputAlert addAction:[UIAlertAction actionWithTitle:@"حفظ" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        NSString *raw = [inputAlert.textFields.firstObject.text stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
        if (raw.length == 2) {
            [[NSUserDefaults standardUserDefaults] setObject:[raw uppercaseString] forKey:kXFPrefDefaultCountryCode];
            [[NSUserDefaults standardUserDefaults] synchronize];
            XF_RefreshVisibleViews();
        }
    }]];

    [hostVC presentViewController:inputAlert animated:YES completion:nil];
}

static void XF_PresentTweakSettingsMenu(void) {
    UIViewController *hostVC = XF_ActiveViewController();
    if (!hostVC) return;

    BOOL expOn = XF_IsExperimentalEnabled();
    BOOL badgeOn = XF_IsCountryBadgeEnabled();
    BOOL rtlOn = XF_IsForceRTLEnabled();
    NSString *code = XF_SelectedCountryCode();
    NSString *flag = XF_FlagEmojiFromCountryCode(code);
    NSString *countryName = XF_ArabicCountryName(code);

    NSString *statusMsg = [NSString stringWithFormat:@"‏الدولة الحالية: %@ %@ (%@)‏", flag, countryName, code];

    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"‏إعدادات التويك (ضغط مطول على الهوم)‏"
                                                                 message:statusMsg
                                                          preferredStyle:UIAlertControllerStyleActionSheet];

    NSString *expTitle = [NSString stringWithFormat:@"‏المزايا التجريبية: %@‏", expOn ? @"مفعّلة ✅" : @"معطّلة ❌"];
    [sheet addAction:[UIAlertAction actionWithTitle:expTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [[NSUserDefaults standardUserDefaults] setBool:!expOn forKey:kXFPrefExperimentalEnabled];
        [[NSUserDefaults standardUserDefaults] synchronize];
        XF_RefreshVisibleViews();
    }]];

    NSString *badgeTitle = [NSString stringWithFormat:@"‏عرض العلم واسم الدولة: %@‏", badgeOn ? @"مفعّل ✅" : @"معطّل ❌"];
    [sheet addAction:[UIAlertAction actionWithTitle:badgeTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [[NSUserDefaults standardUserDefaults] setBool:!badgeOn forKey:kXFPrefCountryBadgeEnabled];
        [[NSUserDefaults standardUserDefaults] synchronize];
        XF_RefreshVisibleViews();
    }]];

    NSString *rtlTitle = [NSString stringWithFormat:@"‏فرض اتجاه RTL: %@‏", rtlOn ? @"مفعّل ✅" : @"معطّل ❌"];
    [sheet addAction:[UIAlertAction actionWithTitle:rtlTitle style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        [[NSUserDefaults standardUserDefaults] setBool:!rtlOn forKey:kXFPrefForceRTLEnabled];
        [[NSUserDefaults standardUserDefaults] synchronize];
        XF_RefreshVisibleViews();
    }]];

    NSArray<NSArray<NSString *> *> *presets = @[
        @[@"🇸🇦", @"SA"],
        @[@"🇦🇪", @"AE"],
        @[@"🇪🇬", @"EG"],
        @[@"🇯🇴", @"JO"],
        @[@"🇹🇷", @"TR"]
    ];

    for (NSArray<NSString *> *preset in presets) {
        NSString *pFlag = preset[0];
        NSString *pCode = preset[1];
        NSString *pName = XF_ArabicCountryName(pCode);
        BOOL isSelected = [code isEqualToString:pCode];
        NSString *title = [NSString stringWithFormat:@"‏%@ %@ (%@)%@‏", pFlag, pName, pCode, isSelected ? @" •" : @""];

        [sheet addAction:[UIAlertAction actionWithTitle:title style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
            [[NSUserDefaults standardUserDefaults] setObject:pCode forKey:kXFPrefDefaultCountryCode];
            [[NSUserDefaults standardUserDefaults] synchronize];
            XF_RefreshVisibleViews();
        }]];
    }

    [sheet addAction:[UIAlertAction actionWithTitle:@"‏إدخال رمز دولة آخر...‏" style:UIAlertActionStyleDefault handler:^(UIAlertAction * _Nonnull action) {
        XF_PresentCustomCountryAlert(hostVC);
    }]];

    [sheet addAction:[UIAlertAction actionWithTitle:@"إغلاق" style:UIAlertActionStyleCancel handler:nil]];

    if (sheet.popoverPresentationController) {
        sheet.popoverPresentationController.sourceView = hostVC.view;
        sheet.popoverPresentationController.sourceRect = CGRectMake(CGRectGetMidX(hostVC.view.bounds), CGRectGetMaxY(hostVC.view.bounds) - 40.0, 1.0, 1.0);
    }

    [hostVC presentViewController:sheet animated:YES completion:nil];
}

#pragma mark - Long Press on Home Button Handler

@interface XFHomeLongPressTarget : NSObject
- (void)xf_handleHomeLongPress:(UILongPressGestureRecognizer *)gesture;
@end

@implementation XFHomeLongPressTarget

- (void)xf_handleHomeLongPress:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state == UIGestureRecognizerStateBegan) {
        UIImpactFeedbackGenerator *gen = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
        [gen impactOccurred];
        XF_PresentTweakSettingsMenu();
    }
}

@end

static XFHomeLongPressTarget *XF_SharedHomeTarget(void) {
    static XFHomeLongPressTarget *target = nil;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        target = [[XFHomeLongPressTarget alloc] init];
    });
    return target;
}

static BOOL XF_ViewLooksLikeHomeButton(UIView *view) {
    if (!view || view.hidden || view.alpha <= 0.01) return NO;

    NSString *ident = [view.accessibilityIdentifier lowercaseString] ?: @"";
    NSString *label = [view.accessibilityLabel lowercaseString] ?: @"";

    BOOL matchesIdentifier = [ident containsString:@"home"];
    BOOL matchesLabel = [label isEqualToString:@"home"] ||
                        [label containsString:@"home tab"] ||
                        [label containsString:@"الرئيسية"] ||
                        [label isEqualToString:@"هوم"];

    return matchesIdentifier || matchesLabel;
}

static void XF_AttachHomeLongPressRecursive(UIView *view) {
    if (!view) return;

    static const NSInteger kXFHomeGestureTag = 94899;

    if (XF_ViewLooksLikeHomeButton(view)) {
        BOOL alreadyAttached = NO;
        for (UIGestureRecognizer *gr in view.gestureRecognizers) {
            if ([gr isKindOfClass:[UILongPressGestureRecognizer class]] && gr.view.tag == kXFHomeGestureTag) {
                alreadyAttached = YES;
                break;
            }
        }
        if (!alreadyAttached) {
            view.userInteractionEnabled = YES;
            UILongPressGestureRecognizer *lp = [[UILongPressGestureRecognizer alloc] initWithTarget:XF_SharedHomeTarget()
                                                                                           action:@selector(xf_handleHomeLongPress:)];
            lp.minimumPressDuration = 0.55;
            lp.cancelsTouchesInView = NO;
            [view addGestureRecognizer:lp];
        }
    }

    for (UIView *sub in view.subviews) {
        XF_AttachHomeLongPressRecursive(sub);
    }
}

#pragma mark - Country Badge + RTL Layout

static UILabel *XF_EnsureCountryBadgeLabel(UIView *hostView) {
    static const NSInteger kXFCountryBadgeTag = 94821;
    UILabel *badge = [hostView viewWithTag:kXFCountryBadgeTag];
    if (!badge) {
        badge = [[UILabel alloc] initWithFrame:CGRectZero];
        badge.tag = kXFCountryBadgeTag;
        badge.font = [UIFont systemFontOfSize:11.5 weight:UIFontWeightMedium];
        badge.textColor = [UIColor secondaryLabelColor];
        badge.userInteractionEnabled = NO;
        [hostView addSubview:badge];
    }
    return badge;
}

static void XF_RemoveCountryBadgeLabel(UIView *hostView) {
    static const NSInteger kXFCountryBadgeTag = 94821;
    UIView *badge = [hostView viewWithTag:kXFCountryBadgeTag];
    if (badge) {
        [badge removeFromSuperview];
    }
}

static void XF_ApplyRTLBadgeText(UILabel *badge, NSString *countryCode, BOOL forceRTL, UIView *hostView) {
    NSString *flag = XF_FlagEmojiFromCountryCode(countryCode);
    NSString *countryName = XF_ArabicCountryName(countryCode);

    if (forceRTL) {
        badge.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
        badge.textAlignment = NSTextAlignmentRight;
        badge.text = [NSString stringWithFormat:@"‏%@ %@‏", flag, countryName];
    } else {
        badge.semanticContentAttribute = UISemanticContentAttributeUnspecified;
        badge.textAlignment = NSTextAlignmentNatural;
        badge.text = [NSString stringWithFormat:@"%@ %@", flag, countryName];
    }

    [badge sizeToFit];

    CGFloat badgeW = MIN(badge.bounds.size.width, MAX(60.0, hostView.bounds.size.width * 0.45));
    CGFloat badgeH = MAX(16.0, badge.bounds.size.height);
    CGFloat xPos = forceRTL ? MAX(8.0, hostView.bounds.size.width - badgeW - 12.0) : 12.0;
    CGFloat yPos = 6.0;

    badge.frame = CGRectMake(xPos, yPos, badgeW, badgeH);
}

#pragma mark - Experimental Flags Hook

static NSSet<NSString *> *XF_EnabledFeatureFlags(void) {
    return [NSSet setWithArray:@[
        @"enable_experimental_features",
        @"tweet_detail_location_context_enabled",
        @"rich_media_experimental_ui"
    ]];
}

%group ExperimentalFlagsGroup

%hook NSUserDefaults

- (BOOL)boolForKey:(NSString *)defaultName {
    if (XF_IsExperimentalEnabled() && [defaultName isKindOfClass:[NSString class]] && [XF_EnabledFeatureFlags() containsObject:defaultName]) {
        return YES;
    }
    return %orig;
}

- (id)objectForKey:(NSString *)defaultName {
    id origVal = %orig;
    if (XF_IsExperimentalEnabled() && [defaultName isKindOfClass:[NSString class]] && [XF_EnabledFeatureFlags() containsObject:defaultName]) {
        if (!origVal || [origVal isKindOfClass:[NSNumber class]]) {
            return @YES;
        }
    }
    return origVal;
}

%end

%end

#pragma mark - UI & Tweet Cell Hooks

%group TweetCountryRTLGroup

%hook UIWindow

- (void)layoutSubviews {
    %orig;
    if (XF_IsForceRTLEnabled()) {
        self.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
    }
    XF_AttachHomeLongPressRecursive(self);
}

%end

%hook T1TweetCellView

- (void)layoutSubviews {
    %orig;

    BOOL forceRTL = XF_IsForceRTLEnabled();
    if (forceRTL) {
        self.semanticContentAttribute = UISemanticContentAttributeForceRightToLeft;
    }

    if (!XF_IsCountryBadgeEnabled()) {
        XF_RemoveCountryBadgeLabel(self);
        return;
    }

    NSString *resolvedCode = nil;
    if ([self respondsToSelector:@selector(tweet)]) {
        @try {
            id tweetObj = ((id (*)(id, SEL))objc_msgSend)(self, @selector(tweet));
            resolvedCode = XF_ExtractCountryCodeFromObject(tweetObj);
            if (!resolvedCode && [tweetObj respondsToSelector:@selector(author)]) {
                id authorObj = ((id (*)(id, SEL))objc_msgSend)(tweetObj, @selector(author));
                resolvedCode = XF_ExtractCountryCodeFromObject(authorObj);
            }
        } @catch (__unused NSException *e) {}
    }

    if (!resolvedCode) {
        resolvedCode = XF_SelectedCountryCode();
    }

    UILabel *badge = XF_EnsureCountryBadgeLabel(self);
    XF_ApplyRTLBadgeText(badge, resolvedCode, forceRTL, self);
}

%end

%end

#pragma mark - Constructor

%ctor {
    @autoreleasepool {
        XF_RegisterDefaultSettings();

        if (XF_IsForceRTLEnabled()) {
            [[UIView appearance] setSemanticContentAttribute:UISemanticContentAttributeForceRightToLeft];
        }

        %init(ExperimentalFlagsGroup);

        if (objc_getClass("T1TweetCellView") != nil) {
            %init(TweetCountryRTLGroup);
        }
    }
}
