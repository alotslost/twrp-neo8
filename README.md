# twrp-neo8

realme Neo8（型号 RMX8899，设备代号 RE6402L1，SoC SM8845 / platform `canoe`，
Android 17 / vendor Android 16，A/B + 动态分区）的 TWRP recovery 设备树与构建仓库。

- 仓库地址：<https://github.com/alotslost/twrp-neo8>
- 当前版本：`v1.0.1`（tag `v1.0.1`）
- 上游 TWRP：<https://github.com/TWRP-Test/platform_manifest_twrp_aosp.git>，分支 `twrp-16.0`（TWRP 3.7.1_16）
- 固件基线：`RMX8899_11.C.15_1150_202611051832`
- 测试机：RMX8899 零售机

这个仓库只放"构建 Neo8 recovery 需要的东西"：设备树、上游补丁、私有文件清单和脚本；
TWRP 源码本身不在这里。调试过程、排查步骤和踩坑记录见 [DEBUG-NOTES.md](DEBUG-NOTES.md)，
设备树各数值（分区表、内核、dtbo、ABI 等）的来源见
[device/realme/RE6402L1/README.md](device/realme/RE6402L1/README.md)。

## 当前进度（2026-12-16）

- TWRP 3.7.1_16 能在 `recovery_a` 正常启动，界面、触摸可用。
- `/data`（FBE2 + metadata encryption）已在 recovery 内成功解密，内置存储可读写。
  取证见下方"已验证功能"。
- 备份/刷写功能已实测：TWRP 内置备份（boot/recovery）、zip 刷写管线、块设备写入与
  读回校验均通过（详见下方）。
- WiFi 已在 recovery 内**冷启动可用**：驱动模块、WPSS/BDF/regdb、cnss-daemon、
  wifi HAL、`wlan0`（UP）自动拉起，`wpa_supplicant` 自动启动并可 `wpa_cli scan`
  扫描到真实 SSID（取证见下方；不是依赖运行时手工 push 的库）。
- eSE/OMAPI 等安全元件会话目前只做到芯片上电和会话探测，未完成（见"不支持/未完成"）。

## 支持与不支持

### 已验证可用

| 功能 | 说明 |
| --- | --- |
| 启动 / 显示 / 背光 | recovery 正常启动，面板背光与 UI 正常 |
| 触摸 | OPlus HBP 触摸 HAL（FT3683G），TWRP 界面触摸可用 |
| `/data` 解密 | FBE2（合成密码）解密成功，`/data` 与 `/sdcard` 挂载可读写，见取证 |
| 内置存储备份 | TWRP 备份 boot / recovery 到 `/data/media/0/TWRP/BACKUPS/...` 成功，`.win` 与 `.sha2` 校验通过 |
| 分区写入 / 擦除 | 对 `misc` 做写入图样、清零擦除、恢复原内容并读回校验，sha256 全部一致；TWRP `install` zip 刷写管线写入同样通过校验 |
| 逻辑分区映射 | `system`/`vendor`/`vendor_dlkm`/`system_dlkm` 等 super 内逻辑分区可映射、挂载 |
| boot-chain 分区识别 | `vendor_boot`/`dtbo`/`vbmeta`/`vbmeta_system`/`vbmeta_vendor` 已加入 fstab，可在 TWRP 中备份/刷写；五个分区只读块设备读取校验通过，fastbootd 用户空间模式可进入 |
| modem 分区 | 挂载到 `/vendor/firmware_mnt`，wlan 驱动固件可访问 |
| recovery 内 WiFi | 冷启动自动加载 wlan 模块、启动 cnss-daemon/wifi HAL/`wpa_supplicant`，`wlan0` UP，`wpa_cli scan` 可扫到真实 SSID |
| KeyMint / keystore2 | `vendor.qseecomd`、`vendor.keymint`（onekeymint）、`keystore2`、`servicemanager` 自动拉起，HAL 环境与系统一致 |

### 不支持 / 未完成

- **recovery 内 WiFi 连接持久化**：扫描已验证；连接目标 AP 仍需在 TWRP 的 WLAN
  页面手动选择并输入密码（recovery 内密码不保存）。
- **外置存储备份**：测试机没有插 SD 卡，也没有 USB OTG 设备；TWRP 的 `/external_sd`
  为空，外置备份路径未验证（不是代码禁用，而是无介质）。
- **逻辑分区（super 内）备份/刷写**：只验证了挂载，未验证完整备份/还原流程。
- **eSE / OMAPI 安全元件**：NFC 芯片上电、TMS 服务与 manifest 已放进设备树，但
  `IGPAppClient_openSession` 仍返回 `ret=11`，会话未打通。
- **recovery 内写 `boot`/`system`/`userdata`**：出于安全考虑没有做实际写入测试，
  仅完成了只读备份与 `misc` 分区读写校验。
- **持久化修改 `/persist`**：当前只以只读方式挂载到 `/mnt/vendor/persist`
  （通过 bind 提供 `/persist`），不做任何写入；修改 persist 前必须先完整备份并确认。

