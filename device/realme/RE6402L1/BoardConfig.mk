#
# Board configuration for realme Neo8 (RMX8899 / RE6402L1)
#
# Platform : Qualcomm SM8845 (canoe / "Alor" MTP board, 4K page GKI)
# System   : Android 17 (SDK 37), vendor Android 16 (SDK 36)
# Kernel   : 6.12.69-android16-6-g5fd39602326e-ab16372235-4k
# Boot mode: A/B + dynamic partitions (super, qti_dynamic_partitions group),
#            recovery lives in its own ramdisk-only partition (no kernel).
#
# Every numeric/board value below is taken from the retail OTA payload
# (RMX8899_11.C.15_1150_202611051832) - see README.md for the evidence table.
#

DEVICE_PATH := device/realme/RE6402L1

# ---------------------------------------------------------------------------
# Platform / architecture
# ---------------------------------------------------------------------------
TARGET_ARCH := arm64
TARGET_ARCH_VARIANT := armv8-a
TARGET_CPU_ABI := arm64-v8a
TARGET_CPU_VARIANT := generic
TARGET_CPU_VARIANT_RUNTIME := generic

# ro.board.platform=canoe (vendor/build.prop); boot CPU target in the
# vendor_boot DTBs matches the canoe/alor family.
TARGET_BOARD_PLATFORM := canoe
TARGET_BOOTLOADER_BOARD_NAME := canoe
TARGET_NO_BOOTLOADER := true
TARGET_USES_UEFI := true
TARGET_USES_HARDWARE_QCOM := true
QCOM_BOARD_PLATFORMS += canoe

# ro.product.first_api_level=36
BOARD_SHIPPING_API_LEVEL := 36
ENABLE_CPUSETS := true
ENABLE_SCHEDBOOST := true

ALLOW_MISSING_DEPENDENCIES := true
BUILD_BROKEN_DUP_RULES := true
# system.prop overrides ro.build.version.release / ro.build.version.security_patch,
# which the build already writes into the same prop.default; post_process_props
# rejects that unless duplicate assignments are allowed. init takes the later
# entry (see the comment in system.prop).
BUILD_BROKEN_DUP_SYSPROP := true

# ---------------------------------------------------------------------------
# Kernel / boot image
# ---------------------------------------------------------------------------
# boot.img is header v4, 4K pages, kernel only (42,101,248 byte Image, no
# ramdisk). The device tree is kept out of boot and lives in vendor_boot.
TARGET_KERNEL_ARCH := arm64
TARGET_KERNEL_HEADER_ARCH := arm64
BOARD_KERNEL_IMAGE_NAME := Image
BOARD_BOOT_HEADER_VERSION := 4
BOARD_KERNEL_PAGESIZE := 4096
TARGET_PREBUILT_KERNEL := $(DEVICE_PATH)/prebuilt/kernel
BOARD_KERNEL_CMDLINE := androidboot.selinux=permissive

# GKI device: the stock kernel stays in boot, TWRP only replaces the ramdisk
# of the recovery partition (recovery.img is ramdisk-only, header v4).
BOARD_USES_GENERIC_KERNEL_IMAGE := true
BOARD_EXCLUDE_KERNEL_FROM_RECOVERY_IMAGE := true
BOARD_USES_RECOVERY_AS_BOOT := false

# vendor_boot's vendor ramdisk and our recovery ramdisk are LZ4 (legacy frame).
BOARD_RAMDISK_USE_LZ4 := true

BOARD_MKBOOTIMG_ARGS += --header_version $(BOARD_BOOT_HEADER_VERSION)
BOARD_MKBOOTIMG_ARGS += --pagesize $(BOARD_KERNEL_PAGESIZE)
BOARD_RECOVERY_MKBOOTIMG_ARGS := $(BOARD_MKBOOTIMG_ARGS)
# 设备 bootloader 会比对镜像头里的 os_version / os_patch_level（anti-rollback），
# 用比设备固件更高的值，避免被当成降级镜像直接踢回 fastboot。
BOARD_RECOVERY_MKBOOTIMG_ARGS += --os_version 99.87.36
BOARD_RECOVERY_MKBOOTIMG_ARGS += --os_patch_level 2099-12

