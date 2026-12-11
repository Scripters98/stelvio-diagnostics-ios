import Foundation

public enum Endianness: String, Codable, Sendable {
    case big
    case little
}

/// Natura del segnale: sensore fisico, target comandato, stima ECU o calcolo locale dell'app.
public enum SignalKind: String, Codable, Sendable {
    case sensorMeasured
    case commandedTarget
    case ecuEstimate
    case appCalculated
    case statusCounter

    public var labelIt: String {
        switch self {
        case .sensorMeasured: return "Rilevato da sensore"
        case .commandedTarget: return "Obiettivo comandato"
        case .ecuEstimate: return "Stima / modello ECU"
        case .appCalculated: return "Calcolo app"
        case .statusCounter: return "Stato / contatore"
        }
    }
}

/// Livello di verifica documentale e binaria del parametro.
public enum VerificationLevel: String, Codable, Sendable {
    case verifiedBinaryAndSource
    case standardSAEISO
    case candidateUnverified
    case notApplicableVariant

    public var labelIt: String {
        switch self {
        case .verifiedBinaryAndSource: return "Verificato (ROM + fonte)"
        case .standardSAEISO: return "Standard SAE J1979"
        case .candidateUnverified: return "Variabile candidata (non verificata)"
        case .notApplicableVariant: return "Non applicabile a questa variante"
        }
    }

    public var isSelectableByDefault: Bool {
        self == .verifiedBinaryAndSource || self == .standardSAEISO
    }
}

/// Origine dichiarata per ogni lettura di tensione elettrica.
public enum VoltageOrigin: String, Codable, Sendable {
    case obdPin16ELM
    case obdControlModule0142
    case ecmInternal221955
    case bcmIBS221005
    case bcmModule221004
    case sensor5VReference

    public var labelIt: String {
        switch self {
        case .obdPin16ELM: return "Presa OBD Pin 16 (ELM ATRV)"
        case .obdControlModule0142: return "Modulo controllo OBD ($01 42)"
        case .ecmInternal221955: return "Centralina Motore ECM ($22 1955)"
        case .bcmIBS221005: return "Sensore batteria IBS su BCM ($22 1005)"
        case .bcmModule221004: return "Alimentazione Body Computer BCM ($22 1004)"
        case .sensor5VReference: return "Tensione segnale sensore 0–5V su ECM"
        }
    }
}

/// Livello di priorità per ottimizzare il campionamento su BLE/ELM327 in stile AlfaOBD.
public enum PollingPriorityTier: String, Codable, Sendable {
    case fast
    case medium
    case slow

    public var labelIt: String {
        switch self {
        case .fast: return "Alta (ogni ciclo)"
        case .medium: return "Media (ogni 3 cicli)"
        case .slow: return "Bassa (ogni 10 cicli)"
        }
    }
}

/// Strategia di polling selezionabile in tempo reale dall'utente.
public enum PollingScheduleMode: String, Codable, Sendable, CaseIterable {
    case dpfDedicated = "Dedicato DPF (ΔP + Termico + Rigen.)"
    case priorityOptimized = "Turbo Priorità (AlfaOBD)"
    case uniformEveryCycle = "Uniforme (Tutti i canali)"
}

/// Riscontro tra il profilo veicolo scelto dall'operatore e l'identità software effettivamente letta dalla ECU.
public struct CalibrationVerificationReport: Codable, Sendable, Equatable {
    public let selectedProfileVariantId: String
    public let readECUSoftwareNumber: String?
    public let readFlashSoftwareNumber: String?
    public let verifiedVariantId: String?
    public let isIdentityVerified: Bool
    public let statusSummaryIt: String

    public init(
        selectedProfileVariantId: String,
        readECUSoftwareNumber: String?,
        readFlashSoftwareNumber: String? = nil,
        verifiedVariantId: String?,
        isIdentityVerified: Bool,
        statusSummaryIt: String
    ) {
        self.selectedProfileVariantId = selectedProfileVariantId
        self.readECUSoftwareNumber = readECUSoftwareNumber
        self.readFlashSoftwareNumber = readFlashSoftwareNumber
        self.verifiedVariantId = verifiedVariantId
        self.isIdentityVerified = isIdentityVerified
        self.statusSummaryIt = statusSummaryIt
    }
}