## 仓库结构

```
twrp-neo8/
├── device/realme/RE6402L1/          # 设备树（BoardConfig、fstab、init rc、内核、WiFi 触发客户端等）
│   ├── BoardConfig.mk
│   ├── device.mk
│   ├── recovery.fstab
│   ├── system.prop
│   ├── Android.bp / wifi_sta_start.cpp
│   └── recovery/root/               # ramdisk 覆盖文件（init rc、脚本、提取的私有文件）
├── blobs/
│   ├── proprietary-files.txt        # 私有文件清单：<分区>:<路径> -> 设备树目标
│   └── blobs.manifest               # 每个私有文件的 sha256 + 大小 + 来源，绑定固件版本
├── patches/
│   ├── bootable/recovery/           # TWRP recovery 补丁
│   └── system/vold/                 # /data（FBE2）解密补丁
├── scripts/
│   ├── extract-blobs.sh             # 从固件镜像提取私有文件并按 manifest 校验（需 root）
│   ├── build.sh                     # 检查 blob -> 同步设备树 -> 打补丁 -> lunch -> make recoveryimage
│   ├── apply-patches.sh             # 按项目路径应用 patches/（幂等）
│   └── verify-upstream-pristine.sh  # 检查源码树是否只有 patches/ 的改动
├── out/                             # 构建产物（.gitignore，不入库）
└── README.md / DEBUG-NOTES.md
```

私有文件（qseecomd、onekeymint、触摸 HAL、wpa_supplicant 及其 4 个 supplicant NDK/证书库、
2 个 supplicant VINTF manifest、触摸固件、WiFi 配置等）**不入库**，clone 后用
`scripts/extract-blobs.sh` 从固件里提取，因此仓库本身不包含可刷镜像。

## 构建

### 1. 准备 TWRP 源码树

```bash
mkdir twrp && cd twrp
repo init -u https://github.com/TWRP-Test/platform_manifest_twrp_aosp.git -b twrp-16.0 --depth=1
repo sync -c -j$(nproc) --no-clone-bundle --no-tags
```

脚本用 `TWRP_SRC` 指定源码树，默认 `/data/android/twrp`。源码树应保持上游状态，
补丁由 `scripts/apply-patches.sh` 临时打上；用 `./scripts/verify-upstream-pristine.sh`
检查源码树里除了补丁之外没有别的改动（全部 pristine 时返回 0，已打补丁且一致时返回 1）。

环境要求：Linux（WSL2 也可以），需要 `repo`、`java`、`python3`、clang 等 AOSP 构建依赖；
`extract-blobs.sh` 需要 root 挂 EROFS 镜像。

### 2. 提取私有文件

需要同一份固件的 `vendor.img` 和 `odm.img`（EROFS 镜像，取自 OTA payload 或 fastboot 备份），
宿主内核要能挂 EROFS（`mount -t erofs`）。

```bash
sudo ./scripts/extract-blobs.sh /path/to/firmware-partitions
```

脚本会把 `blobs/proprietary-files.txt` 列出的文件复制到
`device/realme/RE6402L1/recovery/root/`，并按 `blobs/blobs.manifest` 逐个校验 sha256 和大小；
缺失或对不上直接报错退出。清单绑定的固件版本写在 `blobs/blobs.manifest` 头部：

```
# firmware: RMX8899_11.C.15_1150_202611051832
# 版本号: rmx8899_17.0.1.200(CN01)
```

换固件时用 `FIRMWARE_ID=<新版本> sudo ./scripts/extract-blobs.sh <目录> --manifest` 重新生成清单。

### 3. 编译

```bash
./scripts/build.sh            # -j N 指定并行度，--no-patches 只用上游源码
```

产物为 `$TWRP_SRC/out/target/product/RE6402L1/recovery.img`，同时复制一份到
`out/recovery-<时间戳>.img`（镜像为 header v4、无内核、LZ4 ramdisk、带 AVB footer）。

说明：设备树源码里 `device/realme/RE6402L1/` 通过 `Android.bp` 编译 `wifi_sta_start`
（recovery 变体），所以 `build.sh` 会把设备树 rsync 到 `$TWRP_SRC` 并做一次本地
`git init/add/commit`（soong 只发现 git 管理的源文件；blob 目录由设备树内 `.gitignore` 排除）。

## 刷入

只刷 `_a` 槽位的 recovery，`_b` 槽位保留原厂 recovery 作为退路（前提是 bootloader 已解锁）：

```bash
fastboot flash recovery_a out/recovery-<时间戳>.img
fastboot reboot recovery
```

刷机前确认已备份原厂分区镜像（包括 `modemst1`/`modemst2` 等关键分区）。

### 安全测试建议

- 验证刷写功能时优先使用 `misc` 这类可恢复分区：先 `dd` 备份原内容，写入测试图样 /
  清零后读回比对 sha256，最后必须恢复原内容并再次校验。
