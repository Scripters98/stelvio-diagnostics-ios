import Foundation

/// Record codice IMA Bosch letto via UDS `$22 3829..382C` (leggibile anche con SGW attivo).
public struct InjectorIMARecord: Codable, Sendable, Equatable, Identifiable {
    public var id: Int { cylinder }
    public let cylinder: Int
    public let didHex: String
    public let imaCodeASCII: String
    public let isValidBoschFormat: Bool
    public let validationNoteIt: String
    public let liveCorrectionMm3: Double?
}

/// Storico manutenzione letto in sola lettura dal Quadro Strumenti TFT (`18DA60F1` DID `2800`, `2801`, `0101`, `2807`).
public struct IPCServiceHistorySnapshot: Codable, Sendable, Equatable {
    public let lastServiceDateFormatted: String?
    public let totalServicesCount: Int?
    public let kmRemainingToNextService: Double?
    public let daysRemainingToNextService: Int?
}

/// Audit sicurezza chiavi e radiocomandi su Radio Frequency Hub Continental (`18DAC7F1` DID `0102`, `40A4`).
public struct RFHUBSecurityAuditSnapshot: Codable, Sendable, Equatable {
    public let programmedKeysCount: Int?
    public let lastUsedKeySlot: Int?
    public let programmedRemotesCount: Int?
    public let lastUsedRemoteSlot: Int?

    public var securityWarningIt: String? {
        if let keys = programmedKeysCount, keys > 2 {
            return "ATTENZIONE SICUREZZA: risultano \(keys) chiavi memorizzate nell'RFHUB (di fabbrica sono 2). Verificare che non sia stata codificata una chiave aggiuntiva non riconosciuta."
        }
        return nil
    }
}

/// Istantanea dei pacchetti broadcast 11-bit su C1-CAN (Pin 6/14, 500 kbps): pressione/temperatura olio `0x4B2` e stato rigenerazione DPF/NSC `0x5AE`.
public struct C1CANBroadcastSnapshot: Codable, Sendable, Equatable {
    public let capturedAt: Date
    public let oilPressureBar: Double?
    public let oilTemperatureC: Double?
    /// Il nome viene conservato per decodificare gli archivi già salvati.
    public let oilMinWarningActive: Bool?
    public var oilLowLevelActive: Bool? { oilMinWarningActive }
    public let oilOverfillWarningActive: Bool?
    public let rawFrame04B2Hex: String?
    public let oilCapturedAt: Date?
    public let dpfDirtyLampActive: Bool?
    public let dpfRegenModeRaw: Int?
    public let dpfRegenModeDescriptionIt: String?
    public let rawFrame05AEHex: String?

    public init(
        capturedAt: Date = Date(),
        oilPressureBar: Double? = nil,
        oilTemperatureC: Double? = nil,
        oilMinWarningActive: Bool? = nil,
        oilOverfillWarningActive: Bool? = nil,
        rawFrame04B2Hex: String? = nil,
        oilCapturedAt: Date? = nil,
        dpfDirtyLampActive: Bool? = nil,
        dpfRegenModeRaw: Int? = nil,
        dpfRegenModeDescriptionIt: String? = nil,
        rawFrame05AEHex: String? = nil
    ) {
        self.capturedAt = capturedAt
        self.oilPressureBar = oilPressureBar
        self.oilTemperatureC = oilTemperatureC
        self.oilMinWarningActive = oilMinWarningActive
        self.oilOverfillWarningActive = oilOverfillWarningActive
        self.rawFrame04B2Hex = rawFrame04B2Hex
        self.oilCapturedAt = oilCapturedAt
        self.dpfDirtyLampActive = dpfDirtyLampActive
        self.dpfRegenModeRaw = dpfRegenModeRaw
        self.dpfRegenModeDescriptionIt = dpfRegenModeDescriptionIt
        self.rawFrame05AEHex = rawFrame05AEHex
    }
}

public enum OilPressureCAN {
    public static let parameterId = "c1_oil_pressure_04b2"
    public static let frameID = "4B2"
    public static let nameIt = "Pressione olio trasmessa dalla ECU"
    public static let unit = "bar"

