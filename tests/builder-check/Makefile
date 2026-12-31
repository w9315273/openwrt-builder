# 两个程序共用一个 APK, 无需下载第三方 Go 模块或 Rust crate.
include $(TOPDIR)/rules.mk

PKG_NAME:=builder-check
PKG_VERSION:=1
PKG_RELEASE:=1
PKG_BUILD_DEPENDS:=golang/host rust/host
GO_PKG:=example.org/builder-check

include $(INCLUDE_DIR)/package.mk
include $(TOPDIR)/feeds/packages/lang/golang/golang-package.mk

define Package/builder-check
  SECTION:=utils
  CATEGORY:=Utilities
  TITLE:=OpenWrt builder check
  DEPENDS:=+libgcc
endef

define Build/Prepare
	$(INSTALL_DIR) $(PKG_BUILD_DIR)
	$(CP) ./src/. $(PKG_BUILD_DIR)/
endef

define Build/Compile
	$(call GoPackage/Build/Compile)
	$(STAGING_DIR)/host/bin/rustc --target x86_64-unknown-linux-musl \
		-C linker=$(TARGET_CROSS)gcc -C link-self-contained=no -C target-feature=-crt-static \
		$(PKG_BUILD_DIR)/main.rs -o $(PKG_BUILD_DIR)/rust-check
endef

define Package/builder-check/install
	$(call GoPackage/Package/Install/Bin,$(1))
	$(INSTALL_BIN) $(PKG_BUILD_DIR)/rust-check $(1)/usr/bin/
endef

$(eval $(call BuildPackage,builder-check))
