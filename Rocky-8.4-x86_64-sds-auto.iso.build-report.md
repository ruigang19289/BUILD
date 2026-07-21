# ISO Repack Build Report

## Summary

- Generated at: 2026-07-17 16:08:37 CST
- Script: iso_repack_tool.sh
- Input ISO: /mnt/d/BUILD/Rocky-8.4-x86_64-dvd1.iso
- Output ISO: /mnt/d/BUILD/Rocky-8.4-x86_64-sds-auto.iso
- Output size: 9.8G
- SHA256: e916ada5e3d8f4adb9b8c39411f50ae75aac4fd0d2b799d521a3d30aa35b9bc7
- Workdir: /mnt/d/BUILD/rocky84-repack-from-xskyos/work-new
- Kept workdir: 1

## Image Metadata

- Product: Rocky
- Version: 8
- Arch: x86_64
- ISO label: Rocky-8-x86_64-dvd
- Auto install: 1
- Disk menu skipped: 0
- Timezone: Asia/Shanghai
- Language: en_US.UTF-8

## Inputs

- anaconda-ks.cfg: /mnt/d/BUILD/xskyos842-rocky84-fixed.ks
- localrepo source: /mnt/d/BUILD/rocky84-repack-from-xskyos/localrepo/Packages
- custompkg source: /mnt/d/BUILD/rocky84-repack-from-xskyos/custompkg
- customize source: /mnt/d/BUILD/rocky84-repack-from-xskyos/customize
- custom scripts dir in ISO: /custom-scripts

## Included Content

### /customize

- TRANS.TBL (449 bytes)
- sdsos_bash_profile.sh (167 bytes)
- toprc (1089 bytes)

Total files: 3

### /custompkg

- TRANS.TBL (2468 bytes)
- driver-sdsos-82599-5.18.6-x86_64.tar (225280 bytes)
- driver-sdsos-E810-1.10.1.2.2-x86_64.tar (563200 bytes)
- driver-sdsos-I350-5.13.7-x86_64.tar (143360 bytes)
- driver-sdsos-Mellanox_CX4_5-5.8-1.0.1-x86_64.tar (427653120 bytes)
- driver-sdsos-WX1860A2-1.2.3-x86_64.tar (143360 bytes)
- driver-sdsos-X722-X710-2.20.12-x86_64.tar (307200 bytes)
- fio2.7.5_tool.tar.gz (1418192 bytes)
- network_check_tool_v1.0.tar.gz (1480 bytes)
- network_config_tool_v1.0.tar.gz (5774 bytes)
- watch_cpu_disk_util_tool_v1.0.tar.gz (2034 bytes)

Total files: 11

### /localrepo

- Packages/dropwatch-1.5-1.el8.x86_64.rpm (28420 bytes)
- Packages/fcoe-utils-1.0.33-4.git848bcc6.el8.x86_64.rpm (132088 bytes)
- Packages/htop-3.0.5-1.el8.x86_64.rpm (145804 bytes)
- Packages/iftop-1.0-0.21.pre4.el8.x86_64.rpm (60252 bytes)
- Packages/ioping-1.1-1.el8.x86_64.rpm (40504 bytes)
- Packages/iotop-0.6-17.el8.noarch.rpm (67452 bytes)
- Packages/iperf3-3.5-3.el8.x86_64.rpm (96784 bytes)
- Packages/ipmitool-1.8.18-18.el8.x86_64.rpm (403368 bytes)
- Packages/nvme-cli-1.9-5.el8.x86_64.rpm (328584 bytes)
- Packages/python2-2.7.17-1.module_el8.2.0+381+9a5b3c3b.x86_64.rpm (111010 bytes)
- Packages/python2-libs-2.7.17-1.module_el8.2.0+381+9a5b3c3b.x86_64.rpm (6247914 bytes)
- Packages/python2-pip-9.0.3-16.module_el8.2.0+381+9a5b3c3b.noarch.rpm (1953110 bytes)
- Packages/python2-pip-wheel-9.0.3-16.module_el8.2.0+381+9a5b3c3b.noarch.rpm (1239886 bytes)
- Packages/python2-setuptools-39.0.1-11.module_el8.2.0+381+9a5b3c3b.noarch.rpm (658754 bytes)
- Packages/python2-setuptools-wheel-39.0.1-11.module_el8.2.0+381+9a5b3c3b.noarch.rpm (295714 bytes)
- Packages/python3-docker-5.0.0-2.el8.noarch.rpm (234468 bytes)
- Packages/python3-websocket-client-0.56.0-5.el8.noarch.rpm (62644 bytes)
- Packages/storcli-007.2309.0000.0000-1.noarch.rpm (2149180 bytes)
- Packages/tcping-1.3.5-19.el8.x86_64.rpm (19276 bytes)
- repodata/165442537932d611fe8c61556af4ea613b3efc40520c11b9d4359749ac424f23-filelists.xml.gz (24421 bytes)
- repodata/19644c9f6a73e188f8b55beb6a5c8a902a625ef6629183aab87c8b987ce82f43-primary.xml.gz (7530 bytes)
- repodata/1b43bfb54f7c484f6aa2c99f76a55fcdf9daf2564649f4c3c55979671a734b1c-other.sqlite.bz2 (9592 bytes)
- repodata/1d9f4f53c0574546069e58fae69335b4041e2f5447b526220040af1ec15f5bde-primary.sqlite.bz2 (14091 bytes)
- repodata/71be342820fcf7f86837167563377dd2913ba00ebb4443bcced4d9fb9ba8de58-filelists.sqlite.bz2 (25994 bytes)
- repodata/72ea462c2a5a387bb2e781acd75619289075bc48746f43887a409a5e94ed860f-other.xml.gz (6496 bytes)
- repodata/repomd.xml (3084 bytes)

Total files: 26

## Generated Kickstart Files

- /isolinux/ks/basic.ks (108 bytes)
- /isolinux/ks/package.ks (632 bytes)
- /isolinux/ks/part.ks (22 bytes)
- /isolinux/ks/post.ks (1591 bytes)
- /isolinux/ks/pre.ks (3601 bytes)
- /isolinux/ks/security.ks (67 bytes)
- /isolinux/custom-legacy.ks
- /isolinux/custom-efi.ks

## Tool Checks

- ISO builder: /usr/bin/xorriso
- Repo builder: /usr/bin/createrepo_c
- SHA256 tool: /usr/bin/sha256sum

## Notes

- For Rocky/RHEL-like 8.x, keep .treeinfo version as x.y, for example 8.4, not bare 8.
- With --from-ks and disk menu enabled, the selected disk is erased by generated clearpart --all.
- If --skip-disk-menu is used, raw partition config from anaconda-ks.cfg is preserved.
