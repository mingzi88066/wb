// 菜单文本插件 —— 只保留「粘贴 / 复制 / 全选 / 翻译」，
// 并额外去掉「自动填充、格式、添加链接」这三项。原有工程是 Theos/Logos，
// 这里改写成普通 Objective-C，用 MSHookMessageEx 挂 hook。

#import <UIKit/UIKit.h>
#import <os/log.h>
#import <substrate.h>

static os_log_t TweakLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(APELIN_PACKAGE_ID, "tweak");
    });
    return log;
}

#pragma mark - 需要去掉的菜单项

// 精确匹配标题：UIKit 和 App 自己加的这些菜单项不走 canPerformAction:，
// 只能在菜单生成时按标题剔除。
static BOOL WBTitleIsBlocked(NSString *title) {
    if (title.length == 0) {
        return NO;
    }
    static NSSet<NSString *> *blocked;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        blocked = [NSSet setWithArray:@[
            @"自动填充", @"格式", @"添加链接",
            @"AutoFill", @"Format", @"Add Link",
        ]];
    });
    NSString *trimmed = [title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if ([blocked containsObject:trimmed]) {
        return YES;
    }
    for (NSString *candidate in blocked) {
        if ([trimmed caseInsensitiveCompare:candidate] == NSOrderedSame) {
            return YES;
        }
    }
    return NO;
}

static BOOL WBAllowsAction(SEL action) {
    return action == @selector(paste:) ||
           action == @selector(copy:) ||
           action == @selector(selectAll:) ||
           action == @selector(_translate:);
}

#pragma mark - 菜单过滤

static UIMenu *(*OrigMenuWithTitle)(Class, SEL, NSString *, UIImage *, UIMenuIdentifier, UIMenuOptions, NSArray<UIMenuElement *> *);
static UIMenu *(*OrigMenuWithChildren)(Class, SEL, NSArray<UIMenuElement *> *);

#ifdef WB_DEBUG_MENU
static void WBAppendTitles(NSArray<UIMenuElement *> *elements, int depth, NSMutableString *out) {
    if (depth > 3) {
        return;
    }
    for (UIMenuElement *element in elements) {
        [out appendFormat:@"%@%@", out.length ? @"|" : @"", element.title];
        if ([element isKindOfClass:[UIMenu class]]) {
            [out appendString:@"["];
            WBAppendTitles(((UIMenu *)element).children, depth + 1, out);
            [out appendString:@"]"];
        }
    }
}
#endif

static UIMenu *WBRebuildMenu(UIMenu *menu, NSArray<UIMenuElement *> *children) {
    if (OrigMenuWithTitle == NULL || children.count == 0) {
        return nil;
    }
    return OrigMenuWithTitle([UIMenu class],
                             @selector(menuWithTitle:image:identifier:options:children:),
                             menu.title,
                             menu.image,
                             menu.identifier,
                             menu.options,
                             children);
}

// 返回同一个数组对象表示没有变化。
static NSArray<UIMenuElement *> *WBFilteredElements(NSArray<UIMenuElement *> *elements) {
    if (elements.count == 0) {
        return elements;
    }
    NSMutableArray<UIMenuElement *> *kept = [NSMutableArray arrayWithCapacity:elements.count];
    BOOL changed = NO;
    for (UIMenuElement *element in elements) {
        if (WBTitleIsBlocked(element.title)) {
            os_log(TweakLog(), "wb 去掉菜单项 %{public}s", element.title.UTF8String);
            changed = YES;
            continue;
        }
        if ([element isKindOfClass:[UIMenu class]]) {
            UIMenu *submenu = (UIMenu *)element;
            NSArray<UIMenuElement *> *children = WBFilteredElements(submenu.children);
            if (children != submenu.children) {
                UIMenu *rebuilt = WBRebuildMenu(submenu, children);
                if (rebuilt != nil) {
                    [kept addObject:rebuilt];
                    changed = YES;
                    continue;
                }
            }
        }
        [kept addObject:element];
    }
    return changed ? kept : elements;
}

