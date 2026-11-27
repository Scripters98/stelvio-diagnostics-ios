import Foundation

public struct FreezeFrameEntry: Codable, Sendable, Equatable {
    public let labelIt: String
    public let valueFormatted: String

    public init(labelIt: String, valueFormatted: String) {
        self.labelIt = labelIt
        self.valueFormatted = valueFormatted
    }
}

public struct DTCStatusFlags: Codable, Sendable, Equatable {
    public let testFailed: Bool
    public let confirmed: Bool
    public let pending: Bool
    public let warningIndicatorRequested: Bool
    public let testNotCompletedSinceClear: Bool

    public init(statusByte: UInt8) {
        self.testFailed = (statusByte & 0x01) != 0
        self.pending = (statusByte & 0x04) != 0
        self.confirmed = (statusByte & 0x08) != 0
        self.testNotCompletedSinceClear = (statusByte & 0x10) != 0
        self.warningIndicatorRequested = (statusByte & 0x80) != 0
    }

    public init(
        testFailed: Bool,
        confirmed: Bool,
        pending: Bool,
        warningIndicatorRequested: Bool,
        testNotCompletedSinceClear: Bool = false
    ) {
        self.testFailed = testFailed
        self.confirmed = confirmed
        self.pending = pending
        self.warningIndicatorRequested = warningIndicatorRequested
        self.testNotCompletedSinceClear = testNotCompletedSinceClear
    }

    public var summaryIt: String {
        var tags: [String] = []
        if testFailed { tags.append("Attivo") }
        if confirmed { tags.append("Confermato") }
        if pending { tags.append("In sospeso") }
        if warningIndicatorRequested { tags.append("Spia MIL accesa") }
        return tags.isEmpty ? "Memorizzato / Storico" : tags.joined(separator: " · ")
    }
}

public struct DTCRecord: Codable, Sendable, Equatable, Identifiable {
    public var id: String { "\(ecu)-\(code)-\(serviceOrigin)" }
    public let code: String
    public let titleIt: String
    public let descriptionIt: String
    public let ecu: String
    public let serviceOrigin: String
    public let statusByteHex: String
    public let failureTypeByteHex: String?
    public let flags: DTCStatusFlags
    public let severity: String
    public let probableCausesIt: [String]
    public let requiredChecksIt: [String]
    public let freezeFrame: [FreezeFrameEntry]

    public var displayCodeWithFTB: String {
        if let ftb = failureTypeByteHex, !ftb.isEmpty {
            return "\(code)-\(ftb)"
        }
        return code
    }

    public init(
        code: String,
        titleIt: String,
        descriptionIt: String,
        ecu: String,
        serviceOrigin: String,
        statusByteHex: String,
        failureTypeByteHex: String? = nil,
        flags: DTCStatusFlags,
        severity: String,
        probableCausesIt: [String] = [],
        requiredChecksIt: [String] = [],
        freezeFrame: [FreezeFrameEntry] = []
    ) {
        self.code = code
        self.titleIt = titleIt
        self.descriptionIt = descriptionIt
        self.ecu = ecu
        self.serviceOrigin = serviceOrigin
        self.statusByteHex = statusByteHex
        self.failureTypeByteHex = failureTypeByteHex
        self.flags = flags
        self.severity = severity
        self.probableCausesIt = probableCausesIt
        self.requiredChecksIt = requiredChecksIt
        self.freezeFrame = freezeFrame
    }
}

public enum DTCDecoder {
    /// Decodifica 2 byte DTC SAE/ISO 15031-6 (es. `02 99` -> `P0299`, `C5 AA` -> `U05AA`).
    public static func decodeCode(highByte: UInt8, lowByte: UInt8) -> String {
        let prefixBits = (highByte >> 6) & 0x03
        let letter: String
        switch prefixBits {
        case 0: letter = "P"
        case 1: letter = "C"
        case 2: letter = "B"
        default: letter = "U"
        }
        let d1 = (highByte >> 4) & 0x03
        let d2 = highByte & 0x0F
        let d3 = (lowByte >> 4) & 0x0F
        let d4 = lowByte & 0x0F
        return String(format: "%@%X%X%X%X", letter, d1, d2, d3, d4)
    }