public enum CalibrationIdentityResolver {
    public static func resolve(
        selectedVariantId: String,
        ecuIdentities: [ECUIdentity],
        flightRecorder: ECUFlightRecorderSnapshot? = nil,
        fileInspection: ECUFileInspectionReport? = nil
    ) -> CalibrationVerificationReport {
        let ecmSw = ecuIdentities.first(where: { $0.ecu == "ECM" })?.swNumber?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? flightRecorder?.activeSoftwareNumber?.trimmingCharacters(in: .whitespacesAndNewlines)
        let flashSw = flightRecorder?.flashSoftwareNumber?.trimmingCharacters(in: .whitespacesAndNewlines)
            ?? fileInspection?.detectedSoftwareIds.first

        let candidates = [ecmSw, flashSw].compactMap { $0 }.filter { !$0.isEmpty }
        var matchedVariant: String?
        if candidates.contains(where: { $0.contains("10SW043727") }) {
            matchedVariant = "stelvio-949-22jtdm-210-e6b-g142"
        } else if candidates.contains(where: { $0.contains("10SW021276") }) {
            matchedVariant = "stelvio-949-22jtdm-210-e6b-g141"
        }

        guard let readSw = ecmSw, !readSw.isEmpty else {
            return CalibrationVerificationReport(
                selectedProfileVariantId: selectedVariantId,
                readECUSoftwareNumber: nil,
                readFlashSoftwareNumber: flashSw,
                verifiedVariantId: nil,
                isIdentityVerified: false,
                statusSummaryIt: "Profilo selezionato: \(selectedVariantId) · Identità SW ECU: Non ancora letta (usate soglie generiche 2.2 JTDm)"
            )
        }

        if let matchedVariant {
            let aligned = matchedVariant == selectedVariantId
            let summary = aligned
                ? "Profilo selezionato: \(selectedVariantId) · Identità SW ECU letta: \(readSw) (calibrazione verificata)"
                : "Profilo selezionato: \(selectedVariantId) · Identità SW ECU letta: \(readSw) → regole applicate per calibrazione verificata \(matchedVariant)"
            return CalibrationVerificationReport(
                selectedProfileVariantId: selectedVariantId,
                readECUSoftwareNumber: readSw,
                readFlashSoftwareNumber: flashSw,
                verifiedVariantId: matchedVariant,
                isIdentityVerified: true,
                statusSummaryIt: summary
            )
        }

        return CalibrationVerificationReport(
            selectedProfileVariantId: selectedVariantId,
            readECUSoftwareNumber: readSw,
            readFlashSoftwareNumber: flashSw,
            verifiedVariantId: nil,
            isIdentityVerified: false,
            statusSummaryIt: "Profilo selezionato: \(selectedVariantId) · Identità SW ECU letta: \(readSw) (non mappata a calibrazione verificata)"
        )
    }
}

public struct SourceReference: Codable, Sendable, Equatable {
    public let sourceName: String
    public let sectionOrPage: String
    public let version: String
    public let date: String
    public let applicability: String
    public let testResult: String

    public init(
        sourceName: String,
        sectionOrPage: String,
        version: String,
        date: String,
        applicability: String,
        testResult: String
    ) {
        self.sourceName = sourceName
        self.sectionOrPage = sectionOrPage
        self.version = version
        self.date = date
        self.applicability = applicability
        self.testResult = testResult
    }
}