    static func sample(
        rawHex: String, timestamp: Date, elapsedSec: Double, latencyMs: Double,
        isStale: Bool = false, context: DiagnosticComparisonContext? = nil
    ) -> SamplePoint {
        let bytes = C1CANBroadcastDecoder.lastMonitorFrame(in: "\(frameID) \(rawHex)", id: frameID)
        let code = bytes.map { C1CANBroadcastDecoder.oilPressureCode(first: $0[0], second: $0[1]) }
        let value = isStale ? nil : code.map { Double($0) / 10 }
        let status: ReadAttemptStatus = if isStale {
            .decodeFailed(reasonIt: "Campione storico scaduto")
        } else if value != nil {
            .valid
        } else if rawHex.isEmpty {
            .noData
        } else {
            .decodeFailed(reasonIt: "Frame 0x4B2 incompleto o invalido")
        }
        return SamplePoint(
            parameterId: parameterId, timestamp: timestamp, elapsedSec: elapsedSec,
            value: value, rawHex: rawHex, rawInteger: code, sourceHeader: bytes == nil ? nil : frameID,
            latencyMs: latencyMs, freshness: value == nil ? .missing(reasonIt: status.explanationIt) : .fresh,
            attemptStatus: status, comparisonContext: context
        )
    }
}

/// Decoder puro e verificabile per i pacchetti broadcast C1-CAN 11-bit della piattaforma Giorgio (`0x4B2` e `0x5AE`).
public enum C1CANBroadcastDecoder {
    /// ATMA può emettere righe compatte o spaziate, con DLC opzionale prima degli otto byte.
    static func lastMonitorFrame(in raw: String, id: String) -> [UInt8]? {
        let lines = raw.split { $0.isNewline || $0 == ">" }
        for line in lines.reversed() {
            let frame = line.filter { !$0.isWhitespace }.uppercased()
            guard frame.hasPrefix(id) else { continue }
            var data = frame.dropFirst(id.count)
            if data.count == 17 && data.first == "8" { data = data.dropFirst() }
            guard data.count == 16, data.allSatisfy(\.isHexDigit) else { continue }
            return ISOTPReassembler.parseHexBytes(String(data))
        }
        return nil
    }

    /// Decodifica il frame `0x4B2` (DLC ≥ 4): pressione olio (bar), temperatura olio (°C) e flag di livello olio.
    public static func decode04B2(_ bytes: [UInt8]) -> (oilPressureBar: Double, oilTempC: Double, minWarning: Bool, overfillWarning: Bool)? {
        guard bytes.count >= 4 else { return nil }
        let rawPress = oilPressureCode(first: bytes[0], second: bytes[1])
        let rawTemp = ((Int(bytes[2]) & 0x3F) << 2) | ((Int(bytes[3]) >> 6) & 0x03)
        let minWarn = (bytes[0] & 0x02) != 0
        let overfill = (bytes[0] & 0x04) != 0
        return (Double(rawPress) / 10, Double(rawTemp) - 40.0, minWarn, overfill)
    }

    static func oilPressureCode(first: UInt8, second: UInt8) -> Int {
        ((Int(first) & 0x01) << 7) | (Int(second) >> 1)
    }

    /// Decodifica il frame `0x5AE` (DLC ≥ 6): stato filtro sporco (byte 4 bit 2) e modalità rigenerazione DPF/NSC (byte 5 bit 4..2).
    public static func decode05AE(_ bytes: [UInt8]) -> (dpfDirty: Bool, modeRaw: Int, modeDescriptionIt: String)? {
        guard bytes.count >= 6 else { return nil }
        let dirty = (bytes[4] & 0x04) != 0
        let mode = Int((bytes[5] >> 2) & 0x07)
        return (dirty, mode, EDC17DPFStatusDecoder.describe(rawMode: mode))
    }

