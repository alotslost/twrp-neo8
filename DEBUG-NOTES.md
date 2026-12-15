# DEBUG-NOTES

这里记录 realme Neo8（RMX8899 / RE6402L1）TWRP 移植过程中的调试过程、排查思路、
踩过的坑和注意事项。面向想复现/继续维护的人；功能与构建说明见 [README.md](README.md)。

## 0. 环境与基本约定

- 源码树：`/data/android/twrp`（`TWRP_SRC` 默认值，分支 `twrp-16.0`）
- 本仓库副本（git 仓库）：`/data/android/rmx8899/twrp-neo8`，脚本从仓库根目录执行
- 构建：`./scripts/build.sh`（内部 rsync 设备树 -> `git init/add/commit` -> 打补丁 -> lunch -> make recoveryimage）
- 测试机：零售机 RMX8899（序列号已脱敏）
- 只允许 `fastboot flash recovery_a`，`_b` 槽位保留原厂 recovery 作为退路
- 刷机前确认原厂分区备份在位（含 `modemst1`/`modemst2` 等关键分区）
- 每轮 recovery 验证后都必须重启回系统，复验开机、双 SIM、WiFi
- 固件基线：`RMX8899_11.C.15_1150_202611051832`（vendor/odm EROFS 镜像在
  `/data/android/rmx8899/firmware-partitions/`）

证据采集命令：

```bash
adb shell getprop | grep -iE 'crypto|twrp|sim.state'
adb shell mount | grep -E ' /data | /sdcard |/metadata|/mnt/vendor/persist'
adb shell 'grep -iE "decrypt|crypto|Keystore|Mink|KeyMint" /tmp/recovery.log'
adb shell logcat -d | grep -iE 'wifi|wlan|HAL'
adb shell dmesg | grep -iE 'icnss|wlan|qca|cnss|wpss|bdf'
```

## 1. 启动链路（从进不去 TWRP 到点亮）

### 1.1 硬件与镜像结构

- `boot.img` 是 header v4、无 ramdisk、只有 kernel；设备树在 `vendor_boot`。
- recovery 是独立 ramdisk-only 分区 `recovery_a`，只替换 ramdisk，内核沿用上游预编译内核。
- `BoardConfig.mk` 里的数值来源见 `device/realme/RE6402L1/README.md`。

### 1.2 SELinux 与 logd

- 原厂 recovery 策略是 enforcing；ramdisk 新增的可执行文件标签是 rootfs，
  init 无法按策略转换到 logd/HAL 等域。
- 处理：`init.recovery.qcom.rc` 的 `on init` 写 `/sys/fs/selinux/enforce 0`；
  同时所有新增 service 都标 `seclabel u:r:recovery:s0`；
  `patches/bootable/recovery/...` 把 `etc/init.recovery.logd.rc` 里 logd 的 seclabel
  也改成 `u:r:recovery:s0`（logd 比 qcom rc 更早启动，enforcing 下会起不来）。

### 1.3 super / 动态分区延迟映射

- 启动线程 `SetupSuperDevices()` 读 super 元数据会阻塞 UI；
- 但 fstab 解析时对逻辑分区调用 `fs_mgr_update_logical_partition()` 只做名字查找，
  dm 节点必须已经存在，否则 `/vendor_dlkm`、`/system_dlkm` 全被丢弃。
- 处理（补丁）：首次在 `PrepareSuperVolume()` 里用 `std::call_once` 建 dm 节点；
  `GetSuperPartition()` 固定返回 `super`（不等待 boot control HAL）；
  dm 等待从死循环改为 0.5s 超时；`TW_MIN_SYSTEM_SIZE` 50 -> 0。
- 现象：`/vendor_dlkm` 挂不上时，表现为 wlan 驱动完全无法加载。

### 1.4 VINTF manifest 位置与重复声明

- recovery 的 `servicemanager` 用 `VintfObjectRecovery`，只读 `/system/etc/vintf/manifest/`；
  放在 `vendor/etc/vintf` 下面 HAL 不会注册（客户端表现为 `EX_TRANSACTION_FAILED`）。
- 曾因 `secure_element_omapi_service.xml` 与 `se_omapi.xml` 里同一个 FqInstance
  重复声明，导致整个 VINTF 解析失败、所有 HAL 都注册不上；已合并/修正。

### 1.5 KeyMint / keystore2 / persist / Mink