- 不要在未备份的情况下写 `persist`、`boot`、`system`、`userdata` 等分区。
- 每次 recovery 验证完成后重启回系统，确认开机、双 SIM、WiFi 正常。

## 已验证功能取证（2026-12-15，`recovery_a`）

### `/data` 解密成功

设备在 recovery 内以 FBE2 / 合成密码路径成功解密 `/data`，关键日志：

```
I:Successfully decrypted metadata encrypted data partition with new block device: '/dev/block/mapper/userdata'
Neo8 keystore alias: 'synthetic_password_23764b028a47ae9e'
Neo8 keystore sync: SQLite backup completed (including WAL state)
KeyMint environment: using stock-derived values (request=stock-user-key os=17 patch=2026-11-01 vendor=2026-11-01)
Neo8 KeyMint environment switch complete (os=17 patch=2026-11-01 vendor=2026-11-01)
User 0 Decrypted Successfully!
I:All found users are decrypted.
I:New storage path after decryption: /data/media/0
```

挂载与属性：

```
/dev/block/dm-33 on /data   type f2fs (rw,...,inlinecrypt,...)
/dev/block/dm-33 on /sdcard type f2fs (rw,...,inlinecrypt,...)
ro.crypto.state=encrypted
ro.crypto.type=file
ro.crypto.metadata.enabled=true
ro.crypto.fs_crypto_blkdev=/dev/block/mapper/userdata
df /sdcard: /dev/block/dm-33 216G 4.8G 211G 3%
```

### 备份 / 刷写验证

- `twrp backup B <name>` 成功备份 `boot_a` 到
  `/data/media/0/TWRP/BACKUPS/<redacted>/...`：`boot.emmc.win`（100,663,296 字节）
  的 sha256 与 `boot.emmc.win.sha2`、原始 `boot_a` 分区三方一致。
- `twrp backup R <name>` 成功备份 `recovery_a`（`recovery.emmc.win` 及 `.sha2`）。
- 对 `misc` 分区测试：写入随机图样后读回 sha256 一致；写入全零后读回 sha256 一致；
  恢复原始 `misc` 后 sha256 与备份一致。
- `twrp install <测试 zip>`：通过 TWRP 的 zip 刷写管线执行 `update-binary` 写入 `misc`
  测试图样，读回 sha256 一致；随后恢复 `misc` 原内容并校验。
- 外置存储：测试机无 SD 卡 / OTG 介质，外置备份未测试。

### recovery 内 WiFi（冷启动，2026-12-16）

- 镜像：`out/recovery-20261216-030213.img`（sha256
  `99231f83a9a78fae1f83c037cb37c98f36d8984f1d0be6385cafbbe9ab16a657`），
  只刷 `recovery_a` 后冷启动验证。
- 模块与固件：`qca_cld3_wcn7750`、`icnss2`、`ipam`、`gsim`、`cfg80211`、`rfkill`、
  `rmnet_mem` 等由 `wifi-loader` 从 `vendor_dlkm`/`system_dlkm` 挂载并自动加载；
  WPSS 在 10 秒内 ready（`fwstatus_ready:regdb_loadsuccess:bdf_loadsuccess:...
  region_name_CN:driver_good`）。
- 网络接口：`/sys/class/net/wlan0` 存在，flags `0x1003`（UP），
  `/tmp/recovery/sockets/wlan0` 控制 socket 存在（owner `wifi:wifi` 0770）。
- 服务：`init.svc.wifi-hal=running`、`init.svc.wpa_supplicant=running`；
  `wifi-loader` 日志末尾：
  `wlan0 is up` / `wlan0 ready after 0s` /
  `wpa_supplicant running; control socket after 100ms`。
- 扫描：`wpa_cli -i wlan0 -p /tmp/recovery/sockets scan` 返回 `OK`，
  `scan_results` 列出 14 个真实 SSID（名称已脱敏）。`wifi_sta_start` 日志：
  `mode 3 combinations=3 sta=1` / `configured chip mode 3` / `sta iface created` /
  `wlan0 registered`。
- 重启回系统复验：`sys.boot_completed=1`，双 SIM `LOADED,LOADED`，
  WiFi 自动连接正常（SSID/IP 已脱敏）。

## 上游补丁概览

所有对 TWRP 上游源码的改动都在 `patches/` 里，由 `scripts/apply-patches.sh` 幂等应用：

- `patches/bootable/recovery/`：recovery 启动链路（logd seclabel、super 逻辑分区延迟
  映射、模块依赖路径重写、dm 等待超时、`TW_MIN_SYSTEM_SIZE` 等）和
  keystore2 非 critical 处理。
- `patches/system/vold/`：本机 FBE2（合成密码）解密、KeyMint 环境对齐、keystore2 数据库
  同步、Weaver 服务等待等。

每个补丁修改的文件和原因见 `DEBUG-NOTES.md` 对应条目（补丁本身带完整 diff）。
