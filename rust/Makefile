# SPDX-License-Identifier: GPL-2.0-only
# 基于 OpenWrt packages/lang/rust 的宿主工具包定义.
# Copyright (C) 2023 Luca Barbato and Donald Hoskins

include $(TOPDIR)/rules.mk

PKG_NAME:=rust
PKG_VERSION:=$(shell /opt/rust/bin/rustc --version | cut -d' ' -f2)
PKG_RELEASE:=2
PKG_HOST_ONLY:=1
PKG_LICENSE:=Apache-2.0 MIT
HOST_BUILD_DIR:=$(BUILD_DIR)/host/rust-prebuilt-$(PKG_VERSION)
RUST_TOOLS:=rustc cargo rustdoc

include $(INCLUDE_DIR)/host-build.mk
include $(INCLUDE_DIR)/package.mk
include $(TOPDIR)/feeds/packages/lang/rust/rust-values.mk

define Package/rust
  SECTION:=lang
  CATEGORY:=Languages
  SUBMENU:=Rust
  TITLE:=Rust Programming Language Compiler
  URL:=https://www.rust-lang.org/
  DEPENDS:=$(RUST_ARCH_DEPENDS)
endef

define Package/rust/config
  source "feeds/packages/lang/rust/Config.in"
endef

# 扫描包时目标尚未确定. 真正执行 make 时, 即使存在旧标记也要检查目标.
ifndef DUMP
  ifneq ($(RUSTC_TARGET_ARCH),x86_64-unknown-linux-musl)
    $(error 镜像中的预装 Rust 不支持目标 $(RUSTC_TARGET_ARCH))
  endif
endif

Host/Prepare:=
Host/Configure:=
Host/Compile:=

# 只链接命令, 让 rustc 从镜像的同一份 sysroot 加载宿主库和目标库.
define Host/Install
	$(INSTALL_DIR) $(STAGING_DIR)/host/bin
	ln -sfn $(addprefix /opt/rust/bin/,$(RUST_TOOLS)) $(STAGING_DIR)/host/bin/
endef

# 清理 host 包时保留其他工具链已经接管的文件.
define Host/Uninstall
	for name in $(RUST_TOOLS); do \
		link="$(STAGING_DIR)/host/bin/$$$$name"; \
		if [ "$$$$(readlink "$$$$link")" = "/opt/rust/bin/$$$$name" ]; then \
			unlink "$$$$link"; \
		fi; \
	done
endef

$(eval $(call HostBuild))
$(eval $(call BuildPackage,rust))
