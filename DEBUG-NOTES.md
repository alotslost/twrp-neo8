# DEBUG-NOTES

这里记录 realme Neo8（RMX8899 / RE6402L1）TWRP 移植过程中的调试过程、排查思路、
踩过的坑和注意事项。面向想复现/继续维护的人；功能与构建说明见 [README.md](README.md)。

## 0. 环境与基本约定

- 源码树：`/data/android/twrp`（`TWRP_SRC` 默认值，分支 `twrp-16.0`）
- 本仓库副本（git 仓库）：`/data/android/rmx8899/twrp-neo8`，脚本从仓库根目录执行
- 构建：`./scripts/build.sh`（内部 rsync 设备树 -> `git init/add/commit` -> 打补丁 -> lunch -> make recoveryimage）
- 测试机：零售机 RMX8899，序列号 `<redacted>`
- 只允许 `fastboot flash recovery_a`，`_b` 槽位保留原厂 recovery 作为退路
- 刷机前确认 `原厂分区备份/` 里的原厂分区备份在位（含 `modemst1`/`modemst2` 等关键分区）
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

## 5. WiFi 调试进展（WIP，下一阶段继续）

目标链路（参考同平台 TWRP 路线：wifi HAL + STA 触发客户端）：

1. 挂 `/vendor_dlkm`、`/system_dlkm`，加载 wlan 驱动模块；
2. 准备 WPSS 固件和 BDF/regdb（`bdwlan.elf`、`regdb.bin`、`WCNSS_qcom_cfg.ini`）；
3. `cnss-daemon`、`/dev/wlan`、wifi HAL 启动，触发 STA 接口创建，等待 `wlan0`；
4. wpa_supplicant（AIDL）扫描/连接。

已经验证/踩过的点：

- **模块加载**：`qca_cld3_wcn7750` 依赖 7 个模块（`icnss2`、`qca_cld3_wcn7750`、
  `ipam`、`gsim`、`cfg80211`、`rfkill`、`rmnet_mem`）；TWRP 的 `libmodprobe` 会被
  `modules.dep` 里的绝对路径（`/vendor/lib/modules/x.ko`）卡住（processed 0 modules），
  补丁已把路径改写成纯文件名；另外 `modprobe -d` 需要
  `/vendor/lib/modules -> /vendor_dlkm/lib/modules`、`/system/lib/modules -> /system_dlkm/lib/modules`
  符号链接；注意 `ln -sfn` 遇到已存在目录会把链接塞进目录里，必须先 `rm -rf`。
  下一阶段按计划把 7 个 `.ko` + 手写 `modules.dep` 直接放进 ramdisk。
- **固件搜索路径**：recovery 的 ueventd 只搜 AOSP 4 个目录
  （`/etc/firmware`、`/odm/firmware`、`/vendor/firmware`、`/firmware/image`）；
  modem 分区没有 `bdwlan.elf`（它在 `/odm/etc/wifi/wcn7750/` 和
  `/mnt/vendor/persist/copy/wcn7750/`），需要复制到 `/etc/firmware/wcn7750/`；
  wlan 驱动还会请求 `wlan/WCNSS_qcom_cfg.ini`，从 `/vendor/etc/wifi/wcn7750/`
  复制到 `/etc/firmware/wlan/`（stock 通过 odm 的 firmware_directories 找到）。
  宿主机上曾通过 `file_wait` 看到 `BDF load success` / WPSS ready。
- **`/dev/wlan`**：`qca_cld3_wcn7750` 装载后出现 misc 设备 454:0，权限应为
  `0660 wifi:wifi`（uid/gid 1010）；HAL rc 用 `user wifi`、`group wifi gps`、
  `capabilities NET_ADMIN NET_RAW SYS_MODULE`。
- **HAL 启动**：android.hardware.wifi-service 是 lazy AIDL 服务，manifest 放在
  `system/etc/vintf/manifest/android.hardware.wifi-service.xml`；
  注册 `interface aidl android.hardware.wifi.IWifi/default`；
  `IWifi.start()` 第一步会写 OPlus 定制的 `/dev/wlan` 状态控制（接受字符串
  `ON`/`OFF`/`DISABLE`，写 `1` 报 EINVAL）。
- **手写 AIDL transact 客户端**：TWRP 树里 `android.hardware.wifi` 的 `IWifi.h` 头没有生成，
  所以设备树用 `wifi_sta_start.cpp` 直接走 libbinder `Parcel` + `transact`：
  - IWifi: `getChip=1, getChipIds=2, isStarted=3, start=5, stop=6`
  - IWifiChip: `configureChip=1, createApIface=2, createBridgedApIface=3,
    createNanIface=4, createP2pIface=5, createRttController=6, createStaIface=7,
    getAvailableModes=13`
  - NDK 后端 reply 第一个 int32 是异常码（OK 为 0）；结构化 parcelable 每个元素前有
    一个 int32 size 前缀（已从生成的 `IWifiChip.cpp` 确认），解析 `getAvailableModes`
    时要一起读掉；当前 WIP 就卡在这里（`Chip not configured in a mode yet` 说明还需要
    `configureChip`；`getAvailableModes` 回复解析仍在调试）。
- **wpa_supplicant 缺库**：需要从固件补
  `vendor.qti.hardware.wifi.supplicant-V1-ndk.so`、
  `vendor.oplus.hardware.wifi.supplicant-V5-ndk.so`、
  `android.hardware.wifi.supplicant-V4-ndk.so`、`libcert_parse.wpa_s.so` 等，
  再验证 `wlan0` 与 `wpa_cli -i wlan0 -p /tmp/recovery/sockets scan`。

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

- WiFi：7 个 `.ko` + 手写 `modules.dep` 进 ramdisk，补 wlan 固件（含
  `WCNSS_qcom_cfg.ini`）与 supplicant 库，验证 `wlan0` 与 `wpa_cli scan`；
- eSE/OMAPI：定位 `IGPAppClient_openSession ret=11` 的根因（Secure Island/SPU）；
- 可选：使用 USB OTG / SD 卡验证外置存储备份；
- 如需支持逻辑分区备份/还原，再评估 TWRP 的 super 备份方案（未实现）。
