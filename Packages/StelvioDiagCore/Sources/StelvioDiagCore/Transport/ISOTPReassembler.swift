import Foundation

public struct ReassembledISOTPMessage: Sendable, Equatable {
    public let canSourceHeader: String
    public let payload: [UInt8]
    public let isTruncated: Bool
    public let errorReasonIt: String?

    public var payloadHex: String {
        payload.map { String(format: "%02X", $0) }.joined(separator: " ")
    }
}

/// Riassemblatore ISO 15765-4 (ISO-TP) ed ELM327 per risposte frammentate, accorpate o multi-ECU.
public enum ISOTPReassembler {
    /// Decodifica il testo grezzo ricevuto dall'ELM327 fino al prompt `>`.
    /// Supporta sia frame senza header (`ATS0`, righe esadecimali o prefisso `0: ... 1: ...`) sia frame con header 29-bit (`18DAF110 ...`).
    public static func parseRawELMResponse(_ rawText: String, defaultHeader: String = "18DAF110") -> [ReassembledISOTPMessage] {
        let cleanedLines = rawText
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && $0 != ">" }

        var flatMessages: [ReassembledISOTPMessage] = []
        var buffersByECU: [String: MultiFrameAccumulator] = [:]

        for line in cleanedLines {
            let upper = line.uppercased()
            if upper.contains("NO DATA") || upper.contains("UNABLE TO CONNECT") || upper.contains("STOPPED") || upper.contains("CAN ERROR") || upper.contains("BUS INIT") || upper.contains("BUFFER FULL") || upper == "?" {
                flatMessages.append(
                    ReassembledISOTPMessage(
                        canSourceHeader: defaultHeader,
                        payload: [],
                        isTruncated: false,
                        errorReasonIt: upper
                    )
                )
                continue
            }

            // Formato ELM327 multi-linea con prefisso "0: 62 18 AA ..." / "1: ..." (quando ATH0)
            if let colonIdx = upper.firstIndex(of: ":"), upper.distance(from: upper.startIndex, to: colonIdx) <= 2 {
                let seqStr = upper[..<colonIdx].trimmingCharacters(in: .whitespaces)
                let bodyStr = String(upper[upper.index(after: colonIdx)...])
                let bytes = parseHexBytes(bodyStr)
                if seqStr == "0" || seqStr == "00" {
                    // Può precedere o seguire una riga lunghezza tipo "00C"
                    let acc = buffersByECU[defaultHeader] ?? MultiFrameAccumulator(expectedLength: 0, payload: [], nextSeq: 1, seenSeqs: [])
                    var updated = acc
                    updated.payload.append(contentsOf: bytes)
                    buffersByECU[defaultHeader] = updated
                    continue
                } else if !bytes.isEmpty {
                    var acc = buffersByECU[defaultHeader] ?? MultiFrameAccumulator(expectedLength: 0, payload: [], nextSeq: 1, seenSeqs: [])
                    acc.payload.append(contentsOf: bytes)
                    buffersByECU[defaultHeader] = acc
                    continue
                }
            }

            // Riga lunghezza esadecimale pura prima di `0:` (es. "00E" o "012")
            if upper.count == 3, Int(upper, radix: 16) != nil {
                let expected = Int(upper, radix: 16) ?? 0
                buffersByECU[defaultHeader] = MultiFrameAccumulator(expectedLength: expected, payload: [], nextSeq: 1, seenSeqs: [])
                continue
            }

            // Rileva eventuale header CAN 29-bit in testa (8 caratteri hex tipo 18DAF110) o 11-bit (3 char tipo 7E8 / 4B2 / 5AE)
            let tokens = upper.split(separator: " ").map(String.init)
            var sourceHeader = defaultHeader
            var payloadHexStr = upper

            if tokens.count >= 2, tokens[0].count == 8, UInt32(tokens[0], radix: 16) != nil {
                sourceHeader = tokens[0]
                payloadHexStr = tokens.dropFirst().joined()
            } else if tokens.count >= 2, tokens[0].count == 3, UInt16(tokens[0], radix: 16) != nil {
                sourceHeader = tokens[0]
                payloadHexStr = tokens.dropFirst().joined()
            } else if upper.hasPrefix("18DAF1"), upper.count > 8, !upper.contains(" ") {
                sourceHeader = String(upper.prefix(8))
                payloadHexStr = String(upper.dropFirst(8))
            } else if !upper.contains(" "),
                      upper.count >= 5,
                      upper.count <= 19,
                      upper.count % 2 == 1,
                      upper.allSatisfy({ ("0"..."9").contains($0) || ("A"..."F").contains($0) }),
                      let stdId = UInt16(upper.prefix(3), radix: 16),
                      stdId <= 0x7FF {
                // Frame CAN 11-bit ricevuto con ATH1 + ATS0 (senza spazi: 3 char ID + 2*DLC char dati, es. 4B228381E8000000000)
                sourceHeader = String(upper.prefix(3))
                payloadHexStr = String(upper.dropFirst(3))
            }

            let bytes = parseHexBytes(payloadHexStr)
            guard !bytes.isEmpty else { continue }

            // Se l'header è un ID broadcast CAN 11-bit a 3 cifre non diagnostico (es. 4B2, 5AE, 1F7, 107), restituisce gli 8 byte dati grezzi senza interpretare il primo nibble come PCI ISO-TP o header 29-bit troncato
            if sourceHeader.count == 3, let stdId = UInt16(sourceHeader, radix: 16), !(0x7E0...0x7EF).contains(stdId) {
                flatMessages.append(ReassembledISOTPMessage(canSourceHeader: sourceHeader, payload: bytes, isTruncated: false, errorReasonIt: nil))
                continue
            }

            // Rileva header CAN 29-bit troncato a metà sulla seriale BLE (es. "F1 10 05 62 38 0A 01 56" dove manca "18DA")
            if bytes.count >= 3, bytes[0] == 0xF1, [0x10, 0x18, 0x1A, 0x1E, 0x28, 0x2A, 0x2B, 0x3A, 0x40, 0x58, 0x60, 0x74, 0x80, 0x98, 0x9A, 0xC7, 0xDA].contains(bytes[1]) {
                flatMessages.append(
                    ReassembledISOTPMessage(
                        canSourceHeader: defaultHeader,
                        payload: bytes,
                        isTruncated: true,
                        errorReasonIt: "Frame CAN parziale (header 29-bit troncato su seriale BLE: \(bytes.prefix(3).map { String(format: "%02X", $0) }.joined(separator: " ")))"
                    )
                )
                continue
            }

            // Controllo PCI ISO-TP solo se i dati sembrano un frame CAN completo con byte PCI o se siamo in modalità raw
            // Se inizia direttamente con risposta UDS/OBD valida (`62`, `41`, `43`, `47`, `4A`, `59`, `7F`, `50`) senza PCI (modalità ATCAF1):
            if bytes[0] == 0x62 || bytes[0] == 0x41 || bytes[0] == 0x43 || bytes[0] == 0x47 || bytes[0] == 0x4A || bytes[0] == 0x59 || bytes[0] == 0x7F || bytes[0] == 0x50 {
                flatMessages.append(ReassembledISOTPMessage(canSourceHeader: sourceHeader, payload: bytes, isTruncated: false, errorReasonIt: nil))
                continue
            }

            // Gestione PCI ISO 15765-4 esplicito (`0x..` SF, `1x..` FF, `2x..` CF)
            let pciType = bytes[0] >> 4
            switch pciType {
            case 0x0:
                let sfLen = Int(bytes[0] & 0x0F)
                let avail = Array(bytes.dropFirst())
                if avail.count < sfLen {
                    flatMessages.append(ReassembledISOTPMessage(canSourceHeader: sourceHeader, payload: avail, isTruncated: true, errorReasonIt: "Single Frame troncato: attesi \(sfLen)B, ricevuti \(avail.count)B"))
                } else {
                    flatMessages.append(ReassembledISOTPMessage(canSourceHeader: sourceHeader, payload: Array(avail.prefix(sfLen)), isTruncated: false, errorReasonIt: nil))
                }
            case 0x1:
                guard bytes.count >= 2 else { continue }
                let ffLen = (Int(bytes[0] & 0x0F) << 8) | Int(bytes[1])
                let initialData = Array(bytes.dropFirst(2))
                buffersByECU[sourceHeader] = MultiFrameAccumulator(expectedLength: ffLen, payload: initialData, nextSeq: 1, seenSeqs: [])
            case 0x2:
                let seq = Int(bytes[0] & 0x0F)
                if var acc = buffersByECU[sourceHeader] {
                    if seq != (acc.nextSeq & 0x0F) {
                        flatMessages.append(ReassembledISOTPMessage(canSourceHeader: sourceHeader, payload: acc.payload, isTruncated: true, errorReasonIt: "Sequenza Consecutive Frame errata: atteso \(acc.nextSeq & 0x0F), ricevuto \(seq)"))
                        buffersByECU.removeValue(forKey: sourceHeader)
                    } else {
                        acc.payload.append(contentsOf: bytes.dropFirst())
                        acc.nextSeq += 1
                        if acc.expectedLength > 0 && acc.payload.count >= acc.expectedLength {
                            let finalPayload = Array(acc.payload.prefix(acc.expectedLength))
                            flatMessages.append(ReassembledISOTPMessage(canSourceHeader: sourceHeader, payload: finalPayload, isTruncated: false, errorReasonIt: nil))
                            buffersByECU.removeValue(forKey: sourceHeader)
                        } else {
                            buffersByECU[sourceHeader] = acc
                        }
                    }
                }
            default:
                flatMessages.append(ReassembledISOTPMessage(canSourceHeader: sourceHeader, payload: bytes, isTruncated: false, errorReasonIt: nil))
            }
        }