- `vendor.qseecomd`、`vendor.keymint`（onekeymint）、`vendor.minkdaemon`
  （`/vendor/bin/hlosminkdaemon`，socket `ssgtzd` / `hlos_mink_opener`）、
  `minkipcbinder`、`keystore2` 由 init 拉起；
- KeyMint TA 需要经 Mink opener 读写 `/mnt/vendor/persist/data/pfm/`；
  recovery 只以 **ro** 把 persist 挂到 `/mnt/vendor/persist`（`persist-mount.sh` 做 bind：
  `/persist`），**不要写 persist**，除非先做完整备份并得到确认；
- KeyMint HAL 需要访问 `/dev/smcinvoke` 和 6 个 `/dev/dma_heap/qcom,*` 节点；
  ueventd 生效前它们是 root:root 0600，uid system 打不开，需要在 init rc 里
  chown/chmod；
- 服务启动竞态：minkipcbinder 需要 `interface aidl` 声明/正确的 init 顺序；
  keystore2 的 `critical window=0` 被去掉（`apply-patches` 的 0002 补丁），
  否则 KeyMint 没起来时 keystore2 崩溃 4 次会让 init 重启进 bootloader。

### 1.6 KeyMint HAL 环境（os version / patch level）

- onekeymint 从 `ro.build.version.release`、`ro.build.version.security_patch`、
  `ro.vendor.build.security_patch` 生成 HAL environment 给 TA；
- 这台机器系统是 Android 17（SDK 37），vendor 是 Android 16（SDK 36），
  TWRP 构建默认是 16 / 2025-06-05，会导致 TA 拒绝 metadata 密钥 blob；
- 设备树用 `system.prop` 覆盖 `ro.build.version.release=17`、
  `ro.build.version.security_patch=2026-11-01`，并在 `BoardConfig.mk` 设
  `VENDOR_SECURITY_PATCH := 2026-11-01`（保证 ramdisk 的 `prop.default` 带 vendor patch level）；
  `BUILD_BROKEN_DUP_SYSPROP := true` 允许和构建生成的 prop 重复（init 取后者）；
- 系统 OTA 后属性可能变化，所以 vold 补丁在运行时用 `/system/bin/resetprop`
  把 KeyMint 环境切到已安装系统的值（`TW_INCLUDE_RESETPROP := true`）；
- TA 拒绝 blob 的典型日志：
  `qti-keymint-hal: command DeviceBegin failed: -33`、
  `keystore2: Error::Km(r#INVALID_KEY_BLOB)`；
  补丁里加了 `probeKeyBlob()`：用同形状的一次性 AES-256-GCM 密钥走
  `generateKey` + `begin`，区分"这一个 blob 被拒"还是"整个 KeyMint/TA 状态不对"。

### 1.7 触摸与背光

- 触摸 IC 是 FT3683G，走 OPlus HBP 栈：AIDL HAL `vendor.touch-aidl-1`,
  设备节点 `/dev/hbp_core`、`/dev/hbp0`，需要 `/data/vendor/touch/*` 目录；
  HAL 通过 sysfs 加载固件。
- 背光节点 `panel0-backlight` 写 200；`force_sysfs_fallback=1`。

## 2. `/data` 解密（FBE2）

### 2.1 链路

`/data` 是 FBE2（`fileencryption=...:v2`）+ metadata encryption。TWRP 自带 vold 只认旧格式，
所以 `patches/system/vold/0001-fbe2-decrypt.patch` 重写了相关路径：

- `Decrypt.cpp`：按 FBE2 / 合成密码（spblob）重写用户密钥解包，走 Weaver / Gatekeeper /
  keystore2 路径；`setRecoveryKeyMintEnvironment()` 与 `alignMetadataKeyMintEnvironment()`
  负责切换 KeyMint 环境（用 resetprop，值已一致则不重启服务）；
  `syncKeystore2DbForDecrypt()` 把 `/data/misc/keystore/persistent.sqlite` 备到
  `/tmp/misc/keystore/` 并重启 keystore2（recovery 里的 keystore2 用的是 ramdisk 库，
  要和系统密钥库一致）；
- `KeyStorage.cpp`：不再把 KeyMint 升级后的 blob 落盘（避免系统再也打不开自己的密钥）；
- `Keystore.cpp`：`begin()` 失败时打印 `probeKeyBlob()` 结论；
- `Weaver1.cpp`：用 `AServiceManager_waitForService` 拿 AIDL Weaver，`getConfig()` 重试 80 次
  （OPlus 的 Weaver 服务起得略晚）。