public struct ParameterDefinition: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let nameIt: String
    public let shortNameIt: String
    public let categoryIt: String
    public let ecu: String
    public let canRequestHeader: String
    public let canResponseHeader: String
    public let serviceHex: String
    public let didOrPidHex: String
    public let expectedByteCount: Int
    public let byteOffset: Int
    public let lengthBytes: Int
    public let endianness: Endianness
    public let isSigned: Bool
    public let scale: Double
    public let offset: Double
    public let unit: String
    public let minValid: Double
    public let maxValid: Double
    public let invalidRawSentinels: [Int]
    public let signalKind: SignalKind
    public let verificationLevel: VerificationLevel
    public let voltageOrigin: VoltageOrigin?
    public let independentPhysicalCheckIt: String?
    public let applicableVariants: [String]
    public let sourceReference: SourceReference

    public var requestHexCommand: String {
        "\(serviceHex)\(didOrPidHex)".uppercased()
    }

    /// Vero se la risposta UDS/OBD rientra in un singolo frame CAN (≤ 7 byte totali incluso SID/DID) con indirizzo fisico unico.
    public var isSingleFrameISOTP: Bool {
        let upperSvc = serviceHex.uppercased()
        guard upperSvc == "22" || upperSvc == "01" else { return false }
        guard !canResponseHeader.contains("*") else { return false }
        let headerBytes = upperSvc == "22" ? 3 : 2
        let payloadLen = max(expectedByteCount, byteOffset + lengthBytes)
        return (headerBytes + payloadLen) <= 7
    }

    /// Comando ottimizzato con suffisso ` 1` (frame-count hint ELM327) su Single-Frame per ridurre i tempi di attesa `ATST`.
    public var optimizedELMCommand: String {
        isSingleFrameISOTP ? "\(requestHexCommand) 1" : requestHexCommand
    }

    /// Priorità di campionamento dedotta in base alla dinamica del segnale.
    public var inferredPriorityTier: PollingPriorityTier {
        let upperSvc = serviceHex.uppercased()
        if upperSvc == "CALC" {
            return .fast
        }
        if upperSvc == "CAN11" {
            return .slow
        }
        let fastIds: Set<String> = [
            "ecm_rpm", "obd_rpm_010c", "ecm_speed", "obd_speed_010d",
            "ecm_boost_target", "ecm_boost_measured", "ecm_vgt_target", "ecm_vgt_measured",
            "ecm_rail_target", "ecm_rail_measured", "ecm_maf_measured", "ecm_maf_target",
            "ecm_fuel_total", "ecm_fuel_req_total", "ecm_egr_target", "ecm_egr_measured",
            "ecm_dpf_diff_pressure", "ecm_throttle_1", "ecm_throttle_2",
            "tcm_torque_nm", "tcm_dna_mode", "ecm_gear"
        ]
        if fastIds.contains(id) {
            return .fast
        }
        let slowCategories: Set<String> = [
            "Identità & Contatori", "Variabili Candidate", "SCR / AdBlue (Solo E6d)", "Alimentazione"
        ]
        let slowIds: Set<String> = [
            "ecm_dpf_km_since_regen", "ecm_dpf_total_regens", "ecm_dpf_interrupted_regens",
            "ecm_dpf_flow_res_regens", "ecm_dpf_mean_distance", "ecm_dpf_mean_duration",
            "ecm_dpf_km_replacement", "ecm_dpf_mean_regen_temp", "ecm_dpf_soot_grams",
            "ecm_dpf_clogging_pct", "ecm_oil_degradation", "ecm_oil_changes_count",
            "ecm_oil_last_change_km", "ecm_oil_next_change_km", "ecm_fuel_water_sensor"
        ]
        if slowIds.contains(id) || slowCategories.contains(categoryIt) || ecu == "RFHUB" || ecu == "BCM" {
            return .slow
        }
        return .medium
    }

    public init(
        id: String,
        nameIt: String,
        shortNameIt: String,
        categoryIt: String,
        ecu: String,
        canRequestHeader: String,
        canResponseHeader: String,
        serviceHex: String,
        didOrPidHex: String,
        expectedByteCount: Int,
        byteOffset: Int,
        lengthBytes: Int,
        endianness: Endianness,
        isSigned: Bool,
        scale: Double,
        offset: Double,
        unit: String,
        minValid: Double,
        maxValid: Double,
        invalidRawSentinels: [Int],
        signalKind: SignalKind,
        verificationLevel: VerificationLevel,
        voltageOrigin: VoltageOrigin? = nil,
        independentPhysicalCheckIt: String? = nil,
        applicableVariants: [String],
        sourceReference: SourceReference
    ) {
        self.id = id
        self.nameIt = nameIt
        self.shortNameIt = shortNameIt
        self.categoryIt = categoryIt
        self.ecu = ecu
        self.canRequestHeader = canRequestHeader
        self.canResponseHeader = canResponseHeader
        self.serviceHex = serviceHex
        self.didOrPidHex = didOrPidHex
        self.expectedByteCount = expectedByteCount
        self.byteOffset = byteOffset
        self.lengthBytes = lengthBytes
        self.endianness = endianness
        self.isSigned = isSigned
        self.scale = scale
        self.offset = offset
        self.unit = unit
        self.minValid = minValid
        self.maxValid = maxValid
        self.invalidRawSentinels = invalidRawSentinels
        self.signalKind = signalKind
        self.verificationLevel = verificationLevel
        self.voltageOrigin = voltageOrigin
        self.independentPhysicalCheckIt = independentPhysicalCheckIt
        self.applicableVariants = applicableVariants
        self.sourceReference = sourceReference
    }
}

