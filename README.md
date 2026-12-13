# twrp-neo8

realme Neo8（型号 RMX8899，设备代号 RE6402L1，SoC SM8845 / canoe）的 TWRP recovery 构建仓库。

仓库里只有"构建 Neo8 recovery 需要的东西"：设备树、上游源码补丁、私有文件清单和脚本。
TWRP 源码本身不在这里（上游：<https://github.com/TWRP-Test/platform_manifest_twrp_aosp.git>，分支 `twrp-16.0`）。

设备树里各数值的来源（固件 payload、`lpdump`、`dtbo` 等）见
[device/realme/RE6402L1/README.md](device/realme/RE6402L1/README.md)。

## 目录

```
twrp-neo8/
├── device/realme/RE6402L1/          # 设备树（BoardConfig、fstab、init rc、prebuilt 内核）
├── blobs/
│   ├── proprietary-files.txt        # ramdisk 需要的私有文件清单（<分区>:<路径> -> 设备树目标）
│   └── blobs.manifest               # 每个文件的 sha256 + 大小 + 来源，绑定固件版本
├── patches/
│   ├── bootable/recovery/           # TWRP recovery 自身
│   └── system/vold/                 # /data 解密
├── scripts/
│   ├── extract-blobs.sh             # 从固件镜像提取私有文件并按清单校验（需 root）
│   ├── build.sh                     # 检查 blob -> 同步设备树 -> 打补丁 -> lunch -> make recoveryimage
│   ├── apply-patches.sh             # 按项目路径应用 patches/
│   └── verify-upstream-pristine.sh  # 确认源码树里除补丁外没有别的改动
└── out/                             # 构建产物（.gitignore，不入库）
```

私有文件（qseecomd、onekeymint、OPlus 触摸 HAL、wpa_supplicant、触摸固件……）**不入库**，
clone 之后用 `scripts/extract-blobs.sh` 从固件里提取，所以仓库里没有可刷的镜像。

## 构建

### 1. 准备 TWRP 源码树

```bash
mkdir twrp && cd twrp
repo init -u https://github.com/TWRP-Test/platform_manifest_twrp_aosp.git -b twrp-16.0 --depth=1
repo sync -c -j$(nproc) --no-clone-bundle --no-tags
```

脚本用 `TWRP_SRC` 找源码树，默认 `/data/android/twrp`。源码树要保持上游状态
（`repo forall -c 'git reset --hard HEAD; git clean -fd'`），补丁由 `apply-patches.sh` 临时打上。
`./scripts/verify-upstream-pristine.sh` 用来确认"设备树 + 补丁"之外没有别的改动。

### 2. 提取私有文件

需要同一份固件的 `vendor.img` 和 `odm.img`（EROFS 镜像，取自 OTA payload 或 fastboot 备份），
宿主内核要能挂 EROFS（`mount -t erofs`，或装有 `erofs-utils` 的 `mount.erofs`）。
清单绑定的固件版本写在 `blobs/blobs.manifest` 头部：

```
# firmware: RMX8899_11.C.15_1150_202611051832
```

```bash
sudo ./scripts/extract-blobs.sh /path/to/firmware-partitions
```

每个文件都按 `blobs/blobs.manifest` 校验 sha256 和大小，缺失或对不上直接报错退出。
换固件时用 `FIRMWARE_ID=<新版本> sudo ./scripts/extract-blobs.sh <目录> --manifest` 重新生成清单。

### 3. 编译

```bash
./scripts/build.sh            # -j N 指定并行度，--no-patches 只用上游源码
```

产物是 `$TWRP_SRC/out/target/product/RE6402L1/recovery.img`
（header v4、无内核、LZ4 ramdisk、带 AVB footer），同时复制一份到 `out/recovery-<时间戳>.img`。

## 刷机

只刷 `_a` 槽位的 recovery，另一个槽位保留原厂 recovery 作为退路（前提是 bootloader 已解锁）：

```bash
fastboot flash recovery_a out/recovery-<时间戳>.img
fastboot reboot recovery
```

## 改动说明

### 设备树（`device/realme/RE6402L1/`）

