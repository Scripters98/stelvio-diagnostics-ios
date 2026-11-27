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

/// Istantanea completa della "Scatola Nera" Bosch EDC17C69 (`10SW021276` / `10SW043727`).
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

/// Ispezione profonda stile AlfaOBD su EDC17C69 (`$22 3829..382C` codici IMA + scatola nera `2001..2006`, `380C/380E`, `F187..F195`).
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
            var note = "Nessuna risposta per il DID richiesto."
            var valid = false
            do {
                let messages = try await driver.sendRawUDS(requestHeader: "18DA10F1", responseHeader: "18DAF110", hexCommand: "22\(item.did)", timeoutSec: 1.5)
                let prefix = ISOTPReassembler.parseHexBytes("62" + item.did)
                let matching = messages.filter { $0.canSourceHeader == "18DAF110" && $0.payload.starts(with: prefix) }
                if let msg = matching.first(where: { !$0.isTruncated && $0.payload.count == 10 }) {
                    let bytes = msg.payload.dropFirst(3)
                    if bytes.allSatisfy({ (0x20...0x7E).contains($0) }), let ascii = String(bytes: bytes, encoding: .ascii) {
                        code = ascii
                        let check = BoschIMAValidator.validate(code)
                        valid = check.isValid
                        note = check.noteIt
                    } else {
                        note = "Sette byte ricevuti, codifica da verificare: \(msg.payloadHex)"
                    }
                } else if let msg = matching.first ?? messages.first {
                    note = "\(msg.errorReasonIt ?? "Risposta inattesa o incompleta") [\(msg.payloadHex)]"
                }
            } catch {
                note = error.localizedDescription
            }
            results.append(
                InjectorIMARecord(
                    cylinder: item.cylinder,
                    didHex: item.did,
                    imaCodeASCII: code,
                    isValidBoschFormat: valid,
                    validationNoteIt: note,
                    liveCorrectionMm3: latestCorrections[item.cylinder]
                )
            )
        }
        return results
    }

    public static func readFlightRecorder(driver: ELM327SessionDriver) async -> ECUFlightRecorderSnapshot {
        let vin = await readASCII(driver: driver, did: "F190", singleFrame: false)
        let fcaHw = await readASCII(driver: driver, did: "F187", singleFrame: false)
        let boschHw = await readASCII(driver: driver, did: "F191", singleFrame: false)
        let activeSw = await readASCII(driver: driver, did: "F194", singleFrame: false)
        let origSw = await readASCII(driver: driver, did: "F188", singleFrame: false)
        let drawing = await readASCII(driver: driver, did: "F192", singleFrame: false)
        let serial = await readASCII(driver: driver, did: "F18C", singleFrame: false)

        let odo2001 = await readUnsignedBE(driver: driver, did: "2001", byteCount: 3).map { Double($0) * 0.1 }
        let odo3814 = await readUnsignedBE(driver: driver, did: "3814", byteCount: 4).map { Double($0) * 0.001 }
        let lastProgKm = await readUnsignedBE(driver: driver, did: "2002", byteCount: 3).map { Double($0) * 0.1 }
        let progCount = await readUnsignedBE(driver: driver, did: "2003", byteCount: 1).map { Int($0) }
        let overRevCount = await readUnsignedBE(driver: driver, did: "2004", byteCount: 1).map { Int($0) }
        let maxRPMByte = await readUnsignedBE(driver: driver, did: "2005", byteCount: 1).map { Int($0) * 25 }
        let overRevSec = await readUnsignedBE(driver: driver, did: "2006", byteCount: 2).map { Double($0) * 0.01 }
        let oilChanges = await readUnsignedBE(driver: driver, did: "380C", byteCount: 1).map { Int($0) }
        let lastOilKm = await readUnsignedBE(driver: driver, did: "380E", byteCount: 3).map { Double($0) * 0.1 }
        let tOnHours = await readUnsignedBE(driver: driver, did: "1009", byteCount: 2).map { Double($0) * 0.25 / 60.0 }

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
            ignitionTotalHours: tOnHours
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

    private static func readUnsignedBE(driver: ELM327SessionDriver, did: String, byteCount: Int) async -> UInt64? {
        let cmd = (3 + byteCount <= 7) ? "22\(did) 1" : "22\(did)"
        guard let msgs = try? await driver.sendRawUDS(requestHeader: "18DA10F1", responseHeader: "18DAF110", hexCommand: cmd, timeoutSec: 1.5),
              let msg = msgs.first, msg.payload.count >= 3 + byteCount, msg.payload[0] == 0x62 else {
            return nil
        }
        var acc: UInt64 = 0
        for b in msg.payload[3..<(3 + byteCount)] {
            acc = (acc << 8) | UInt64(b)
        }
        return acc
    }
}
