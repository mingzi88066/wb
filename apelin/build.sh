#!/bin/sh
set -eu
: "${APELIN_PACKAGE_DIR:?run this through apelin_project_build}"
: "${APELIN_PROJECT_ROOT:?}" "${APELIN_BOOTSTRAP:?}" "${APELIN_ARCHITECTURE:?}"
: "${APELIN_BUILD_ID:?}" "${TMPDIR:?}"
: "${APELIN_PREFIX?}"  # roothide 上是空的

# 包的身份
PKG_ID="com.mz.wb"
PKG_NAME="wb"
LIB_NAME="wb"
PKG_VERSION="0.0.6"
SHIP_FILTER="1"

stage="$(mktemp -d "${TMPDIR:?}stage.XXXXXX")"
trap 'rm -rf -- "${stage:?}"' EXIT

# Apelin 的 tweak 开发扩展提供 substrate 头文件和链接桩。它在 bootstrap 里，
# 而 bootstrap 的真实路径每次越狱都可能变，所以从 clang 的真实路径推出来，
# 绝不把解析后的 jbroot 路径写进脚本。
support=""
for base in "${APELIN_TOOLCHAIN_BIN:-}" "$(command -v clang 2>/dev/null || true)"; do
    [ -n "$base" ] || continue
    case "$base" in
        */usr/lib/apelin/toolchains/*) root="${base%%/usr/lib/apelin/toolchains/*}" ;;
        *) continue ;;
    esac
    if [ -d "${root:?}/usr/share/apelin/development/wiki.qaq.apelin.dev.tweak/support" ]; then
        support="${root}/usr/share/apelin/development/wiki.qaq.apelin.dev.tweak/support"
        break
    fi
done
if [ -z "$support" ]; then
    echo "找不到 substrate 支持目录（Apelin 的 tweak 开发扩展）" >&2
    exit 1
fi

include="${support}/include"
libdir="${support}/lib/${APELIN_BOOTSTRAP}"
if [ ! -d "${libdir:?}" ]; then
    echo "没有 ${APELIN_BOOTSTRAP} 的 substrate 链接桩：${libdir}" >&2
    exit 1
fi

cd "${APELIN_PROJECT_ROOT:?}"

COMMON="-dynamiclib -fobjc-arc -fvisibility=hidden -fobjc-weak -Wall -Wextra
 -Wno-unused-parameter -I${include}
 -DAPELIN_PACKAGE_ID=\"${PKG_ID}\" -DAPELIN_BUILD_ID=\"${APELIN_BUILD_ID}\"
 -framework Foundation -framework UIKit -L${libdir} -lsubstrate"

if [ "${APELIN_BOOTSTRAP}" = "roothide" ]; then
    COMMON="${COMMON} -DAPELIN_BOOTSTRAP_ROOTHIDE=1"
else
    COMMON="${COMMON} -DAPELIN_BOOTSTRAP_ROOTLESS=1"
fi
if [ "${APELIN_CONFIGURATION:-debug}" = "release" ]; then
    COMMON="${COMMON} -Os"
else
    COMMON="${COMMON} -O0 -g -DWB_DEBUG_MENU=1"
fi

dylib="${stage}-${LIB_NAME}.dylib"
case "${APELIN_BOOTSTRAP}" in
    roothide)
        # shellcheck disable=SC2086
        clang ${COMMON} -arch arm64e Sources/Tweak.m -o "${dylib:?}"
        ;;
    *)
        # shellcheck disable=SC2086
        clang ${COMMON} -arch arm64 Sources/Tweak.m -o "${stage}-arm64.dylib"
        # shellcheck disable=SC2086
        clang ${COMMON} -arch arm64e Sources/Tweak.m -o "${stage}-arm64e.dylib"
        lipo -create "${stage}-arm64.dylib" "${stage}-arm64e.dylib" -output "${dylib:?}"
        ;;
esac

ldid -S "${dylib:?}"

libdir_pkg="${stage}${APELIN_PREFIX}/Library/MobileSubstrate/DynamicLibraries"
mkdir -p "${libdir_pkg:?}" "${stage}/DEBIAN"
cp -f "${dylib:?}" "${libdir_pkg}/${LIB_NAME}.dylib"
if [ "${SHIP_FILTER:-1}" = "1" ]; then
    cp -f Layout/Library/MobileSubstrate/DynamicLibraries/wb.plist "${libdir_pkg}/${LIB_NAME}.plist"
fi

cat > "${stage}/DEBIAN/control" <<EOF
Package: ${PKG_ID}
Name: ${PKG_NAME}
Version: ${PKG_VERSION}
Architecture: ${APELIN_ARCHITECTURE}
Description: 删除菜单文本编辑
Maintainer: mz
Author: mz
Section: Tweaks
Depends: mobilesubstrate (>= 0.9.5000)
EOF

dpkg-deb -b --root-owner-group "${stage}" "${APELIN_PACKAGE_DIR}/"
