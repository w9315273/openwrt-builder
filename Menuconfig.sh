#!/usr/bin/env bash
set -euo pipefail

# 使用前填写宿主机上的工作区绝对路径, 例如 /home/tk/openwrt-workspace.
WORKSPACE_HOST="<请填写工作区路径>"

WORKSPACE="/openwrt-workspace"  # 容器内部的工作区挂载路径, 无需修改.
CONTAINER_IMAGE="ghcr.io/w9315273/openwrt-builder:latest"

cyan='' green='' yellow='' red='' gray='' reset=''
if [[ -z ${NO_COLOR+x} && ${TERM:-} != dumb && -t 1 ]]; then
  cyan=$'\033[1;36m'
  green=$'\033[32m'
  yellow=$'\033[33m'
  red=$'\033[31m'
  gray=$'\033[90m'
  reset=$'\033[0m'
fi

heading() {
  printf '\n  %sOpenWrt Menuconfig%s\n' "$cyan" "$reset"
  printf '  %s──────────────────────────────────────────────%s\n\n' "$gray" "$reset"
}

field() { printf '  %s%s%s   %s\n' "$gray" "$1" "$reset" "$2"; }
ok()    { printf '  %s✓%s %s\n' "$green" "$reset" "$1"; }
warn()  { printf '  %s! %s%s\n' "$yellow" "$1" "$reset" >&2; }
die()   { printf '  %s错误: %s%s\n' "$red" "$1" "$reset" >&2; exit 1; }

prompt() {
  printf '  %s %s>%s ' "$1" "$cyan" "$reset"
  if ! read -r REPLY; then
    printf '\n'
    exit 0
  fi
  case "$REPLY" in
    q|Q) exit 0 ;;
  esac
}

# 每个会话只停止自己启动的容器, 不按名称查找或删除其他容器.
cleanup() {
  local status=$?
  if docker stop "$container_id" >/dev/null; then
    ok "临时容器已清理"
  else
    warn "未能停止临时容器 $container_id, 请检查 Docker 状态."
    if (( status == 0 )); then exit 1; fi
  fi
}

start_container() {
  container_id=$(docker run -d --rm --init \
    --user "$BUILD_UID:$BUILD_GID" \
    --mount "type=bind,src=$WORKSPACE_HOST,dst=$WORKSPACE" \
    "$CONTAINER_IMAGE" sleep infinity) || die "无法启动构建容器."
  [[ -n $container_id ]] || die "Docker 未返回容器 ID."
  trap cleanup EXIT
  trap 'exit 130' INT
  trap 'exit 143' TERM
  trap 'exit 129' HUP

  [[ $(docker inspect --format '{{.State.Running}}' "$container_id") == true ]] ||
    die "构建容器未在运行."
  ok "构建环境已就绪"
}

