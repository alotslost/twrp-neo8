#!/system/bin/sh
# Brings the WCN7750 WLAN up so TWRP's WiFi page finds wlan0.
#
# Recovery misses three things the stock ROM does:
#   1. init.vendor.wlan.rc writes 1 to /sys/kernel/icnss/wpss_boot on early-boot.
#      That write is what actually boots the WPSS remote processor; without it
#      icnss2 stays at "fwstatus_not_ready" and remoteproc0 stays offline.
#   2. The wlan driver is a vendor_dlkm module, and neither vendor_dlkm nor
#      system_dlkm is mounted in recovery, while modules.dep only carries the
#      stock absolute paths (/vendor/lib/modules, /system/lib/modules).
#   3. cnss-daemon serves the board data file (BDF) and the regulatory database
#      to the driver over QMI. Without it icnss2 reports
#      "regdb_loadfail : bdf_loadfail" and wlan0 never appears.
#
# The WPSS firmware and the BDF live in the modem partition, which
# persist-mount.sh mounts at /vendor/firmware_mnt, so wait for that mount first.

LOG=/tmp/wifi-loader.log
exec >>"$LOG" 2>&1

log() {
    echo "wifi-loader: $1"
    echo "wifi-loader: $1" >> /tmp/recovery.log 2>/dev/null
}

# TWRP's WiFi page drives wpa_supplicant through wpa_cli -i wlan0
# -p /tmp/recovery/sockets. wpa_supplicant drops to uid wifi (1010) before it
# binds the control socket, so the directory has to exist and belong to wifi;
# a root-owned directory fails with EACCES.
mkdir -p /tmp/recovery/sockets
chmod 0755 /tmp/recovery
chown 1010:1010 /tmp/recovery/sockets 2>/dev/null
chmod 0770 /tmp/recovery/sockets

# ---- 1. modem partition -----------------------------------------------------
i=0
while [ $i -lt 120 ] && ! grep -q ' /vendor/firmware_mnt ' /proc/mounts; do
    i=$((i + 1))
    sleep 1
done
if grep -q ' /vendor/firmware_mnt ' /proc/mounts; then
    log "modem partition is mounted"
else
    log "modem partition is not mounted; the WPSS firmware will be missing"
fi

# ---- 2. dlkm partitions -----------------------------------------------------
mount_dlkm() {
    point="$1"
    name="${point#/}"
    grep -q " $point " /proc/mounts && return 0
    mkdir -p "$point"
    for block in \
        "/dev/block/mapper/${name}_a" \
        "/dev/block/bootdevice/by-name/${name}_a" \
        "/dev/block/mapper/${name}"; do
        [ -e "$block" ] || continue
        for fstype in erofs ext4; do
            if mount -t "$fstype" -o ro "$block" "$point" 2>/dev/null; then
                log "mounted $point ($fstype)"
                return 0
            fi
        done
    done
    log "unable to mount $point"
    return 1
}

mount_dlkm /vendor_dlkm
mount_dlkm /system_dlkm

# ---- 3. modules -------------------------------------------------------------
module_loaded() {
    name="$(echo "${1%.ko}" | tr '-' '_')"
    grep -q "^$name " /proc/modules
}

find_module() {
    base="$(basename "$1")"
    for dir in \
        /vendor_dlkm/lib/modules \
        /system_dlkm/lib/modules \
        /vendor/lib/modules \
        /lib/modules; do
        [ -f "$dir/$base" ] && {
            echo "$dir/$base"
            return 0
        }
    done
    return 1
}

dependency_line() {
    base="$(basename "$1")"
    for depfile in \
        /vendor_dlkm/lib/modules/modules.dep \
        /system_dlkm/lib/modules/modules.dep \
        /lib/modules/modules.dep; do
        [ -f "$depfile" ] || continue
        line="$(grep "/$base:" "$depfile" 2>/dev/null | head -n 1)"
        [ -n "$line" ] && {
            echo "${line#*:}"
            return 0
        }
    done
    return 1
}

load_module() {
    base="$(basename "$1")"
    module_loaded "$base" && return 0
    [ -e "/tmp/wifi-seen/$base" ] && return 0
    : > "/tmp/wifi-seen/$base"

    for dep in $(dependency_line "$base"); do
        load_module "$dep"
    done

    module_loaded "$base" && return 0
    path="$(find_module "$base")" || {
        log "missing module: $base"
        return 1
    }
    if insmod "$path" 2>>"$LOG"; then
        log "loaded $base"
        return 0
    fi
    module_loaded "$base" && return 0
    log "failed to load $path"
    return 1
}

