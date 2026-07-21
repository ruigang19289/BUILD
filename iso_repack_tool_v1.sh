#!/usr/bin/env bash
# 功能说明: 将 CentOS/Rocky/Kylin/openEuler 等 RHEL-like 安装 ISO 重打包为自动化安装镜像，并可把工具脚本/文件封装进镜像。
# 原理简述: 复制原始 ISO 内容，重写 BIOS isolinux 与 UEFI grub 菜单，注入 Kickstart 自动安装逻辑；同时可把工具文件放入 ISO /custom-scripts，并在安装后复制到系统 /opt/custom-scripts。
# 适用系统: CentOS/RHEL/Rocky/Alma/Kylin/NeutonOS/openEuler 等 Anaconda 安装器镜像；不考虑 Ubuntu/Debian 安装镜像场景。
# 命令/参数说明: 见 -h/--help/help；核心参数为 -i 输入 ISO、-o 输出 ISO，产品名/版本号默认从镜像读取。
# 使用示例: ./iso_repack_tool.sh -i Rocky-8.10-x86_64-dvd.iso -o Rocky-custom.iso --file network_config_tool.sh --file mtping.py
# 注意事项: 默认会生成清盘自动安装入口；请先在虚拟机验证 BIOS/UEFI 引导、磁盘选择和安装后脚本复制结果。

set -euo pipefail

SCRIPT_NAME=$(basename "$0")
ROOTPW='Pbssw0rd'

usage() {
  cat <<'EOF'
用法:
  iso_repack_tool.sh -i INPUT.iso -o OUTPUT.iso [选项]
  iso_repack_tool.sh INPUT.iso FILE1 [FILE2 ...] [-o OUTPUT.iso]
  iso_repack_tool.sh help

必选参数:
  -i, --input ISO          原始安装镜像，例如 Rocky/CentOS/Kylin DVD ISO
  -o, --output ISO         输出镜像路径

自动安装相关选项:
      --no-auto-install    不重写为自动安装菜单，只封装工具文件并向原菜单注入复制用 Kickstart
      --skip-disk-menu     自动安装模式下不显示 tty3 磁盘选择菜单，回到 Anaconda 手工分区
      --from-ks FILE       从 anaconda-ks.cfg 提取 %packages 和分区信息，生成一键安装镜像
      --anaconda-ks FILE   同 --from-ks
  -n, --name NAME          菜单显示产品名，默认从 ISO/.treeinfo 或 .discinfo 读取
  -v, --version VERSION    菜单显示版本，默认从 ISO/.treeinfo 或 .discinfo 读取
  -a, --arch ARCH          架构，默认从 ISO/.treeinfo 读取，失败则 x86_64
  -l, --label LABEL        ISO 卷标，默认沿用原始 ISO 卷标，读取失败时为 PRODUCT-VERSION-ARCH-dvd
      --timezone TZ        默认 Asia/Shanghai
      --lang LANG          默认 en_US.UTF-8
      --localrepo DIR      额外 RPM 目录，复制为 ISO /localrepo/Packages 并生成 repo 元数据
      --custompkg DIR      自定义 tar/rpm/tool 目录，复制到 ISO /custompkg，安装后复制到 /opt/custompkg
      --customize DIR      自定义配置目录，复制到 ISO /customize，安装后复制到 /root

工具脚本封装选项:
  -f, --file PATH          要封装进镜像的工具脚本/文件，可重复使用
  -d, --dir NAME           ISO 内工具目录名，默认 custom-scripts；安装后复制到 /opt/NAME
      --no-tool-post       只把工具文件放进 ISO，不在安装后复制到系统

其他选项:
      --workdir DIR        指定临时工作目录，默认 /tmp/iso-repack.XXXXXX
      --keep-workdir       结束后保留工作目录，便于排查
      --doc FILE           输出打包过程文档，默认 OUTPUT.iso.build-report.md
      --no-doc             不输出打包过程文档
  -h, --help               显示帮助

常用示例:
  # 制作自动安装 ISO
  bash iso_repack_tool.sh -i Rocky-8.10-x86_64-dvd.iso -o Rocky-custom.iso

  # 制作自动安装 ISO，并把工具脚本封装进去，安装后自动复制到 /opt/custom-scripts
  bash iso_repack_tool.sh -i Kylin.iso -o Kylin-custom.iso -f network_config_tool.sh -f mtping.py

  # 仅封装工具文件，不改成自动装机菜单
  bash iso_repack_tool.sh -i openEuler.iso -o openEuler-tools.iso --no-auto-install -f check.sh -d tools

  # 基于目标系统 /root/anaconda-ks.cfg 复刻软件包组和分区方案，生成一键安装 ISO
  bash iso_repack_tool.sh -i Rocky-8.10-x86_64-dvd.iso -o Rocky-auto.iso --from-ks /root/anaconda-ks.cfg
EOF
}

INPUT_ISO=""
OUTPUT_ISO=""
PRODUCT=""
VERSION=""
ARCH=""
ISO_LABEL=""
TIMEZONE='Asia/Shanghai'
LANGUAGE='en_US.UTF-8'
LOCALREPO_DIR=""
CUSTOMPKG_DIR=""
CUSTOMIZE_DIR=""
ANACONDA_KS=""
CUSTOM_DIR="custom-scripts"
CUSTOM_FILES=()
WORKDIR=""
KEEP_WORKDIR=0
REUSE_ISO_ROOT=0
AUTO_INSTALL=1
SKIP_DISK_MENU=0
TOOL_POST=1
BUILD_DOC=""
WRITE_BUILD_DOC=1
POSITIONAL=()
MOUNTED=0

