import Foundation

/// Profilo GATT BLE supportato dagli adattatori ELM327 / KONNWEI BLE 5.0.
public struct GATTProfileCandidate: Codable, Sendable, Equatable {
    public let name: String
    public let serviceUUID: String
    public let notifyCharacteristicUUID: String
    public let writeCharacteristicUUID: String
    public let notesIt: String

    public init(
        name: String,
        serviceUUID: String,
        notifyCharacteristicUUID: String,
        writeCharacteristicUUID: String,
        notesIt: String
    ) {
        self.name = name
        self.serviceUUID = serviceUUID
        self.notifyCharacteristicUUID = notifyCharacteristicUUID
        self.writeCharacteristicUUID = writeCharacteristicUUID
        self.notesIt = notesIt
    }
}

public enum GATTProfileRegistry {
    /// Elenco ordinato per priorità: primo il profilo seriale trasparente KONNWEI BLE 4.0/5.0 (`FFF0/FFF1/FFF2`).
    public static let knownProfiles: [GATTProfileCandidate] = [
        GATTProfileCandidate(
            name: "KONNWEI BLE 5.0 Transparent UART (Primario)",
            serviceUUID: "FFF0",
            notifyCharacteristicUUID: "FFF1",
            writeCharacteristicUUID: "FFF2",
            notesIt: "Profilo UART standard adottato dagli adattatori KONNWEI BLE 4.0/5.0 (manuale rev. 08/30/2024)."
        ),
        GATTProfileCandidate(
            name: "ISSC / Dual-Mode OBD GATT (Alternativo 18F0)",
            serviceUUID: "18F0",
            notifyCharacteristicUUID: "2AF0",
            writeCharacteristicUUID: "2AF1",
            notesIt: "Variante presente su alcuni lotti hardware OBD BLE multi-profilo."
        ),
        GATTProfileCandidate(
            name: "HM-10 / Nordic Single Characteristic (FFE0)",
            serviceUUID: "FFE0",
            notifyCharacteristicUUID: "FFE1",
            writeCharacteristicUUID: "FFE1",
            notesIt: "Caratteristica unica condivisa in scrittura e notifica (fallback)."
        ),
        GATTProfileCandidate(
            name: "Microchip Transparent UART (49535343)",
            serviceUUID: "49535343-FE7D-4AE5-8FA9-9FAFD205E455",
            notifyCharacteristicUUID: "49535343-1E4D-4BD9-BA61-23C647249616",
            writeCharacteristicUUID: "49535343-8841-43F4-A8D4-ECBE34729BB3",
            notesIt: "Profilo Microchip BM77/RN4870."
        )
    ]

    public static var scanServiceUUIDStrings: [String] {
        knownProfiles.map(\.serviceUUID)
    }
}