    /// Decodifica una data BCD a 4 byte dal DID `222801` su IPC (es. `[0x20, 0x26, 0x03, 0x15]` -> `"15/03/2026"`).
    public static func decodeBCDServiceDate(_ dataBytes: [UInt8]) -> String? {
        guard dataBytes.count >= 4 else { return nil }
        let yHi = String(format: "%02X", dataBytes[0])
        let yLo = String(format: "%02X", dataBytes[1])
        let month = String(format: "%02X", dataBytes[2])
        let day = String(format: "%02X", dataBytes[3])
        let yearStr = yHi + yLo
        guard Int(yearStr) != nil, let m = Int(month), (1...12).contains(m), let d = Int(day), (1...31).contains(d) else {
            return nil
        }
        return "\(day)/\(month)/\(yearStr)"
    }
}

/// Istantanea completa della "Scatola Nera" Bosch EDC17C69 (`10SW021276` / `10SW043727`) + Storico IPC e Audit Chiavi RFHUB.
public struct ECUFlightRecorderSnapshot: Codable, Sendable, Equatable {
    public let capturedAt: Date
    public let vin: String?
    public let fcaHardwareNumber: String?
    public let boschHardwareNumber: String?
    public let activeSoftwareNumber: String?
    public let flashSoftwareNumber: String?
    public let fcaDrawingOrAssembly: String?
    public let ecuSerialNumber: String?
    public let ecuOdometerKm: Double?
    public let ecuOdometerHighResKm: Double?
    public let lastProgrammingOdometerKm: Double?
    public let programmingCounter: Int?
    public let overRevCounter: Int?
    public let maxRecordedRPM: Int?
    public let overRevTimeSec: Double?
    public let oilChangesCount: Int?
    public let lastOilChangeKm: Double?
    public let ignitionTotalHours: Double?
    public let ipcServiceHistory: IPCServiceHistorySnapshot?
    public let rfhubSecurityAudit: RFHUBSecurityAuditSnapshot?
}

/// Validatore codici IMA a 7 caratteri per iniettori solenoidi/piezo Bosch su EDC17C69.
public enum BoschIMAValidator {
    private static let allowedChars = Set("0123456789ABCDEFGHIKLMNPRSTVWXYZ")

    public static func validate(_ rawCode: String) -> (isValid: Bool, noteIt: String) {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count == 7 else {
            return (false, "Lunghezza non valida (\(code.count) caratteri: attesi esattamente 7 caratteri).")
        }
        let invalid = code.filter { !allowedChars.contains($0) }
        if !invalid.isEmpty {
            return (false, "Caratteri non ammessi dall'alfabeto IMA Bosch: '\(invalid)' (esclusi J, O, Q, U).")
        }
        return (true, "Codice IMA Bosch a 7 caratteri formalmente valido.")
    }
}

/// Ispezione profonda in sola lettura su EDC17C69 (`$22 3829..382C` codici IMA + scatola nera `2001..2006`, `380C/380E`, `F187..F195`), IPC (`2800..2807`) e RFHUB (`0102`, `40A4`).
public enum ECUDeepInspectionService {
    private static let imaDIDs: [(cylinder: Int, did: String)] = [
        (1, "3829"),
        (2, "382A"),
        (3, "382B"),
        (4, "382C")
    ]

    public static func readInjectorIMACodes(
        driver: ELM327SessionDriver,
        latestCorrections: [Int: Double] = [:]
    ) async -> [InjectorIMARecord] {
        var results: [InjectorIMARecord] = []
        for item in imaDIDs {
            var code = "N/D"
            if let msgs = try? await driver.sendRawUDS(requestHeader: "18DA10F1", responseHeader: "18DAF110", hexCommand: "22\(item.did)", timeoutSec: 1.5),
               let msg = msgs.first, msg.payload.count >= 10, msg.payload[0] == 0x62 {
                let asciiBytes = Array(msg.payload[3..<10]).filter { $0 >= 0x20 && $0 <= 0x7E }
                let str = String(bytes: asciiBytes, encoding: .ascii)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                if !str.isEmpty { code = str }
            }
            let check = BoschIMAValidator.validate(code)
            results.append(
                InjectorIMARecord(
                    cylinder: item.cylinder,
                    didHex: item.did,
                    imaCodeASCII: code,
                    isValidBoschFormat: check.isValid,
                    validationNoteIt: check.noteIt,
                    liveCorrectionMm3: latestCorrections[item.cylinder]
                )
            )
        }
        return results
    }

