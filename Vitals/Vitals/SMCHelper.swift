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

    func fanRPM(index: Int) -> Int? { readFanValue("F\(index)Ac") }
    func fanMinRPM(index: Int) -> Int? { readFanValue("F\(index)Mn") }
    func fanMaxRPM(index: Int) -> Int? { readFanValue("F\(index)Mx") }

    /// Reads a 4-byte float key, e.g. "PSTR" (whole-Mac power in watts on Apple Silicon).
    func floatValue(_ key: String) -> Double? {
        guard let data = readKey(key), data.count == 4 else { return nil }
        let bits = UInt32(data[0]) | UInt32(data[1]) << 8 | UInt32(data[2]) << 16 | UInt32(data[3]) << 24
        let value = Double(Float(bitPattern: bits))
        return value.isFinite ? value : nil
    }

    // Apple Silicon exposes hundreds of raw T* sensors. Rather than dump them all,
    // average each meaningful group into one figure a person actually understands.
    // Tp* = CPU cores, Tg* = GPU, TB* = battery.
    func allTemperatures() -> [TemperatureSensor] {
        if discoveredTempKeys == nil {
            discoveredTempKeys = discoverTemperatureKeys()
        }
        let keys = discoveredTempKeys ?? []

        func average(prefix: String) -> Double? {
            var sum = 0.0, count = 0
            for entry in keys where entry.key.hasPrefix(prefix) {
                if let c = readTemperatureValue(key: entry.key, type: entry.type) {
                    sum += c; count += 1
                }
            }
            return count > 0 ? sum / Double(count) : nil
        }

        var result: [TemperatureSensor] = []
        if let v = average(prefix: "Tp") { result.append(TemperatureSensor(id: "CPU", label: "CPU", celsius: v)) }
        if let v = average(prefix: "Tg") { result.append(TemperatureSensor(id: "GPU", label: "GPU", celsius: v)) }
        if let v = average(prefix: "TB") { result.append(TemperatureSensor(id: "Battery", label: "Battery", celsius: v)) }
        return result
    }

    private func readTemperatureValue(key: String, type: UInt32) -> Double? {
        guard let data = readKey(key) else { return nil }
        let celsius: Double
        switch type {
        case fourCC("flt "):
            guard data.count >= 4 else { return nil }
            let bits = UInt32(data[0]) | UInt32(data[1]) << 8
                     | UInt32(data[2]) << 16 | UInt32(data[3]) << 24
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

    // Apple Silicon reports fan RPM as a 4-byte little-endian float ("flt ").
    // Older Intel Macs use the 2-byte fixed-point "fpe2" encoding — handle both.
    private func readFanValue(_ key: String) -> Int? {
        guard let data = readKey(key) else { return nil }
        if data.count >= 4 {
            let bits = UInt32(data[0]) | UInt32(data[1]) << 8
                     | UInt32(data[2]) << 16 | UInt32(data[3]) << 24
            return Int(Float(bitPattern: bits))
        }
        if data.count >= 2 {
            return Int(((UInt16(data[0]) << 8) | UInt16(data[1])) >> 2)
        }
        return nil
    }

    private func openSMC() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault,
                                                  IOServiceMatching("AppleSMC"))
        guard service != IO_OBJECT_NULL else { return }
        defer { IOObjectRelease(service) }
        let kr = IOServiceOpen(service, mach_task_self_, 0, &connection)
        isOpen = (kr == kIOReturnSuccess)
    }

    private func readKey(_ key: String) -> [UInt8]? {
        guard isOpen else { return nil }

        var input = SMCKeyData()
        var output = SMCKeyData()

        input.key = fourCC(key)
        input.data8 = 9  // kSMCGetKeyInfo

        guard callSMC(&input, &output) else { return nil }

        let size = output.keyInfo.dataSize
        guard size > 0 && size <= 32 else { return nil }

        input = SMCKeyData()
        input.key = fourCC(key)
        input.keyInfo.dataSize = size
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
            ], encoding: .ascii) else { continue }

            // Only keep the groups we average: CPU (Tp), GPU (Tg), Battery (TB).
            guard keyStr.hasPrefix("Tp") || keyStr.hasPrefix("Tg")
                  || keyStr.hasPrefix("TB") else { continue }

            // Get type for decoding — accept any key with enough bytes to decode
            var infoIn  = SMCKeyData()
            var infoOut = SMCKeyData()
            infoIn.key   = output.key
            infoIn.data8 = 9  // kSMCGetKeyInfo
            guard callSMC(&infoIn, &infoOut), infoOut.keyInfo.dataSize >= 2 else { continue }

            found.append((key: keyStr, type: infoOut.keyInfo.dataType))
        }
        return found.sorted { $0.key < $1.key }
    }

    private func callSMC(_ input: inout SMCKeyData, _ output: inout SMCKeyData) -> Bool {
        var outSize = MemoryLayout<SMCKeyData>.stride
        return IOConnectCallStructMethod(connection, 2,
                                         &input, MemoryLayout<SMCKeyData>.stride,
                                         &output, &outSize) == kIOReturnSuccess
    }

    private func fourCC(_ s: String) -> UInt32 {
        s.utf8.prefix(4).reduce(0) { ($0 << 8) | UInt32($1) }
    }

    // Struct layout matches kernel SMCParamStruct (80-byte stride on Apple Silicon).
    // Nested sub-structs give the same field alignment as the C struct — a flat
    // layout came out to 76 bytes and the SMC rejected it with kIOReturnBadArgument.
    private struct SMCVersion {
        var major: UInt8 = 0
        var minor: UInt8 = 0
        var build: UInt8 = 0
        var reserved: UInt8 = 0
        var release: UInt16 = 0
    }
    private struct SMCLimitData {
        var version: UInt16 = 0
        var length: UInt16 = 0
        var cpuPLimit: UInt32 = 0
        var gpuPLimit: UInt32 = 0
        var memPLimit: UInt32 = 0
    }
    private struct SMCKeyInfoData {
        var dataSize: UInt32 = 0
        var dataType: UInt32 = 0
        var dataAttributes: UInt8 = 0
    }
    private struct SMCKeyData {
        var key: UInt32 = 0
        var vers = SMCVersion()
        var pLimitData = SMCLimitData()
        var keyInfo = SMCKeyInfoData()
        var padding: UInt16 = 0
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

