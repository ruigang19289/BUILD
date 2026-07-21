# ISO 重打包工具详解

## 概述

本项目包含两个脚本，用于将 Rocky Linux 8.4 DVD ISO 定制重打包为自动化安装镜像：

| 脚本 | 行数 | 职责 |
|------|------|------|
| `iso_repack_tool_v1.sh` | 899 | 核心重打包引擎 |
| `repack_command_v1.sh` | 18 | 一键执行封装器 |

---

## repack_command_v1.sh

**职责**: 一键执行脚本，封装了完整的调用参数组合。

**实际执行命令**:
```bash
bash iso_repack_tool_v1.sh \
  -i Rocky-8.4-x86_64-dvd1.iso \
  -o Rocky-8.4-x86_64-sds-auto.iso \
  --customize rocky84-repack-from-xskyos/customize \
  --custompkg rocky84-repack-from-xskyos/custompkg \
  --localrepo rocky84-repack-from-xskyos/localrepo/Packages \
  --from-ks xskyos842-rocky84-fixed.ks \
  --workdir rocky84-repack-from-xskyos/work-new \
  --keep-workdir
```

**调用关系图**:
```
repack_command_v1.sh
    │
    └──> iso_repack_tool_v1.sh
              │
              ├── 读取 Rocky-8.4-x86_64-dvd1.iso
              │
              ├── 使用 xskyos842-rocky84-fixed.ks 作为 Kickstart 配置
              │
              ├── 注入 customize/ → /root
              ├── 注入 custompkg/ → /opt/custompkg
              ├── 注入 localrepo/Packages/ → /localrepo
              │
              └── 输出 Rocky-8.4-x86_64-sds-auto.iso
```

---

## iso_repack_tool_v1.sh 功能架构

该脚本是一个模块化的 ISO 重打包工具，包含以下功能模块：

### 模块 1: 命令行参数解析 (第110-146行)

支持两种调用语法:

**语法1 (标准)**:
```bash
iso_repack_tool_v1.sh -i INPUT.iso -o OUTPUT.iso [选项]
```

**语法2 (兼容旧版)**:
```bash
iso_repack_tool_v1.sh INPUT.iso FILE1 [FILE2 ...] [-o OUTPUT.iso]
```

**参数分类**:

| 类别 | 参数 | 说明 |
|------|------|------|
| **必选** | `-i, --input ISO` | 原始安装镜像 |
| **必选** | `-o, --output ISO` | 输出镜像路径 |
| **自动安装** | `--from-ks FILE` | 从 Kickstart 提取分区和包信息 |
| **自动安装** | `--skip-disk-menu` | 跳过 tty3 磁盘选择菜单 |
| **自动安装** | `--no-auto-install` | 不重写为自动安装菜单 |
| **镜像信息** | `-n, --name NAME` | 产品名 (默认从 ISO 读取) |
| **镜像信息** | `-v, --version VERSION` | 版本号 (默认从 ISO 读取) |
| **镜像信息** | `-a, --arch ARCH` | 架构 (默认 x86_64) |
| **镜像信息** | `-l, --label LABEL` | ISO 卷标 |
| **安装配置** | `--timezone TZ` | 时区 (默认 Asia/Shanghai) |
| **安装配置** | `--lang LANG` | 语言 (默认 en_US.UTF-8) |
| **内容注入** | `--localrepo DIR` | 本地 RPM 仓库目录 |
| **内容注入** | `--custompkg DIR` | 自定义工具包目录 |
| **内容注入** | `--customize DIR` | 定制化配置目录 |
| **内容注入** | `-f, --file PATH` | 封装单个工具文件 |
| **内容注入** | `-d, --dir NAME` | 工具目录名 (默认 custom-scripts) |
| **工作控制** | `--workdir DIR` | 临时工作目录 |
| **工作控制** | `--keep-workdir` | 保留工作目录 |
| **报告** | `--doc FILE` | 构建报告路径 |
| **报告** | `--no-doc` | 不生成构建报告 |

---

### 模块 2: 环境检查与初始化 (第161-202行)