| 改动 | 原因 |
| --- | --- |
| `recovery/root/init.recovery.qcom.rc`：`on init` 里 `write /sys/fs/selinux/enforce 0` | 原厂 recovery 策略是 enforcing，init 约 11 秒后还会再切一次；策略里没有 ramdisk 新增的触摸 HAL / KeyMint / qseecomd 的标签，不关 enforcing 它们起不来 |
| 同上：背光 `panel0-backlight` 写 200、`force_sysfs_fallback=1` | 面板背光节点名来自原厂 recovery；触摸 HAL 要通过 sysfs 加载固件 |
| 同上：`/dev/smcinvoke` 与 6 个 `/dev/dma_heap/qcom,*` 的 `chown`/`chmod` | 节点在 ueventd 生效前是 root:root 0600，uid system 的 KeyMint HAL 打不开 TA 所需的通道 |
| 同上：`start vendor.qseecomd` / `start vendor.keymint`（`on init`） | TWRP 一启动就会尝试解密 `/data`，KeyMint 必须在这之前就绪 |
| 同上：`vendor.qseecomd`（root）、`vendor.keymint`（system，class early_hal） | 与原厂 `vendor/etc/init/*.rc` 的 user/group 一致；`qseecomd` 必须是 root 才能加载 TA |
| 同上：`vendor.touch-aidl-1`（OPlus HBP 触摸 HAL）、`/dev/hbp_core`、`/dev/hbp0` 权限、`/data/vendor/touch/*` 目录 | FT3683G 触摸 IC 走 OPlus 的 HBP 栈，由这个 AIDL HAL 驱动；TWRP 的触摸输入来自它 |
| 同上：挂 `modem_${ro.boot.slot}` 到 `/vendor/firmware_mnt`、`wpa_supplicant` 服务、`/tmp/recovery/sockets` | wlan 驱动从 modem 分区取固件；TWRP 的 WiFi 页面用 `ctl.start wpa_supplicant` + `wpa_cli -i wlan0 -p /tmp/recovery/sockets` 驱动它 |
| 所有 service 带 `seclabel u:r:recovery:s0` | ramdisk 里的可执行文件标签是 rootfs，只有 recovery 域能从 init 转换过去 |
| `system.prop`：`ro.build.version.release=17`、`ro.build.version.security_patch=2026-11-01` | onekeymint 用这三个属性生成 HAL environment 并通过 `SetHalInfo` 交给 TA（`system/keymint/hal/src/env.rs`），值必须是被解锁系统的那一份；TWRP 构建出来的 16 / 2025-06-05 会让 TA 拒绝 metadata 加密密钥 blob。init 加载 `prop.default` 时后面的条目覆盖前面的，所以这里能盖掉构建生成的值 |
| `BoardConfig.mk`：`VENDOR_SECURITY_PATCH := 2026-11-01` | 同上的第三个属性 `ro.vendor.build.security_patch`。`build/make` 把它写进 `ADDITIONAL_VENDOR_PROPERTIES`，TWRP 又把后者放进 ramdisk 的 `prop.default`，而 TWRP 源码树里 `VENDOR_SECURITY_PATCH` 未定义，ramdisk 会带着空的 vendor patch level（HAL 直接启动失败：`failed to match patchlevel regex`） |
| `BoardConfig.mk`：`TW_INCLUDE_RESETPROP := true` | vold 补丁用 `/system/bin/resetprop` 把 KeyMint 环境切到已安装系统的值，这样系统 OTA 之后 recovery 仍然能开硬件密钥 |
| `BoardConfig.mk`：`TW_INCLUDE_WIFI := true`，`TW_LOAD_VENDOR_MODULES` 追加 `cnss_*.ko`、`cnss2.ko`、`qca_cld3_wcn7750.ko` | TWRP 的 WiFi 页面需要 dhcpcd/ttyd 和 wlan 驱动；cnss 辅助模块必须先于 wlan 驱动 |
| `blobs/proprietary-files.txt` 列出的文件（由 `extract-blobs.sh` 放入 `recovery/root/`） | qseecomd、onekeymint 及其依赖库、三个 VINTF manifest、OPlus 触摸 HAL 与本机面板固件、wpa_supplicant/wpa_cli 与 WiFi 配置 |
| VINTF manifest 放在 `recovery/root/system/etc/vintf/manifest/`（不是 `vendor/etc/vintf`） | recovery 的 servicemanager 用 `VintfObjectRecovery`，只读 `/system/etc/vintf`；HAL 没在 VINTF 里声明就注册不上（表现为 `EX_TRANSACTION_FAILED`） |

### 上游补丁（`patches/`）

所有对上游 TWRP 源码的改动都在 `patches/` 里，由 `scripts/apply-patches.sh` 应用
（先 `git apply --check`，打不上直接报错退出，并打印每个补丁的摘要和改动文件）。

#### `bootable/recovery/0001-twrp-bringup.patch`

| 文件 | 改动 | 原因 |
| --- | --- | --- |
| `etc/init.recovery.logd.rc` | `logd` 的 `seclabel` 从 `u:r:logd:s0` 改成 `u:r:recovery:s0` | `on init` 里 logd 最先启动，早于 `init.recovery.qcom.rc` 把 SELinux 切到 permissive；ramdisk 里的 `/system/bin/logd` 标签是 rootfs，策略里没有 `init(rootfs) -> logd` 的域转换，enforcing 下 exec 被拒，logd 起不来 |
| `partitionmanager.cpp` | 启动时不再 `SetupSuperDevices()` | 启动线程里读 super 元数据建逻辑分区会阻塞，UI 出不来；逻辑分区改为按需映射（`PrepareSuperVolume`） |
| 同上 | 等待 dm 设备从死循环改成 0.5 秒超时 | dm 设备在 recovery 里可能一直不出现，死循环同样卡住启动 |
| 同上 | `GetSuperPartition()` 固定用静态的 `super` 名字 | `BootControlClient::WaitForService()` 在 boot control HAL 没注册时会一直等，同样卡住启动 |
| `variables.h` | `TW_MIN_SYSTEM_SIZE` 50 -> 0 | 逻辑分区按需映射后，启动时取不到 system 的大小，TWRP 会把重启入口禁用 |