    /// Estrae tutti i DTC da una risposta UDS `$59 02 <availabilityMask> [<DTC_HI> <DTC_LO> <DTB> <STATUS>]...`.
    public static func decodeUDS1902(payload: [UInt8], ecu: String, catalog: [DTCCatalogEntry]) -> [DTCRecord] {
        guard payload.count >= 3, payload[0] == 0x59, payload[1] == 0x02 else { return [] }
        var idx = 3 // salta 59 02 <availabilityMask>
        var records: [DTCRecord] = []
        let byCode = Dictionary(uniqueKeysWithValues: catalog.map { ($0.code.uppercased(), $0) })

        while idx + 3 < payload.count {
            let hi = payload[idx]
            let lo = payload[idx + 1]
            let ftb = payload[idx + 2]
            let status = payload[idx + 3]
            idx += 4
            if hi == 0 && lo == 0 { continue }
            // Scarta i record ISO 14229 privi di bit di guasto (es. i >130 record con solo 0x40/0x10 `testNotCompleted` restituiti dal BCM 949)
            let realFaultMask: UInt8 = 0x01 | 0x02 | 0x04 | 0x08 | 0x20 | 0x80
            if (status & realFaultMask) == 0 { continue }

            let code = decodeCode(highByte: hi, lowByte: lo)
            let entry = byCode[code]
            records.append(
                DTCRecord(
                    code: code,
                    titleIt: entry?.titleIt ?? "Codice guasto \(code)",
                    descriptionIt: entry?.descriptionIt ?? "Codice diagnostico ISO/UDS rilevato su centralina \(ecu).",
                    ecu: ecu,
                    serviceOrigin: "UDS $19 02",
                    statusByteHex: String(format: "%02X", status),
                    failureTypeByteHex: String(format: "%02X", ftb),
                    flags: DTCStatusFlags(statusByte: status),
                    severity: entry?.severity ?? "media",
                    probableCausesIt: entry?.probableCausesIt ?? [],
                    requiredChecksIt: entry?.requiredChecksIt ?? []
                )
            )
        }
        return records
    }

    /// Estrae i DTC da risposte SAE J1979 Mode $03/$07/$0A: `[43/47/4A] [count] [HI LO]...` oppure senza count byte.
    public static func decodeOBDMode03Family(payload: [UInt8], ecu: String, serviceName: String, isPending: Bool, catalog: [DTCCatalogEntry]) -> [DTCRecord] {
        guard !payload.isEmpty, (payload[0] == 0x43 || payload[0] == 0x47 || payload[0] == 0x4A) else { return [] }
        let byCode = Dictionary(uniqueKeysWithValues: catalog.map { ($0.code.uppercased(), $0) })

        // Su CAN ISO 15765-4 il secondo byte è tipicamente il conteggio DTC se (payload.count - 2) è pari e == 2 * count.
        var startIdx = 1
        if payload.count >= 2 && (payload.count - 2) == Int(payload[1]) * 2 {
            startIdx = 2
        }

        var idx = startIdx
        var out: [DTCRecord] = []
        while idx + 1 < payload.count {
            let hi = payload[idx]
            let lo = payload[idx + 1]
            idx += 2
            if hi == 0 && lo == 0 { continue }
            let code = decodeCode(highByte: hi, lowByte: lo)
            let entry = byCode[code]
            out.append(
                DTCRecord(
                    code: code,
                    titleIt: entry?.titleIt ?? "Codice guasto \(code)",
                    descriptionIt: entry?.descriptionIt ?? "Codice OBD-II standard letto con \(serviceName).",
                    ecu: ecu,
                    serviceOrigin: serviceName,
                    statusByteHex: isPending ? "04" : "08",
                    flags: DTCStatusFlags(
                        testFailed: !isPending,
                        confirmed: !isPending,
                        pending: isPending,
                        warningIndicatorRequested: false
                    ),
                    severity: entry?.severity ?? "media",
                    probableCausesIt: entry?.probableCausesIt ?? [],
                    requiredChecksIt: entry?.requiredChecksIt ?? []
                )
            )
        }
        return out
    }
}

public struct DTCCatalogEntry: Codable, Sendable, Equatable {
    public let code: String
    public let titleIt: String
    public let ecu: String
    public let severity: String
    public let descriptionIt: String
    public let probableCausesIt: [String]
    public let requiredChecksIt: [String]
}