log() { printf '[%s] %s\n' "$(date '+%F %T')" "$*"; }
fatal() { echo "ERROR: $*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }
copy_if_different() {
  local src="$1" dst="$2"
  [ -e "$src" ] || fatal "源文件不存在: $src"
  if [ -e "$dst" ] && [ "$(readlink -f "$src")" = "$(readlink -f "$dst")" ]; then
    return 0
  fi
  cp -f "$src" "$dst"
}

add_custom_file() {
  [ -n "${1:-}" ] || fatal "--file 参数为空"
  [ -e "$1" ] || fatal "要封装的文件不存在: $1"
  CUSTOM_FILES+=("$1")
}

while [ $# -gt 0 ]; do
  case "$1" in
    -i|--input) INPUT_ISO=${2:-}; shift 2 ;;
    -o|--output) OUTPUT_ISO=${2:-}; shift 2 ;;
    -n|--name) PRODUCT=${2:-}; shift 2 ;;
    -v|--version) VERSION=${2:-}; shift 2 ;;
    -a|--arch) ARCH=${2:-}; shift 2 ;;
    -l|--label) ISO_LABEL=${2:-}; shift 2 ;;
    --timezone) TIMEZONE=${2:-}; shift 2 ;;
    --lang) LANGUAGE=${2:-}; shift 2 ;;
    --localrepo) LOCALREPO_DIR=${2:-}; shift 2 ;;
    --custompkg) CUSTOMPKG_DIR=${2:-}; shift 2 ;;
    --customize) CUSTOMIZE_DIR=${2:-}; shift 2 ;;
    --from-ks|--anaconda-ks) ANACONDA_KS=${2:-}; shift 2 ;;
    -f|--file) add_custom_file "${2:-}"; shift 2 ;;
    -d|--dir) CUSTOM_DIR=${2:-}; shift 2 ;;
    --workdir) WORKDIR=${2:-}; shift 2 ;;
    --keep-workdir) KEEP_WORKDIR=1; shift ;;
    --skip-disk-menu) SKIP_DISK_MENU=1; shift ;;
    --no-auto-install) AUTO_INSTALL=0; shift ;;
    --no-tool-post) TOOL_POST=0; shift ;;
    --doc|--report) BUILD_DOC=${2:-}; shift 2 ;;
    --no-doc|--no-report) WRITE_BUILD_DOC=0; shift ;;
    -h|--help|help) usage; exit 0 ;;
    --) shift; while [ $# -gt 0 ]; do POSITIONAL+=("$1"); shift; done ;;
    -*) fatal "未知参数: $1" ;;
    *) POSITIONAL+=("$1"); shift ;;
  esac
done

