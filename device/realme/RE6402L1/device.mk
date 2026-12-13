#
# Product configuration for realme Neo8 (RMX8899 / RE6402L1) TWRP.
#

DEVICE_PATH := device/realme/RE6402L1

PRODUCT_PLATFORM := canoe

# ro.product.first_api_level=36 in the retail system build.prop.
PRODUCT_SHIPPING_API_LEVEL := 36

# The device ships dynamic partitions inside "super" and uses Virtual A/B
# (lpdump: metadata version 10.2, header flag "virtual_ab_device").
PRODUCT_USE_DYNAMIC_PARTITIONS := true
PRODUCT_VIRTUAL_AB_OTA := true
PRODUCT_VIRTUAL_AB_COMPRESSION_METHOD := gz

PRODUCT_SOONG_NAMESPACES += $(DEVICE_PATH)

# super / logical partition tooling and a usable shell inside recovery.
PRODUCT_PACKAGES += \
    fastbootd \
    lpdump \
    lpflash \
    sload_f2fs \
    fsck.f2fs \
    ip

PRODUCT_PROPERTY_OVERRIDES += \
    persist.sys.fuse.passthrough.enable=true

# Everything below device/recovery/root is copied into the recovery ramdisk
# by the platform build (recovery_root_private); nothing has to be listed
# here explicitly.
