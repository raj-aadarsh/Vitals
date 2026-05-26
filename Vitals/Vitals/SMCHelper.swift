import Foundation
import IOKit

final class SMCHelper {

    private var connection: io_connect_t = 0
    private var isOpen = false

    init() { openSMC() }
    deinit { if isOpen { IOServiceClose(connection) } }

    // MARK: - Public API

    func fanCount() -> Int {
        guard let data = readKey("FNum"), !data.isEmpty else { return 0 }
        return Int(data[0])
    }

    func fanRPM(index: Int) -> Int? { readFPE2("F\(index)Ac") }
    func fanMinRPM(index: Int) -> Int? { readFPE2("F\(index)Mn") }
    func fanMaxRPM(index: Int) -> Int? { readFPE2("F\(index)Mx") }

    func temperature(key: String) -> Double? {
        guard let data = readKey(key), data.count >= 2 else { return nil }
        let raw = Int16(bitPattern: (UInt16(data[0]) << 8) | UInt16(data[1]))
        let celsius = Double(raw) / 256.0
        return (celsius > 0 && celsius < 150) ? celsius : nil
    }

    // Discovers all temperature keys on first call, then returns readings from cached keys.
    func allTemperatures() -> [TemperatureSensor] {
        if discoveredTempKeys == nil {
            discoveredTempKeys = discoverTemperatureKeys()
        }
        return (discoveredTempKeys ?? []).compactMap { entry in
            guard let c = readTemperatureValue(key: entry.key, type: entry.type) else { return nil }
            return TemperatureSensor(id: entry.key, label: SMCHelper.labelFor(key: entry.key), celsius: c)
        }
    }

    private func readTemperatureValue(key: String, type: UInt32) -> Double? {
        guard let data = readKey(key) else { return nil }
        let celsius: Double
        switch type {
        case fourCC("flt "):
            guard data.count >= 4 else { return nil }
            let bits = UInt32(data[0]) << 24 | UInt32(data[1]) << 16
                     | UInt32(data[2]) << 8  | UInt32(data[3])
            celsius = Double(Float(bitPattern: bits))
        default: // sp78 and others: signed fixed-point 7.8
            guard data.count >= 2 else { return nil }
            let raw = Int16(bitPattern: (UInt16(data[0]) << 8) | UInt16(data[1]))
            celsius = Double(raw) / 256.0
        }
        return (celsius > 0 && celsius < 150) ? celsius : nil
    }

    // MARK: - Private state

    private var discoveredTempKeys: [(key: String, type: UInt32)]? = nil

    // MARK: - Private helpers

    private func readFPE2(_ key: String) -> Int? {
        guard let data = readKey(key), data.count >= 2 else { return nil }
        let raw = (UInt16(data[0]) << 8) | UInt16(data[1])
        return Int(raw >> 2)
    }