# ---------------------------------------------------------------------------
# A/B + dynamic partitions
# ---------------------------------------------------------------------------
AB_OTA_UPDATER := true
BOARD_RECOVERY_NEEDS_BOOTLOADER_CONTROL := true

# 原厂 recovery.img 带 AVB footer：SHA256_RSA4096、Rollback Index 1、Location 0。
# 不生成 footer 时镜像结构与原厂不一致，按原厂参数补齐。
BOARD_AVB_ENABLE := true
BOARD_AVB_ALGORITHM := SHA256_RSA4096
BOARD_AVB_KEY_PATH := external/avb/test/data/testkey_rsa4096.pem
BOARD_AVB_RECOVERY_KEY_PATH := $(BOARD_AVB_KEY_PATH)
BOARD_AVB_RECOVERY_ALGORITHM := $(BOARD_AVB_ALGORITHM)
BOARD_AVB_RECOVERY_ROLLBACK_INDEX := 1
BOARD_AVB_RECOVERY_ROLLBACK_INDEX_LOCATION := 0
BOARD_VBMETAIMAGE_PARTITION_SIZE := 65536
TARGET_NO_RECOVERY := false
TARGET_OTA_ASSERT_DEVICE := RE6402L1

# ro.vendor.build.ab_ota_partitions of the retail firmware.
AB_OTA_PARTITIONS += \
    abl \
    aop \
    aop_config \
    bluetooth \
    boot \
    cpucp \
    cpucp_dtb \
    dcp \
    devcfg \
    dsp \
    dtbo \
    engineering_cdt \
    featenabler \
    hyp \
    hyp_ac_config \
    imagefv \
    init_boot \
    keymaster \
    modem \
    multiimgoem \
    multiimgqti \
    my_bigball \
    my_carrier \
    my_company \
    my_engineering \
    my_heytap \
    my_manifest \
    my_preload \
    my_product \
    my_region \
    my_stock \
    odm \
    oplus_sec \
    pdp \
    pdp_cdb \
    product \
    pvmfw \
    qtvm_dtbo \
    qupfw \
    recovery \
    secretkeeper \
    shrm \
    soccp \
    soccp_dcd \
    soccp_debug \
    splash \
    spuservice \
    system \
    system_dlkm \
    system_ext \
    tme_config \
    tme_fw \
    tme_seq_patch \
    tz \
    tz_ac_config \
    tz_qti_config \
    uefi \
    uefisecapp \
    vbmeta \
    vbmeta_system \
    vbmeta_vendor \
    vendor \
    vendor_boot \
    vendor_dlkm \
    vm-bootsys \
    xbl \
    xbl_ac_config \
    xbl_config \
    xbl_ramdump

# Partition sizes = exact image sizes from the OTA payload manifest
# (payload_partitions[*].size). They are not GPT capacities.
BOARD_BOOTIMAGE_PARTITION_SIZE := 100663296
BOARD_INIT_BOOT_IMAGE_PARTITION_SIZE := 8388608
BOARD_VENDOR_BOOTIMAGE_PARTITION_SIZE := 100663296
BOARD_RECOVERYIMAGE_PARTITION_SIZE := 104857600
BOARD_DTBOIMG_PARTITION_SIZE := 25165824

# lpdump (slot 0): super ends at sector 35,789,016; the whole block device is
# 36,700,160 sectors * 512 = 18,790,481,920 bytes. The LP group keeps the
# usual 10 MiB metadata margin, which is the only value not directly readable
# from the OTA payload.
BOARD_SUPER_PARTITION_SIZE := 18790481920
BOARD_SUPER_PARTITION_GROUPS := qti_dynamic_partitions
BOARD_QTI_DYNAMIC_PARTITIONS_SIZE := 18779996160
BOARD_QTI_DYNAMIC_PARTITIONS_PARTITION_LIST := \
    system \
    system_ext \
    system_dlkm \
    product \
    vendor \
    vendor_dlkm \
    odm \
    my_product \
    my_engineering \
    my_company \
    my_carrier \
    my_region \
    my_heytap \
    my_stock \
    my_preload \
    my_bigball \
    my_manifest