**依赖命令检查**:
```bash
mount, umount, find, awk, sed, cp, chmod, mkdir  # 必需
xorriso/genisoimage/mkisofs                         # 至少需要一种 ISO 生成工具
createrepo_c/createrepo                            # 使用 --localrepo 时必需
sha256sum                                           # 可选，用于生成校验文件
```

**工作目录创建**:
```
/tmp/iso-repack.XXXXXX/           # 默认临时目录
├── src-mnt/                      # 源 ISO 挂载点
└── iso-root/                     # ISO 内容解压目录
```

**清理机制**:
- `trap cleanup EXIT` 确保脚本退出时执行清理
- 卸载 ISO 挂载
- 删除临时目录 (除非指定 `--keep-workdir`)

---

### 模块 3: ISO 元数据读取 (第204-238行)

从 ISO 的 `.treeinfo` 和 `.discinfo` 文件解析产品信息:

| 元数据 | 解析方式 | 示例 |
|--------|----------|------|
| ARCH | `.treeinfo` 的 `[general] arch` | x86_64 |
| PRODUCT | `.treeinfo` 的 `[general] short` | Rocky |
| VERSION | `.treeinfo` 的 `[general] version` | 8.4 |
| LABEL | 格式: `{PRODUCT}-{VERSION}-{ARCH}-dvd` | Rocky-8.4-x86_64-dvd |

**解析优先级**:
1. 命令行参数 (最高优先级)
2. `.treeinfo` 文件
3. `.discinfo` 文件
4. 默认值

---

### 模块 4: ISO 内容复制 (第240-249行)

**功能**: 将原始 ISO 的所有内容复制到工作目录

**处理逻辑**:
```bash
# 如果已有 iso-root 内容，询问是否复用
if [ "$REUSE_ISO_ROOT" -eq 1 ]; then
    跳过复制，使用已有目录
else
    cd "$SRC_MNT" && find . -mindepth 1 -maxdepth 1 -exec cp -a {} "$ISO_ROOT" \;
    chmod -R u+w "$ISO_ROOT"  # 确保可写
fi
```

---

### 模块 5: 内核与 Initrd 提取 (第251-261行)

**功能**: 确保 `vmlinuz` 和 `initrd.img` 在正确位置

**查找路径**:
```
vmlinuz:  images/pxeboot/vmlinuz  或  isolinux/vmlinuz
initrd.img: images/pxeboot/initrd.img  或  isolinux/initrd.img
```

**复制目标**:
```
iso-root/
├── images/pxeboot/
│   ├── vmlinuz           # 提取的内核
│   └── initrd.img        # 提取的 initrd
└── isolinux/
    ├── vmlinuz           # 副本
    └── initrd.img        # 副本
```

---

### 模块 6: 额外内容注入 (第263-284行)

#### 6.1 localrepo 注入
```bash
--localrepo DIR  →  iso-root/localrepo/Packages/*.rpm
                   + createrepo_c 生成 repodata 元数据
```

**用途**: 提供本地 RPM 仓库，安装时可直接从 ISO 安装包

#### 6.2 custompkg 注入
```bash
--custompkg DIR  →  iso-root/custompkg/
```

**安装后行为** (在 %post 中执行):
```bash
mkdir -p /mnt/sysimage/opt/custompkg
cp -a /run/install/repo/custompkg/. /mnt/sysimage/opt/custompkg/
```

#### 6.3 customize 注入
```bash
--customize DIR  →  iso-root/customize/
```

**安装后行为**:
```bash
cp /run/install/repo/customize/toprc /mnt/sysimage/root/.toprc
cp /run/install/repo/customize/sdsos_bash_profile.sh /mnt/sysimage/etc/profile.d/
```

#### 6.4 自定义文件封装
```bash
-f, --file PATH  →  iso-root/custom-scripts/
```

**安装后行为**:
```bash
mkdir -p /mnt/sysimage/opt/custom-scripts
cp -a /run/install/repo/custom-scripts/. /mnt/sysimage/opt/custom-scripts/
chmod +x /mnt/sysimage/opt/custom-scripts/*
```

