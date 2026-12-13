#import <UIKit/UIKit.h>
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <objc/message.h>
#import <stdlib.h>

@interface T1TweetCellView : UIView
- (id)tweet;
@end

#pragma mark - Prefs

static NSString *const kXFPrefCountryBadgeEnabled  = @"com.xflags.pref.country_badge_enabled";
static NSString *const kXFPrefUseFallbackCountry   = @"com.xflags.pref.use_fallback_country"; // افتراضيه NO
static NSString *const kXFPrefDefaultCountryCode   = @"com.xflags.pref.default_country_code";

static BOOL XF_IsCountryBadgeEnabled(void) {
    id val = [[NSUserDefaults standardUserDefaults] objectForKey:kXFPrefCountryBadgeEnabled];
    return val ? [val boolValue] : YES;
}

static BOOL XF_IsFallbackEnabled(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kXFPrefUseFallbackCountry];
}

#pragma mark - Country helpers

// يرجع كود البلد بحروف كبيرة لو كان صالح (حرفين A-Z)، غير كذا nil
static NSString *XF_NormalizedCountryCode(id value) {
    if (![value isKindOfClass:[NSString class]]) return nil;
    NSString *code = [(NSString *)value uppercaseStringWithLocale:[NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"]];
    if (code.length != 2) return nil;
    for (NSUInteger i = 0; i < 2; i++) {
        unichar c = [code characterAtIndex:i];
        if (c < 'A' || c > 'Z') return nil;
    }
    return code;
}

static NSString *XF_FallbackCountryCode(void) {
    if (!XF_IsFallbackEnabled()) return nil;
    return XF_NormalizedCountryCode([[NSUserDefaults standardUserDefaults] stringForKey:kXFPrefDefaultCountryCode]);
}

// علم الدولة عبر surrogate pairs (بدون اعتماد على endianness)
static NSString *XF_FlagEmojiFromCountryCode(NSString *code) {
    if (code.length != 2) return @"🌍";
    unichar c0 = [code characterAtIndex:0];
    unichar c1 = [code characterAtIndex:1];
    unichar chars[4] = {
        0xD83C, (unichar)(0xDDE6 + (c0 - 'A')),
        0xD83C, (unichar)(0xDDE6 + (c1 - 'A'))
    };
    return [NSString stringWithCharacters:chars length:4];
}

static NSString *XF_ArabicCountryName(NSString *code) {
    static NSLocale *arLocale;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ arLocale = [NSLocale localeWithLocaleIdentifier:@"ar"]; });
    NSString *name = [arLocale displayNameForKey:NSLocaleCountryCode value:code];
    return name.length ? name : code;
}

#pragma mark - Safe runtime access

// ينفذ getter بدون وسائط ويرجع فقط لو نوع الإرجاع كائن (@)
static id XF_SafeObjectGetter(id obj, SEL sel) {
    if (!obj || !sel) return nil;
    Method m = class_getInstanceMethod(object_getClass(obj), sel);
    if (!m || method_getNumberOfArguments(m) != 2) return nil;

    char *rt = method_copyReturnType(m);
    BOOL returnsObject = (rt && rt[0] == '@');
    if (rt) free(rt);
    if (!returnsObject) return nil;

    @try {
        return ((id (*)(id, SEL))objc_msgSend)(obj, sel);
    } @catch (__unused NSException *e) {
        return nil;
    }
}

// تحقق بـ class-dump / FLEX من أسماء الحقول الفعلية على إصدار التطبيق اللي تستهدفه
static NSString *XF_ExtractCountryCodeFromObject(id obj) {
    if (!obj) return nil;

    static NSArray<NSString *> *keys;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keys = @[@"countryCode", @"country_code", @"accountBasedInCountryCode", @"locationCountryCode"];
    });

    if ([obj isKindOfClass:[NSDictionary class]]) {
        for (NSString *key in keys) {
            NSString *code = XF_NormalizedCountryCode(((NSDictionary *)obj)[key]);
            if (code) return code;
        }
        return nil;
    }

    for (NSString *key in keys) {
        NSString *code = XF_NormalizedCountryCode(XF_SafeObjectGetter(obj, NSSelectorFromString(key)));
        if (code) return code;
    }
    return nil;
}