rm -rf /tmp/wifi-seen
mkdir -p /tmp/wifi-seen

# The WPSS side first, in stock order: the QMI platform service, then icnss2.
load_module cnss_plat_ipc_qmi_svc.ko
load_module icnss2.ko

# ---- 3b. BDF / regulatory database ------------------------------------------
# icnss2 fetches "wcn7750/bdwlan.elf" and "wcn7750/regdb.bin" through
# firmware_request_nowarn, whose sysfs fallback is handled by ueventd with the
# AOSP search list (/etc/firmware, /odm/firmware, /vendor/firmware,
# /firmware/image). The WPSS firmware and the regulatory database live in the
# modem partition and are found under /firmware/image/, but the board data file
# only exists under /odm/etc/wifi/wcn7750/ (plus the per-unit calibration copy
# in /mnt/vendor/persist/copy/wcn7750/), which is NOT in that list - so the BDF
# load fails with ENOENT and the WLAN firmware never reports ready. Copy both
# files to /etc/firmware/ (first entry of the search list, on the writable
# rootfs) before the driver loads.
mkdir -p /etc/firmware/wcn7750
for f in bdwlan.elf regdb.bin; do
    if [ ! -f "/etc/firmware/wcn7750/$f" ]; then
        cp "/odm/etc/wifi/wcn7750/$f" "/etc/firmware/wcn7750/$f" 2>/dev/null \
            || log "unable to stage /etc/firmware/wcn7750/$f"
    fi
done

# The wlan driver also fetches "wlan/WCNSS_qcom_cfg.ini" through the firmware
# loader when the HAL writes the OPlus /dev/wlan switch. Stock resolves it
# through odm's firmware dir; recovery only searches the AOSP list, so stage
# the vendor copy under /etc/firmware/wlan/ as well.
mkdir -p /etc/firmware/wlan
if [ ! -f /etc/firmware/wlan/WCNSS_qcom_cfg.ini ]; then
    cp /vendor/etc/wifi/wcn7750/WCNSS_qcom_cfg.ini \
       /etc/firmware/wlan/WCNSS_qcom_cfg.ini 2>/dev/null \
        || log "unable to stage /etc/firmware/wlan/WCNSS_qcom_cfg.ini"
fi

# ---- 4. WPSS ----------------------------------------------------------------
# Stock: /vendor/etc/init/init.vendor.wlan.rc, "on early-boot".
if [ -e /sys/kernel/icnss/wlan_en_delay ]; then
    echo 1000 > /sys/kernel/icnss/wlan_en_delay 2>/dev/null
fi
if [ -e /sys/kernel/icnss/wpss_boot ]; then
    if echo 1 > /sys/kernel/icnss/wpss_boot 2>/dev/null; then
        log "requested WPSS boot through /sys/kernel/icnss/wpss_boot"
    else
        log "failed to request WPSS boot"
    fi
else
    log "/sys/kernel/icnss/wpss_boot not found"
fi

ready_node=
for node in \
    /sys/kernel/icnss/firmware_ready \
    /sys/bus/platform/drivers/icnss2/firmware_ready; do
    [ -e "$node" ] && {
        ready_node="$node"
        break
    }
done

if [ -z "$ready_node" ]; then
    log "no firmware_ready node; continuing"
else
    value="$(cat "$ready_node" 2>/dev/null)"
    i=0
    while [ $i -lt 15 ]; do
        case "$value" in
            *not_ready*) ;;
            *) log "WPSS firmware ready after ${i}s: $value"; break ;;
        esac
        i=$((i + 1))
        sleep 1
        value="$(cat "$ready_node" 2>/dev/null)"
    done
    case "$value" in
        *not_ready*) log "WPSS firmware still not ready after 15s: $value" ;;
    esac
fi