---

### 模块 7: Kickstart 配置生成 (第286-410行)

#### 7.1 从已有 Kickstart 提取配置 (Python 脚本)

**功能**: 解析 `anaconda-ks.cfg`，提取分区和包信息

```python
# 提取分区相关命令
part_prefixes = (
    "ignoredisk", "zerombr", "clearpart", "autopart", "reqpart",
    "part", "partition", "volgroup", "logvol", "raid", "bootloader",
)

# 提取 %packages ... %end 段落
pkg_lines = []
in_pkg = False
for raw in lines:
    if not in_pkg and stripped.startswith("%packages"):
        in_pkg = True
    if in_pkg:
        pkg_lines.append(raw)
        if stripped == "%end":
            break
```

**生成的文件**:
| 文件 | 内容 |
|------|------|
| `part-raw.ks` | 原始分区配置 (直接可用) |
| `part-template.ks` | 分区模板 (`__TARGET_DISK__` 占位符) |
| `package.ks` | 软件包列表 |

**`__TARGET_DISK__` 替换机制**:
```bash
# 在 %pre 阶段，用户的磁盘选择会被替换进去
sed "s/__TARGET_DISK__/${target}/g" /run/install/repo/isolinux/ks/part-template.ks > /tmp/part.ks
```

---

### 模块 8: 自动安装 Kickstart 生成 (第412-608行)

#### 8.1 生成的 Kickstart 文件结构

```
isolinux/
├── custom-legacy.ks      # BIOS 引导的完整配置
├── custom-efi.ks        # UEFI 引导的完整配置 (副本)
└── ks/
    ├── basic.ks          # 基础配置 (键盘、语言、时区)
    ├── security.ks       # 安全配置 (root 密码、SELinux、Firewall)
    ├── part.ks           # 分区配置 (包含或引用 /tmp/part.ks)
    ├── package.ks        # 软件包列表
    ├── pre.ks            # 预安装脚本
    └── post.ks           # 安装后脚本
```

#### 8.2 basic.ks (基础配置)
```kickstart
keyboard --xlayouts='us'
lang en_US.UTF-8
timezone Asia/Shanghai --isUtc
firstboot --disable
reboot --eject
```

#### 8.3 security.ks (安全配置)
```kickstart
rootpw --plaintext Pbssw0rd
selinux --disabled
firewall --disabled
```

#### 8.4 pre.ks (预安装脚本)

**第一部分 - 介质检测**:
```bash
%pre --erroronfail --log=/var/log/custom_kickstart.log
media_line=$(lsblk --list -o NAME,TYPE,MOUNTPOINT | grep '/run/install' | head -1)
if [[ -z ${media_line} ]]; then
  echo "Installation media not found"
  exit 1
fi
if echo "${media_line}" | grep -q 'rom'; then
  echo "cdrom" > /tmp/install.ks
else
  device=$(echo "${media_line}" | awk '{print $1}')
  echo "harddrive --partition=${device} --dir=" > /tmp/install.ks
fi
%end
```

**第二部分 - 磁盘选择菜单** (除非 `--skip-disk-menu`):
```bash
%pre --erroronfail --log=/var/log/custom_kickstart.log
# 扫描所有磁盘 (sd, hd, vd, nvme)
# 显示磁盘列表: 名称、大小、型号、厂商
# 提示用户选择目标磁盘或输入 skip
# 调用 check_parted() 确认磁盘清空
# 生成 /tmp/part.ks，包含:
#   - ignoredisk --only-use=${target}
#   - zerombr
#   - clearpart --all --initlabel --drives=${target}
#   - part /boot/efi (UEFI)
#   - part /boot
#   - part /
%end
```

#### 8.5 post.ks (安装后脚本)

**nochroot 阶段**:
```bash
%post --erroronfail --nochroot --log=/var/log/custom_kickstart.log
# 复制 toprc 到 /root/.toprc
# 复制 sdsos_bash_profile.sh 到 /etc/profile.d/
# 创建 /opt/custompkg 并复制自定义包
# 创建 /opt/custom-scripts 并复制封装文件
%end
```

