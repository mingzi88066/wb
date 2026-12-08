# Apelin 工作区说明

- 构建：`apelin_project_build` 会跑 `apelin/build.sh`（`apelin-project.json` 的 `external.script`）。
  脚本用设备上的 clang 编译 `Sources/Tweak.m`，rdid 出 arm64e / rootless 出 arm64+arm64e，
  `ldid -S` 签名后 `dpkg-deb` 打成 `com.mz.wb`，产物落在 `$APELIN_PACKAGE_DIR`。
- substrate 头文件与链接桩在 Apelin 的 tweak 开发扩展里（`.../development/wiki.qaq.apelin.dev.tweak/support`），
  脚本从 `$APELIN_TOOLCHAIN_BIN` 或 PATH 里的 clang 反推 bootstrap 根目录去找，不要写死 jbroot 路径。
- 过滤器：`Layout/Library/MobileSubstrate/DynamicLibraries/wb.plist`，现在是空字典（注入所有进程）。
- 调试：debug 构建带 `-DWB_DEBUG_MENU=1`，`apelin_log_read` 的 subsystem 是 `com.mz.wb`。
- 安装测试前，设备上不能有别人装的同名包（`com.mz.wb`），否则 `apelin_package_install` 会报 conflict。
