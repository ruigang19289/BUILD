#version=RHEL8
# 功能说明: 用于基于 Rocky 8.4 DVD ISO 制作/安装 XSKYOS 8.4.2 风格系统。
# 原理简述: 包组、root 密码和 post 配置参考 XSKYOS-Linux-8.4.2-x86_64-dvd.iso；分区策略固定为 BIOS: /boot+/，UEFI: /boot/efi+/boot+/。
# 适用系统: Rocky Linux 8.4 / RHEL-like 8.x Anaconda 安装器，x86_64。
# 注意事项: 会清空安装时选择的目标磁盘；需要 ISO 内存在 /localrepo 仓库及 /customize、/custompkg 目录。

graphical

keyboard --xlayouts='us'
lang en_US.UTF-8
timezone Asia/Shanghai --isUtc

rootpw --plaintext Pbssw0rd
selinux --disabled
firewall --disabled

%pre --erroronfail --log=/var/log/sdsos842_fixed_kickstart.log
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

%include /tmp/install.ks

%pre --erroronfail --log=/var/log/sdsos842_fixed_kickstart.log
check_parted() {
  local disk="$1"
  if parted -s /dev/${disk} print &>/dev/null; then
    echo
    echo "Disk ${disk} contains partition table:"
    parted -s /dev/${disk} print
    echo
    read -p "Confirm to erase ALL data on disk ${disk}? (y/N)" confirm_format
    [[ "$confirm_format" = "y" || "$confirm_format" = "Y" ]]
  else
    return 0
  fi
}

CPU_INFO=$(grep "model name" /proc/cpuinfo | head -1)
if echo "$CPU_INFO" | grep -qi "Hygon"; then
  echo "Hygon CPU is not supported"
  exit 1
fi

block_dir="/sys/block"
declare -a disks
declare -A size_info model_info vendor_info
for name in $(ls -1 ${block_dir} | grep -E '^(sd|hd|vd|nvme)'); do
  [ "$(cat ${block_dir}/${name}/removable)" = "1" ] && continue
  size=$(($(cat ${block_dir}/${name}/size) / 2**21))
  model_file=${block_dir}/${name}/device/model
  vendor_file=${block_dir}/${name}/device/vendor
  model=""; vendor=""
  [ -f "$model_file" ] && model=$(sed 's/  */ /g' "$model_file")
  [ -f "$vendor_file" ] && vendor=$(sed 's/  */ /g' "$vendor_file")
  size_info[${name}]=${size}
  model_info[${name}]=$model
  vendor_info[${name}]=$vendor
  disks+=( ${name} )
done

if [[ ${#disks[@]} -lt 1 ]]; then
  exec < /dev/tty3 > /dev/tty3 2>&1
  chvt 3
  clear
  echo "No disk available for installation. Press Enter to reboot."
  read -r _
  reboot
fi

exec < /dev/tty3 > /dev/tty3 2>&1
chvt 3
clear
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
echo "-------------------------------------------------------------------"
printf "| %7s | %9s | %-20s | %-18s |\n" "Name" "Size(GiB)" "Model" "Vendor"
echo "+-----------------------------------------------------------------+"
for name in "${disks[@]}"; do
  printf "| %7s | %9d | %-20s | %-18s |\n" \
    ${name} ${size_info[${name}]} "${model_info[${name}]}" "${vendor_info[${name}]}"
done
echo "-------------------------------------------------------------------"

while :; do
  read -p "Input name of disk to install OS, (input skip to skip): " target
  [ "$target" = "skip" ] && break
  [ "${size_info[${target}]:-0}" -gt 0 ] && break
  echo "Disk ${target} not found."
done

chvt 1

if [ "$target" = "skip" ]; then
  drives=$(IFS=,; echo "${disks[*]}")
  echo "ignoredisk --drives=${drives}" > /tmp/part.ks
  exit 0
fi

exec < /dev/tty3 > /dev/tty3 2>&1
chvt 3
clear
if ! check_parted "$target"; then
  echo "Target disk contains active partition(s). Press Enter to reboot."
  read -r _
  reboot
fi

{
  echo "ignoredisk --only-use=${target}"
  echo "zerombr"
  echo "clearpart --all --initlabel --drives=${target}"
  if [ -d /sys/firmware/efi ]; then
    echo "part /boot/efi --fstype=efi --ondisk=${target} --size=1024 --fsoptions=\"umask=0077,shortname=winnt\""
  fi
  echo "part /boot --fstype=xfs --ondisk=${target} --size=1024"
  echo "part / --fstype=xfs --ondisk=${target} --grow --size=1"
} > /tmp/part.ks

chvt 1
%end

%include /tmp/part.ks

repo --name="local" --baseurl=file:///run/install/repo/localrepo

%packages
@^minimal-environment
@standard
kexec-tools
kernel
kernel-core
kernel-headers
kernel-modules
kernel-modules-extra
kernel-tools
kernel-tools-libs
perf
bpftool
bcc-tools
bpftrace
keyutils
systemd-container
python3-pip
python3-docker
rsyslog
vim
tmux
sysstat
pcp-system-tools
htop
gdb
jq
gzip
pigz
iperf3
python2
python2-libs
python2-pip
python2-pip-wheel
python2-setuptools
python2-setuptools-wheel
network-scripts
iftop
iotop
strace
tcping
fcoe-utils
ioping
dropwatch
ipmitool
nvme-cli
numactl
storcli
%end

network --hostname=localhost.localdomain
firstboot --enable

%post --erroronfail --nochroot --log=/var/log/sdsos_kickstart.log
if [ -f /run/install/repo/customize/toprc ]; then cp /run/install/repo/customize/toprc /mnt/sysimage/root/.toprc; fi
if [ -f /run/install/repo/customize/sdsos_bash_profile.sh ]; then cp /run/install/repo/customize/sdsos_bash_profile.sh /mnt/sysimage/etc/profile.d/; fi

mkdir -p /mnt/sysimage/opt/custom_drivers
cp /run/install/repo/custompkg/driver-*.tar /mnt/sysimage/opt/custom_drivers/ 2>/dev/null || true
cp /run/install/repo/custompkg/MLNX_OFED_LINUX* /mnt/sysimage/opt/custom_drivers/ 2>/dev/null || true

mkdir -p /mnt/sysimage/opt/custom_tools
cp /run/install/repo/custompkg/*tool*.tar.gz /mnt/sysimage/opt/custom_tools/ 2>/dev/null || true
%end

%post --erroronfail --log=/var/log/sdsos_kickstart.log
ln -sf /usr/bin/python2 /usr/bin/python

cat > /etc/locale.conf <<'EOF'
LANG=en_US.UTF-8
LC_CTYPE=en_US.UTF-8
EOF

tuned-adm profile latency-performance || true

for f in /etc/sysconfig/network-scripts/ifcfg-*; do
  if [ -f "$f" ]; then
    sed -i 's/ONBOOT=no/ONBOOT=yes/g' "$f"
  fi
done

systemctl stop NetworkManager || true
systemctl disable NetworkManager || true
systemctl mask NetworkManager || true
systemctl enable network || true

for f in /etc/sysconfig/network-scripts/ifcfg-*; do
  if [ -f "$f" ]; then
    if grep -q '^NM_CONTROLLED=' "$f"; then
      sed -i 's/^NM_CONTROLLED=.*/NM_CONTROLLED=no/g' "$f"
    else
      echo 'NM_CONTROLLED=no' >> "$f"
    fi
  fi
done

rm -f /root/toprc /root/sdsos_bash_profile.sh /root/TRANS.TBL
rm -f /root/anaconda-ks.cfg /root/original-ks.cfg
%end
