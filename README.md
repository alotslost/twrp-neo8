# twrp-neo8

realme Neo8（型号 RMX8899，设备代号 RE6402L1，SM8845）的 TWRP recovery 构建仓库。

本仓库只放"构建 Neo8 recovery 需要的东西"：设备树、源码补丁、构建脚本。
TWRP 源码本身不在这里，默认使用编译机上的 `/data/android/twrp`
（上游：https://github.com/TWRP-Test/platform_manifest_twrp_aosp.git ，分支 `twrp-16.0`）。

## 目录

```
twrp-neo8/
├── device/realme/RE6402L1/     # 设备树（含 prebuilt 内核、触摸固件、recovery/root）
├── patches/
│   ├── bootable/recovery/      # TWRP recovery 启动/挂起相关修改
│   ├── system/vold/            # FBE2 / metadata 解密
│   └── external/               # Soong namespace 修正
├── scripts/
│   ├── build.sh                # 同步设备树 -> 打补丁 -> lunch -> make recoveryimage
│   └── apply-patches.sh        # 按项目路径应用 patches/
└── out/                        # 构建产物（.gitignore，不入库）
```

## 构建

```bash
cd /data/android/rmx8899/twrp-neo8
./scripts/build.sh            # 首次建议 -j$(nproc)
```

产物：`/data/android/twrp/out/target/product/RE6402L1/recovery.img`，
同时复制一份到本仓库的 `out/recovery-<时间戳>.img`。

设备树每次构建都会用 `rsync --delete` 覆盖到 `/data/android/twrp/device/realme/RE6402L1`，
**不要在 TWRP 源码树里手改设备树**，改这里的。

## 源码树基线

`/data/android/twrp` 保持上游状态（`repo status` 干净）。补丁由 `scripts/apply-patches.sh`
临时打上；要回到上游：

```bash
cd /data/android/twrp && repo forall -c 'git reset --hard HEAD; git clean -fd'
```

## 刷机

```bash
fastboot --slot=a flash recovery out/recovery-<时间戳>.img
fastboot reboot recovery
```

只刷当前槽位（`_a`），保留另一个槽位的原厂 recovery 作为退路。

## 状态

- 设备树/配置来源与数值依据见 [device/realme/RE6402L1/README.md](device/realme/RE6402L1/README.md)。
- 已能编译出 recovery.img（header v4、无内核、LZ4 ramdisk），**尚未验证能否正常启动到 TWRP 界面**。
- 第一个可正常使用的 recovery 镜像验证通过后再打 `v1.0.0` tag，当前不打 tag。