#### `bootable/recovery/0002-keystore2-not-critical.patch`

| 文件 | 改动 | 原因 |
| --- | --- | --- |
| `etc/init/keystore2.rc` | 去掉 `critical window=0` | KeyMint 还没起来时 keystore2 会退出，`critical` 让 init 在崩溃 4 次后重启进 bootloader，表现为进不了 TWRP |

#### `system/vold/0001-fbe2-decrypt.patch`

| 文件 | 改动 | 原因 |
| --- | --- | --- |
| `Decrypt.cpp` | 按 FBE2 / 合成密码（spblob）重写用户密钥解包，加入 Weaver / Gatekeeper / keystore2 路径 | 本机 `/data` 是 FBE2（`fileencryption=...:v2`），TWRP 自带的 vold 只认旧格式 |
| `Decrypt.cpp` | `setRecoveryKeyMintEnvironment()`：从已安装系统读 `ro.build.version.*` / `ro.vendor.build.security_patch`，用 `resetprop` 改属性后重启 `vendor.keymint` 和 `keystore2` | 硬件密钥 blob 里固化了创建时的 os version / patch level；系统 OTA 之后 recovery 用构建时的值会被 TA 拒绝 |
| `Decrypt.cpp` | `syncKeystore2DbForDecrypt()`：把 `/data/misc/keystore/persistent.sqlite` 备到 `/tmp/misc/keystore/` 并重启 keystore2 | recovery 里的 keystore2 用的是 ramdisk 里的库，需要与系统里的密钥数据库保持一致 |
| `KeyStorage.cpp` | 不再落盘 KeyMint 升级后的 blob | 升级后的 blob 写回 `/metadata` 会让已安装的系统再也打不开自己的密钥 |
| `Weaver1.cpp` | 用 `AServiceManager_waitForService` 拿 AIDL Weaver，`getConfig()` 重试 80 次 | OPlus 的 Weaver 服务起得比 vold 早不了多少，原来的轮询拿到的服务还没准备好 |

## 状态与已知问题

已验证（2026-12-14，刷到零售机 RMX8899 的 `recovery_a`）：

- TWRP 3.7.1_16 正常启动，界面和触摸（OPlus HBP 触摸 HAL）可用。
- `vendor.qseecomd`、`vendor.keymint`、`keystore2`、`servicemanager` 都由 init 自动拉起；
  onekeymint 的 HAL 环境（`17` / `2026-11-01` / `2026-11-01`）与设备里 metadata 密钥 blob
  记录的一致。
- modem 分区挂到了 `/vendor/firmware_mnt`。

未解决：

- **`/data` 解密失败**。链路已经走通到 KeyMint：`recovery` -> `keystore2`
  （`createOperation`，`Domain::BLOB`）-> onekeymint -> TA（TA 来自 `tz` 分区，通道正常，
  `getHardwareInfo` 和共享密钥协商都成功），但 TA 对
  `/metadata/vold/metadata_encryption/key/keymaster_key_blob` 返回
  `INVALID_KEY_BLOB (-33)`：

  ```
  qti-keymint-hal: kmr_hal: HAL: command DeviceBegin failed: -33
  keystore2: ... 2: Error::Km(r#INVALID_KEY_BLOB)
  recovery: keystore2 Keystore createOperation returned service specific error: -33
  recovery: decryptWithKeystoreKey failed
  ```

  blob 里固化的环境（`OS_VERSION=170000`、`OS_PATCHLEVEL=202611`、
  `VENDOR_PATCHLEVEL=20261101`、`BOOT_PATCHLEVEL=20261101`）与 recovery 现在的属性一致，
  所以不是环境问题；HAL 与 TA 的版本也和系统里的相同。剩下的可能是 TA 侧的密钥材料
  （根密钥 / 密钥表）在 recovery 环境里取不到，或者 HAL 透传给 TA 的调用方身份与创建
  blob 时不同。下一步：在 recovery 里用一个小程序 `generateKey` 后立刻 `begin`，
  看新 blob 能不能用，以区分"所有 blob 都被拒"和"只有这个旧 blob 被拒"。
  在这之前 TWRP 里只能看到 `/metadata`。
- **WiFi 还没有连通**。wpa_supplicant / wpa_cli / dhcpcd、wlan 模块名和 modem 固件挂载
  都就位，但 TWRP 是在挂载主分区之前加载内核模块的，而逻辑分区是按需映射的
  （见 `0001-twrp-bringup.patch`），启动时 `/vendor_dlkm` 还没挂，wlan 模块因此没加载。
  打算把 `vendor_dlkm` 里的 wlan 模块提取进 ramdisk，让 TWRP 从 ramdisk 加载。
- 逻辑分区按需映射只验证了启动不卡，没有验证备份 / 刷写逻辑分区的流程。