### 2.2 曾经卡住的点

- 早期即使属性与 blob 环境一致，TA 仍返回 `INVALID_KEY_BLOB (-33)`；
  用 `keystore_cli_v2` 逐项排除环境问题，怀疑是 TA 文件服务（Mink opener + persist 读权限），
  后来补齐 hlosminkdaemon / minkipcbinder / persist 只读挂载后链路打通；
- `--seclevel=strongbox` 返回 `-68 No such security level`（strongbox 服务没起），
  这与 eSE/SPU 的未完成状态相关。

### 2.3 成功证据（2026-12-15 recovery 会话）

```
I:Successfully decrypted metadata encrypted data partition with new block device: '/dev/block/mapper/userdata'
Neo8 keystore alias: 'synthetic_password_23764b028a47ae9e'
Neo8 keystore sync: SQLite backup completed (including WAL state)
KeyMint environment: using stock-derived values (request=stock-user-key os=17 patch=2026-11-01 vendor=2026-11-01)
Neo8 KeyMint environment switch complete (os=17 patch=2026-11-01 vendor=2026-11-01)
User 0 Decrypted Successfully!
I:All found users are decrypted.
```

```
/dev/block/dm-33 on /data   type f2fs (rw,...,inlinecrypt,...)
/dev/block/dm-33 on /sdcard type f2fs (rw,...,inlinecrypt,...)
ro.crypto.state=encrypted
ro.crypto.type=file
ro.crypto.fs_crypto_blkdev=/dev/block/mapper/userdata
/dev/block/sda10 on /metadata type f2fs (rw,...)
```

注意：解密界面的操作（点击/等待）可能因会话而异；日志里 `KeyMint environment: installed ROM is not readable ... keeping it` 是启动早期读不到 `/system` 时的分支，
到解密页会改用 stock-derived values 并重新切换环境。

## 3. NFC / eSE（未完成）

- NFC 芯片 THN31 的上电、OPlus NFC AIDL 服务、eID/OMAPI manifest 已加入设备树；
  但 `IGPAppClient_openSession` 仍返回 `ret=11`，eSE 会话未打通；
  疑似与 Secure Island/SPU 状态或 TA 会话有关，暂列为未完成。
- 相关服务（tmsesesvc、strongbox TMS、weaver TMS 等）的二进制与依赖库都在
  `blobs/proprietary-files.txt` 里管理，升级时注意 VINTF manifest 不要重复声明。

## 4. TWRP 备份 / 刷写验证（2026-12-15）

### 4.1 发现并修复的问题

- 初始 `recovery.fstab` 只有 `/misc`、`/persist`、逻辑分区等条目，**没有 `/boot`、
  `/init_boot`、`/recovery`**；结果 `twrp backup B` 报
  `'/boot' partition not found`，TWRP 的 Install Image 也看不到这些分区。
- 修复：在 `recovery.fstab` 增加三个 emmc 镜像分区：
  `/boot`、`/init_boot`、`/recovery`，TWRP flags 带 `slotselect`
  （A/B 设备 by-name 下只有 `boot_a`/`boot_b`，slotselect 会按当前槽位解析并建立
  无后缀链接）；`/recovery` 额外加 `backup` flag 才可被备份。
- TWRP fstab v2 语法：第 4 列是 fs_mgr flags，第 5 列是逗号分隔的 TWRP flags
  （如 `defaults,slotselect,backup`）。

### 4.2 实测结果

- 备份（内置存储）：`twrp backup B fstab_verify_boot` 生成
  `boot.emmc.win`（100,663,296 字节）+ `.sha2`；sha256 与 raw `boot_a` 分区一致。
  `twrp backup R` 备份 recovery 同样成功。
- 外置存储：测试机未插 SD 卡，也没有 USB OTG 设备，`/external_sd` 为空，未测试。
- 刷写/擦除：以 `misc` 作为安全测试分区：
  1. `dd` 备份原 `misc` 到本地（1MiB），记录 sha256；
  2. 写入随机图样，读回 sha256 一致；
  3. 写入全零（擦除），读回 sha256 一致；
  4. 恢复原内容，读回 sha256 与原备份一致。
