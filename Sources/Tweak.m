// 菜单文本插件 —— 文本编辑菜单只保留「粘贴 / 复制 / 全选 / 翻译」，
// 并去掉「自动填充、格式、添加链接」，以及文本菜单里的「查看所选内容、共享」。
// 原来是有界面的 Theos/Logos 工程，这里改写成普通 Objective-C，用 MSHookMessageEx 挂 hook。
//
// 两条路子一起用：
//  1. 文本框的编辑菜单大多数走 canPerformAction:，按白名单拦。
//  2. 「自动填充 / 格式 / 添加链接」是 UIKit 和 App 自己塞进菜单的 UIAction，
//     不走 canPerformAction:，所以在菜单生成时按标题剔除：
//     既挂 UIMenu 的构造方法，也挂 UITextContextMenuInteraction 的
//     编辑菜单代理方法（真正决定屏幕上显示哪几项的也是它）。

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

#pragma mark - 标题匹配

static BOOL WBTitleMatches(NSString *title, NSSet<NSString *> *candidates) {
    NSString *trimmed = [title stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    // 带省略号的（「学习…」「共享…」）按去掉省略号后再比一次
    while ([trimmed hasSuffix:@"…"] || [trimmed hasSuffix:@"..."]) {
        trimmed = [trimmed substringToIndex:trimmed.length - ([trimmed hasSuffix:@"…"] ? 1 : 3)];
        trimmed = [trimmed stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    }
    if ([candidates containsObject:trimmed]) {
        return YES;
    }
    for (NSString *candidate in candidates) {
        if ([trimmed caseInsensitiveCompare:candidate] == NSOrderedSame) {
            return YES;
        }
    }
    return NO;
}

// 任何菜单里都去掉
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
    return WBTitleMatches(title, blocked);
}

// 只在文本编辑菜单里去掉：共享、查看所选内容这些别处还要用，
// 不在图片等其它长按菜单里乱删。
static BOOL WBTitleIsBlockedInTextMenu(NSString *title) {
    if (title.length == 0) {
        return NO;
    }
    static NSSet<NSString *> *blocked;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        blocked = [NSSet setWithArray:@[
            @"共享", @"查看所选内容", @"查找所选内容", @"查询",
            @"新建快速备忘录", @"快速备忘录",
            @"搜索网页", @"网页搜索", @"学习",
            @"Share", @"Look Up", @"Find Selection", @"Find Selected Text",
            @"New Quick Note", @"Quick Note", @"Search Web", @"Search the Web", @"Learn",
        ]];
    });
    return WBTitleMatches(title, blocked);
}

// 菜单里（含子菜单）出现这些项，就当作文本编辑菜单。
static BOOL WBContainsTextAnchor(NSArray<UIMenuElement *> *elements) {
    static NSSet<NSString *> *anchors;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        anchors = [NSSet setWithArray:@[
            @"拷贝", @"复制", @"粘贴", @"剪切", @"全选",
            @"Copy", @"Paste", @"Cut", @"Select All",
        ]];
    });
    for (UIMenuElement *element in elements) {
        if (element.title.length > 0 && WBTitleMatches(element.title, anchors)) {
            return YES;
        }
        if ([element isKindOfClass:[UIMenu class]] &&
            WBContainsTextAnchor(((UIMenu *)element).children)) {
            return YES;
        }
    }
    return NO;
}

#pragma mark - 菜单过滤

static UIMenu *(*OrigMenuWithTitle)(Class, SEL, NSString *, UIImage *, UIMenuIdentifier, UIMenuOptions, NSArray<UIMenuElement *> *);
static UIMenu *(*OrigMenuWithChildren)(Class, SEL, NSArray<UIMenuElement *> *);