# 兼容旧用法: iso_repack_tool.sh source.iso file1 file2 -o out.iso
if [ -z "$INPUT_ISO" ] && [ ${#POSITIONAL[@]} -gt 0 ]; then
  INPUT_ISO=${POSITIONAL[0]}
  for ((i=1; i<${#POSITIONAL[@]}; i++)); do add_custom_file "${POSITIONAL[$i]}"; done
elif [ ${#POSITIONAL[@]} -gt 0 ]; then
  for p in "${POSITIONAL[@]}"; do add_custom_file "$p"; done
fi

[ -n "$INPUT_ISO" ] || fatal "缺少 -i/--input"
[ -f "$INPUT_ISO" ] || fatal "输入 ISO 不存在: $INPUT_ISO"
if [ -z "$OUTPUT_ISO" ]; then
  base=${INPUT_ISO##*/}
  OUTPUT_ISO="${INPUT_ISO%/*}/${base%.iso}-custom.iso"
fi
[ -n "$CUSTOM_DIR" ] || fatal "工具目录名不能为空"
if [ -z "$BUILD_DOC" ]; then BUILD_DOC="$OUTPUT_ISO.build-report.md"; fi
if [ -n "$ANACONDA_KS" ]; then
  [ -f "$ANACONDA_KS" ] || fatal "anaconda-ks.cfg 不存在: $ANACONDA_KS"
  ANACONDA_KS=$(readlink -f "$ANACONDA_KS")
fi

for cmd in mount umount find awk sed cp chmod mkdir; do have "$cmd" || fatal "缺少命令: $cmd"; done
if ! have xorriso && ! have genisoimage && ! have mkisofs; then
  fatal "缺少 ISO 生成工具: 请安装 xorriso 或 genisoimage/mkisofs"
fi

confirm_iso_root_reuse() {
  [ -d "$ISO_ROOT" ] || return 0
  if ! find "$ISO_ROOT" -mindepth 1 -print -quit 2>/dev/null | grep -q .; then
    return 0
  fi

  echo "检测到工作目录已有内容: $ISO_ROOT" >&2
  echo "直接回车将复用该目录内容；输入 y 删除后重新复制源 ISO。" >&2
  printf '是否删除 %s 下已有内容? [y/N]: ' "$ISO_ROOT" >&2
  read -r answer || answer=""
  case "$answer" in
    y|Y|yes|YES)
      log "删除已有 iso-root 内容: $ISO_ROOT"
      find "$ISO_ROOT" -mindepth 1 -exec rm -rf {} +
      ;;
    *)
      REUSE_ISO_ROOT=1
      log "复用已有 iso-root 内容: $ISO_ROOT"
      ;;
  esac
}

if [ -z "$WORKDIR" ]; then WORKDIR=$(mktemp -d /tmp/iso-repack.XXXXXX); else mkdir -p "$WORKDIR"; fi
SRC_MNT="$WORKDIR/src-mnt"
ISO_ROOT="$WORKDIR/iso-root"
mkdir -p "$SRC_MNT" "$ISO_ROOT"
confirm_iso_root_reuse

cleanup() {
  if [ "$MOUNTED" -eq 1 ]; then umount "$SRC_MNT" >/dev/null 2>&1 || true; fi
  if [ "$KEEP_WORKDIR" -eq 0 ]; then rm -rf "$WORKDIR"; else log "保留工作目录: $WORKDIR"; fi
}
trap cleanup EXIT

log "挂载源 ISO: $INPUT_ISO"
mount -o loop,ro "$INPUT_ISO" "$SRC_MNT"
MOUNTED=1

load_iso_metadata() {
  if [ -z "$ARCH" ]; then
    ARCH=$(awk -F ' *= *' '$1 == "arch" {print $2; exit}' "$SRC_MNT/.treeinfo" 2>/dev/null || true)
    [ -n "$ARCH" ] || ARCH="x86_64"
  fi

  SOURCE_LABEL=$(sed -n '1p' "$SRC_MNT/.discinfo" 2>/dev/null || true)
  SOURCE_NAME=$(awk -F ' *= *' '$1 == "name" {print $2; exit}' "$SRC_MNT/.treeinfo" 2>/dev/null || true)
  SOURCE_SHORT=$(awk -F ' *= *' '$1 == "short" {print $2; exit}' "$SRC_MNT/.treeinfo" 2>/dev/null || true)
  SOURCE_VERSION=$(awk -F ' *= *' '$1 == "version" {print $2; exit}' "$SRC_MNT/.treeinfo" 2>/dev/null || true)

  if [ -z "$PRODUCT" ]; then
    PRODUCT="$SOURCE_SHORT"
    [ -n "$PRODUCT" ] || PRODUCT=$(printf '%s\n' "$SOURCE_NAME" | awk '{print $1}')
    [ -n "$PRODUCT" ] || PRODUCT=$(printf '%s\n' "$SOURCE_LABEL" | sed -E 's/-[0-9Vv].*//' | tr '_' ' ')
    [ -n "$PRODUCT" ] || PRODUCT="Linux"
  fi

  if [ -z "$VERSION" ]; then
    VERSION="$SOURCE_VERSION"
    if [ -z "$VERSION" ]; then
      VERSION=$(printf '%s\n' "$SOURCE_LABEL" | sed -nE 's/^.*-([0-9Vv][A-Za-z0-9._-]*)(-[^-]+)?(-dvd)?$/\1/p')
    fi
    if [ -z "$VERSION" ]; then
      VERSION=$(printf '%s\n' "$SOURCE_NAME" | grep -Eo '[0-9]+([._-][0-9]+)*' | head -1 || true)
    fi
    [ -n "$VERSION" ] || VERSION="unknown"
  fi

  if [ -z "$ISO_LABEL" ]; then
    ISO_LABEL=$(printf '%s-%s-%s-dvd' "$PRODUCT" "$VERSION" "$ARCH" | tr ' ' '-')
  fi
  [ ${#ISO_LABEL} -le 32 ] || fatal "ISO label 超过 32 字符: $ISO_LABEL"
  log "镜像信息: product=$PRODUCT version=$VERSION arch=$ARCH label=$ISO_LABEL"
}

copy_iso_tree() {
  if [ "$REUSE_ISO_ROOT" -eq 1 ]; then
    log "跳过复制源 ISO 内容，使用已有目录: $ISO_ROOT"
    chmod -R u+w "$ISO_ROOT"
    return 0
  fi
  log "复制 ISO 内容到工作目录"
  ( cd "$SRC_MNT" && find . -mindepth 1 -maxdepth 1 -exec cp -a {} "$ISO_ROOT" \; )
  chmod -R u+w "$ISO_ROOT"
}

find_kernel_initrd() {
  local kernel_path initrd_path
  kernel_path=$(find "$ISO_ROOT" -path '*/images/pxeboot/vmlinuz' -o -path '*/isolinux/vmlinuz' | head -1)
  initrd_path=$(find "$ISO_ROOT" -path '*/images/pxeboot/initrd.img' -o -path '*/isolinux/initrd.img' | head -1)
  [ -n "$kernel_path" ] && [ -n "$initrd_path" ] || fatal "未找到 vmlinuz/initrd.img，确认是否为 Anaconda 安装 ISO"
  mkdir -p "$ISO_ROOT/images/pxeboot" "$ISO_ROOT/isolinux"
  copy_if_different "$kernel_path" "$ISO_ROOT/images/pxeboot/vmlinuz"
  copy_if_different "$initrd_path" "$ISO_ROOT/images/pxeboot/initrd.img"
  copy_if_different "$kernel_path" "$ISO_ROOT/isolinux/vmlinuz"
  copy_if_different "$initrd_path" "$ISO_ROOT/isolinux/initrd.img"
}

copy_extra_content() {
  if [ -n "$LOCALREPO_DIR" ]; then
    [ -d "$LOCALREPO_DIR" ] || fatal "localrepo 目录不存在: $LOCALREPO_DIR"
    mkdir -p "$ISO_ROOT/localrepo/Packages"
    cp -a "$LOCALREPO_DIR"/*.rpm "$ISO_ROOT/localrepo/Packages/" 2>/dev/null || true
    if have createrepo_c; then createrepo_c "$ISO_ROOT/localrepo"; elif have createrepo; then createrepo "$ISO_ROOT/localrepo"; else fatal "使用 --localrepo 需要 createrepo_c 或 createrepo"; fi
  fi
  [ -n "$CUSTOMPKG_DIR" ] && { [ -d "$CUSTOMPKG_DIR" ] || fatal "custompkg 目录不存在: $CUSTOMPKG_DIR"; mkdir -p "$ISO_ROOT/custompkg"; cp -a "$CUSTOMPKG_DIR"/. "$ISO_ROOT/custompkg/"; }
  [ -n "$CUSTOMIZE_DIR" ] && { [ -d "$CUSTOMIZE_DIR" ] || fatal "customize 目录不存在: $CUSTOMIZE_DIR"; mkdir -p "$ISO_ROOT/customize"; cp -a "$CUSTOMIZE_DIR"/. "$ISO_ROOT/customize/"; }

  if [ ${#CUSTOM_FILES[@]} -gt 0 ]; then
    mkdir -p "$ISO_ROOT/$CUSTOM_DIR"
    for f in "${CUSTOM_FILES[@]}"; do cp -a "$f" "$ISO_ROOT/$CUSTOM_DIR/"; done
    cat > "$ISO_ROOT/$CUSTOM_DIR/README.txt" <<EOF
Generated by $SCRIPT_NAME
Install-time copy target: /opt/$CUSTOM_DIR
File count: ${#CUSTOM_FILES[@]}
EOF
    chmod -R a+rX "$ISO_ROOT/$CUSTOM_DIR"
    log "已封装工具文件到 ISO: /$CUSTOM_DIR"
  fi
}

extract_ks_profile() {
  [ -n "$ANACONDA_KS" ] || return 0
  mkdir -p "$ISO_ROOT/isolinux/ks"
  log "从 Kickstart 提取软件包组和分区信息: $ANACONDA_KS"
  python3 - "$ANACONDA_KS" "$ISO_ROOT/isolinux/ks/package.ks" "$ISO_ROOT/isolinux/ks/part-template.ks" "$ISO_ROOT/isolinux/ks/part-raw.ks" <<'KSPY'
import pathlib
import sys

src = pathlib.Path(sys.argv[1])
pkg_out = pathlib.Path(sys.argv[2])
part_template_out = pathlib.Path(sys.argv[3])
part_raw_out = pathlib.Path(sys.argv[4])
lines = src.read_text(encoding="utf-8", errors="ignore").splitlines()

part_prefixes = (
    "ignoredisk", "zerombr", "clearpart", "autopart", "reqpart",
    "part", "partition", "volgroup", "logvol", "raid", "bootloader",
)
skip_prefixes = ("%", "#")

part_lines = []
for raw in lines:
    line = raw.strip()
    if not line or line.startswith(skip_prefixes):
        continue
    key = line.split(None, 1)[0]
    if key in part_prefixes:
        part_lines.append(raw)

pkg_lines = []
in_pkg = False
for raw in lines:
    stripped = raw.strip()
    if not in_pkg and stripped.startswith("%packages"):
        in_pkg = True
        pkg_lines.append(raw)
        continue
    if in_pkg:
        pkg_lines.append(raw)
        if stripped == "%end":
            break

if not pkg_lines:
    raise SystemExit("未在 anaconda-ks.cfg 中找到 %packages ... %end 软件包段")
if not part_lines:
    print("no partition lines found; will use built-in fixed /boot + optional /boot/efi + / layout")

import re

def find_primary_disk(items):
    patterns = [
        r"--only-use=([^\s]+)",
        r"--drives=([^\s]+)",
        r"--ondisk=([^\s]+)",
        r"--boot-drive=([^\s]+)",
    ]
    for item in items:
        for pat in patterns:
            m = re.search(pat, item)
            if m:
                return m.group(1).split(",")[0]
    return ""

primary_disk = find_primary_disk(part_lines)
template_lines = []
for item in part_lines:
    if primary_disk:
        # Only replace disk option values; avoid changing VG/LV names that may contain the same text.
        item = re.sub(r"(--(?:only-use|drives|ondisk|boot-drive)=)([^\s]+)",
                      lambda m: m.group(1) + ",".join("__TARGET_DISK__" if x == primary_disk else x for x in m.group(2).split(",")),
                      item)
    template_lines.append(item)

if primary_disk:
    # For one-click install with disk menu, always erase the selected target disk.
    # anaconda-ks.cfg often records `clearpart --none --initlabel`, which preserves
    # existing partitions and breaks unattended reinstall expectations.
    normalized = []
    has_ignoredisk = any(x.strip().startswith("ignoredisk") for x in template_lines)
    has_zerombr = any(x.strip() == "zerombr" or x.strip().startswith("zerombr ") for x in template_lines)
    if not has_ignoredisk:
        normalized.append("ignoredisk --only-use=__TARGET_DISK__")
    for x in template_lines:
        key = x.strip().split(None, 1)[0] if x.strip() else ""
        if key == "clearpart":
            continue
        normalized.append(x)
    if not has_zerombr:
        insert_at = 1 if normalized and normalized[0].strip().startswith("ignoredisk") else 0
        normalized.insert(insert_at, "zerombr")
    # Place clearpart after ignoredisk/zerombr and before part/logvol layout.
    insert_at = 0
    while insert_at < len(normalized):
        key = normalized[insert_at].strip().split(None, 1)[0] if normalized[insert_at].strip() else ""
        if key in ("ignoredisk", "zerombr"):
            insert_at += 1
            continue
        break
    normalized.insert(insert_at, "clearpart --all --initlabel --drives=__TARGET_DISK__")
    template_lines = normalized

if part_lines:
    part_raw_out.write_text(
        "# Generated from anaconda-ks.cfg partition section. Review before production use.\n"
        + "\n".join(part_lines).rstrip() + "\n",
        encoding="utf-8",
    )
    part_template_out.write_text(
        "# Generated from anaconda-ks.cfg partition section. __TARGET_DISK__ is replaced during %pre.\n"
        + "# Primary disk detected from source kickstart: " + (primary_disk or "UNKNOWN") + "\n"
        + "\n".join(template_lines).rstrip() + "\n",
        encoding="utf-8",
    )
pkg_out.write_text(
    "# Generated from anaconda-ks.cfg packages section.\n"
    + "\n".join(pkg_lines).rstrip() + "\n",
    encoding="utf-8",
)
print(f"extracted partition lines: {len(part_lines)}")
print(f"extracted packages lines: {len(pkg_lines)}")
KSPY
  log "已提取分区模板: /isolinux/ks/part-template.ks"
  log "已提取原始分区配置: /isolinux/ks/part-raw.ks"
  log "已提取软件包配置: /isolinux/ks/package.ks"
}

write_auto_install_ks() {
  mkdir -p "$ISO_ROOT/isolinux/ks" "$ISO_ROOT/EFI/BOOT"
  cat > "$ISO_ROOT/isolinux/custom-legacy.ks" <<'EOF'
#version=RHEL8
graphical
%include /run/install/repo/isolinux/ks/pre.ks
%include /tmp/install.ks
%include /run/install/repo/isolinux/ks/part.ks
%include /run/install/repo/isolinux/ks/package.ks
%include /run/install/repo/isolinux/ks/basic.ks
network --hostname=localhost.localdomain
firstboot --enable
%include /run/install/repo/isolinux/ks/security.ks
%include /run/install/repo/isolinux/ks/post.ks
EOF
  cp -f "$ISO_ROOT/isolinux/custom-legacy.ks" "$ISO_ROOT/isolinux/custom-efi.ks"

  extract_ks_profile

  cat > "$ISO_ROOT/isolinux/ks/basic.ks" <<EOF
keyboard --xlayouts='us'
lang $LANGUAGE
timezone $TIMEZONE --isUtc
EOF
  cat > "$ISO_ROOT/isolinux/ks/security.ks" <<EOF
rootpw --plaintext $ROOTPW
selinux --disabled
firewall --disabled
EOF
  if [ -z "$ANACONDA_KS" ] || [ "$SKIP_DISK_MENU" != "1" ]; then
    cat > "$ISO_ROOT/isolinux/ks/part.ks" <<'EOF'
%include /tmp/part.ks
EOF
  else
    cp -f "$ISO_ROOT/isolinux/ks/part-raw.ks" "$ISO_ROOT/isolinux/ks/part.ks"
  fi

  if [ -d "$ISO_ROOT/localrepo/Packages" ]; then LOCAL_REPO_LINE='repo --name="local" --baseurl=file:///run/install/repo/localrepo'; else LOCAL_REPO_LINE=''; fi
  if [ -z "$ANACONDA_KS" ]; then
    cat > "$ISO_ROOT/isolinux/ks/package.ks" <<EOF
$LOCAL_REPO_LINE
%packages
@^minimal-environment
@standard
kexec-tools
vim
tmux
sysstat
lsof
strace
net-tools
bash-completion
%end
EOF
  elif [ -n "$LOCAL_REPO_LINE" ] && ! grep -q '^repo --name="local"' "$ISO_ROOT/isolinux/ks/package.ks"; then
    sed -i "1i$LOCAL_REPO_LINE" "$ISO_ROOT/isolinux/ks/package.ks"
  fi

  cat > "$ISO_ROOT/isolinux/ks/pre.ks" <<EOF
%pre --erroronfail --log=/var/log/custom_kickstart.log
media_line=\$(lsblk --list -o NAME,TYPE,MOUNTPOINT | grep '/run/install' | head -1)
if [[ -z \${media_line} ]]; then
  echo "Installation media not found"
  exit 1
fi
if echo "\${media_line}" | grep -q 'rom'; then
  echo "cdrom" > /tmp/install.ks
else
  device=\$(echo "\${media_line}" | awk '{print \$1}')
  echo "harddrive --partition=\${device} --dir=" > /tmp/install.ks
fi
%end
EOF

  if [ -z "$ANACONDA_KS" ] || [ "$SKIP_DISK_MENU" != "1" ]; then
    cat >> "$ISO_ROOT/isolinux/ks/pre.ks" <<EOF

%pre --erroronfail --log=/var/log/custom_kickstart.log
if [ "$SKIP_DISK_MENU" = "1" ]; then
  echo "" > /tmp/part.ks
  exit 0
fi
check_parted() {
  local disk="\$1"
  if parted -s /dev/\${disk} print &>/dev/null; then
    echo
    echo "Disk \${disk} contains partition table:"
    parted -s /dev/\${disk} print
    echo
    read -p "Confirm to erase ALL data on disk \${disk}? (y/N)" confirm_format
    [[ "\$confirm_format" = "y" || "\$confirm_format" = "Y" ]]
  else
    return 0
  fi
}
block_dir="/sys/block"
declare -a disks
declare -A size_info model_info vendor_info
for name in \$(ls -1 \${block_dir} | grep -E '^(sd|hd|vd|nvme)'); do
  [ "\$(cat \${block_dir}/\${name}/removable)" = "1" ] && continue
  size=\$((\$(cat \${block_dir}/\${name}/size) / 2**21))
  model_file=\${block_dir}/\${name}/device/model
  vendor_file=\${block_dir}/\${name}/device/vendor
  model=""; vendor=""
  [ -f "\$model_file" ] && model=\$(cat "\$model_file" | sed 's/  */ /g')
  [ -f "\$vendor_file" ] && vendor=\$(cat "\$vendor_file" | sed 's/  */ /g')
  size_info[\${name}]=\${size}; model_info[\${name}]=\${model}; vendor_info[\${name}]=\${vendor}; disks+=(\${name})
done
if [[ \${#disks[@]} -lt 1 ]]; then
  exec < /dev/tty3 > /dev/tty3 2>&1; chvt 3; clear
  echo "No disk available for installation. Press Enter to reboot."
  read -r _; reboot
fi
exec < /dev/tty3 > /dev/tty3 2>&1; chvt 3; clear
cat <<'MENU'
******************************************************************
*                         W A R N I N G                          *
*                                                                *
*            Found installation target disks.                    *
*           Please select one from the following disks.          *
*                                                                *
******************************************************************
MENU
echo "Available disks:"
printf "| %7s | %9s | %-20s | %-18s |\n" "Name" "Size(GiB)" "Model" "Vendor"
for name in "\${disks[@]}"; do
  printf "| %7s | %9d | %-20s | %-18s |\n" \${name} \${size_info[\${name}]} "\${model_info[\${name}]}" "\${vendor_info[\${name}]}"
done
while :; do
  read -p "Input name of disk to install OS, (input skip to skip): " target
  [ "\$target" = "skip" ] && break
  [ "\${size_info[\${target}]:-0}" -gt 0 ] && break
  echo "Disk \${target} not found."
done
chvt 1
if [ "\$target" = "skip" ]; then echo "" > /tmp/part.ks; exit 0; fi
exec < /dev/tty3 > /dev/tty3 2>&1; chvt 3; clear
if ! check_parted "\$target"; then
  echo "Target disk contains active partition(s). Press Enter to reboot."
  read -r _; reboot
fi
if [ -f /run/install/repo/isolinux/ks/part-template.ks ]; then
  sed "s/__TARGET_DISK__/\${target}/g" /run/install/repo/isolinux/ks/part-template.ks > /tmp/part.ks
else
  {
    echo "ignoredisk --only-use=\${target}"
    echo "zerombr"
    echo "clearpart --all --initlabel --drives=\${target}"
    if [ -d /sys/firmware/efi ]; then
      echo "part /boot/efi --fstype=efi --ondisk=\${target} --size=1024 --fsoptions=\"umask=0077,shortname=winnt\""
    fi
    echo "part /boot --fstype=xfs --ondisk=\${target} --size=1024"
    echo "part / --fstype=xfs --ondisk=\${target} --grow --size=1"
  } > /tmp/part.ks
fi
chvt 1
%end
EOF
  fi

  cat > "$ISO_ROOT/isolinux/ks/post.ks" <<EOF
%post --erroronfail --nochroot --log=/var/log/custom_kickstart.log
if [ -f /run/install/repo/customize/toprc ]; then cp -f /run/install/repo/customize/toprc /mnt/sysimage/root/.toprc; fi
if [ -f /run/install/repo/customize/sdsos_bash_profile.sh ]; then cp -f /run/install/repo/customize/sdsos_bash_profile.sh /mnt/sysimage/etc/profile.d/sdsos_bash_profile.sh; fi
rm -f /mnt/sysimage/root/toprc /mnt/sysimage/root/sdsos_bash_profile.sh /mnt/sysimage/root/TRANS.TBL
rm -f /mnt/sysimage/root/anaconda-ks.cfg /mnt/sysimage/root/original-ks.cfg
if [ -d /run/install/repo/custompkg ]; then mkdir -p /mnt/sysimage/opt/custompkg; cp -a /run/install/repo/custompkg/. /mnt/sysimage/opt/custompkg/; fi
if [ "$TOOL_POST" = "1" ] && [ -d /run/install/repo/$CUSTOM_DIR ]; then
  mkdir -p /mnt/sysimage/opt/$CUSTOM_DIR
  cp -a /run/install/repo/$CUSTOM_DIR/. /mnt/sysimage/opt/$CUSTOM_DIR/
  chmod +x /mnt/sysimage/opt/$CUSTOM_DIR/* 2>/dev/null || true
fi
%end

%post --erroronfail --log=/var/log/custom_kickstart.log
systemctl enable sshd || true
systemctl stop NetworkManager || true
systemctl disable NetworkManager || true
systemctl mask NetworkManager || true
systemctl enable network || true
for f in /etc/sysconfig/network-scripts/ifcfg-*; do
  if [ -f "\$f" ]; then
    sed -i 's/ONBOOT=no/ONBOOT=yes/g' "\$f"
    if grep -q '^NM_CONTROLLED=' "\$f"; then
      sed -i 's/^NM_CONTROLLED=.*/NM_CONTROLLED=no/g' "\$f"
    else
      echo 'NM_CONTROLLED=no' >> "\$f"
    fi
  fi
done
rm -f /root/toprc /root/sdsos_bash_profile.sh /root/TRANS.TBL
rm -f /root/anaconda-ks.cfg /root/original-ks.cfg
%end
EOF
}

write_auto_install_menus() {
  cat > "$ISO_ROOT/isolinux/isolinux.cfg" <<EOF
default vesamenu.c32
timeout 600
display boot.msg
menu clear
menu background splash.png
menu title $PRODUCT Linux $VERSION
menu vshift 8
menu rows 18
menu margin 8
menu helpmsgrow 15
menu tabmsgrow 13
menu color border * #00000000 #00000000 none
menu color sel 0 #fffac60e #00000000 none
menu color title 0 #ffffffff #00000000 none
menu color tabmsg 0 #ff867db1 #00000000 none
menu color unsel 0 #ffffffff #00000000 none
menu color hotsel 0 #84b8ffff #00000000 none
menu color hotkey 0 #ffffffff #00000000 none
menu color help 0 #ffffffff #00000000 none
menu color scrollbar 0 #ffffffff #ff355594 none
menu color timeout 0 #ffffffff #00000000 none
menu color timeout_msg 0 #ffffffff #00000000 none
menu color cmdmark 0 #84b8ffff #00000000 none
menu color cmdline 0 #ffffffff #00000000 none
menu tabmsg Press Tab for full configuration options on menu items.
menu separator
menu separator
label install
  menu label Install $PRODUCT Linux $VERSION
  menu default
  kernel vmlinuz
  append initrd=initrd.img inst.ks=hd:LABEL=$ISO_LABEL:/isolinux/custom-legacy.ks inst.stage2=hd:LABEL=$ISO_LABEL quiet
label check
  menu label Test this media & install $PRODUCT Linux $VERSION
  kernel vmlinuz
  append initrd=initrd.img inst.ks=hd:LABEL=$ISO_LABEL:/isolinux/custom-legacy.ks inst.stage2=hd:LABEL=$ISO_LABEL rd.live.check quiet
menu separator
menu begin Troubleshooting
  menu title Troubleshooting
label vesa
  menu indent count 5
  menu label Install $PRODUCT Linux $VERSION in basic graphics mode
  kernel vmlinuz
  append initrd=initrd.img inst.ks=hd:LABEL=$ISO_LABEL:/isolinux/custom-legacy.ks inst.stage2=hd:LABEL=$ISO_LABEL nomodeset quiet
label rescue
  menu indent count 5
  menu label Rescue a $PRODUCT Linux system
  kernel vmlinuz
  append initrd=initrd.img inst.stage2=hd:LABEL=$ISO_LABEL inst.rescue quiet
label memtest
  menu label Run a memory test
  kernel memtest
label local
  menu label Boot from local drive
  localboot 0xffff
label returntomain
  menu label Return to main menu
  menu exit
menu end
EOF

  cat > "$ISO_ROOT/EFI/BOOT/grub.cfg" <<EOF
set default="0"
function load_video {
  insmod efi_gop
  insmod efi_uga
  insmod video_bochs
  insmod video_cirrus
  insmod all_video
}
load_video
set gfxpayload=keep
insmod gzio
insmod part_gpt
insmod ext2
set timeout=60
search --no-floppy --set=root -l '$ISO_LABEL'
menuentry 'Install $PRODUCT Linux $VERSION' --class fedora --class gnu-linux --class gnu --class os {
  linuxefi /images/pxeboot/vmlinuz inst.ks=hd:LABEL=$ISO_LABEL:/isolinux/custom-efi.ks inst.stage2=hd:LABEL=$ISO_LABEL quiet
  initrdefi /images/pxeboot/initrd.img
}
menuentry 'Test this media & install $PRODUCT Linux $VERSION' --class fedora --class gnu-linux --class gnu --class os {
  linuxefi /images/pxeboot/vmlinuz inst.ks=hd:LABEL=$ISO_LABEL:/isolinux/custom-efi.ks inst.stage2=hd:LABEL=$ISO_LABEL rd.live.check quiet
  initrdefi /images/pxeboot/initrd.img
}
submenu 'Troubleshooting -->' {
  menuentry 'Install $PRODUCT Linux $VERSION in basic graphics mode' --class fedora --class gnu-linux --class gnu --class os {
    linuxefi /images/pxeboot/vmlinuz inst.ks=hd:LABEL=$ISO_LABEL:/isolinux/custom-efi.ks inst.stage2=hd:LABEL=$ISO_LABEL nomodeset quiet
    initrdefi /images/pxeboot/initrd.img
  }
  menuentry 'Rescue a $PRODUCT Linux system' --class fedora --class gnu-linux --class gnu --class os {
    linuxefi /images/pxeboot/vmlinuz inst.stage2=hd:LABEL=$ISO_LABEL inst.rescue quiet
    initrdefi /images/pxeboot/initrd.img
  }
}
EOF
}

write_tool_only_ks() {
  [ ${#CUSTOM_FILES[@]} -gt 0 ] || return 0
  cat > "$ISO_ROOT/ks-auto-copy.cfg" <<EOF
#version=RHEL8
# Generated by $SCRIPT_NAME. Use this kickstart to copy ISO custom files to /opt/$CUSTOM_DIR after install.
%post --nochroot --log=/mnt/sysimage/root/iso-repack-auto-copy.log
mkdir -p /mnt/sysimage/opt/$CUSTOM_DIR
if [ -d /run/install/repo/$CUSTOM_DIR ]; then
  cp -a /run/install/repo/$CUSTOM_DIR/. /mnt/sysimage/opt/$CUSTOM_DIR/
elif [ -d /mnt/install/repo/$CUSTOM_DIR ]; then
  cp -a /mnt/install/repo/$CUSTOM_DIR/. /mnt/sysimage/opt/$CUSTOM_DIR/
elif [ -d /mnt/source/$CUSTOM_DIR ]; then
  cp -a /mnt/source/$CUSTOM_DIR/. /mnt/sysimage/opt/$CUSTOM_DIR/
else
  echo "ERROR: $CUSTOM_DIR not found in install repo"
fi
chmod +x /mnt/sysimage/opt/$CUSTOM_DIR/* 2>/dev/null || true
%end
EOF
}

inject_tool_ks_to_existing_menus() {
  [ ${#CUSTOM_FILES[@]} -gt 0 ] || return 0
  [ "$TOOL_POST" = "1" ] || return 0
  local ks_args="ks=cdrom:/ks-auto-copy.cfg inst.ks=cdrom:/ks-auto-copy.cfg"
  local cfg injected=0
  if [ -f "$ISO_ROOT/isolinux/isolinux.cfg" ] && ! grep -q 'ks-auto-copy.cfg' "$ISO_ROOT/isolinux/isolinux.cfg"; then
    sed -i "/^[[:space:]]*append[[:space:]].*initrd=/ s|$| $ks_args|" "$ISO_ROOT/isolinux/isolinux.cfg"
    injected=1
  fi
  while IFS= read -r cfg; do
    grep -q 'ks-auto-copy.cfg' "$cfg" && continue
    sed -i "/^[[:space:]]*linuxefi[[:space:]].*vmlinuz/ s|$| $ks_args|" "$cfg"
    sed -i "/^[[:space:]]*linux[[:space:]].*vmlinuz/ s|$| $ks_args|" "$cfg"
    injected=1
  done < <(find "$ISO_ROOT" -path '*/EFI/*/grub.cfg' -type f 2>/dev/null | sort)
  [ "$injected" -eq 1 ] && log "已向原始启动菜单注入工具复制 Kickstart"
}

update_metadata() {
  [ "$AUTO_INSTALL" -eq 1 ] || return 0
  if [ -f "$ISO_ROOT/.discinfo" ]; then sed -i "2s/.*/$PRODUCT Linux $VERSION/" "$ISO_ROOT/.discinfo" || true; fi
  if [ -f "$ISO_ROOT/.treeinfo" ]; then
    python3 - "$ISO_ROOT/.treeinfo" "$PRODUCT" "$VERSION" <<'PYMETA' || true
import configparser
import sys
from pathlib import Path

path = Path(sys.argv[1])
product = sys.argv[2]
version = sys.argv[3]
parser = configparser.ConfigParser(interpolation=None)
parser.optionxform = str
parser.read(path)
for section in ("general", "release"):
    if parser.has_section(section):
        if parser.has_option(section, "name"):
            parser.set(section, "name", f"{product} Linux {version}")
        if parser.has_option(section, "short"):
            parser.set(section, "short", product)
        if parser.has_option(section, "version"):
            parser.set(section, "version", version)
for section in parser.sections():
    if section.startswith("variant-") and parser.has_option(section, "name"):
        parser.set(section, "name", f"{product} Linux {version}")
with path.open("w") as f:
    parser.write(f, space_around_delimiters=True)
PYMETA
  fi
}

write_build_report() {
  [ "$WRITE_BUILD_DOC" = "1" ] || return 0
  mkdir -p "$(dirname "$BUILD_DOC")"
  local output_size="" output_sha256=""
  if [ -f "$OUTPUT_ISO" ]; then
    output_size=$(du -h "$OUTPUT_ISO" | awk '{print $1}')
    if have sha256sum; then output_sha256=$(sha256sum "$OUTPUT_ISO" | awk '{print $1}'); fi
  fi
  local generated_at
  generated_at=$(date '+%F %T %Z')
  {
    echo "# ISO Repack Build Report"
    echo
    echo "## Summary"
    echo
    echo "- Generated at: $generated_at"
    echo "- Script: $SCRIPT_NAME"
    echo "- Input ISO: $INPUT_ISO"
    echo "- Output ISO: $OUTPUT_ISO"
    echo "- Output size: ${output_size:-unknown}"
    echo "- SHA256: ${output_sha256:-unknown}"
    echo "- Workdir: $WORKDIR"
    echo "- Kept workdir: $KEEP_WORKDIR"
    echo
    echo "## Image Metadata"
    echo
    echo "- Product: $PRODUCT"
    echo "- Version: $VERSION"
    echo "- Arch: $ARCH"
    echo "- ISO label: $ISO_LABEL"
    echo "- Auto install: $AUTO_INSTALL"
    echo "- Disk menu skipped: $SKIP_DISK_MENU"
    echo "- Timezone: $TIMEZONE"
    echo "- Language: $LANGUAGE"
    echo
    echo "## Inputs"
    echo
    echo "- anaconda-ks.cfg: ${ANACONDA_KS:-none}"
    echo "- localrepo source: ${LOCALREPO_DIR:-none}"
    echo "- custompkg source: ${CUSTOMPKG_DIR:-none}"
    echo "- customize source: ${CUSTOMIZE_DIR:-none}"
    echo "- custom scripts dir in ISO: /$CUSTOM_DIR"
    echo
    echo "## Included Content"
    echo
    for d in customize custompkg localrepo "$CUSTOM_DIR"; do
      [ -d "$ISO_ROOT/$d" ] || continue
      echo "### /$d"
      echo
      find "$ISO_ROOT/$d" -maxdepth 2 -type f -printf '- %P (%s bytes)\n' | sort | sed -n '1,200p'
      local total_count
      total_count=$(find "$ISO_ROOT/$d" -type f | wc -l | awk '{print $1}')
      echo
      echo "Total files: $total_count"
      echo
    done
    echo "## Generated Kickstart Files"
    echo
    if [ -d "$ISO_ROOT/isolinux/ks" ]; then
      find "$ISO_ROOT/isolinux/ks" -maxdepth 1 -type f -printf '- /isolinux/ks/%f (%s bytes)\n' | sort
    fi
    [ -f "$ISO_ROOT/isolinux/custom-legacy.ks" ] && echo "- /isolinux/custom-legacy.ks"
    [ -f "$ISO_ROOT/isolinux/custom-efi.ks" ] && echo "- /isolinux/custom-efi.ks"
    echo
    echo "## Tool Checks"
    echo
    echo "- ISO builder: $(command -v xorriso || command -v genisoimage || command -v mkisofs || echo missing)"
    echo "- Repo builder: $(command -v createrepo_c || command -v createrepo || echo missing)"
    echo "- SHA256 tool: $(command -v sha256sum || echo missing)"
    echo
    echo "## Notes"
    echo
    echo "- For Rocky/RHEL-like 8.x, keep .treeinfo version as x.y, for example 8.4, not bare 8."
    echo "- With --from-ks and disk menu enabled, the selected disk is erased by generated clearpart --all."
    echo "- If --skip-disk-menu is used, raw partition config from anaconda-ks.cfg is preserved."
  } > "$BUILD_DOC"
  log "打包过程文档: $BUILD_DOC"
}

build_iso() {
  log "生成 ISO: $OUTPUT_ISO"
  mkdir -p "$(dirname "$OUTPUT_ISO")"
  local BIOS_ARGS=()
  [ -f "$ISO_ROOT/isolinux/isolinux.bin" ] && [ -f "$ISO_ROOT/isolinux/boot.cat" ] && BIOS_ARGS=(-b isolinux/isolinux.bin -c isolinux/boot.cat -no-emul-boot -boot-load-size 4 -boot-info-table)
  local EFI_ARGS=()
  [ -f "$ISO_ROOT/images/efiboot.img" ] && EFI_ARGS=(-eltorito-alt-boot -e images/efiboot.img -no-emul-boot)
  local MBR_ARGS=()
  local mbr_file="$ISO_ROOT/isolinux/isohdpfx.bin"
  if [ ! -f "$mbr_file" ]; then
    dd if="$INPUT_ISO" of="$mbr_file" bs=512 count=1 2>/dev/null || true
  fi
  if have xorriso; then
    [ -f "$mbr_file" ] && MBR_ARGS=(-isohybrid-mbr "$mbr_file")
    xorriso -as mkisofs -iso-level 3 -volid "$ISO_LABEL" -joliet -rock "${MBR_ARGS[@]}" "${BIOS_ARGS[@]}" "${EFI_ARGS[@]}" -output "$OUTPUT_ISO" "$ISO_ROOT"
  elif have genisoimage; then
    genisoimage -U -r -v -T -J -joliet-long -V "$ISO_LABEL" "${BIOS_ARGS[@]}" "${EFI_ARGS[@]}" -o "$OUTPUT_ISO" "$ISO_ROOT"
  else
    mkisofs -U -r -v -T -J -joliet-long -V "$ISO_LABEL" "${BIOS_ARGS[@]}" "${EFI_ARGS[@]}" -o "$OUTPUT_ISO" "$ISO_ROOT"
  fi
  if have isohybrid && [ -f "$mbr_file" ]; then isohybrid --uefi "$OUTPUT_ISO" || true; fi
  if have implantisomd5; then implantisomd5 "$OUTPUT_ISO" || true; fi
}

load_iso_metadata
copy_iso_tree
find_kernel_initrd
copy_extra_content
if [ "$AUTO_INSTALL" -eq 1 ]; then
  write_auto_install_ks
  write_auto_install_menus
else
  write_tool_only_ks
  inject_tool_ks_to_existing_menus
fi
update_metadata
build_iso
write_build_report
if have sha256sum; then sha256sum "$OUTPUT_ISO" > "$OUTPUT_ISO.sha256"; fi
log "完成: $OUTPUT_ISO"
