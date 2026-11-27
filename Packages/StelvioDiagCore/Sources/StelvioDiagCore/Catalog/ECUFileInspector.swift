import Foundation

public struct ECUFileInspectionReport: Sendable, Equatable {
    public let fileName: String
    public let formatLabel: String
    public let fileSizeBytes: Int
    public let detectedBoschHw: [String]
    public let detectedSoftwareIds: [String]
    public let detectedFcaDrawings: [String]
    public let matchedVariantId: String?
    public let notesIt: [String]
}

/// Ispeziona in sola lettura file locali scelti dall'operatore (.bin, .xdf, .a2l, .odx, .pdx) senza salvarli nel progetto.
public enum ECUFileInspector {
    public static func inspect(fileURL: URL, catalogVariants: [ECUVariantSpec]) throws -> ECUFileInspectionReport {
        let data = try Data(contentsOf: fileURL, options: [.mappedIfSafe])
        let ext = fileURL.pathExtension.lowercased()
        let formatLabel: String
        switch ext {
        case "bin", "ori", "mod": formatLabel = "Dump binario ECU (PFlash / EEPROM)"
        case "xdf": formatLabel = "Definizione mappe TunerPro (.xdf)"
        case "a2l": formatLabel = "Descrizione ASAM MCD-2 MC (.a2l)"
        case "odx", "pdx": formatLabel = "Contenitore diagnostico ASAM MCD-2 D / ISO 22901 (.odx/.pdx)"
        default: formatLabel = "File ECU (\(ext.isEmpty ? "sconosciuto" : ext))"
        }

        let ascii = extractPrintableASCII(from: data, maxBytesToScan: min(data.count, 4_194_304))
        let swIds = uniqueMatches(pattern: #"10SW[0-9]{6}"#, in: ascii)
        let boschHws = uniqueMatches(pattern: #"0281[0-9]{6}"#, in: ascii)
        let fcaNums = uniqueMatches(pattern: #"(?:5055|520[0-9]|521[0-9])[0-9]{4,5}"#, in: ascii)

        let matchedVariant = catalogVariants.first { variant in
            swIds.contains(variant.softwareNumber) || fcaNums.contains(variant.fcaCalNumber)
        }

        var notes: [String] = []
        if data.count == 4_194_304 {
            notes.append("Dimensione esatta 4 MB: compatibile con PFlash Infineon TriCore TC1793 (Bosch EDC17C69).")
        } else if data.count == 196_608 {
            notes.append("Dimensione 192 KB: compatibile con EEPROM interna TC1793.")
        }
        if ext == "bin" || ext == "ori" || ext == "mod" {
            notes.append("Un file .bin contiene calibrazioni e codice macchina: i parametri UDS $22 possono essere verificati solo tramite tabella DID/ODX/A2L applicabile.")
        }
        if let matched = matchedVariant {
            notes.append("Abbinamento verificato con variante catalogo: \(matched.displayName).")
        } else {
            notes.append("Nessun abbinamento diretto alle calibrazioni note nel catalogo base; trattare i parametri proprietari come candidati.")
        }
        notes.append("Il file resta locale sul dispositivo e non viene mai incluso nel repository o nei log CI.")

        return ECUFileInspectionReport(
            fileName: fileURL.lastPathComponent,
            formatLabel: formatLabel,
            fileSizeBytes: data.count,
            detectedBoschHw: boschHws,
            detectedSoftwareIds: swIds,
            detectedFcaDrawings: fcaNums,
            matchedVariantId: matchedVariant?.id,
            notesIt: notes
        )
    }

    private static func extractPrintableASCII(from data: Data, maxBytesToScan: Int) -> String {
        var bytes: [UInt8] = []
        bytes.reserveCapacity(maxBytesToScan / 4)
        let slice = data.prefix(maxBytesToScan)
        var run: [UInt8] = []
        for b in slice {
            if b >= 0x20 && b <= 0x7E {
                run.append(b)
            } else {
                if run.count >= 6 {
                    bytes.append(contentsOf: run)
                    bytes.append(0x0A)
                }
                run.removeAll(keepingCapacity: true)
            }
        }
        if run.count >= 6 {
            bytes.append(contentsOf: run)
        }
        return String(decoding: bytes, as: UTF8.self)
    }

    private static func uniqueMatches(pattern: String, in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, range: range)
        var seen = Set<String>()
        var result: [String] = []
        for m in matches {
            if let r = Range(m.range, in: text) {
                let val = String(text[r])
                if seen.insert(val).inserted {
                    result.append(val)
                }
            }
        }
        return result
    }
}