**chroot 阶段**:
```bash
%post --erroronfail --log=/var/log/custom_kickstart.log
# 启用 sshd
# 禁用 NetworkManager，启用 network 服务
# 修改所有 ifcfg-* 文件: ONBOOT=yes, NM_CONTROLLED=no
# 清理残余文件
%end
```

---

### 模块 9: 启动菜单生成 (第610-708行)

#### 9.1 BIOS 启动菜单 (isolinux.cfg)

```cfg
default vesamenu.c32
timeout 600
menu title Rocky Linux 8.4

label install
  menu label Install Rocky Linux 8.4
  menu default
  kernel vmlinuz
  append initrd=initrd.img inst.ks=hd:LABEL=Rocky-8.4-x86_64-dvd:/isolinux/custom-legacy.ks inst.stage2=hd:LABEL=Rocky-8.4-x86_64-dvd quiet

label check
  menu label Test this media & install Rocky Linux 8.4
  kernel vmlinuz
  append initrd=initrd.img inst.ks=hd:LABEL=...:/isolinux/custom-legacy.ks inst.stage2=hd:LABEL=... rd.live.check quiet

menu begin Troubleshooting
  label vesa
    menu label Install in basic graphics mode
    kernel vmlinuz
    append initrd=initrd.img ... nomodeset quiet
  label rescue
    menu label Rescue a system
    kernel vmlinuz
    append initrd=initrd.img inst.stage2=hd:LABEL=... inst.rescue quiet
  label memtest
    menu label Run a memory test
    kernel memtest
  label local
    menu label Boot from local drive
    localboot 0xffff
menu end
```

#### 9.2 UEFI 启动菜单 (EFI/BOOT/grub.cfg)

```cfg
set timeout=60
search --no-floppy --set=root -l 'Rocky-8.4-x86_64-dvd'

menuentry 'Install Rocky Linux 8.4' {
  linuxefi /images/pxeboot/vmlinuz inst.ks=hd:LABEL=...:/isolinux/custom-efi.ks inst.stage2=hd:LABEL=... quiet
  initrdefi /images/pxeboot/initrd.img
}

menuentry 'Test this media & install' {
  linuxefi /images/pxeboot/vmlinuz ... rd.live.check quiet
  initrdefi /images/pxeboot/initrd.img
}

submenu 'Troubleshooting -->' {
  menuentry 'Install in basic graphics mode' { ... }
  menuentry 'Rescue a system' { ... }
}
```

---

### 模块 10: 工具封装模式 (第710-747行)

当指定 `--no-auto-install` 时，不重写启动菜单，只注入工具复制脚本:

```bash
# 生成 ks-auto-copy.cfg
%post --nochroot
mkdir -p /mnt/sysimage/opt/custom-scripts
cp -a /run/install/repo/custom-scripts/. /mnt/sysimage/opt/custom-scripts/
chmod +x /mnt/sysimage/opt/custom-scripts/*
%end
```

**注入方式**: 在原有 `append` 行末尾添加 `ks=cdrom:/ks-auto-copy.cfg`

---

### 模块 11: 元数据更新 (第749-779行)

更新 ISO 的 `.discinfo` 和 `.treeinfo`:

```python
# .treeinfo 更新内容
[general] name = "Rocky Linux 8.4"
[general] short = "Rocky"
[general] version = "8.4"
[variant-*] name = "Rocky Linux 8.4"
```

---

### 模块 12: ISO 构建 (第860-882行)

**构建命令** (优先级: xorriso > genisoimage > mkisofs):

```bash
# xorriso (推荐)
xorriso -as mkisofs \
  -iso-level 3 \
  -volid "Rocky-8.4-x86_64-dvd" \
  -joliet -rock \
  -isohybrid-mbr isolinux/isohdpfx.bin \
  -b isolinux/isolinux.bin \
  -c isolinux/boot.cat \
  -no-emul-boot \
  -boot-load-size 4 \
  -boot-info-table \
  -eltorito-alt-boot \
  -e images/efiboot.img \
  -no-emul-boot \
  -output Rocky-8.4-x86_64-sds-auto.iso \
  iso-root/
```

