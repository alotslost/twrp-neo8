#!/system/bin/sh
# Brings up everything the /data decryption chain needs, in the order the stock
# ROM brings it up, and only then sets crypto.ready.
#
# The stock ROM mounts persist in the first stage. TWRP mounts it much later and
# only at /persist, but the TEE libraries (libDrmFs, used by qseecomd and the
# KeyMint HAL) resolve their storage under /mnt/vendor/persist/data and fall
# back to that path when they cannot read the mount configuration. Starting
# KeyMint before persist exists makes every key operation fail with
# INVALID_KEY_BLOB, so this runs from init and only then starts the services.
#
# The mount is read-write: the KeyMint/Weaver stack keeps its state in
# /mnt/vendor/persist/data and the TEE refuses key operations (INVALID_KEY_BLOB)
# when it cannot update it. The partition was backed up byte for byte before
# this was enabled (原厂分区备份, persist.img, sha256 <redacted>...), and no
# other writer is expected in recovery.
#
# init cannot wait for the by-name link inside an "on init" action (ueventd has
# not created it yet at that point), which is why this is a script.

mkdir -p /mnt/vendor/persist

log() {
    echo "persist-mount: $1" > /dev/kmsg
    echo "persist-mount: $1" >> /tmp/recovery.log 2>/dev/null
}

# wait_service <init.svc name> <tries of 0.1 s>
wait_service() {
    i=0
    while [ $i -lt "$2" ]; do
        [ "$(getprop "init.svc.$1")" = "running" ] && return 0
        i=$((i + 1))
        sleep 0.1
    done
    log "service $1 did not report running"
    return 1
}

# Keep every buffer of the log for the TEE bring-up. The per-tag greps of the
# recovery log cannot tell a failed opener registration from a failed TA load,
# and hlosminkdaemon only reports the former in its own tag.
logcat -b all -v threadtime -r 4096 -n 3 -f /tmp/recovery-full.log 2>/dev/null &

i=0
while [ $i -lt 100 ]; do
    [ -e /dev/block/bootdevice/by-name/persist ] && break
    i=$((i + 1))
    sleep 0.1
done

if [ ! -e /dev/block/bootdevice/by-name/persist ]; then
    log "/dev/block/bootdevice/by-name/persist never appeared"
else
    mount -t ext4 -o rw,barrier=1 /dev/block/bootdevice/by-name/persist /mnt/vendor/persist
    mount -t ext4 -o rw,barrier=1 /dev/block/bootdevice/by-name/persist /persist
    if [ ! -e /mnt/vendor/persist/data ]; then
        log "/mnt/vendor/persist/data is missing"
    fi
fi

# qseecomd serves the TEE's RPMB file service and opens the UFS RPMB well-known
# LUN through /dev/0:0:0:49476. Stock gives that node to system:system 0600
# (vendor/etc/ueventd.rc); recovery's ueventd does not apply the vendor rule, so
# the node stays root:root 0600 and qseecomd (which drops to uid system) gets
# EACCES. Every KeyMint key operation then fails with INVALID_KEY_BLOB (-33)
# because the TA cannot read/write its blob in RPMB.
i=0
while [ $i -lt 50 ] && [ ! -e /dev/0:0:0:49476 ]; do
    i=$((i + 1))
    sleep 0.1
done
chown system system /dev/0:0:0:49476 2>/dev/null
chmod 0600 /dev/0:0:0:49476 2>/dev/null

# The NFC/eSE combo chip of this unit is driven through /dev/tms_nfc and the
# shutdown control in /proc/tmsdev. Stock hands both to uid/gid nfc (1027)
# (init.thn31.nfc.rc); recovery's ueventd leaves them root:root 0600.
chown 1027:1027 /dev/tms_nfc 2>/dev/null
chmod 0660 /dev/tms_nfc 2>/dev/null
chown 1027:1027 /proc/tmsdev/shutdown 2>/dev/null
chmod 0664 /proc/tmsdev/shutdown 2>/dev/null

# The SPSS IPC IRQ node is what the secure element / SPU side of the TEE talks
# through. Stock hands it to system:drmrpc 0660; recovery's ueventd leaves it
# root:root 0600, so the eSE HAL (uid system) cannot open it. init already gave
# /dev/smcinvoke to system:drmrpc, so its numeric group is the drmrpc aid even
# though recovery has no group database to resolve the name from.
i=0
while [ $i -lt 50 ] && [ ! -e /dev/qsee_ipc_irq_spss ]; do
    i=$((i + 1))
    sleep 0.1