public enum DecodingOutcome: Sendable, Equatable {
    case valid(value: Double, rawInt: Int, rawHex: String)
    case truncated(expectedBytes: Int, actualBytes: Int, rawHex: String)
    case negativeResponse(serviceHex: String, nrcHex: String, descriptionIt: String)
    case unexpectedECU(expectedHeader: String, actualHeader: String, rawHex: String)
    case unexpectedDID(expectedPrefix: String, actualPrefix: String, rawHex: String)
    case sentinelUnavailable(rawInt: Int, rawHex: String)
    case outOfRange(value: Double, minValid: Double, maxValid: Double, rawHex: String)
}

public enum ParameterDecoder {
    /// Decodifica una risposta UDS ($62 DID ... / $41 PID ...) verificando rigorosamente centralina, servizio e DID/PID eco.
    public static func decode(
        payload: [UInt8],
        definition: ParameterDefinition,
        sourceHeader: String? = nil
    ) -> DecodingOutcome {
        let hexString = payload.map { String(format: "%02X", $0) }.joined(separator: " ")

        if let src = sourceHeader?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased(),
           !src.isEmpty,
           !definition.canResponseHeader.contains("*"),
           src != definition.canResponseHeader.uppercased() {
            return .unexpectedECU(
                expectedHeader: definition.canResponseHeader.uppercased(),
                actualHeader: src,
                rawHex: hexString
            )
        }

        let upperSvc = definition.serviceHex.uppercased()
        let didClean = definition.didOrPidHex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

        if upperSvc != "CAN11", payload.count >= 3, payload[0] == 0x7F {
            let sid = String(format: "%02X", payload[1])
            let nrc = payload[2]
            let nrcHex = String(format: "%02X", nrc)
            return .negativeResponse(
                serviceHex: sid,
                nrcHex: nrcHex,
                descriptionIt: UDSNegativeResponse.describe(nrc: nrc)
            )
        }

        if upperSvc == "CAN11" {
            if didClean == "04B2" {
                guard let dec = C1CANBroadcastDecoder.decode04B2(payload) else {
                    return .truncated(expectedBytes: 4, actualBytes: payload.count, rawHex: hexString)
                }
                let rawInt: Int
                let value: Double
                if definition.id == "can_oil_pressure_bar" {
                    rawInt = ((Int(payload[0]) & 0x01) << 7) | ((Int(payload[1]) >> 1) & 0x7F)
                    value = dec.oilPressureBar
                } else {
                    rawInt = ((Int(payload[2]) & 0x3F) << 2) | ((Int(payload[3]) >> 6) & 0x03)
                    value = dec.oilTempC
                }
                if value < definition.minValid || value > definition.maxValid {
                    return .outOfRange(value: value, minValid: definition.minValid, maxValid: definition.maxValid, rawHex: hexString)
                }
                return .valid(value: value, rawInt: rawInt, rawHex: hexString)
            }
            if didClean == "05AE" {
                guard let dec = C1CANBroadcastDecoder.decode05AE(payload) else {
                    return .truncated(expectedBytes: 6, actualBytes: payload.count, rawHex: hexString)
                }
                let value = Double(dec.modeRaw)
                if value < definition.minValid || value > definition.maxValid {
                    return .outOfRange(value: value, minValid: definition.minValid, maxValid: definition.maxValid, rawHex: hexString)
                }
                return .valid(value: value, rawInt: dec.modeRaw, rawHex: hexString)
            }
            return .truncated(expectedBytes: definition.expectedByteCount, actualBytes: payload.count, rawHex: hexString)
        }

        let headerLength: Int

        if upperSvc == "22" {
            let expectedSid: UInt8 = 0x62
            let expHi = didClean.count >= 2 ? UInt8(didClean.prefix(2), radix: 16) : nil
            let expLo = didClean.count >= 4 ? UInt8(didClean.dropFirst(2).prefix(2), radix: 16) : nil
            let expPrefix = String(format: "62 %02X %02X", expHi ?? 0, expLo ?? 0)

            guard payload.count >= 3 else {
                return .truncated(expectedBytes: 3 + definition.byteOffset + definition.lengthBytes, actualBytes: payload.count, rawHex: hexString)
            }
            guard payload[0] == expectedSid else {
                let actPrefix = payload.prefix(min(3, payload.count)).map { String(format: "%02X", $0) }.joined(separator: " ")
                return .unexpectedDID(expectedPrefix: expPrefix, actualPrefix: actPrefix, rawHex: hexString)
            }
            if let expHi, let expLo, (payload[1] != expHi || payload[2] != expLo) {
                let actPrefix = String(format: "62 %02X %02X", payload[1], payload[2])
                return .unexpectedDID(expectedPrefix: expPrefix, actualPrefix: actPrefix, rawHex: hexString)
            }
            headerLength = 3
        } else if upperSvc == "01" {
            let expectedSid: UInt8 = 0x41
            let expPid = UInt8(didClean.prefix(2), radix: 16)
            let expPrefix = String(format: "41 %02X", expPid ?? 0)

            guard payload.count >= 2 else {
                return .truncated(expectedBytes: 2 + definition.byteOffset + definition.lengthBytes, actualBytes: payload.count, rawHex: hexString)
            }
            guard payload[0] == expectedSid else {
                let actPrefix = payload.prefix(min(2, payload.count)).map { String(format: "%02X", $0) }.joined(separator: " ")
                return .unexpectedDID(expectedPrefix: expPrefix, actualPrefix: actPrefix, rawHex: hexString)
            }
            if let expPid, payload[1] != expPid {
                let actPrefix = String(format: "41 %02X", payload[1])
                return .unexpectedDID(expectedPrefix: expPrefix, actualPrefix: actPrefix, rawHex: hexString)
            }
            headerLength = 2
        } else {
            headerLength = 2
        }

        let dataBytes = Array(payload.dropFirst(headerLength))
        let requiredSliceEnd = definition.byteOffset + definition.lengthBytes

        guard dataBytes.count >= requiredSliceEnd else {
            return .truncated(expectedBytes: requiredSliceEnd, actualBytes: dataBytes.count, rawHex: hexString)
        }

        let slice = Array(dataBytes[definition.byteOffset..<requiredSliceEnd])
        var rawUnsigned: UInt64 = 0
        switch definition.endianness {
        case .big:
            for b in slice {
                rawUnsigned = (rawUnsigned << 8) | UInt64(b)
            }
        case .little:
            for (idx, b) in slice.enumerated() {
                rawUnsigned |= UInt64(b) << (idx * 8)
            }
        }

        let rawInt: Int
        if definition.isSigned {
            let bitWidth = slice.count * 8
            let signBit = UInt64(1) << (bitWidth - 1)
            if (rawUnsigned & signBit) != 0 {
                let mask = (bitWidth == 64) ? UInt64.max : ((UInt64(1) << bitWidth) - 1)
                let neg = Int64(bitPattern: rawUnsigned | (~mask))
                rawInt = Int(neg)
            } else {
                rawInt = Int(rawUnsigned)
            }
        } else {
            rawInt = Int(rawUnsigned)
        }

        if definition.invalidRawSentinels.contains(rawInt) {
            return .sentinelUnavailable(rawInt: rawInt, rawHex: hexString)
        }

        let value = Double(rawInt) * definition.scale + definition.offset
        if value < definition.minValid || value > definition.maxValid {
            return .outOfRange(value: value, minValid: definition.minValid, maxValid: definition.maxValid, rawHex: hexString)
        }

        return .valid(value: value, rawInt: rawInt, rawHex: hexString)
    }
}