- TWRP zip 刷写管线：构造一个最小 zip（`META-INF/com/google/android/update-binary`
  为 `#!/system/bin/sh` 脚本，写入 misc 图样），`twrp install /tmp/flashtest.zip`
  成功执行并读回校验通过，随后恢复 misc。
- 安全提示：写 `misc` 后必须立即恢复原内容（bootloader 可能读 misc 里的 slot/
  bootloader message 字段）；不要写 `boot`/`system`/`userdata`。

### 4.3 boot-chain 分区补全与 fastbootd（2026-12-16）

- 原 fstab 只有 `boot`/`init_boot`/`recovery`，TWRP 的 Install Image/Backup 看不到
  `vendor_boot`、`dtbo` 和三个 `vbmeta` 分区。已在 `recovery.fstab` 增加
  `vendor_boot`、`dtbo`、`vbmeta`、`vbmeta_system`、`vbmeta_vendor`，
  均使用 `slotselect,backup`；没有把 18 GiB 的 `super` 作为普通 emmc 备份项加入。
- 构建产物 `recovery-20261216-030213.img`，sha256
  `99231f83a9a78fae1f83c037cb37c98f36d8984f1d0be6385cafbbe9ab16a657`。
  只刷 `recovery_a` 后，recovery.log 显示五个分区均解析到当前槽位，例如
  `/vbmeta_system -> /dev/block/bootdevice/by-name/vbmeta_system_a`，大小 64 KB。
- 对五个分区的 `_a` 块设备各读取 4 KiB，全部成功（只读验证，没有写入）。
- 同一镜像冷启动后 `wpa_supplicant=running`、`/sys/class/net/wlan0` 与控制 socket
  均出现，`wpa_cli scan` 返回 `OK`，`scan_results` 有 16 行（含表头），
  说明 fstab 改动没有影响 WiFi 初始化。
- 在 TWRP 的 fastbootd 入口（`adb reboot fastboot`）实测
  `is-userspace: yes`、`super-partition-name: super`；fastbootd 的 getvar all
  能列出物理分区及大小，但查询逻辑分区 `system` 时会阻塞/失败，因此**不要把
  fastbootd 的逻辑分区查询当作 super 刷写验证**。完整逻辑分区写入、super
  重建和 A/B payload OTA 仍未验证；刷 LineageOS 优先用 fastbootd/Lineage recovery，
  不要依赖 TWRP 直接安装 payload 型 OTA。

## 5. recovery 内 WiFi（冷启动已打通，2026-12-16）

### 5.1 用户反馈的"上一个版本能扫、新版不能扫"回归核查

- 当前设备刷入镜像用设备侧 `/system/bin/wifi-load-modules.sh`、
  `/system/bin/wifi_sta_start`、`/etc/recovery.fstab` 的 sha256 与本地
  `out/recovery-20261215-234625.img` 对比，确认当前刷的是 `234625`。
- 与上一版 `232647` 逐项比对 ramdisk：只有 4 项差异（`234625` 增加了把
  `WCNSS_qcom_cfg.ini` 复制到 `/etc/firmware/wlan/` 的段落、`wifi_sta_start` 重编、
  `recovery.fstab`、`ramdisk-files.sha256sum`），**没有删除任何 WiFi 依赖**。
- 扫描本地全部 41 张历史镜像：没有任何镜像包含 supplicant 运行所需的 4 个库和
  2 个 VINTF manifest；早期镜像也缺少。上次能扫是因为运行时手工 `adb push` 到
  可写 ramfs（`/vendor/lib64`、`/system/etc/vintf/manifest`）并手工建 socket/拉起
  supplicant，重启后这些临时改动全部丢失。
- 结论：**不是镜像代码回归**；真正原因是 supplicant 运行依赖、socket 目录权限、
  `wlan0 up`、`wpa_supplicant` 自动启动没有固化进 ramdisk。

### 5.2 已固化到镜像的修复

- `blobs/proprietary-files.txt` 增加 supplicant 的 4 个库与 2 个 manifest（并用
  `extract-blobs.sh --manifest` 更新 `blobs/blobs.manifest`）：
  `vendor:lib64/vendor.qti.hardware.wifi.supplicant-V1-ndk.so`、
  `vendor:lib64/vendor.oplus.hardware.wifi.supplicant-V5-ndk.so`、
  `vendor:lib64/android.hardware.wifi.supplicant-V4-ndk.so`、
  `vendor:lib64/libcert_parse.wpa_s.so`；
  `vendor:etc/vintf/manifest/android.hardware.wifi.supplicant.xml`、
  `vendor:etc/vintf/manifest/vendor.oplus.hardware.wifi.supplicant.xml`。