    public static func readFlightRecorder(
        driver: ELM327SessionDriver,
        includeRFHUBKeyAudit: Bool = true
    ) async -> ECUFlightRecorderSnapshot {
        let vin = await readASCII(driver: driver, did: "F190", singleFrame: false)
        let fcaHw = await readASCII(driver: driver, did: "F187", singleFrame: false)
        let boschHw = await readASCII(driver: driver, did: "F191", singleFrame: false)
        let activeSw = await readASCII(driver: driver, did: "F194", singleFrame: false)
        let origSw = await readASCII(driver: driver, did: "F188", singleFrame: false)
        let drawing = await readASCII(driver: driver, did: "F192", singleFrame: false)
        let serial = await readASCII(driver: driver, did: "F18C", singleFrame: false)

        let odo2001 = await readUnsignedBE(driver: driver, reqHdr: "18DA10F1", respHdr: "18DAF110", did: "2001", byteCount: 3).map { Double($0) * 0.1 }
        let odo3814 = await readUnsignedBE(driver: driver, reqHdr: "18DA10F1", respHdr: "18DAF110", did: "3814", byteCount: 4).map { Double($0) * 0.001 }
        let lastProgKm = await readUnsignedBE(driver: driver, reqHdr: "18DA10F1", respHdr: "18DAF110", did: "2002", byteCount: 3).map { Double($0) * 0.1 }
        let progCount = await readUnsignedBE(driver: driver, reqHdr: "18DA10F1", respHdr: "18DAF110", did: "2003", byteCount: 1).map { Int($0) }
        let overRevCount = await readUnsignedBE(driver: driver, reqHdr: "18DA10F1", respHdr: "18DAF110", did: "2004", byteCount: 1).map { Int($0) }
        let maxRPMByte = await readUnsignedBE(driver: driver, reqHdr: "18DA10F1", respHdr: "18DAF110", did: "2005", byteCount: 1).map { Int($0) * 25 }
        let overRevSec = await readUnsignedBE(driver: driver, reqHdr: "18DA10F1", respHdr: "18DAF110", did: "2006", byteCount: 2).map { Double($0) * 0.01 }
        let oilChanges = await readUnsignedBE(driver: driver, reqHdr: "18DA10F1", respHdr: "18DAF110", did: "380C", byteCount: 1).map { Int($0) }
        let lastOilKm = await readUnsignedBE(driver: driver, reqHdr: "18DA10F1", respHdr: "18DAF110", did: "380E", byteCount: 3).map { Double($0) * 0.1 }
        let tOnHours = await readUnsignedBE(driver: driver, reqHdr: "18DA10F1", respHdr: "18DAF110", did: "1009", byteCount: 2).map { Double($0) * 0.25 / 60.0 }

        // Storico Service su IPC (18DA60F1)
        let ipcDateBytes = await readDataBytes(driver: driver, reqHdr: "18DA60F1", respHdr: "18DAF160", did: "2801", minDataBytes: 4)
        let ipcLastDate = ipcDateBytes.flatMap { C1CANBroadcastDecoder.decodeBCDServiceDate($0) }
        let ipcCount = await readUnsignedBE(driver: driver, reqHdr: "18DA60F1", respHdr: "18DAF160", did: "2800", byteCount: 1).map { Int($0) }
        let ipcKmRem = await readUnsignedBE(driver: driver, reqHdr: "18DA60F1", respHdr: "18DAF160", did: "0101", byteCount: 3).map { Double($0) * 0.1 }
        let ipcDaysRem = await readUnsignedBE(driver: driver, reqHdr: "18DA60F1", respHdr: "18DAF160", did: "2807", byteCount: 2).map { Int($0) }
        let ipcHistory: IPCServiceHistorySnapshot? = (ipcLastDate != nil || ipcCount != nil || ipcKmRem != nil || ipcDaysRem != nil)
            ? IPCServiceHistorySnapshot(
                lastServiceDateFormatted: ipcLastDate,
                totalServicesCount: ipcCount,
                kmRemainingToNextService: ipcKmRem,
                daysRemainingToNextService: ipcDaysRem
            )
            : nil

        // Audit Chiavi & Radiocomandi su RFHUB (18DAC7F1 — sola lettura $22, nessuna sessione $10/$27)
        var rfhubAudit: RFHUBSecurityAuditSnapshot?
        if includeRFHUBKeyAudit {
            let keyBytes = await readDataBytes(driver: driver, reqHdr: "18DAC7F1", respHdr: "18DAF1C7", did: "0102", minDataBytes: 4)
            let remoteBytes = await readDataBytes(driver: driver, reqHdr: "18DAC7F1", respHdr: "18DAF1C7", did: "40A4", minDataBytes: 2)
            if keyBytes != nil || remoteBytes != nil {
                rfhubAudit = RFHUBSecurityAuditSnapshot(
                    programmedKeysCount: keyBytes.map { Int($0[2]) },
                    lastUsedKeySlot: keyBytes.map { Int($0[3]) },
                    programmedRemotesCount: remoteBytes.map { Int($0[0]) },
                    lastUsedRemoteSlot: remoteBytes.map { Int($0[1]) }
                )
            }
        }

        return ECUFlightRecorderSnapshot(
            capturedAt: Date(),
            vin: vin,
            fcaHardwareNumber: fcaHw,
            boschHardwareNumber: boschHw,
            activeSoftwareNumber: activeSw,
            flashSoftwareNumber: origSw,
            fcaDrawingOrAssembly: drawing,
            ecuSerialNumber: serial,
            ecuOdometerKm: odo2001,
            ecuOdometerHighResKm: odo3814,
            lastProgrammingOdometerKm: lastProgKm,
            programmingCounter: progCount,
            overRevCounter: overRevCount,
            maxRecordedRPM: maxRPMByte,
            overRevTimeSec: overRevSec,
            oilChangesCount: oilChanges,
            lastOilChangeKm: lastOilKm,
            ignitionTotalHours: tOnHours,
            ipcServiceHistory: ipcHistory,
            rfhubSecurityAudit: rfhubAudit
        )
    }