**额外处理**:
```bash
isohybrid --uefi output.iso   # 使 ISO 同时支持 BIOS 和 UEFI 启动
implantisomd5 output.iso      # 注入 MD5 校验信息
```

---

### 模块 13: 构建报告 (第781-858行)

生成 `OUTPUT.iso.build-report.md`，包含:

- **Summary**: 脚本版本、输入输出路径、大小、校验和
- **Image Metadata**: 产品、版本、架构、ISO label、时区、语言
- **Inputs**: 使用的配置文件和资源目录
- **Included Content**: customize、custompkg、localrepo、custom-scripts 的文件清单
- **Generated Kickstart Files**: 生成的 8 个 Kickstart 文件
- **Tool Checks**: 工具可用性检查
- **Notes**: 版本格式要求等注意事项

---

## 完整工作流程

```
开始
  │
  ▼
解析命令行参数
  │
  ▼
检查依赖命令
  │
  ▼
创建工作目录 /tmp/iso-repack.XXXXXX/
  │
  ▼
挂载源 ISO (read-only)
  │
  ▼
load_iso_metadata() ─────────────────────┐
  │ 解析 .treeinfo/.discinfo             │
  ▼                                      │
copy_iso_tree() ◄────────────────────────┘
  │ 复制 ISO 内容到 iso-root/
  ▼
find_kernel_initrd()
  │ 确保 vmlinuz/initrd.img 在正确位置
  ▼
copy_extra_content()
  │
  ├── [--localrepo] → createrepo_c
  ├── [--custompkg] → /custompkg
  ├── [--customize] → /customize
  └── [-f FILE] → /custom-scripts
  │
  ▼
[--from-ks] → extract_ks_profile()
  │ Python 解析 Kickstart，生成 part-template.ks, package.ks
  ▼
write_auto_install_ks()
  │
  ├── basic.ks
  ├── security.ks
  ├── part.ks
  ├── package.ks
  ├── pre.ks (含磁盘选择菜单)
  ├── post.ks
  ├── custom-legacy.ks
  └── custom-efi.ks
  │
  ▼
write_auto_install_menus()
  │
  ├── isolinux/isolinux.cfg (BIOS)
  └── EFI/BOOT/grub.cfg (UEFI)
  │
  ▼
update_metadata()
  │ 更新 .discinfo, .treeinfo
  ▼
build_iso()
  │ xorriso/genisoimage/mkisofs
  ▼
write_build_report()
  │ 生成 .build-report.md
  ▼
sha256sum > OUTPUT.iso.sha256
  │
  ▼
cleanup() - 卸载 ISO，删除临时目录 (除非 --keep-workdir)
  │
  ▼
完成
```

---

## 实际使用示例

### 示例 1: 一键执行 (当前项目)

```bash
bash repack_command_v1.sh
```

等价于手动执行:
```bash
bash iso_repack_tool_v1.sh \
  -i Rocky-8.4-x86_64-dvd1.iso \
  -o Rocky-8.4-x86_64-sds-auto.iso \
  --customize rocky84-repack-from-xskyos/customize \
  --custompkg rocky84-repack-from-xskyos/custompkg \
  --localrepo rocky84-repack-from-xskyos/localrepo/Packages \
  --from-ks xskyos842-rocky84-fixed.ks \
  --workdir rocky84-repack-from-xskyos/work-new \
  --keep-workdir
```

### 示例 2: 最小化自动安装

```bash
bash iso_repack_tool_v1.sh \
  -i Rocky-8.4-x86_64-dvd.iso \
  -o Rocky-custom.iso
```

### 示例 3: 封装工具文件

```bash
bash iso_repack_tool_v1.sh \
  -i Rocky-8.4-x86_64-dvd.iso \
  -o Rocky-tools.iso \
  -f network_check_tool.sh \
  -f fio_benchmark.sh \
  -d mytools
```

### 示例 4: 基于现有系统复刻

```bash
bash iso_repack_tool_v1.sh \
  -i Rocky-8.4-x86_64-dvd.iso \
  -o Rocky-auto.iso \
  --from-ks /root/anaconda-ks.cfg
```