- `init.recovery.qcom.rc`：补建 `/tmp/recovery` 父目录（0755，必须允许 uid 1010
  穿越）和 `/tmp/recovery/sockets`。
- `system/bin/wifi-load-modules.sh`：
  - 创建 `/tmp/recovery/sockets`，父目录 0755，sockets 目录 `chown 1010:1010`、
    `chmod 0770`；
  - 用 `/system/bin/ifconfig wlan0 up` 替换不存在的 `ip link`（recovery 无 `ip`）；
  - `wlan0` 出现后自动 `setprop ctl.start wpa_supplicant`，等待
    `init.svc.wpa_supplicant=running` 和 `/tmp/recovery/sockets/wlan0` 出现。
- `wifi_sta_start.cpp`：修正 `IWifiChip.getAvailableModes` 的 NDK parcel 解析。
  NDK 对 vector 中每个 structured parcelable 先写 non-null marker（int32 `1`），
  再写包含自身的 int32 size；组合/limit 同样如此。修正后解析出 mode 3 并成功
  `configureChip`、`createStaIface`。

### 5.3 模块加载方案说明（未采用"7 个 .ko + 手写 modules.dep 进 ramdisk"）

- 实测表明当前 `wifi-loader` 方案在冷启动已能完整加载闭包：先挂载真实
  `/vendor_dlkm`、`/system_dlkm` EROFS，把 `/vendor/lib/modules` 与
  `/system/lib/modules` 指向它们，再 `modprobe -d /vendor_dlkm/lib/modules
  qca_cld3_wcn7750`；`vendor_boot` ramdisk 已带 `qmi_helpers`、`rproc_qcom_common`、
  `qcom_iommu_util` 等大部分依赖，`/proc/modules` 确认
  `qca_cld3_wcn7750/ipam/gsim/cfg80211/rfkill/rmnet_mem/icnss2/cnss_*` 全部 Live。
- 早期计划把"7 个 .ko + 手写 modules.dep"放进 ramdisk 是基于当时模块未加载的假设；
  实际依赖闭包不止 7 个（还缺 `cnss_utils/cnss_prealloc/cnss_nl/wlan_firmware_service/
  smem-mailbox` 等），且 `qca_cld3_wcn7750.ko` 单文件约 13MB，直接塞 ramdisk 会
  显著增大镜像、逼近 100MB recovery 分区上限。因此保留"挂 dlkm + modprobe"方案，
  不把 `.ko` 复制进 ramdisk。
- 其它已验证细节：
  - **固件搜索路径**：recovery ueventd 只搜 `/etc/firmware` 等 AOSP 目录；从
    `/odm/etc/wifi/wcn7750/` 复制 `bdwlan.elf`/`regdb.bin` 到
    `/etc/firmware/wcn7750/`，从 `/vendor/etc/wifi/wcn7750/` 复制
    `WCNSS_qcom_cfg.ini` 到 `/etc/firmware/wlan/`。
  - **WPSS 启动**：写 `/sys/kernel/icnss/wlan_en_delay=1000`、
    `/sys/kernel/icnss/wpss_boot=1`；冷启动约 10s 后 firmware_ready 变为
    `fwstatus_ready:regdb_loadsuccess:bdf_loadsuccess:...:region_name_CN:driver_good`。
  - **`/dev/wlan`**：`qca_cld3_wcn7750` 装载后 chown `1010:1010`、chmod `0660`；
    HAL rc 使用 `user 1010`、`group 1010 3005`、`NET_ADMIN NET_RAW SYS_MODULE`。
  - **regulatory**：`/sys/module/cfg80211/parameters/ieee80211_regdom=00`，驱动/BDF
    自带 `region_name_CN`，扫描正常，无需额外写 regdomain。
  - **wpa_supplicant 服务**：`/vendor/bin/hw/wpa_supplicant -O/tmp/recovery/sockets
    -i wlan0 -Dnl80211 -c/vendor/etc/wifi/wpa_supplicant.conf`，init 服务为
    `oneshot disabled`，由 `wifi-loader` 通过 `ctl.start` 拉起；它启动后会降权到
    uid 1010（wifi），因此 sockets 目录必须归 wifi 所有。

