#!/usr/bin/env bash
# CFSM quality deployment menu
# Stage 1 (separate): register/install CFSM Agent from the CF backend command.
# Stage 2 (this script): choose NAT IPQuality or standard NQ + TQ.
set -Eeuo pipefail
export HOME=/root
umask 077

NQ_URL="https://tz.yu5.link/nq-install.sh"
TQ_URL="https://tz.yu5.link/tq-install.sh"
NQ_IP_URL="https://tz.yu5.link/nq-ip-install.sh"
RUNNER="/usr/local/bin/cfsm-nodequality"
WORKDIR="$(mktemp -d /tmp/cfsm-quality.XXXXXX)"
cleanup() { rm -rf "$WORKDIR"; }
trap cleanup EXIT

log() { printf '\n===== %s =====\n' "$*"; }
die() { printf '[ERROR] %s\n' "$*" >&2; exit 1; }
need_root() { [[ "${EUID}" -eq 0 ]] || die "请使用 root 执行"; }

detect_os() {
  if [[ -r /etc/os-release ]]; then
    . /etc/os-release
    OS_ID="${ID:-unknown}"
    OS_LIKE="${ID_LIKE:-}"
  else
    OS_ID="unknown"
    OS_LIKE=""
  fi
}

install_deps() {
  detect_os
  case "$OS_ID" in
    debian|ubuntu)
      export DEBIAN_FRONTEND=noninteractive
      apt-get update
      apt-get install -y bash curl jq ca-certificates tzdata coreutils grep
      ;;
    alpine)
      apk add --no-cache bash curl jq ca-certificates tzdata coreutils grep
      ;;
    *)
      die "暂不自动安装依赖：检测到 OS_ID=$OS_ID。请先安装 bash/curl/jq/ca-certificates/tzdata/coreutils。"
      ;;
  esac
}

find_probe_config() {
  local f
  for f in /etc/config/cf-probe/config.conf /root/.cf-probe/config.conf "$HOME/.cf-probe/config.conf"; do
    if [[ -s "$f" ]]; then
      printf '%s\n' "$f"
      return 0
    fi
  done
  return 1
}

check_probe() {
  local cfg
  cfg="$(find_probe_config || true)"
  [[ -n "$cfg" ]] || die "未找到 CFSM Agent 配置。已检查 /etc/config/cf-probe/config.conf 和 /root/.cf-probe/config.conf。请检查 CFSM Agent 安装配置路径。"
  printf '[OK] 找到 CFSM Agent 配置：%s\n' "$cfg"
  if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
    if systemctl is-active --quiet cf-probe; then
      echo "[OK] cf-probe 服务正在运行"
    else
      echo "[WARN] 找到配置文件，但 cf-probe 服务当前未显示为 active；不自动重启或改动 Agent。"
    fi
  fi
}

download() {
  local url="$1" out="$2"
  curl --fail --show-error --silent --location --retry 2 --connect-timeout 15 "$url" -o "$out"
  [[ -s "$out" ]] || die "下载文件为空：$url"
  bash -n "$out" || die "Shell 语法检查失败：$url"
}

show_timers() {
  log "当前质量测试定时任务"
  if command -v systemctl >/dev/null 2>&1 && [[ -d /run/systemd/system ]]; then
    systemctl list-timers --all --no-pager 2>/dev/null | grep -Ei 'cfsm|quality|nodequality|tcpquality' || echo "未发现匹配的 systemd timer（请检查安装器输出）"
  else
    echo "当前系统未检测到 systemd 运行环境。"
  fi
}

install_nat() {
  log "NAT 模式：安装 NQ IPQuality"
  check_probe

  local ip_inst="$WORKDIR/nq-ip-install.sh"
  download "$NQ_IP_URL" "$ip_inst"

  grep -Fq 'Local-first IPQuality report' "$ip_inst" \
    || die "远程 NAT 安装器未包含预期版本标记，停止安装。"

  if [[ -L "$RUNNER" ]]; then
    die "$RUNNER 是符号链接；为避免覆盖其他测试类型，停止安装。"
  fi
  if [[ -f "$RUNNER" ]] && grep -Fq 'NodeQuality test started' "$RUNNER"; then
    die "检测到标准 NQ 已安装。本次选择 NAT/IPQuality，拒绝覆盖标准 NQ。"
  fi

  bash "$ip_inst"
  if [[ -x "$RUNNER" ]]; then
    log "执行一次 IPQuality 测试"
    "$RUNNER"
  else
    echo "[WARN] 安装器执行结束，但未找到可执行的 $RUNNER；请核对安装器输出。"
  fi
  show_timers
}

