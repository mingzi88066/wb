# wb —— 菜单文本插件

精简 iOS 文本编辑菜单：只保留「粘贴 / 复制 / 全选 / 翻译」，并去掉「自动填充、格式、添加链接」。

原工程是 Theos + Logos（`Tweak.x` + `%hook`），这里已改写成普通 Objective-C，用 `MSHookMessageEx` 挂钩，可以用 Apelin 的设备端工具链直接编译。

## 做了什么

1. `-[UITextField canPerformAction:withSender:]`、`-[UITextView canPerformAction:withSender:]`
   白名单放行 `paste:`、`copy:`、`selectAll:`、`_translate:`，其余一律 `NO`。
2. `+[UIMenu menuWithTitle:image:identifier:options:children:]`、`+[UIMenu menuWithChildren:]`
   在菜单生成时按标题剔除系统/App 自己加、并且不走 `canPerformAction:` 的菜单项：
   `自动填充`、`格式`、`添加链接`（以及英文 AutoFill / Format / Add Link）。

## 构建

```
apelin-project.json  -> external.script = apelin/build.sh
```

脚本用设备上的 clang 编译 `Sources/Tweak.m`，roothide 出 arm64e，rootless 出 arm64 + arm64e；
`ldid -S` 签名后按 `Layout/` 里的过滤器 plist 打包成 `com.mz.wb`。

substrate 头文件和链接桩来自 Apelin 的 tweak 开发扩展，脚本用 `APELIN_TOOLCHAIN_BIN`（或 PATH 里的 clang）
反推 bootstrap 根目录，因此不会把某个 jbroot 路径写死。

## 过滤器

`Layout/Library/MobileSubstrate/DynamicLibraries/wb.plist` 是空字典：没有 `Filter` 键，dylib 会注入到所有进程，
这样各个 App 的文本菜单也会被处理（原来的过滤器只写了 `com.apple.springboard` 和 `com.apple.UIKit`，App 里不会加载）。
只想在个别 App 里生效时，在这里加 `Filter → Bundles` 列表即可。

## 测试

- 调试构建带 `-DWB_DEBUG_MENU=1`，每次生成菜单会打一行 `wb 菜单(...)`，去掉某项时打 `wb 去掉菜单项`，
  用 `apelin_log_read`（subsystem `com.mz.wb`）可以看。
- 装完需要注销/重启 SpringBoard，已在运行的 App 也要重启才会加载新 dylib。