#pragma mark - Badge (associated objects بدل الـ tag)

static char kXFBadgeKey;
static char kXFLastTweetKey;
static char kXFLastCodeKey;
static char kXFLastWidthKey;

static UILabel *XF_ExistingBadge(UIView *host) {
    return objc_getAssociatedObject(host, &kXFBadgeKey);
}

static UILabel *XF_EnsureBadge(UIView *host) {
    UILabel *badge = XF_ExistingBadge(host);
    if (!badge) {
        badge = [[UILabel alloc] initWithFrame:CGRectZero];
        badge.font = [UIFont systemFontOfSize:11.0 weight:UIFontWeightMedium];
        badge.textColor = [UIColor secondaryLabelColor];
        badge.userInteractionEnabled = NO;
        badge.isAccessibilityElement = NO;
        objc_setAssociatedObject(host, &kXFBadgeKey, badge, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (badge.superview != host) {
        [host addSubview:badge];
    }
    return badge;
}

static void XF_HideBadge(UIView *host) {
    UILabel *badge = XF_ExistingBadge(host);
    if (badge.superview) [badge removeFromSuperview];
    objc_setAssociatedObject(host, &kXFLastTweetKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    objc_setAssociatedObject(host, &kXFLastCodeKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

#pragma mark - Hook

%hook T1TweetCellView

- (void)layoutSubviews {
    %orig;

    if (!XF_IsCountryBadgeEnabled()) {
        XF_HideBadge(self);
        return;
    }

    id tweetObj = [self respondsToSelector:@selector(tweet)] ? XF_SafeObjectGetter(self, @selector(tweet)) : nil;
    if (!tweetObj) {
        XF_HideBadge(self);
        return;
    }

    // كاش: نعيد الاستخراج فقط لو تغيّرت التغريدة
    id lastTweet = objc_getAssociatedObject(self, &kXFLastTweetKey);
    NSString *code = objc_getAssociatedObject(self, &kXFLastCodeKey);

    if (lastTweet != tweetObj) {
        code = XF_ExtractCountryCodeFromObject(tweetObj);
        if (!code) {
            id author = XF_SafeObjectGetter(tweetObj, NSSelectorFromString(@"author"));
            code = XF_ExtractCountryCodeFromObject(author);
        }
        if (!code) {
            code = XF_FallbackCountryCode(); // nil إلا لو المستخدم فعّله صراحة
        }
        objc_setAssociatedObject(self, &kXFLastTweetKey, tweetObj, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        objc_setAssociatedObject(self, &kXFLastCodeKey, code, OBJC_ASSOCIATION_COPY_NONATOMIC);
        objc_setAssociatedObject(self, &kXFLastWidthKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        // نسقط الشارة القديمة لو التغريدة الجديدة بدون بلد
        if (!code) {
            UILabel *old = XF_ExistingBadge(self);
            if (old.superview) [old removeFromSuperview];
        }
    }

    if (!code) return; // ما فيه بلد معروف = ما نعرض شي

    UILabel *badge = XF_EnsureBadge(self);
    NSString *text = [NSString stringWithFormat:@"‏%@ %@‏",
                      XF_FlagEmojiFromCountryCode(code), XF_ArabicCountryName(code)];
    if (![badge.text isEqualToString:text]) {
        badge.text = text;
        [badge sizeToFit];
    }

    CGFloat w = self.bounds.size.width;
    CGFloat bw = MIN(badge.bounds.size.width, MAX(50.0, w * 0.4));
    CGFloat bh = MAX(14.0, badge.bounds.size.height);
    CGRect frame = CGRectMake(MAX(8.0, w - bw - 12.0), 4.0, bw, bh);
    if (!CGRectEqualToRect(badge.frame, frame)) {
        badge.frame = frame;
    }
}

%end