### 5.4 冷启动验证结果（2026-12-16，`recovery_a`）

- 镜像：`out/recovery-20261216-023912.img`，sha256
  `085ad8ed8966df36f97ffa3f7362cb2e39736426069d46144a93f43af80ada2d`；
  fastboot 只刷 `recovery_a` 后冷启动。
- 中间踩坑：前一版 `013733` 把 `/tmp/recovery` 父目录设成 `0770 root:root`，
  `wpa_supplicant` 降权到 uid 1010 后无法穿越父目录，日志报
  `mkdir[ctrl_interface=/tmp/recovery/sockets]: Permission denied`；改成 0755 后解决。
- 冷启动后设备状态：
  - `init.svc.wifi-hal=running`、`init.svc.wpa_supplicant=running`；
  - `/tmp/recovery/sockets/wlan0` 存在（`srwxrwx--- wifi:wifi`）；
  - `/sys/class/net/wlan0` 存在，flags `0x1003`（UP）；
  - `wifi-loader` 日志末尾：`wlan0 is up` / `wlan0 ready after 0s` /
    `wpa_supplicant running; control socket after 100ms`；
  - `wpa_cli -i wlan0 -p /tmp/recovery/sockets scan` 返回 `OK`，
    `scan_results` 扫到 14 个真实 SSID（名称已脱敏）；
  - `wifi_sta_start` 日志：`mode 3 combinations=3 sta=1` /
    `configured chip mode 3` / `sta iface created` / `wlan0 registered`。
- 验证后重启回系统：`sys.boot_completed=1`，双 SIM `LOADED,LOADED`，
  WiFi 自动连接正常（SSID/IP 已脱敏），开机/网络正常。

## 6. 构建系统与脚本坑

- **soong 文件发现**：soong 只扫 git 管理的源文件（`out/.module_paths/Android.bp.list`
  由 finder 生成）；把设备树 rsync 到 `$TWRP_SRC/device/realme/RE6402L1` 后必须
  `git init && git add -A`，所以 `build.sh` 内置了这一步。
- **设备树内 `.gitignore`**：私有 blob 清单里的目标路径全部在设备树内
  `.gitignore` 中忽略（同时保证 rsync 到源码树后 `git add -A` 不会把私有 blob 提交）；
  如新增 blob 目录记得同步补规则。
- **recovery 变体**：`cc_binary { recovery_available: true }` 的模块会生成
  `name` 与 `name.recovery` 两个变体，`device.mk` 需要写
  `PRODUCT_PACKAGES += wifi_sta_start.recovery`；`m wifi_sta_start.recovery` 不是
  soong 模块名（no-op），快速编译用 `m wifi_sta_start`。
- **ramdisk 产物缓存**：改 `recovery/root/**` 后如果发现镜像没更新，可删除
  `out/target/product/RE6402L1/{ramdisk-recovery.cpio,ramdisk-recovery.img,recovery.img}`
  再 make；新的 `build.sh` 在 make 前会自动删。
- **补丁一致性**：`verify-upstream-pristine.sh` 用临时 worktree 比较
  "上游 HEAD + 补丁" 和工作树，补丁路径必须与 `patches/<project path>/...` 对应；
  全部 pristine 返回 0，已打补丁且完全一致返回 1 是正常现象。
  如果上游仓库更新导致补丁冲突，需重新生成补丁（`system/vold` 就曾因上游同步出现
  `conflict`，已用当前工作树对 HEAD 重新生成 `0001-fbe2-decrypt.patch`）。
- **blob 校验**：`extract-blobs.sh <firmware-dir>` 会按 manifest 校验每个文件，
  并用 `--manifest` 生成新清单；`blobs/proprietary-files.txt` 不要有重复行。
- **镜像拉取校验**：ssh 拉取 build host 产物偶尔静默截断，拉回后必须核对 sha256。
- 本仓库曾经由多轮 AI 排查写入临时文件（如 `BoardConfig.mk.tmp/`）；tag `0.9` 前已清理。

## 7. 后续待办

- eSE/OMAPI：定位 `IGPAppClient_openSession ret=11` 的根因（Secure Island/SPU）；
- 可选：使用 USB OTG / SD 卡验证外置存储备份；
- 如需支持逻辑分区备份/还原，再评估 TWRP 的 super 备份方案（未实现）。