done
if [ -e /dev/qsee_ipc_irq_spss ]; then
    gid="$(ls -ln /dev/smcinvoke 2>/dev/null | awk '{print $4}')"
    [ -n "$gid" ] || gid=system
    chown "system:$gid" /dev/qsee_ipc_irq_spss 2>/dev/null
    chmod 0660 /dev/qsee_ipc_irq_spss 2>/dev/null
    log "qsee_ipc_irq_spss handed to system:$gid"
else
    log "/dev/qsee_ipc_irq_spss never appeared"
fi

# TWRP mounts the real vendor partition for a moment while it reads fstab/VINTF.
# The services below load their libraries from the ramdisk copy of /vendor, so
# they must not start while that temporary mount hides it.
i=0
while [ $i -lt 30 ] && grep -q ' /vendor ' /proc/mounts; do
    i=$((i + 1))
    sleep 1
done
grep -q ' /vendor ' /proc/mounts && log "/vendor is still mounted by TWRP; starting anyway"

# The eSE HAL (uid system) loads its TA from the modem partition, and some
# loaders look at /firmware as well. Stock mounts the partition with uid/gid
# 1000 and 0022 masks so the system-owned HAL can traverse and read it.
slot="$(getprop ro.boot.slot_suffix)"
case "$slot" in
    _a|_b) ;;
    a|b) slot="_$slot" ;;
    *) slot="" ;;
esac
modem="/dev/block/bootdevice/by-name/modem${slot}"
mkdir -p /vendor/firmware_mnt /firmware
i=0
while [ $i -lt 100 ] && [ ! -b "$modem" ]; do
    i=$((i + 1))
    sleep 0.1
done
if ! grep -q ' /vendor/firmware_mnt ' /proc/mounts; then
    if mount -t vfat -o ro,uid=1000,gid=1000,fmask=0022,dmask=0022 "$modem" /vendor/firmware_mnt; then
        log "modem mounted at /vendor/firmware_mnt (uid=1000 gid=1000)"
    else
        log "modem mount failed"
    fi
fi
if grep -q ' /vendor/firmware_mnt ' /proc/mounts; then
    entry="$(grep ' /vendor/firmware_mnt ' /proc/mounts | head -n 1)"
    echo "$entry" | grep -q 'uid=1000' || log "modem mount is not owned by uid 1000: $entry"
    echo "$entry" | grep -q 'gid=1000' || log "modem mount is not owned by gid 1000: $entry"
    echo "$entry" | grep -q 'fmask=0022' || log "modem mount has no fmask=0022: $entry"
    if ! grep -q ' /firmware ' /proc/mounts; then
        mount -o bind /vendor/firmware_mnt /firmware || log "bind of /firmware failed"
    fi
fi

# The TMS SE TA (tmsesesvc) is a split image in the modem partition; a missing
# piece makes every GP session open fail with TEEC_OpenSession ret=11.
ese_ta="/vendor/firmware_mnt/image/F2AC60D6-C56F-4C25-8724-1CD66BA01D10"
for ext in mdt b00 b01 b02 b03 b04 b05 b06 b07 b08; do
    if [ ! -r "$ese_ta.$ext" ]; then
        log "eSE TA payload $ese_ta.$ext is missing or unreadable"
    fi
done

# Keymint goes first: keystore2 aborts at boot when it cannot reach the TEE
# keymint instance, and it does not retry.
#
# qseecomd hosts the smcinvoke listener services, and hlosminkdaemon registers
# its TEE-side "opener" server through them, so it has to be up first - stock
# starts qseecomd in class core and the opener on early-boot. The opener is what
# the TEE uses to open the TA images under /vendor/firmware_mnt/image; when its
# registration does not stick, the TMS eSE HAL fails with
# IGPAppClient_openSession ret=11 while KeyMint (which passes the image fd
# itself) keeps working.
#
# Started while qseecomd is still initializing its listener, hlosminkdaemon
# drops its smcinvoke server within milliseconds ("smcinvoke: server_release:
# hlosminkdaemon server terminated") and then rebuilds it on its own a few
# seconds later; stopping and restarting the daemon at that point only added
# ~8 s to every boot. So the teardown is not reacted to at all: keep starting
# minkipcbinder until IMinkServer registers, and restart the daemon only when
# init reports it actually dead.
setprop ctl.start vendor.qseecomd
wait_service vendor.qseecomd 50
setprop ctl.start vendor.minkdaemon
wait_service vendor.minkdaemon 50

# hlosminkdaemon must be serving the ssgtzd socket before minkipcbinder starts:
# the binder service is oneshot and gives up for good when its first connect is
# refused ("[GEnvServiceModule_new] ssgtzd opener is NULL"). The socket file
# exists a few milliseconds before hlosminkdaemon listens on it.
i=0
while [ $i -lt 50 ] && [ ! -S /dev/socket/ssgtzd ]; do
    i=$((i + 1))
    sleep 0.1
