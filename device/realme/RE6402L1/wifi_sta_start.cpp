// Minimal IWifi/default client for the recovery ramdisk of realme Neo8
// (RMX8899 / RE6402L1).
//
// The wifi HAL is a lazy AIDL service; on this device nothing registers wlan0
// until a client runs the sequence stock uses: IWifi.start(), getChipIds(),
// getChip(), IWifiChip.getAvailableModes(), configureChip() and
// createStaIface() (the framework's WifiService does this). TWRP has no
// generated AIDL stubs, so this drives the HAL over raw binder transacts. The
// HAL is NDK-backend, hence every reply starts with an int32 exception code
// that must be skipped before reading the return value.
// Transaction codes follow declaration order in the aidl_api v3 files:
//   IWifi:      getChip=1, getChipIds=2, isStarted=3, start=5, stop=6
//   IWifiChip:  configureChip=1, ..., createStaIface=7, ..., getAvailableModes=13
// The returned IWifiChip/IWifiStaIface binders are held until wlan0 shows up:
// some HAL implementations tie the iface lifetime to the returned binder, and
// this process is what keeps them alive while the driver registers the netdev.

#include <android-base/logging.h>
#include <binder/IBinder.h>
#include <binder/Parcel.h>
#include <binder/IServiceManager.h>
#include <utils/String16.h>
#include <utils/StrongPointer.h>

#include <sys/stat.h>

#include <chrono>
#include <thread>
#include <vector>

using android::IBinder;
using android::OK;
using android::Parcel;
using android::sp;
using android::String16;
using android::defaultServiceManager;

namespace {

constexpr int kWifiStart = 5;
constexpr int kWifiGetChipIds = 2;
constexpr int kWifiGetChip = 1;
constexpr int kChipConfigureChip = 1;
constexpr int kChipCreateStaIface = 7;
constexpr int kChipGetAvailableModes = 13;

// IfaceConcurrencyType::STA in android.hardware.wifi.
constexpr int32_t kIfaceConcurrencyTypeSta = 0;

bool readException(Parcel& reply) {
    int32_t code = 0;
    if (reply.readInt32(&code) != OK) return true;
    return code != 0;  // true on a non-OK exception code
}

// Reads IWifiChip.ChipMode[] and collects the ids of modes that can host at
// least one STA interface. The AIDL NDK backend writes each structured
// parcelable in a vector with a non-null marker (1) followed by its byte-size
// header (both verified in the generated IWifiChip.cpp and binder_parcel_utils.h):
//   ChipMode { int id; ChipConcurrencyCombination[] availableCombinations; }
//   ChipConcurrencyCombination { ChipConcurrencyCombinationLimit[] limits; }
//   ChipConcurrencyCombinationLimit { IfaceConcurrencyType[] types; int maxIfaces; }
// Every parcelable size counts itself, so the end of a value is
// start + size; jumping there skips fields this client does not know.
bool readStaModeIds(Parcel& reply, std::vector<int32_t>* staModes) {
    int32_t modeCount = 0;
    if (reply.readInt32(&modeCount) != OK || modeCount < 0) return false;
    for (int32_t m = 0; m < modeCount; m++) {
        int32_t modeMarker = 0;
        size_t modeStart = 0;
        int32_t modeSize = 0;
        if (reply.readInt32(&modeMarker) != OK || modeMarker == 0) return false;
        modeStart = reply.dataPosition();
        if (reply.readInt32(&modeSize) != OK || modeSize < 4) return false;
        const size_t modeEnd = modeStart + static_cast<size_t>(modeSize);

        int32_t modeId = 0;
        int32_t comboCount = 0;
        if (reply.readInt32(&modeId) != OK ||
            reply.readInt32(&comboCount) != OK || comboCount < 0) {
            return false;
        }
        bool hasSta = false;
        for (int32_t c = 0; c < comboCount; c++) {
            int32_t comboMarker = 0;
            int32_t comboSize = 0;
            int32_t limitCount = 0;
            if (reply.readInt32(&comboMarker) != OK || comboMarker == 0) return false;
            const size_t comboStart = reply.dataPosition();
            if (reply.readInt32(&comboSize) != OK || comboSize < 4) return false;
            const size_t comboEnd = comboStart + static_cast<size_t>(comboSize);
            if (reply.readInt32(&limitCount) != OK || limitCount < 0) return false;
            for (int32_t l = 0; l < limitCount; l++) {
                int32_t limitMarker = 0;
                int32_t limitSize = 0;
                int32_t typeCount = 0;
                if (reply.readInt32(&limitMarker) != OK || limitMarker == 0) return false;
                const size_t limitStart = reply.dataPosition();
                if (reply.readInt32(&limitSize) != OK || limitSize < 4) return false;
                const size_t limitEnd = limitStart + static_cast<size_t>(limitSize);
                if (reply.readInt32(&typeCount) != OK || typeCount < 0) return false;
                bool limitHasSta = false;
                for (int32_t t = 0; t < typeCount; t++) {
                    int32_t type = 0;
                    if (reply.readInt32(&type) != OK) return false;
                    if (type == kIfaceConcurrencyTypeSta) limitHasSta = true;
                }
                int32_t maxIfaces = 0;
                if (reply.readInt32(&maxIfaces) != OK) return false;
                if (limitHasSta && maxIfaces >= 1) hasSta = true;
                reply.setDataPosition(limitEnd);
            }
            reply.setDataPosition(comboEnd);
        }
        LOG(INFO) << "wifi_sta_start: mode " << modeId
                  << " combinations=" << comboCount << " sta=" << hasSta;
        if (hasSta) staModes->push_back(modeId);
        reply.setDataPosition(modeEnd);
    }
    return true;
}

bool waitForWlan0(int seconds) {
    for (int i = 0; i < seconds; i++) {
        struct stat st{};
        if (stat("/sys/class/net/wlan0", &st) == 0) return true;
        std::this_thread::sleep_for(std::chrono::seconds(1));
    }
    return false;
}

}  // namespace