static UIMenu *HookMenuWithTitle(Class self, SEL _cmd,
                                 NSString *title, UIImage *image,
                                 UIMenuIdentifier identifier, UIMenuOptions options,
                                 NSArray<UIMenuElement *> *children) {
#ifdef WB_DEBUG_MENU
    {
        NSMutableString *dump = [NSMutableString string];
        WBAppendTitles(children, 0, dump);
        os_log(TweakLog(), "wb 菜单(title=%{public}s): %{public}s", title.UTF8String, dump.UTF8String);
    }
#endif
    NSArray<UIMenuElement *> *filtered = WBFilteredElements(children);
    if (filtered.count == 0 && children.count != 0) {
        filtered = children;  // 全被去掉时留住菜单本身，免得 UIKit 拿到空菜单
    }
    return OrigMenuWithTitle(self, _cmd, title, image, identifier, options, filtered);
}

static UIMenu *HookMenuWithChildren(Class self, SEL _cmd, NSArray<UIMenuElement *> *children) {
#ifdef WB_DEBUG_MENU
    {
        NSMutableString *dump = [NSMutableString string];
        WBAppendTitles(children, 0, dump);
        os_log(TweakLog(), "wb 菜单: %{public}s", dump.UTF8String);
    }
#endif
    NSArray<UIMenuElement *> *filtered = WBFilteredElements(children);
    if (filtered.count == 0 && children.count != 0) {
        filtered = children;
    }
    return OrigMenuWithChildren(self, _cmd, filtered);
}

#pragma mark - 文本编辑菜单白名单

static BOOL (*OrigTextFieldCanPerform)(id, SEL, SEL, id);
static BOOL (*OrigTextViewCanPerform)(id, SEL, SEL, id);

static BOOL HookedTextFieldCanPerform(id self, SEL _cmd, SEL action, id sender) {
    if (!WBAllowsAction(action)) {
        return NO;
    }
    return OrigTextFieldCanPerform != NULL ? OrigTextFieldCanPerform(self, _cmd, action, sender) : YES;
}

static BOOL HookedTextViewCanPerform(id self, SEL _cmd, SEL action, id sender) {
    if (!WBAllowsAction(action)) {
        return NO;
    }
    return OrigTextViewCanPerform != NULL ? OrigTextViewCanPerform(self, _cmd, action, sender) : YES;
}

#pragma mark - 装载

__attribute__((constructor)) static void TweakInitialize(void) {
    os_log(TweakLog(), "ApelinLoaded %{public}s in %{public}s", APELIN_BUILD_ID, getprogname());

    Class menuClass = objc_getClass("UIMenu");
    if (menuClass != Nil) {
        Class metaClass = object_getClass(menuClass);
        MSHookMessageEx(metaClass,
                        @selector(menuWithTitle:image:identifier:options:children:),
                        (IMP)HookMenuWithTitle,
                        (IMP *)&OrigMenuWithTitle);
        MSHookMessageEx(metaClass,
                        @selector(menuWithChildren:),
                        (IMP)HookMenuWithChildren,
                        (IMP *)&OrigMenuWithChildren);
    }

    Class textFieldClass = objc_getClass("UITextField");
    if (textFieldClass != Nil) {
        MSHookMessageEx(textFieldClass,
                        @selector(canPerformAction:withSender:),
                        (IMP)HookedTextFieldCanPerform,
                        (IMP *)&OrigTextFieldCanPerform);
    }

    Class textViewClass = objc_getClass("UITextView");
    if (textViewClass != Nil) {
        MSHookMessageEx(textViewClass,
                        @selector(canPerformAction:withSender:),
                        (IMP)HookedTextViewCanPerform,
                        (IMP *)&OrigTextViewCanPerform);
    }
}