done

# Up to 15 attempts x ~2 s: each attempt gets a fresh chance because the daemon
# rebuilds its torn-down server within ~5 s.
i=0
while [ $i -lt 15 ]; do
    setprop ctl.start minkipcbinder-service
    sleep 2
    if dmesg | grep -q "IMinkServer/default in recovery VINTF manifest"; then
        log "minkipcbinder registered IMinkServer (attempt $i)"
        break
    fi
    if [ "$(getprop init.svc.vendor.minkdaemon)" != "running" ]; then
        log "hlosminkdaemon exited; restarting it (attempt $i)"
        setprop ctl.stop minkipcbinder-service
        setprop ctl.start vendor.minkdaemon
        wait_service vendor.minkdaemon 50
        j=0
        while [ $j -lt 50 ] && [ ! -S /dev/socket/ssgtzd ]; do
            j=$((j + 1))
            sleep 0.1
        done
    else
        setprop ctl.stop minkipcbinder-service
    fi
    i=$((i + 1))
done
if ! dmesg | grep -q "IMinkServer/default in recovery VINTF manifest"; then
    log "minkipcbinder never registered IMinkServer"
fi
setprop ctl.start vendor.keymint
wait_service vendor.keymint 50

# Credential / eSE chain, in stock order: gatekeeper, then the NFC HAL and the
# OPlus NFC AIDL service (the eSE lives inside the NFC chip), then the eID
# service (it owns the eSE power state through the QTI eSE power manager), then
# the eSE HAL, OMAPI and Weaver. The services are stopped first so that anything
# TWRP's own rc already started (se_omapi on late-init) cannot race with this
# ordered start.
for svc in vendor.gatekeeper_default vendor.nfc oplusnfc_aidl_hal_service eid-1-0 vendor.secure_element se_omapi vendor.weaver_tms vendor.strongbox; do
    setprop ctl.stop $svc
done

setprop ctl.start vendor.gatekeeper_default
wait_service vendor.gatekeeper_default 50

setprop ctl.start vendor.nfc
wait_service vendor.nfc 50

setprop ctl.start oplusnfc_aidl_hal_service
wait_service oplusnfc_aidl_hal_service 50

setprop ctl.start eid-1-0
wait_service eid-1-0 50
sleep 3

setprop ctl.start vendor.secure_element
wait_service vendor.secure_element 50
sleep 2

setprop ctl.start se_omapi
wait_service se_omapi 50
sleep 2

setprop ctl.start vendor.weaver_tms
wait_service vendor.weaver_tms 50

# StrongBox only adds a Keystore2 security level; it does not block /data.
setprop ctl.start vendor.strongbox

# Give the HALs a moment to register before anything tries to unwrap a key.
i=0
while [ $i -lt 100 ]; do
    km="$(getprop init.svc.vendor.keymint)"
    ks="$(getprop init.svc.keystore2)"
    [ "$km" = "running" ] && [ "$ks" = "running" ] && break
    i=$((i + 1))
    sleep 0.1
done
setprop crypto.ready 1

# The NFC HAL started above before TWRP had mounted /data, so it could not find
# its firmware and eSE COS files under /data/vendor/nfc and skipped the whole
# chip bring-up ("FW version from device = 0x0"), which leaves the eSE unpowered.
# TWRP mounts /data after its own metadata decryption, roughly 30 s into the
# boot, so bring the stack back up once /data is there.
i=0
while [ $i -lt 180 ] && ! grep -q ' /data ' /proc/mounts; do
    i=$((i + 1))
    sleep 0.5
done
if grep -q ' /data ' /proc/mounts; then
    log "/data is mounted; restarting the NFC/eSE chain for the chip bring-up"
    for svc in vendor.nfc oplusnfc_aidl_hal_service eid-1-0 vendor.secure_element se_omapi vendor.weaver_tms; do
        setprop ctl.stop $svc
    done
    setprop ctl.start vendor.nfc
    wait_service vendor.nfc 50
    sleep 3
    setprop ctl.start oplusnfc_aidl_hal_service
    wait_service oplusnfc_aidl_hal_service 50
    setprop ctl.start eid-1-0
    wait_service eid-1-0 50
    sleep 3
    setprop ctl.start vendor.secure_element
    wait_service vendor.secure_element 50
    sleep 2
    setprop ctl.start se_omapi
    wait_service se_omapi 50
    sleep 2
    setprop ctl.start vendor.weaver_tms
    wait_service vendor.weaver_tms 50
else
    log "/data is not mounted; the NFC HAL stays without its chip bring-up"
fi
