# 从 Rust 发布清单固定四个组件, 压缩包不进入最终镜像.
FROM scratch AS rust-dist
ARG RUST_VERSION=1.96.0
ARG RUST_DIST=https://static.rust-lang.org/dist/2026-05-28
ADD --checksum=sha256:7d7fa1d0cfb0fab71a956bb78f41107202c17f30ab56c45288e869a37fd9633d \
    ${RUST_DIST}/rustc-${RUST_VERSION}-x86_64-unknown-linux-gnu.tar.xz /
ADD --checksum=sha256:dee75c3c8f9f600ad75bc0c93249e767d3047845a4dd668327ce43ab039ba266 \
    ${RUST_DIST}/cargo-${RUST_VERSION}-x86_64-unknown-linux-gnu.tar.xz /
ADD --checksum=sha256:c09c7c646248f14f473f5f7a029af15ee57c3a9f9bc93dfa72d9621938586b82 \
    ${RUST_DIST}/rust-std-${RUST_VERSION}-x86_64-unknown-linux-gnu.tar.xz /
ADD --checksum=sha256:4db24564076c243b377585bec0b938388638301ea5003d6245c4cbf9d86b11d0 \
    ${RUST_DIST}/rust-std-${RUST_VERSION}-x86_64-unknown-linux-musl.tar.xz /

# Go 只负责引导, 插件仍由 OpenWrt 配方指定的编译器构建.
FROM scratch AS go-dist
ADD --checksum=sha256:625e6b3f7170876645a980a9c5813c1bba8b3182ba2d06f002b8dcbb599b9f1f \
    https://dl.google.com/go/go1.26.12.linux-amd64.tar.gz /go.tar.gz

FROM ubuntu:26.04

ENV TZ=UTC

RUN apt-get update && \
    DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
    build-essential clang flex bison gawk \
    git gettext libncurses-dev libssl-dev \
    python3 python3-pip python3-setuptools python3-wheel \
    rsync unzip file wget openssh-client \
    libelf-dev zlib1g-dev libpam0g-dev libssh-dev \
    swig qemu-utils ccache curl ca-certificates jq \
    bzip2 util-linux \
    xz-utils zstd zip time tzdata locales \
    nodejs npm && \
    locale-gen en_US.UTF-8 && \
    update-locale LANG=en_US.UTF-8 && \
    rm -rf /var/lib/apt/lists/*

ENV LANG=en_US.UTF-8 \
    LC_ALL=en_US.UTF-8

# 作业会重设 HOME 和 PATH, 使用固定目录让非 root 用户也能直接调用工具链.
RUN --mount=type=bind,from=rust-dist,target=/dist \
    --mount=type=tmpfs,target=/tmp \
    set -eu; cd /tmp; \
    for archive in /dist/*.tar.xz; do \
        tar -xJf "$archive"; \
        dir="$(basename "$archive" .tar.xz)"; \
        "./$dir/install.sh" --prefix=/opt/rust --disable-ldconfig --without=rust-docs; \
    done; \
    ln -s /opt/rust/bin/rustc /opt/rust/bin/cargo /opt/rust/bin/rustdoc /usr/local/bin/

# 用 Runner 的精简环境离线编译并运行一个 musl 程序.
RUN --network=none --mount=type=tmpfs,target=/tmp \
    setpriv --reuid=1000 --regid=1000 --clear-groups \
    env -i HOME=/tmp PATH=/usr/local/bin:/usr/bin:/bin \
    sh -ec 'cargo new --offline --vcs none /tmp/probe; cd /tmp/probe; \
        cargo run --offline --target x86_64-unknown-linux-musl'

# 通过绝对路径指定引导工具, 避免覆盖 OpenWrt 自己的 go 和 GOROOT.
RUN --mount=type=bind,from=go-dist,target=/dist \
    tar -C /opt -xzf /dist/go.tar.gz && \
    setpriv --reuid=1000 --regid=1000 --clear-groups \
    env -i HOME=/tmp PATH=/usr/bin:/bin GOTOOLCHAIN=local /opt/go/bin/go version

COPY rust/Makefile /usr/local/share/openwrt-builder/rust/Makefile
COPY --chmod=755 rust/openwrt-use-rust /usr/local/bin/openwrt-use-rust
COPY --chmod=755 openwrt-defconfig /usr/local/bin/openwrt-defconfig

CMD ["/bin/bash"]