# Every logical image in the payload is EROFS (magic 0xE0F5E1E2 at 1024).
BOARD_SYSTEMIMAGE_FILE_SYSTEM_TYPE := erofs
BOARD_SYSTEM_EXTIMAGE_FILE_SYSTEM_TYPE := erofs
BOARD_SYSTEM_DLKMIMAGE_FILE_SYSTEM_TYPE := erofs
BOARD_PRODUCTIMAGE_FILE_SYSTEM_TYPE := erofs
BOARD_VENDORIMAGE_FILE_SYSTEM_TYPE := erofs
BOARD_VENDOR_DLKMIMAGE_FILE_SYSTEM_TYPE := erofs
BOARD_ODMIMAGE_FILE_SYSTEM_TYPE := erofs
BOARD_USES_VENDOR_DLKMIMAGE := true

TARGET_COPY_OUT_SYSTEM := system
TARGET_COPY_OUT_SYSTEM_EXT := system_ext
TARGET_COPY_OUT_SYSTEM_DLKM := system_dlkm
TARGET_COPY_OUT_PRODUCT := product
TARGET_COPY_OUT_VENDOR := vendor
TARGET_COPY_OUT_VENDOR_DLKM := vendor_dlkm
TARGET_COPY_OUT_ODM := odm

# vendor_boot/first_stage_ramdisk/fstab.qcom and the stock recovery fstab:
# /metadata and /data are F2FS, /misc is a raw emmc partition.
BOARD_USERDATAIMAGE_FILE_SYSTEM_TYPE := f2fs
BOARD_METADATAIMAGE_FILE_SYSTEM_TYPE := f2fs
TARGET_USERIMAGES_USE_F2FS := true
TARGET_USERIMAGES_USE_EXT4 := true
TARGET_USES_MKE2FS := true
BOARD_HAS_LARGE_FILESYSTEM := true

# ---------------------------------------------------------------------------
# Recovery / TWRP
# ---------------------------------------------------------------------------
TARGET_RECOVERY_FSTAB := $(DEVICE_PATH)/recovery.fstab
TARGET_RECOVERY_PIXEL_FORMAT := RGBX_8888
TARGET_RECOVERY_QCOM_RTC_FIX := true
TARGET_SYSTEM_PROP += $(DEVICE_PATH)/system.prop
RECOVERY_SDCARD_ON_DATA := true
BOARD_HAS_NO_SELECT_BUTTON := true

# FBE / metadata encryption (fscrypt policy 2, keydirectory on /metadata).
BOARD_USES_METADATA_PARTITION := true
TW_INCLUDE_CRYPTO := true
TW_INCLUDE_CRYPTO_FBE := true
TW_INCLUDE_FBE_METADATA_DECRYPT := true
TW_USE_FSCRYPT_POLICY := 2
# The QTI keymint TA must have its Mink file service, the gatekeeper and the
# TMS weaver/strongbox instances up before the first key operation, so TWRP
# must not run its automatic decryption attempt at boot; the user triggers it
# from the UI once crypto.ready is set by persist-mount.sh.
BOARD_USES_QCOM_FBE_DECRYPTION := true
TW_NO_AUTO_DECRYPT := true
# The TMS StrongBox HAL reaches the eSE through OMAPI
# (android.se.omapi.ISecureElementService) and logs
# "OmapiTransport: Failed to start omapiSeService null" when the service is
# missing. TW_INCLUDE_OMAPI links the two AIDL interface libraries into the
# recovery binary; the service itself is TWRP's own se_omapi (external/se_omapi,
# packaged in device.mk) backed by the TMS eSE HAL of this firmware.
TW_INCLUDE_OMAPI := true
# eSE applet AID (ASCII "com.nxp.security") of the OPlus/TMS secure element.
TW_OMAPI_UUID := 636F6D2E6E78702E7365637572697479

# onekeymint builds its HAL environment from three properties and refuses to
# start when one of them is empty ("failed to match patchlevel regex"). The
# build writes ro.vendor.build.security_patch=$(VENDOR_SECURITY_PATCH) into
# ADDITIONAL_VENDOR_PROPERTIES, which TWRP also puts into the ramdisk's
# prop.default; VENDOR_SECURITY_PATCH is undefined in the TWRP tree, so the
# ramdisk would ship an empty vendor patch level. The other two properties
# (ro.build.version.release / ro.build.version.security_patch) are overridden
# in system.prop.
VENDOR_SECURITY_PATCH := 2026-11-01

