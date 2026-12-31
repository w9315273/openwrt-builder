# openwrt-builder

供 Runner 编译 OpenWrt 固件和插件的 Ubuntu 26.04 镜像，运行平台为 `linux/amd64`。

## 自动验证与发布

[GitHub Actions](.github/workflows/docker-build.yml) 每月 2 日 00:00 UTC 运行，也可手动触发。手动选择其他分支可单独测试，只有默认分支能更新 `latest`。

工作流只构建一次镜像。它以 Runner 的 `1000:1000` 身份启动候选镜像，下载并校验 25.12 系列最新正式版的 x86/64 SDK，使用 SDK 指定的 packages feed 构建[测试包](tests/builder-check/Makefile)。验证脚本校验并解开 APK，用 SDK 的 musl 分别运行其中的 Go 和 Rust 程序。

全部通过后才登录 GHCR，将验证过的同一镜像标记为 `latest` 并推送。下载、编译或运行失败时，原有 `latest` 保持不变。修复问题后可在 Actions 中手动重跑。测试不需要私有仓库或签名密钥。

## 固件和 SDK 构建

镜像为 OpenWrt 25.12 的 x86/64 musl 目标预装 Rust 1.96.0 和 Go 1.26.12。先更新 Runner 使用的镜像，再启用依赖 `openwrt-defconfig` 的构建脚本。

在容器的源码树或 SDK 根目录中，每轮安装 feeds 并写好 `.config` 后执行以下命令。`CACHE_DIR` 为当前仓库和分支独用的持久缓存绝对路径。

```bash
set -eu
openwrt-defconfig "$CACHE_DIR/go-build"
```

命令启用两套工具，执行一次 `make defconfig`，并检查 Go 选项是否生效。失败时应停止构建。

- **Rust** 由 `openwrt-use-rust` 核对工具版本、目标标准库和上游 Makefile，再将工作区的 `package/feeds/packages/rust` 链接指向镜像内的构建规则。`rust/host` 复用镜像里的 Cargo、编译器和两套标准库，保留 feed 的交叉编译参数。单独启用 Rust 时，可在原有的 `make defconfig` 前运行 `openwrt-use-rust`。
- **Go** 通过 [外部引导选项](https://github.com/openwrt/packages/blob/68f46d5b72031fee03fb43cce1ec09899c4e7dc2/lang/golang/golang-bootstrap/Config.in) 指定 `/opt/go`，关闭逐级引导。`golang/host` 仍按 feed 的版本构建。编译缓存放在指定的 `go-build` 目录，重新创建 `tmp` 时可以复用。模块下载仍使用 OpenWrt 的 `dl/go-mod-cache`。

首次切换建议使用干净的构建目录。旧 Rust 和 Go 引导目录不会自动删除。Rust 链接只在含有对应工具的镜像内有效。

## 更新工具链

1. 升级 Rust 时，根据 [Rust 发布清单](https://static.rust-lang.org/dist/channel-rust-1.96.0.toml) 更新 Dockerfile 中的版本、日期和四个组件的 `xz_hash`。对照 [已验证的上游配方](https://github.com/openwrt/packages/blob/68f46d5b72031fee03fb43cce1ec09899c4e7dc2/lang/rust/Makefile) 检查新版 `rust/host` 和补丁，确认兼容后再更新 `rust/openwrt-use-rust` 中的 Makefile 校验值。
2. 升级 Go 时，按 [引导版本要求](https://go.dev/doc/install/source) 选择兼容版本，从 [Go 官方下载页](https://go.dev/dl/) 获取 Linux amd64 压缩包的文件名及 SHA-256，更新 Dockerfile 的 `go-dist` 阶段。引导版本可以与 feed 最终编译的版本不同。
3. 在干净的 SDK 中执行上述配置步骤，再运行 `make V=s package/feeds/packages/rust/host/compile package/feeds/packages/golang/host/compile`。检查 Rust 链接指向 `/opt/rust/bin`，Go 日志出现 `GOROOT_BOOTSTRAP="/opt/go"`，随后编译并校验实际 APK。