public enum AppCalculatedEvaluator {
    /// Restituisce gli ID dei canali sorgente necessari sul bus per calcolare un parametro `CALC`,
    /// così da acquisirli automaticamente anche se l'operatore seleziona solo il canale derivato.
    public static func requiredSourceParameterIds(for definitionId: String) -> [String] {
        switch definitionId {
        case "calc_power_cv":
            return ["tcm_torque_nm", "ecm_rpm"]
        case "calc_boost_rel_bar":
            return ["ecm_boost_measured", "ecm_baro_pressure"]
        case "calc_km_since_oil_change":
            return ["ecm_odometer", "ecm_oil_last_change_km"]
        default:
            return []
        }
    }

    /// Calcola i segnali derivati (`serviceHex == "CALC"`) dai campioni già acquisiti nel ciclo, a zero traffico CAN aggiuntivo.
    public static func evaluate(definitionId: String, valuesByParamId: [String: Double]) -> Double? {
        switch definitionId {
        case "calc_power_cv":
            guard let torqueNm = valuesByParamId["tcm_torque_nm"],
                  let rpm = valuesByParamId["ecm_rpm"] ?? valuesByParamId["obd_rpm_010c"] else {
                return nil
            }
            return max(0.0, (torqueNm * rpm) / 9549.0 * 1.35962)

        case "calc_boost_rel_bar":
            guard let boostAbs = valuesByParamId["ecm_boost_measured"] else {
                return nil
            }
            let baro = valuesByParamId["ecm_baro_pressure"] ?? 1000.0
            return (boostAbs - baro) / 1000.0

        case "calc_km_since_oil_change":
            guard let odo = valuesByParamId["ecm_odometer"] ?? valuesByParamId["ecm_odometer_hires"],
                  let lastOil = valuesByParamId["ecm_oil_last_change_km"] else {
                return nil
            }
            return max(0.0, odo - lastOil)

        default:
            return nil
        }
    }
}