        // Eventuali buffer multi-frame incompleti rimasti alla fine della risposta -> segnalati esplicitamente come troncati!
        for (hdr, acc) in buffersByECU {
            if acc.expectedLength > 0 && acc.payload.count < acc.expectedLength {
                flatMessages.append(
                    ReassembledISOTPMessage(
                        canSourceHeader: hdr,
                        payload: acc.payload,
                        isTruncated: true,
                        errorReasonIt: "Risposta multi-frame incompleta: ricevuti \(acc.payload.count)B su \(acc.expectedLength)B attesi"
                    )
                )
            } else if !acc.payload.isEmpty {
                let finalPayload = acc.expectedLength > 0 ? Array(acc.payload.prefix(acc.expectedLength)) : acc.payload
                flatMessages.append(ReassembledISOTPMessage(canSourceHeader: hdr, payload: finalPayload, isTruncated: false, errorReasonIt: nil))
            }
        }

        // Filtra eventuali frame UDS transitori `7F <SID> 78` (RequestCorrectlyReceived-ResponsePending) quando la stessa ECU ha inviato anche la risposta finale nel medesimo scambio
        let nonPendingSources = Set(
            flatMessages.compactMap { msg -> String? in
                guard !msg.payload.isEmpty else { return nil }
                if msg.payload.count >= 3 && msg.payload[0] == 0x7F && msg.payload[2] == 0x78 {
                    return nil
                }
                return msg.canSourceHeader.uppercased()
            }
        )
        let filteredMessages = flatMessages.filter { msg in
            if msg.payload.count >= 3 && msg.payload[0] == 0x7F && msg.payload[2] == 0x78 {
                return !nonPendingSources.contains(msg.canSourceHeader.uppercased())
            }
            return true
        }

        return filteredMessages
    }

    public static func parseHexBytes(_ str: String) -> [UInt8] {
        let hexChars = str.uppercased().filter { ("0"..."9").contains($0) || ("A"..."F").contains($0) }
        guard hexChars.count >= 2 else { return [] }
        let usableCount = hexChars.count - (hexChars.count % 2)
        var bytes: [UInt8] = []
        bytes.reserveCapacity(usableCount / 2)
        var idx = hexChars.startIndex
        for _ in 0..<(usableCount / 2) {
            let nextIdx = hexChars.index(idx, offsetBy: 2)
            if let val = UInt8(hexChars[idx..<nextIdx], radix: 16) {
                bytes.append(val)
            }
            idx = nextIdx
        }
        return bytes
    }

    private struct MultiFrameAccumulator {
        var expectedLength: Int
        var payload: [UInt8]
        var nextSeq: Int
        var seenSeqs: Set<Int>
    }
}