install_standard() {
  log "正常服务器模式：安装或升级 NQ + TQ"
  check_probe

  local nq_inst="$WORKDIR/nq-install.sh"
  local tq_inst="$WORKDIR/tq-install.sh"
  download "$NQ_URL" "$nq_inst"
  download "$TQ_URL" "$tq_inst"

  grep -Fq -- '--monthly-upgrade' "$nq_inst" \
    || die "NQ 安装器缺少 --monthly-upgrade 标记，可能不是预期版本。"
  grep -Fxq 'OnCalendar=*-*-01 03:00:00 Asia/Shanghai' "$nq_inst" \
    || die "NQ 安装器未包含预期的每月 1 日 03:00（Asia/Shanghai）定时配置。"
  grep -Fq 'CFSM TQ CSV v2' "$tq_inst" \
    || die "TQ 安装器缺少 CFSM TQ CSV v2 版本标记。"
  grep -Fxq 'OnCalendar=*-*-01 05:00:00 Asia/Shanghai' "$tq_inst" \
    || die "TQ 安装器未包含预期的每月 1 日 05:00（Asia/Shanghai）定时配置。"

  if [[ -L "$RUNNER" ]]; then
    die "$RUNNER 是符号链接；拒绝覆盖。"
  fi

  if [[ -f "$RUNNER" ]]; then
    if grep -Fq 'IPQuality-only test started' "$RUNNER"; then
      die "检测到 IPQuality-only 版本。本次选择正常服务器，拒绝覆盖 NAT 配置。"
    elif grep -Fq 'NodeQuality test started' "$RUNNER"; then
      log "检测到标准 NQ：执行原地月度升级"
      bash "$nq_inst" --monthly-upgrade
    else
      die "检测到未知 NQ Runner，拒绝覆盖：$RUNNER"
    fi
  else
    log "未检测到 NQ：执行安装器默认首次安装模式"
    bash "$nq_inst"
  fi

  log "安装或升级 TQ"
  bash "$tq_inst"

  show_timers

  log "立即执行一次 NQ 测试"
  local test_failed=0
  local rc=0
  if [[ -x "$RUNNER" ]]; then
    if "$RUNNER"; then
      echo "[OK] NQ 立即测试命令执行完成"
    else
      rc=$?
      echo "[ERROR] NQ 立即测试执行失败，退出码：$rc"
      test_failed=1
    fi
  else
    echo "[ERROR] NQ 执行文件不存在或不可执行：$RUNNER"
    test_failed=1
  fi

  log "立即执行一次 TQ 测试"
  local tq_runner="/usr/local/bin/cfsm-tcpquality"
  if [[ -x "$tq_runner" ]]; then
    if HOME=/root "$tq_runner"; then
      echo "[OK] TQ 立即测试命令执行完成"
    else
      rc=$?
      echo "[ERROR] TQ 立即测试执行失败，退出码：$rc"
      test_failed=1
    fi
  else
    echo "[ERROR] TQ 执行文件不存在或不可执行：$tq_runner"
    test_failed=1
  fi

  log "NQ 测试日志（最后 80 行）"
  tail -n 80 /var/log/cfsm-nodequality.log 2>/dev/null || true
  log "TQ 测试日志（最后 80 行）"
  tail -n 80 /var/log/cfsm-tcpquality.log 2>/dev/null || true

  if [[ "$test_failed" -eq 0 ]]; then
    log "NQ + TQ 部署及立即测试命令均已执行完成"
  else
    log "部署流程已完成，但至少一项立即测试命令失败；请检查上方日志"
    return 1
  fi
}

main() {
  need_root
  install_deps

  log "CFSM Quality Deployment"
  echo "1) NAT 服务器：NQ IPQuality"
  echo "2) 正常服务器：NQ + TQ"
  echo "0) 退出"
  local requested_type="${CFSM_SERVER_TYPE:-${1:-}}"
  if [[ "$requested_type" =~ ^[012]$ ]]; then
    choice="$requested_type"
    printf '\n已通过参数选择服务器类型：%s\n' "$choice"
  else
    printf '\n请选择服务器类型 [0-2]（也可在命令末尾添加 2 直接选择正常服务器）: '
    [[ -r /dev/tty ]] || die "无法读取终端输入。请使用：curl -fsSL https://raw.githubusercontent.com/jiaxinzi1212/cfsm-tools/main/cfsm-quality-deploy.sh | bash -s -- 2"
    read -r choice </dev/tty || die "读取终端输入失败。请使用：curl -fsSL https://raw.githubusercontent.com/jiaxinzi1212/cfsm-tools/main/cfsm-quality-deploy.sh | bash -s -- 2"
  fi

  case "$choice" in
    1) install_nat ;;
    2) install_standard ;;
    0) echo "已退出"; exit 0 ;;
    *) die "无效选项：$choice" ;;
  esac
}

main "$@"