/// Decodifica testuale dello stato rigenerazione DPF / NSC Euro 6b (`0..7`) condiviso tra broadcast `0x5AE` (bit 4..2) e DID candidato `2218E5`.
public enum EDC17DPFStatusDecoder {
    public static func describe(rawMode: Int) -> String {
        switch rawMode {
        case 0: return "Nessuna rigenerazione attiva (0)"
        case 1: return "Rigenerazione DPF Bassa Intensità — DPF LO (1)"
        case 2: return "Rigenerazione DPF Ordinaria Alta Temp. — DPF HI (2)"
        case 3: return "Rigenerazione Catalizzatore NSC De-NOx (3)"
        case 4: return "Desolfatazione Termica NSC De-SOx (4)"
        case 5: return "Riscaldamento SCR — HeatUp (5)"
        case 6: return "Inattiva / Post-ciclo (6)"
        default: return "Stato sconosciuto (\(rawMode))"
        }
    }
}

public enum UDSNegativeResponse {
    public static func describe(nrc: UInt8) -> String {
        switch nrc {
        case 0x11: return "Servizio non supportato (0x11)"
        case 0x12: return "Sotto-funzione non supportata (0x12)"
        case 0x13: return "Lunghezza messaggio errata (0x13)"
        case 0x22: return "Condizioni non corrette (0x22)"
        case 0x31: return "Parametro/DID non supportato su questa variante (0x31)"
        case 0x33: return "Accesso di sicurezza richiesto / SGW attivo (0x33)"
        case 0x35: return "Chiave di sicurezza non valida (0x35)"
        case 0x78: return "Risposta in elaborazione (0x78)"
        case 0x7E: return "Sotto-funzione non supportata nella sessione attiva (0x7E)"
        case 0x7F: return "Servizio non supportato nella sessione attiva (0x7F)"
        default: return String(format: "Risposta negativa UDS (NRC 0x%02X)", nrc)
        }
    }
}
