#!/usr/bin/env bash
set -euo pipefail

die() { echo "错误: $*" >&2; exit 1; }
download() {
    curl -fsSL --retry 3 --connect-timeout 20 --speed-limit 1024 --speed-time 60 -o "$2" "$1"
}

[[ "$(id -u):$(id -g)" == 1000:1000 ]] || die "请使用 Runner 的 1000:1000 身份."
tests=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
cd "$work"

# 与固件和包源保持同一发行系列, 排除快照和候选版.
download https://downloads.openwrt.org/.versions.json versions.json
version=$(jq -er '[.versions_list[] | select(test("^25\\.12\\.(0|[1-9][0-9]*)$"))]
    | max_by(split(".")[2] | tonumber)' versions.json) || die "没有找到 25.12 正式版."
echo "验证 OpenWrt $version x86/64 SDK."
base="https://downloads.openwrt.org/releases/$version/targets/x86/64"
download "$base/sha256sums" sha256sums
mapfile -t entries < <(awk -v prefix="openwrt-sdk-$version-x86-64_" '{
    sub(/^\*/, "", $2)
    if (index($2, prefix) == 1 && $2 ~ /\.Linux-x86_64\.tar\.zst$/) print $1, $2
}' sha256sums)
[[ ${#entries[@]} == 1 ]] || die "SDK 文件不唯一或缺失."
read -r checksum archive <<< "${entries[0]}"
[[ "$checksum" =~ ^[0-9a-f]{64}$ && "$archive" != */* ]] || die "SDK 清单无效."
download "$base/$archive" sdk.tar.zst
printf '%s  sdk.tar.zst\n' "$checksum" | sha256sum -c -
mkdir sdk
tar --zstd -xf sdk.tar.zst --strip-components=1 --no-same-owner -C sdk
cd sdk
export HOME="$PWD"

# 使用 SDK 指定的 packages 提交, 避免跟随开发分支或依赖私有仓库.
commit=$(awk '$2 == "packages" {sub(/^.*\^/, "", $3); print $3}' feeds.conf.default)
[[ "$commit" =~ ^[0-9a-f]{40}$ ]] || die "SDK 缺少 packages 提交号."
echo "安装 packages feed $commit."
download "https://codeload.github.com/openwrt/packages/tar.gz/$commit" ../packages.tar.gz
mkdir ../packages
tar -xzf ../packages.tar.gz --strip-components=1 --no-same-owner -C ../packages
printf 'src-link packages %s/packages\n' "$work" > feeds.conf
./scripts/feeds update packages
./scripts/feeds install rust golang

cp -R "$tests/builder-check" package/
cat >.config <<'CONFIG'
CONFIG_ALL=n
CONFIG_ALL_KMODS=n
CONFIG_SIGNED_PACKAGES=n
CONFIG_PACKAGE_builder-check=m
CONFIG
openwrt-defconfig "$work/cache/go-build"
grep -qx 'CONFIG_PACKAGE_builder-check=m' .config || die "测试包未选中."
echo "编译 Go 和 Rust 测试包."
if ! make -j"$(nproc)" V=s package/builder-check/compile >"$work/build.log" 2>&1; then
    tail -n 100 "$work/build.log" >&2
    die "测试包编译失败."
fi
[[ staging_dir/target-x86_64_musl/host/bin/rustc -ef /opt/rust/bin/rustc ]] ||
    die "SDK 没有使用镜像的 Rust 编译器."
[[ -n "$(find "$work/cache/go-build" -type f -size +0c -print -quit)" ]] ||
    die "Go 编译缓存为空."

# 用 SDK 自带的 musl 运行 APK 内的两个程序, 同时检查交叉链接和打包结果.
apk=staging_dir/host/bin/apk
files=(bin/packages/x86_64/base/builder-check-*.apk)
[[ ${#files[@]} == 1 && -s "${files[0]}" ]] || die "缺少唯一的测试 APK."
"$apk" verify --allow-untrusted "${files[0]}"
mkdir ../result
"$apk" extract --allow-untrusted --destination ../result "${files[0]}"
lib=(staging_dir/toolchain-x86_64_*/lib)
for program in builder-check rust-check; do
    "${lib[0]}/ld-musl-x86_64.so.1" --library-path "${lib[0]}" "../result/usr/bin/$program" |
        grep -Fx "$program OK"
done
