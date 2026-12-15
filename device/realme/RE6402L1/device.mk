#
# Product configuration for realme Neo8 (RMX8899 / RE6402L1) TWRP.
#

DEVICE_PATH := device/realme/RE6402L1

PRODUCT_PLATFORM := canoe

# ro.product.first_api_level=36 in the retail system build.prop.
PRODUCT_SHIPPING_API_LEVEL := 36

# The stock kernel is a 4K-page GKI build ("...-ab16372235-4k",
# ro.boot.hardware.cpu.pagesize=4096). For arm64 with API level 36 the build
# would otherwise assume 16K and reject TWRP's 4K-aligned prebuilts (dhcpcd).
PRODUCT_MAX_PAGE_SIZE_SUPPORTED := 4096

# The device ships dynamic partitions inside "super" and uses Virtual A/B
# (lpdump: metadata version 10.2, header flag "virtual_ab_device").
PRODUCT_USE_DYNAMIC_PARTITIONS := true
PRODUCT_VIRTUAL_AB_OTA := true
PRODUCT_VIRTUAL_AB_COMPRESSION_METHOD := gz

PRODUCT_SOONG_NAMESPACES += $(DEVICE_PATH)
# external/libmicrohttpd 与 external/lptools 的 Android.bp 没有 soong_namespace，
# 直接加到这里就不需要改上游源码（省掉两个补丁）。
PRODUCT_SOONG_NAMESPACES += external/libmicrohttpd external/lptools

# super / logical partition tooling and a usable shell inside recovery.
PRODUCT_PACKAGES += \
    fastbootd \
    lpdump \
    lpflash \
    sload_f2fs \
    fsck.f2fs \
    ip

PRODUCT_PACKAGES += \
    wifi_sta_start.recovery

PRODUCT_PROPERTY_OVERRIDES += \
    persist.sys.fuse.passthrough.enable=true

# KeyMint's HAL environment: ro.build.version.release and
# ro.build.version.security_patch come from system.prop, the vendor patch level
# from VENDOR_SECURITY_PATCH in BoardConfig.mk.

# Everything below device/recovery/root is copied into the recovery ramdisk
# by the platform build (recovery_root_private); nothing has to be listed
# here explicitly.