    private func openSMC() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else { return }
        defer { IOObjectRelease(service) }
        isOpen = IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess
    }

    private func readKey(_ key: String) -> [UInt8]? {
        guard isOpen else { return nil }

        var input = SMCKeyData()
        var output = SMCKeyData()

        input.key = fourCC(key)
        input.data8 = 9  // kSMCGetKeyInfo

        guard callSMC(&input, &output) else { return nil }

        let size = output.keyInfoDataSize
        guard size > 0 && size <= 32 else { return nil }

        input = SMCKeyData()
        input.key = fourCC(key)
        input.keyInfoDataSize = size
        input.data8 = 5  // kSMCReadData

        guard callSMC(&input, &output) else { return nil }

        return withUnsafeBytes(of: output.bytes) { Array($0.prefix(Int(size))) }
    }

    private func discoverTemperatureKeys() -> [(key: String, type: UInt32)] {
        guard isOpen else { return [] }
        guard let countData = readKey("#KEY"), countData.count >= 4 else { return [] }
        let total = UInt32(countData[0]) << 24 | UInt32(countData[1]) << 16
                  | UInt32(countData[2]) << 8  | UInt32(countData[3])
        guard total > 0 else { return [] }

        var found: [(key: String, type: UInt32)] = []

        for i in 0..<total {
            var input  = SMCKeyData()
            var output = SMCKeyData()
            input.data8  = 8  // kSMCGetKeyFromIndex
            input.data32 = i
            guard callSMC(&input, &output) else { continue }

            let k = output.key
            guard let keyStr = String(bytes: [
                UInt8((k >> 24) & 0xFF), UInt8((k >> 16) & 0xFF),
                UInt8((k >>  8) & 0xFF), UInt8( k        & 0xFF)
            ], encoding: .ascii), keyStr.hasPrefix("T") else { continue }

            // Get type for decoding — accept any key with enough bytes to decode
            var infoIn  = SMCKeyData()
            var infoOut = SMCKeyData()
            infoIn.key   = output.key
            infoIn.data8 = 9  // kSMCGetKeyInfo
            guard callSMC(&infoIn, &infoOut), infoOut.keyInfoDataSize >= 2 else { continue }

            found.append((key: keyStr, type: infoOut.keyInfoDataType))
        }
        return found.sorted { $0.key < $1.key }
    }

    static func labelFor(key: String) -> String {
        let known: [String: String] = [
            "Tp01": "CPU Cluster 1", "Tp05": "CPU Cluster 2", "Tp09": "CPU Cluster 3",
            "Tp0D": "CPU Cluster 4", "Tp0H": "CPU Cluster 5", "Tp0L": "CPU Cluster 6",
            "Tg05": "GPU",           "Tg0D": "GPU 2",
            "TB0T": "Battery",       "TB1T": "Battery 1",    "TB2T": "Battery 2",
            "Ts0S": "Memory",        "TM0P": "Memory",
            "TCHP": "Charger",
            "TaLP": "Airflow Left",  "TaRF": "Airflow Right",
            "THSP": "Storage",
            "TW0P": "WiFi",
        ]
        if let label = known[key] { return label }
        switch key.prefix(2) {
        case "Tp":       return "CPU"
        case "Tg":       return "GPU"
        case "TH":       return "Storage"
        case "Tm", "TM": return "Memory"
        case "Tb", "TB": return "Battery"
        case "Ts":       return "SoC"
        case "Tc", "TC": return "Charger"
        case "TW":       return "Wireless"
        case "Ta":       return "Airflow"
        case "Th":       return "Fin Stack"
        default:         return key
        }
    }

    private func callSMC(_ input: inout SMCKeyData, _ output: inout SMCKeyData) -> Bool {
        var outSize = MemoryLayout<SMCKeyData>.size
        return IOConnectCallStructMethod(connection, 2,
                                         &input, MemoryLayout<SMCKeyData>.size,
                                         &output, &outSize) == kIOReturnSuccess
    }

    private func fourCC(_ s: String) -> UInt32 {
        s.utf8.prefix(4).reduce(0) { ($0 << 8) | UInt32($1) }
    }

    // Struct layout matches kernel SMCKeyData_t exactly (76 bytes).
    // Explicit _pad aligns pLimitData to 4-byte boundary matching the C struct.
    private struct SMCKeyData {
        var key: UInt32 = 0
        var versMajor: UInt8 = 0
        var versMinor: UInt8 = 0
        var versBuild: UInt8 = 0
        var versReserved: UInt8 = 0
        var versRelease: UInt16 = 0
        var _pad: UInt16 = 0
        var pLimitVersion: UInt16 = 0
        var pLimitLength: UInt16 = 0
        var pLimitCpuPLimit: UInt32 = 0
        var pLimitGpuPLimit: UInt32 = 0
        var pLimitMemPLimit: UInt32 = 0
        var keyInfoDataSize: UInt32 = 0
        var keyInfoDataType: UInt32 = 0
        var keyInfoDataAttr: UInt8 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var data8: UInt8 = 0
        var data32: UInt32 = 0
        var bytes: (UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,
                    UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,
                    UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,
                    UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8,UInt8) =
                   (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
    }
}