int main() {
    sp<IBinder> wifi = defaultServiceManager()->waitForService(
            String16("android.hardware.wifi.IWifi/default"));
    if (!wifi.get()) {
        LOG(ERROR) << "wifi_sta_start: IWifi/default is not reachable";
        return 1;
    }

    // isStarted: reply = exception, boolean.
    {
        Parcel data, reply;
        data.writeInterfaceToken(String16("android.hardware.wifi.IWifi"));
        if (wifi->transact(3 /* isStarted */, data, &reply, 0) != OK) {
            LOG(ERROR) << "wifi_sta_start: isStarted transact failed";
            return 1;
        }
        int32_t started = 0;
        if (!readException(reply)) reply.readInt32(&started);
        LOG(INFO) << "wifi_sta_start: isStarted=" << started;
    }

    // start: reply = exception only.
    {
        Parcel data, reply;
        data.writeInterfaceToken(String16("android.hardware.wifi.IWifi"));
        if (wifi->transact(kWifiStart, data, &reply, 0) != OK ||
            readException(reply)) {
            LOG(ERROR) << "wifi_sta_start: start failed";
            return 1;
        }
        LOG(INFO) << "wifi_sta_start: start accepted";
    }

    // getChipIds: reply = exception, int32 count, count * int32.
    int32_t chipId = 0;
    {
        Parcel data, reply;
        data.writeInterfaceToken(String16("android.hardware.wifi.IWifi"));
        if (wifi->transact(kWifiGetChipIds, data, &reply, 0) != OK ||
            readException(reply)) {
            LOG(ERROR) << "wifi_sta_start: getChipIds failed";
            return 1;
        }
        int32_t count = 0;
        if (reply.readInt32(&count) != OK || count <= 0 ||
            reply.readInt32(&chipId) != OK) {
            LOG(ERROR) << "wifi_sta_start: no chips available";
            return 1;
        }
        LOG(INFO) << "wifi_sta_start: chip id " << chipId;
    }

    // getChip(chipId): reply = exception, IWifiChip binder.
    sp<IBinder> chip;
    {
        Parcel data, reply;
        data.writeInterfaceToken(String16("android.hardware.wifi.IWifi"));
        data.writeInt32(chipId);
        if (wifi->transact(kWifiGetChip, data, &reply, 0) != OK ||
            readException(reply)) {
            LOG(ERROR) << "wifi_sta_start: getChip failed";
            return 1;
        }
        if (reply.readStrongBinder(&chip) != OK || !chip.get()) {
            LOG(ERROR) << "wifi_sta_start: getChip returned no binder";
            return 1;
        }
    }

    // getAvailableModes: reply = exception, ChipMode[].
    std::vector<int32_t> staModes;
    {
        Parcel data, reply;
        data.writeInterfaceToken(String16("android.hardware.wifi.IWifiChip"));
        if (chip->transact(kChipGetAvailableModes, data, &reply, 0) != OK ||
            readException(reply)) {
            LOG(ERROR) << "wifi_sta_start: getAvailableModes failed";
            return 1;
        }
        if (!readStaModeIds(reply, &staModes)) {
            LOG(ERROR) << "wifi_sta_start: cannot parse available modes";
            return 1;
        }
        if (staModes.empty()) {
            LOG(ERROR) << "wifi_sta_start: no STA-capable chip mode";
            return 1;
        }
    }

    // configureChip(modeId): reply = exception only. The vendor HAL rejects
    // createStaIface with "Chip not configured in a mode yet" until this ran.
    {
        Parcel data, reply;
        data.writeInterfaceToken(String16("android.hardware.wifi.IWifiChip"));
        data.writeInt32(staModes[0]);
        if (chip->transact(kChipConfigureChip, data, &reply, 0) != OK ||
            readException(reply)) {
            LOG(ERROR) << "wifi_sta_start: configureChip(" << staModes[0]
                       << ") failed";
            return 1;
        }
        LOG(INFO) << "wifi_sta_start: configured chip mode " << staModes[0];
    }

    // createStaIface: reply = exception, IWifiStaIface binder.
    sp<IBinder> sta;
    {
        Parcel data, reply;
        data.writeInterfaceToken(String16("android.hardware.wifi.IWifiChip"));
        if (chip->transact(kChipCreateStaIface, data, &reply, 0) != OK ||
            readException(reply)) {
            LOG(ERROR) << "wifi_sta_start: createStaIface failed";
            return 1;
        }
        if (reply.readStrongBinder(&sta) != OK || !sta.get()) {
            LOG(ERROR) << "wifi_sta_start: createStaIface returned no binder";
            return 1;
        }
        LOG(INFO) << "wifi_sta_start: sta iface created";
    }

    // Keep the chip/iface binders alive while the driver registers wlan0
    // (a cold WPSS boot takes up to ~40 s).
    if (waitForWlan0(60)) {
        LOG(INFO) << "wifi_sta_start: wlan0 registered";
        return 0;
    }
    LOG(ERROR) << "wifi_sta_start: wlan0 did not register within 60s";
    return 2;
}