static UIMenu *WBRebuildMenu(UIMenu *menu, NSArray<UIMenuElement *> *children) {
    if (OrigMenuWithTitle == NULL) {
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
static NSArray<UIMenuElement *> *WBFilteredElements(NSArray<UIMenuElement *> *elements, BOOL inTextMenu) {
    if (elements.count == 0) {
        return elements;
    }
    NSMutableArray<UIMenuElement *> *kept = [NSMutableArray arrayWithCapacity:elements.count];
    BOOL changed = NO;
    for (UIMenuElement *element in elements) {
        if (WBTitleIsBlocked(element.title) ||
            (inTextMenu && WBTitleIsBlockedInTextMenu(element.title))) {
            os_log(TweakLog(), "wb 去掉菜单项 %{public}s", element.title.UTF8String);
            changed = YES;
            continue;
        }
        if ([element isKindOfClass:[UIMenu class]]) {
            UIMenu *submenu = (UIMenu *)element;
            NSArray<UIMenuElement *> *children = WBFilteredElements(submenu.children, inTextMenu);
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

static NSArray<UIMenuElement *> *WBFilteredTopLevel(NSArray<UIMenuElement *> *elements) {
    return WBFilteredElements(elements, WBContainsTextAnchor(elements));
}

// 把一个现成的菜单过滤一遍，没有要去的项就原样返回。
static UIMenu *WBFilteredMenu(UIMenu *menu) {
    if (menu == nil) {
        return nil;
    }
    NSArray<UIMenuElement *> *children = menu.children;
    if (children.count == 0) {
        return menu;
    }
    NSArray<UIMenuElement *> *filtered = WBFilteredTopLevel(children);
    if (filtered == children) {
        return menu;
    }
    UIMenu *rebuilt = WBRebuildMenu(menu, filtered);
    return rebuilt != nil ? rebuilt : menu;
}

#pragma mark - UIMenu 构造钩子

static UIMenu *HookMenuWithTitle(Class self, SEL _cmd,
                                 NSString *title, UIImage *image,
                                 UIMenuIdentifier identifier, UIMenuOptions options,
                                 NSArray<UIMenuElement *> *children) {
    return OrigMenuWithTitle(self, _cmd, title, image, identifier, options, WBFilteredTopLevel(children));
}

static UIMenu *HookMenuWithChildren(Class self, SEL _cmd, NSArray<UIMenuElement *> *children) {
    return OrigMenuWithChildren(self, _cmd, WBFilteredTopLevel(children));
}

#pragma mark - 文本编辑菜单代理钩子

// -[UITextContextMenuInteraction editMenuInteraction:menuForConfiguration:suggestedActions:]
// 才是决定文本框编辑菜单显示哪些项的地方；App 自己加的那几项也在这里汇合。
static UIMenu *(*OrigTextContextMenu)(id, SEL, UIEditMenuInteraction *, UIEditMenuConfiguration *, NSArray<UIMenuElement *> *);
static UIMenu *(*OrigGenericMenuController)(id, SEL, UIEditMenuInteraction *, UIEditMenuConfiguration *, NSArray<UIMenuElement *> *);

static UIMenu *HookTextContextMenu(id self, SEL _cmd,
                                   UIEditMenuInteraction *interaction,
                                   UIEditMenuConfiguration *configuration,
                                   NSArray<UIMenuElement *> *suggestedActions) {
    UIMenu *menu = OrigTextContextMenu(self, _cmd, interaction, configuration, WBFilteredTopLevel(suggestedActions));
    return WBFilteredMenu(menu);
}

static UIMenu *HookGenericMenuController(id self, SEL _cmd,
                                         UIEditMenuInteraction *interaction,
                                         UIEditMenuConfiguration *configuration,
                                         NSArray<UIMenuElement *> *suggestedActions) {
    UIMenu *menu = OrigGenericMenuController(self, _cmd, interaction, configuration, WBFilteredTopLevel(suggestedActions));
    return WBFilteredMenu(menu);
}

#pragma mark - 文本编辑菜单白名单

static BOOL (*OrigTextFieldCanPerform)(id, SEL, SEL, id);
static BOOL (*OrigTextViewCanPerform)(id, SEL, SEL, id);

static BOOL WBAllowsAction(SEL action) {
    return action == @selector(paste:) ||
           action == @selector(copy:) ||
           action == @selector(selectAll:) ||
           action == @selector(_translate:);
}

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

static void WBHookDelegateClass(const char *name, IMP hook, IMP *original) {
    Class cls = objc_getClass(name);
    if (cls == Nil) {
        return;
    }
    SEL sel = @selector(editMenuInteraction:menuForConfiguration:suggestedActions:);
    if (class_getInstanceMethod(cls, sel) == NULL) {
        return;
    }
    MSHookMessageEx(cls, sel, hook, original);
    os_log(TweakLog(), "wb 已挂菜单代理 %{public}s", name);
}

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

    WBHookDelegateClass("UITextContextMenuInteraction", (IMP)HookTextContextMenu, (IMP *)&OrigTextContextMenu);
    WBHookDelegateClass("_UIEditMenuInteractionMenuController", (IMP)HookGenericMenuController, (IMP *)&OrigGenericMenuController);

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
