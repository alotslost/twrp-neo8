# TWRP device tree — realme Neo8 (RMX8899 / RE6402L1)

TWRP (twrp-16.0 / TWRP 3.7.1_16) device tree for the realme Neo8, built from
the retail OTA payload instead of being copied from an existing tree.

## Device facts

| Item | Value | Source |
| --- | --- | --- |
| Product / model | realme Neo8 / `RMX8899` | `odm/build.prop` (`ro.product.model`) |
| Device codename | `RE6402L1` | `odm/build.prop` (`ro.product.device`) |
| SoC | Qualcomm SM8845 (`ro.board.platform=canoe`) | `vendor/build.prop` |
| System / vendor | Android 17 (SDK 37) / Android 16 (SDK 36) | `system/system/build.prop`, `vendor/build.prop` |
| Kernel | `6.12.69-android16-6-g5fd39602326e-ab16372235-4k` | `strings boot.img::kernel` |
| Boot header | v4, page size 4096 | `unpack_bootimg.py boot.img` |
| Partitions | A/B, dynamic (`super`), Virtual A/B | `lpdump` (see `research/02_partitions`) |
| Recovery | own A/B partition, **ramdisk only** (no kernel) | `recovery.img` header v4, kernel size 0 |
| Panel | 1272x2772 AMOLED, 120 Hz | `dtbo.img` (AE106/AE174 panel timings) |
| Density | 560 | `my_product/build.prop` (`ro.sf.lcd_density`) |
| Touch | FocalTech FT3683G | `dtbo.img` (`compatible = "focaltech-FT3683g"`, `chip-name = FT3683G`) |
| Backlight | `/sys/class/backlight/panel0-backlight/brightness` | stock `init.recovery.qcom.rc` |

## How the values were obtained

All partition images were extracted with `payload-dumper-go` from
`payload.bin` (`RMX8899_11.C.15_1150_202611051832`, Android 17, security
patch 2026-11-01) into `/data/android/rmx8899/firmware-partitions/`.

* `boot`, `init_boot`, `vendor_boot`, `recovery` were parsed with AOSP
  `system/tools/mkbootimg/unpack_bootimg.py`.
  * `boot.img`: kernel only (42,101,248 bytes `Image`), header v4, 4K pages.
  * `init_boot.img`: generic ramdisk only (LZ4 legacy frame).
  * `recovery.img`: ramdisk only (39,938,808 bytes LZ4), no kernel — hence
    the recovery image built here is also kernel-less.
  * `vendor_boot.img`: 7,621,270 byte DTB blob plus a 19,536,729 byte LZ4
    vendor ramdisk; bootconfig carries `androidboot.hardware=qcom`,
    `androidboot.usbcontroller=a600000.dwc3` and the Gunyah flags.
* `vendor_boot` vendor ramdisk contains
  `first_stage_ramdisk/fstab.qcom`; the stock `recovery.img` ramdisk contains
  `system/etc/recovery.fstab`. [`recovery.fstab`](recovery.fstab) is derived
  from those two files (logical partitions, F2FS data/metadata, emmc misc).
* `dtbo.img` contains three overlays for `Alor MTP` (board-id `0x10008`,
  msm-id `0x2d7`/`0x2ad`) with the real panel (`1272x2772`) and the FT3683G
  touch node; `vendor_boot`'s DTB contains the platform (canoe/alor) DTBs.
* `vendor_dlkm` is EROFS and carries `msm_drm.ko`, `msm_ext_display.ko`,
  `st_fts.ko`, `oplus_bsp_tp_*` and `modules.dep`; `vendor_boot`'s ramdisk
  additionally ships `modules.load.recovery`, which is the list the stock
  recovery loads.
* Partition sizes in `BoardConfig.mk` are the exact payload image sizes.
  `super` is 18,790,481,920 bytes (36,700,160 x 512-byte sectors in the LP
  block-device table); the LP group keeps the usual 10 MiB metadata margin.

## Layout

```
device/realme/RE6402L1/
├── AndroidProducts.mk
├── BoardConfig.mk
├── device.mk
├── twrp_RE6402L1.mk
├── recovery.fstab
├── system.prop
├── vendorsetup.sh
├── prebuilt/kernel                  # Image from boot.img (SHA-256 8a42827c…)
└── recovery/root/
    ├── init.recovery.qcom.rc        # from the stock recovery ramdisk
    └── ueventd.qcom.rc              # from the stock recovery ramdisk
```

`recovery/root` is copied into the recovery ramdisk automatically by the
platform build; the prebuilt kernel is only used as the build input for
`INSTALLED_KERNEL_TARGET` (it is not packed into `recovery.img`, which stays
ramdisk-only).

## Build

The TWRP source (`twrp-16.0`) lives on the build machine at
`/data/android/twrp`. Copy this device tree to
`device/realme/RE6402L1`, then:

```bash
cd /data/android/twrp
source build/envsetup.sh
lunch twrp_RE6402L1-bp2a-eng
make recoveryimage -j$(nproc)
```

Output: `out/target/product/RE6402L1/recovery.img` (header v4, no kernel).

Verified on the build machine (twrp-16.0) and flashed to `recovery_a` of a
retail RMX8899 on 2026-12-14:

```
recovery.img  104,857,600 bytes  (with AVB footer)
header        v4, kernel_size = 0, cmdline = (empty)
ramdisk       LZ4 legacy frame (bootable/recovery, TWRP 3.7.1_16)
sha256        2a7fe2dcd7afd8c6ad64ea37f5998ebfcee1190cbab78d19f5250ab80aea16ce
```

TWRP 3.7.1_16 boots, the display and the touch HAL come up and the KeyMint stack
starts; `/data` decryption still fails (`INVALID_KEY_BLOB` from the KeyMint TA),
see the status section of the repository README.

Flash the `recovery_a` partition only, keeping the other slot as a fallback:

```bash
fastboot flash recovery_a recovery.img
fastboot reboot recovery
```

## Known limitations

* The display (`msm_drm`) and touch (`st_fts` / `oplus_bsp_tp_ft3683g`)
  drivers are kernel modules. They are probed by TWRP through
  `TW_LOAD_VENDOR_MODULES` from the mounted `vendor_dlkm` partition (and from
  the vendor_boot ramdisk via `TW_LOAD_VENDOR_BOOT_MODULES`). If the GUI does
  not come up, check `dmesg`/`recovery.log` for module probe failures first.
* Data decryption needs the vendor KeyMint/Weaver stack. The tree enables
  `TW_INCLUDE_CRYPTO`/metadata FBE and starts `vendor.qseecomd` /
  `vendor.keymint` from `recovery/root/init.recovery.qcom.rc`, but the
  binaries, their libraries and the three VINTF manifests are **not** shipped
  in the repository: `scripts/extract-blobs.sh` copies them out of
  `vendor.img`/`odm.img` into `recovery/root/` (see `blobs/proprietary-files.txt`
  in the repository root). Without that step the build stops with a list of
  missing files.
* `oplusreserve2` (the stock recovery `/cache`) is intentionally not exposed
  as `/cache` to avoid formatting OPlus reserve data.