    private static func readASCII(driver: ELM327SessionDriver, did: String, singleFrame: Bool) async -> String? {
        let cmd = singleFrame ? "22\(did) 1" : "22\(did)"
        guard let msgs = try? await driver.sendRawUDS(requestHeader: "18DA10F1", responseHeader: "18DAF110", hexCommand: cmd, timeoutSec: 1.5),
              let msg = msgs.first, msg.payload.count > 3, msg.payload[0] == 0x62 else {
            return nil
        }
        let bytes = msg.payload.dropFirst(3).filter { $0 >= 0x20 && $0 <= 0x7E }
        let s = String(bytes: bytes, encoding: .ascii)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (s?.isEmpty ?? true) ? nil : s
    }

    private static func readDataBytes(
        driver: ELM327SessionDriver,
        reqHdr: String,
        respHdr: String,
        did: String,
        minDataBytes: Int
    ) async -> [UInt8]? {
        let expHi = UInt8(did.prefix(2), radix: 16)
        let expLo = UInt8(did.suffix(2), radix: 16)
        let cmd = (3 + minDataBytes <= 7) ? "22\(did) 1" : "22\(did)"
        guard let msgs = try? await driver.sendRawUDS(requestHeader: reqHdr, responseHeader: respHdr, hexCommand: cmd, timeoutSec: 1.5),
              let msg = msgs.first(where: {
                  !$0.isTruncated && $0.payload.count >= 3 + minDataBytes && $0.payload[0] == 0x62 &&
                      (expHi == nil || $0.payload[1] == expHi) && (expLo == nil || $0.payload[2] == expLo)
              }) else {
            return nil
        }
        return Array(msg.payload.dropFirst(3))
    }

    private static func readUnsignedBE(
        driver: ELM327SessionDriver,
        reqHdr: String,
        respHdr: String,
        did: String,
        byteCount: Int
    ) async -> UInt64? {
        guard let data = await readDataBytes(driver: driver, reqHdr: reqHdr, respHdr: respHdr, did: did, minDataBytes: byteCount) else {
            return nil
        }
        var acc: UInt64 = 0
        for b in data.prefix(byteCount) {
            acc = (acc << 8) | UInt64(b)
        }
        return acc
    }
}