# The shell recursion above silently loses some insmod results on this
# toybox/mksh combination, so the full wlan driver closure is loaded with
# modprobe, which walks modules.dep itself (verified: qca_cld3_wcn7750 +
# ipam + gsim + cfg80211 all land in lsmod). modules.dep carries the stock
# absolute paths (/vendor/lib/modules/...), so the symlink map is required.
# ln -sfn cannot replace an already-existing plain directory (it would nest
# the link inside it), so clear any leftovers first - verified on device.
mkdir -p /vendor/lib /system/lib
rm -rf /vendor/lib/modules /system/lib/modules
ln -sfn /vendor_dlkm/lib/modules /vendor/lib/modules
ln -sfn /system_dlkm/lib/modules /system/lib/modules
if ! modprobe -d /vendor_dlkm/lib/modules qca_cld3_wcn7750 2>>"$LOG"; then
    log "modprobe qca_cld3_wcn7750 failed; trying insmod fallback"
    load_module qca_cld3_wcn7750.ko
fi

# The HAL (uid wifi = 1010) needs /dev/wlan to turn the radio on; the driver
# creates it root-only.
[ -e /dev/wlan ] && {
    chown 1010:1010 /dev/wlan
    chmod 0660 /dev/wlan
}

# ---- 5. cnss-daemon (BDF + regulatory database) ------------------------------
if toybox pidof cnss-daemon > /dev/null 2>&1; then
    log "cnss-daemon already running"
elif [ -x /vendor/bin/cnss-daemon ]; then
    LD_LIBRARY_PATH=/vendor/lib64:/system/lib64 \
        /vendor/bin/cnss-daemon -n -l >> "$LOG" 2>&1 &
    sleep 2
    if toybox pidof cnss-daemon > /dev/null 2>&1; then
        log "cnss-daemon running"
    else
        log "cnss-daemon did not stay running"
    fi
else
    log "missing /vendor/bin/cnss-daemon"
fi

# ---- 6. wifi HAL (STA trigger) ----------------------------------------------
# The wifi HAL is what stock uses to turn the radio on: its binder threads write
# the OPlus /dev/wlan switch ("Wifi Turning On from UI"), which is the only known
# path into wlan_hdd_state_ctrl_param_write that ends with a registered wlan0.
# The HAL is a lazy AIDL service started by init; the trigger itself is done by
# poking the IWifi interface with `service call` after it has registered.
if [ -x /vendor/bin/hw/android.hardware.wifi-service ]; then
    setprop ctl.start wifi-hal
    i=0
    while [ $i -lt 50 ]; do
        [ "$(getprop init.svc.wifi-hal)" = "running" ] && break
        i=$((i + 1))
        sleep 0.1
    done
    # Poke the HAL through the minimal binder client: IWifi::start() is what
    # stock uses to turn the radio on (the framework's WifiService calls it,
    # and cnd adds a second write to the OPlus /dev/wlan switch).
    /system/bin/wifi_sta_start 2>&1 | while read line; do log "wifi_sta_start: $line"; done
else
    log "missing wifi HAL binary; wlan0 will not be triggered"
fi

# ---- 7. wait for the STA netdev ---------------------------------------------
# A cold WPSS boot takes around 30 s before the driver registers the netdev, so
# a short timeout reports a failure that does not exist.
i=0
while [ $i -lt 45 ]; do
    if [ -e /sys/class/net/wlan0 ]; then
        # Recovery has no `ip` applet; ifconfig is the toybox one. Bring the
        # interface up before wpa_supplicant opens it (it stays DOWN otherwise).
        if /system/bin/ifconfig wlan0 up 2>>"$LOG"; then
            log "wlan0 is up"
        else
            log "ifconfig wlan0 up failed"
        fi
        log "wlan0 ready after ${i}s"

        # Start supplicant automatically so TWRP's WiFi page finds
        # init.svc.wpa_supplicant=running and the control socket ready on a
        # cold boot, without any manual ctl.start.
        if [ "$(getprop init.svc.wpa_supplicant)" != "running" ]; then
            setprop ctl.start wpa_supplicant
        fi
        j=0
        while [ $j -lt 50 ]; do
            if [ "$(getprop init.svc.wpa_supplicant)" = "running" ] &&
               [ -S /tmp/recovery/sockets/wlan0 ]; then
                break
            fi
            j=$((j + 1))
            sleep 0.1
        done
        if [ "$(getprop init.svc.wpa_supplicant)" = "running" ]; then
            log "wpa_supplicant running; control socket after $((j * 100))ms"
        else
            log "wpa_supplicant did not stay running (state=$(getprop init.svc.wpa_supplicant))"
        fi
        exit 0
    fi
    i=$((i + 1))
    sleep 1
done

log "wlan0 did not appear after 45s"
if [ -n "$ready_node" ]; then
    log "firmware_ready: $(cat "$ready_node" 2>/dev/null)"
fi
exit 1