# The FBE2 patch of system/vold switches the KeyMint environment to the values
# of the installed OS with /system/bin/resetprop (so the hardware-backed keys
# stay usable after the installed ROM is updated).
TW_INCLUDE_RESETPROP := true

# Panel: 1272x2772 AMOLED, 120 Hz timing set 0 (dtbo AE106/AE174 panels),
# ro.sf.lcd_density=560. Backlight node comes from init.recovery.qcom.rc.
TARGET_SCREEN_WIDTH := 1272
TARGET_SCREEN_HEIGHT := 2772
TARGET_SCREEN_DENSITY := 560
TW_THEME := portrait_hdpi
TW_FRAMERATE := 120
TW_BRIGHTNESS_PATH := "/sys/class/backlight/panel0-backlight/brightness"
TW_MAX_BRIGHTNESS := 4095
TW_DEFAULT_BRIGHTNESS := 1600
TW_SCREEN_BLANK_ON_BOOT := false
TW_NO_SCREEN_TIMEOUT := true

# Modules that TWRP must probe itself (display + FocalTech FT3683G touch +
# QCA wcn7750 WiFi). They exist in vendor_dlkm (mounted by TWRP) and in the
# vendor_boot ramdisk. The wlan driver of this device is icnss2 +
# qca_cld3_wcn7750 (cnss2 is for the older WCN6xxx parts and probes with
# -ENODEV here); libmodprobe loads the rest of the chain from modules.dep.
TW_LOAD_VENDOR_MODULES := "msm_drm.ko msm_ext_display.ko drm_display_helper.ko panel_event_notifier.ko st_fts.ko oplus_bsp_tp_common.ko oplus_bsp_tp_custom.ko oplus_bsp_tp_notify.ko oplus_bsp_tp_focal_common.ko oplus_bsp_tp_ft3683g.ko oplus_ft3683g.ko cfg80211.ko cnss_utils.ko cnss_prealloc.ko cnss_plat_ipc_qmi_svc.ko cnss_nl.ko icnss2.ko qca_cld3_wcn7750.ko"
TW_LOAD_VENDOR_BOOT_MODULES := true

# WiFi: TWRP's WiFi page (gui2/backend/twrp_wifi_backend.cpp) drives
# wpa_supplicant through wpa_cli and needs dhcpcd/ttyd, which the TWRP
# prebuilts add when TW_INCLUDE_WIFI is set. wpa_supplicant/wpa_cli and the
# WiFi configuration come from the firmware (blobs/proprietary-files.txt); the
# service itself is defined in init.recovery.qcom.rc.
TW_INCLUDE_WIFI := true

TW_DEVICE_VERSION := RE6402L1
TW_DEFAULT_LANGUAGE := zh_CN
TW_EXTRA_LANGUAGES := true
TW_DEFAULT_TIMEZONE := "Asia/Shanghai"
TW_STATUS_ICONS_ALIGN := center

TW_INCLUDE_FASTBOOTD := true
TW_INCLUDE_LPDUMP := true
TW_INCLUDE_LPTOOLS := true
TW_ENABLE_ALL_PARTITION_TOOLS := true
TW_ENABLE_FS_COMPRESSION := true
TW_INCLUDE_FUSE_EXFAT := true
TW_INCLUDE_FUSE_NTFS := true
TW_INCLUDE_NTFS_3G := true
TW_INCLUDE_7ZA := true
TW_INCLUDE_REPACKTOOLS := true
TW_USE_DMCTL := true
TW_USE_TOOLBOX := true
TW_HAS_MTP := true

# Only our recovery.fstab is used: without this TWRP does a second pass with
# the vendor fstab, which replaces the /data and /metadata entries.
TW_SKIP_ADDITIONAL_FSTAB := true

# Keep recovery logging available for bring-up.
TARGET_USES_LOGD := true
TWRP_INCLUDE_LOGCAT := true
TARGET_RECOVERY_DEVICE_MODULES += debuggerd strace ip
RECOVERY_BINARY_SOURCE_FILES += $(TARGET_OUT_EXECUTABLES)/debuggerd
RECOVERY_BINARY_SOURCE_FILES += $(TARGET_OUT_EXECUTABLES)/strace
RECOVERY_BINARY_SOURCE_FILES += $(TARGET_OUT_EXECUTABLES)/ip

include vendor/twrp/config/BoardConfigTWRP.mk