### 示例 5: 仅封装工具，不改启动菜单

```bash
bash iso_repack_tool_v1.sh \
  -i openEuler.iso \
  -o openEuler-tools.iso \
  --no-auto-install \
  -f check.sh \
  -d tools
```

---

## 关键实现细节

### 磁盘选择菜单交互流程

```
1. 扫描 /sys/block 下的所有磁盘 (sd, hd, vd, nvme)
2. 过滤掉 removable=1 的磁盘
3. 获取每个磁盘的: size, model, vendor
4. 切换到 tty3 显示磁盘列表
5. 提示用户输入磁盘名称或 skip
6. 验证输入的磁盘是否存在
7. 调用 parted 检查磁盘是否有活跃分区
8. 如果有活跃分区，要求确认是否清空
9. 生成 /tmp/part.ks
10. 切换回 tty1 继续安装
```

### 磁盘分区模板

**默认分区方案** (无 --from-ks):
```
BIOS/UEFI:
  /boot/efi  (仅 UEFI, 1GB, efi 文件系统)
  /boot      (1GB, xfs)
  /          (剩余空间, xfs)

基于 --from-ks 时:
  使用原始 Kickstart 的分区配置
  磁盘名称替换为 __TARGET_DISK__
```

### 网络配置处理

```bash
# 禁用 NetworkManager
systemctl stop NetworkManager
systemctl disable NetworkManager
systemctl mask NetworkManager

# 启用传统 network 服务
systemctl enable network

# 修改所有网卡配置
for ifcfg in /etc/sysconfig/network-scripts/ifcfg-*; do
  sed -i 's/ONBOOT=no/ONBOOT=yes/g' "$ifcfg"
  sed -i 's/^NM_CONTROLLED=.*/NM_CONTROLLED=no/g' "$ifcfg"
done
```

---

## 输出文件

| 文件 | 说明 |
|------|------|
| `Rocky-8.4-x86_64-sds-auto.iso` | 最终可启动的自动化安装 ISO (9.8G) |
| `Rocky-8.4-x86_64-sds-auto.iso.sha256` | SHA256 校验文件 |
| `Rocky-8.4-x86_64-sds-auto.iso.build-report.md` | 详细构建报告 |
| `rocky84-repack-from-xskyos/work-new/` | 保留的工作目录 (--keep-workdir) |

---

## 项目文件结构

```
/mnt/d/BUILD/
├── iso_repack_tool_v1.sh          # 核心重打包引擎 (899行)
├── iso_repack_tool.sh             # 另一版本脚本
├── repack_command_v1.sh           # 一键执行封装器
├── repack_command.sh              # 另一版本封装器
├── xskyos842-rocky84-fixed.ks     # 参考 Kickstart 配置
├── anaconda-ks.cfg                # 系统提取的 Kickstart
├── Rocky-8.4-x86_64-dvd1.iso     # 输入 ISO
├── Rocky-8.4-x86_64-sds-auto.iso # 输出 ISO
├── rocky84-repack-from-xskyos/
│   ├── customize/                 # 定制化配置
│   │   ├── toprc
│   │   └── sdsos_bash_profile.sh
│   ├── custompkg/                 # 自定义工具包
│   │   ├── driver-sdsos-*.tar     # 网卡驱动
│   │   ├── fio2.7.5_tool.tar.gz
│   │   ├── network_*.tar.gz
│   │   └── watch_*.tar.gz
│   └── localrepo/Packages/        # 本地 RPM 仓库
│       ├── htop, iperf3, nvme-cli 等
│       └── storcli, ipmitool 等
└── rocky84-repack-from-xskyos/work-new/  # 工作目录
```

---

## 系统要求

- Linux 环境 (bash)
- 依赖工具:
  - `xorriso` / `genisoimage` / `mkisofs` (至少一种)
  - `createrepo_c` (使用 --localrepo 时)
  - `sha256sum` (可选)
- 至少 20GB 可用磁盘空间
- 源 ISO 文件