select_workspace() {
  local listing entry count i
  local -a choices=()
  # 在容器中按构建用户权限扫描, 只列出准备好源码的仓库和版本组合.
  listing=$(docker exec "$container_id" bash -ec '
    shopt -s nullglob
    cd "$1"
    for dir in */*/openwrt-*/source; do
      [[ $dir != *[[:cntrl:]]* ]] || continue
      [[ -f "$dir/Makefile" && -f "$dir/scripts/diffconfig.sh" ]] || continue
      printf "%s\n" "${dir%/source}"
    done
  ' bash "$WORKSPACE") || die "无法读取工作区, 请检查挂载和构建用户权限."
  [[ -n $listing ]] || die "未找到已准备好的固件源码, 请先运行一次构建工作流."
  while IFS= read -r entry; do choices+=("$entry"); done <<< "$listing"
  count=${#choices[@]}

  if (( count == 1 )); then
    selected=${choices[0]}
  else
    printf '\n  %s选择工作区%s\n\n' "$cyan" "$reset"
    for i in "${!choices[@]}"; do
      entry=${choices[i]}
      printf '  %s%2d%s   %-22s  %s\n' "$cyan" "$((i + 1))" "$reset" "${entry%/*}" "${entry##*/}"
    done
    printf '\n'
    while true; do
      prompt "请输入序号 [1-$count], q 退出"
      if [[ $REPLY =~ ^[0-9]{1,9}$ ]] && (( 10#$REPLY >= 1 && 10#$REPLY <= count )); then
        selected=${choices[10#$REPLY - 1]}
        break
      fi
      warn "请输入 1 到 $count 之间的数字."
    done
  fi
  repo=${selected%/*}
  build=${selected##*/}
  printf '\n'
  field "当前仓库" "$repo"
  field "固件版本" "$build"
}

edit_config() {
  # 与构建任务共用工作区锁. 退出编辑器后先固定预览和导出内容, 再释放锁.
  docker exec -it "$container_id" bash -c '
    set -euo pipefail
    export TERM=xterm-256color
    [[ -n $2 ]] || export MENUCONFIG_COLOR=mono
    cd "$1"
    exec 9>>workspace.lock
    flock -n 9 || { echo "  工作区正在使用, 请等待构建或其他配置会话结束." >&2; exit 1; }
    printf "\n  %s✓%s 已锁定工作区\n  %s>%s 正在启动 Menuconfig...\n\n" "$2" "$4" "$3" "$4"

    cd source
    mkdir -m 700 /tmp/menuconfig
    # 仅比较实际启用的配置和值, 忽略自动生成的注释和排序变化.
    options() {
      sed -n "/^CONFIG_[^=]*=/p" .config | LC_ALL=C sort
    }
    if [[ -f .config ]]; then
      options > /tmp/menuconfig/before
    fi
    make menuconfig
    if [[ ! -f .config ]]; then
      echo missing > /tmp/menuconfig/state
      exit 0
    fi

    umask 077
    options > /tmp/menuconfig/after
    ./scripts/diffconfig.sh > /tmp/menuconfig/diffconfig
    cd /tmp/menuconfig
    state=unchanged
    if [[ ! -f before ]]; then
      state=created
      : > before
    fi
    # diff 返回 1 表示有差异, 其他非零状态需要中止.
    diff --old-line-format="- %L" --new-line-format="+ %L" --unchanged-line-format="" \
      before after > changes || [[ $? == 1 ]]
    if [[ -s changes && $state != created ]]; then state=changed; fi
    echo "$state" > state
  ' bash "$WORKSPACE/$selected" "$green" "$cyan" "$reset"
}

preview() {
  local line color key
  printf '\n  %s本次配置差异%s\n\n' "$cyan" "$reset"
  docker exec "$container_id" cat /tmp/menuconfig/changes |
    while IFS= read -r line; do
      if [[ $line == +* ]]; then color=$green; else color=$red; fi
      # 仅隐藏预览中的常见凭据值, 不改变导出的配置.
      key=${line%%=*}
      if [[ ! $line =~ =[ymn]$ && $key =~ (PASSWORD|PASSWD|SECRET|TOKEN|PRIVATE_KEY|API_KEY|PSK) ]]; then
        line="$key=<已隐藏>"
      fi
      printf '  %s%s%s\n' "$color" "$line" "$reset"
    done
  printf '\n'
}

export_config() {
  local state label outfile
  state=$(docker exec "$container_id" cat /tmp/menuconfig/state)
  case "$state" in
    created)   label="已新建" ;;
    changed)   label="已修改" ;;
    unchanged) label="未修改" ;;
    missing)   warn "没有保存 .config, 已跳过导出."; return ;;
    *)         die "无法识别配置状态." ;;
  esac

  heading
  field "当前仓库" "$repo"
  field "固件版本" "$build"
  field "配置状态" "$label"
  printf '\n'
  if [[ $state != unchanged ]]; then
    printf '  %sd 预览差异    q 退出%s\n' "$gray" "$reset"
  fi
  while true; do
    prompt "是否导出 diffconfig [Y/n]"
    case "$REPLY" in
      ''|y|Y) break ;;
      n|N) ok "已跳过导出"; return ;;
      d|D)
        if [[ $state == unchanged ]]; then
          warn "没有配置差异."
        else
          preview
        fi
        ;;
      *) warn "请输入 y 或 n, 按回车默认导出." ;;
    esac
  done

  outfile="./diffconfig-${repo##*/}-$build-$(date +%Y%m%d-%H%M%S)"
  [[ ! -e $outfile && ! -L $outfile ]] || die "文件已存在, 未覆盖: $outfile"
  docker cp "$container_id:/tmp/menuconfig/diffconfig" "$outfile" || die "导出 diffconfig 失败."
  ok "配置已导出"
  printf '    %s%s%s\n\n' "$cyan" "$outfile" "$reset"
}

[[ $WORKSPACE_HOST == /* ]] ||
  die '请将脚本开头的 WORKSPACE_HOST 改为工作区的绝对路径, 例如 WORKSPACE_HOST="/home/tk/openwrt-workspace".'
[[ -d $WORKSPACE_HOST ]] || die "宿主机工作目录不存在: $WORKSPACE_HOST"
command -v docker >/dev/null || die "未找到 docker 命令."
[[ -t 0 && -t 1 ]] || die "请在交互终端运行此脚本."
WORKSPACE_HOST=$(CDPATH='' cd -- "$WORKSPACE_HOST" && pwd -P)
BUILD_UID="${BUILD_UID:-$(id -u)}"
BUILD_GID="${BUILD_GID:-$(id -g)}"

heading
field "工作目录" "$WORKSPACE_HOST"
field "构建镜像" "${CONTAINER_IMAGE##*/}"
field "用户身份" "$BUILD_UID:$BUILD_GID"
printf '\n'
start_container
select_workspace
edit_config
export_config
