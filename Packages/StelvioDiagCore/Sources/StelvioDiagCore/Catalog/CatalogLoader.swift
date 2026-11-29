import Foundation

public struct ECUVariantSpec: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let displayName: String
    public let modelYears: [Int]
    public let engineCode: String
    public let emissionStandard: String
    public let hasAdBlueSCR: Bool
    public let ecuHardware: String
    public let boschHwNumber: String
    public let fcaHwPartNumber: String
    public let baseSoftware: String
    public let softwareNumber: String
    public let softwareBuild: String
    public let fcaCalNumber: String
    public let bootloader: String
    public let sgwExpectedFromYear: Int
    public let notesIt: String
}

public struct ECUVariantsDocument: Codable, Sendable {
    public let catalogVersion: String
    public let generatedAt: String
    public let vehicleFamily: String
    public let variants: [ECUVariantSpec]
}

public struct VehicleModuleSpec: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let nameIt: String
    public let shortName: String
    public let canBus: String
    public let requiredAdapterCable: String
    public let requestHeader: String
    public let responseHeader: String
    public let supportsInfo: Bool
    public let supportsDTC: Bool
    public let supportsParams: Bool
    public let supportsActuatorsInSpec: Bool
    public let supportsAdjustmentsInSpec: Bool
    public let requiresSGWUnlockForWrites: Bool
    public let expectedOnE6b210: Bool
    public let notesIt: String
}

public struct ModulesDocument: Codable, Sendable {
    public let catalogVersion: String
    public let platform: String
    public let source: String
    public let modules: [VehicleModuleSpec]
}

public struct ParametersDocument: Codable, Sendable {
    public let catalogVersion: String
    public let targetVariantIds: [String]
    public let notesIt: String
    public let parameters: [ParameterDefinition]
}

public struct DTCCatalogDocument: Codable, Sendable {
    public let catalogVersion: String
    public let targetEcu: String
    public let source: String
    public let dtcs: [DTCCatalogEntry]
}

public struct ReplayMarker: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let timestampOffsetSec: Double
    public let label: String

    public init(id: String = UUID().uuidString, timestampOffsetSec: Double, label: String) {
        self.id = id
        self.timestampOffsetSec = timestampOffsetSec
        self.label = label
    }
}

public struct ReplayFrame: Codable, Sendable, Equatable {
    public let timestampOffsetSec: Double
    public let responsesHex: [String: String]
}

public struct ReplayVehicleProfile: Codable, Sendable, Equatable {
    public let vin: String
    public let modelName: String
    public let modelYear: Int
    public let marketOrigin: String
    public let countryOfUse: String
    public let variantId: String
}

public struct ReplaySessionDTC: Codable, Sendable, Equatable {
    public let code: String
    public let ecu: String
    public let serviceOrigin: String
    public let statusByteHex: String
    public let isConfirmed: Bool
    public let isPending: Bool
    public let isHistoric: Bool
    public let warningLamp: Bool
    public let rawDescriptionIt: String
}

public struct ReplayECUIdentity: Codable, Sendable, Equatable {
    public let ecu: String
    public let protocolName: String
    public let vin: String
    public let boschHw: String
    public let fcaHw: String
    public let swNumber: String
    public let calNumber: String
    public let bootSoftware: String

    enum CodingKeys: String, CodingKey {
        case ecu
        case protocolName = "protocol"
        case vin, boschHw, fcaHw, swNumber, calNumber, bootSoftware
    }
}

public struct ReplaySessionTemplate: Codable, Sendable, Equatable, Identifiable {
    public let id: String
    public let titleIt: String
    public let subtitleIt: String
    public let isExampleReplay: Bool
    public let scenarioTag: String
    public let vehicleProfile: ReplayVehicleProfile
    public let adapterIdentity: ELMAdapterIdentity
    public let ecuIdentities: [ReplayECUIdentity]
    public let dtcs: [ReplaySessionDTC]
    public let markers: [ReplayMarker]
    public let frames: [ReplayFrame]
}

public struct ReplaySessionsDocument: Codable, Sendable {
    public let catalogVersion: String
    public let disclaimerIt: String
    public let sessions: [ReplaySessionTemplate]
}

public struct DiagnosticCatalogBundle: Sendable {
    public let variants: [ECUVariantSpec]
    public let modules: [VehicleModuleSpec]
    public let parameters: [ParameterDefinition]
    public let dtcs: [DTCCatalogEntry]
    public let replayDisclaimerIt: String
    public let replaySessions: [ReplaySessionTemplate]

    public var verifiedParameters: [ParameterDefinition] {
        parameters.filter { $0.verificationLevel.isSelectableByDefault }
    }

    public var candidateOrNonApplicableParameters: [ParameterDefinition] {
        parameters.filter { !$0.verificationLevel.isSelectableByDefault }
    }

    public func parameter(id: String) -> ParameterDefinition? {
        parameters.first { $0.id == id }
    }

    public func tripRecordingBatches(variantID: String) -> [[ParameterDefinition]] {
        let eligible = verifiedParameters.filter {
            $0.applicableVariants.isEmpty || $0.applicableVariants.contains(variantID)
        }
        var requestGroups: [[ParameterDefinition]] = []
        var groupIndex: [String: Int] = [:]
        for parameter in PairedSignalEvaluator.enforceAdjacentPairOrder(eligible) {
            let key = "\(parameter.canRequestHeader)|\(parameter.canResponseHeader)|\(parameter.requestHexCommand)"
            if let index = groupIndex[key] {
                requestGroups[index].append(parameter)
            } else {
                groupIndex[key] = requestGroups.count
                requestGroups.append([parameter])
            }
        }
        return stride(from: 0, to: requestGroups.count, by: 8).map { start in
            requestGroups[start..<min(start + 8, requestGroups.count)].flatMap { $0 }
        }
    }
}

public enum CatalogLoader {
    public static func loadBundledCatalog() throws -> DiagnosticCatalogBundle {
        let decoder = JSONDecoder()
        let variantsDoc: ECUVariantsDocument = try decodeResource("ecu_variants_v1", with: decoder)
        let modulesDoc: ModulesDocument = try decodeResource("modules_giorgio_949_v1", with: decoder)
        let paramsDoc: ParametersDocument = try decodeResource("parameters_edc17c69_v1", with: decoder)
        let dtcsDoc: DTCCatalogDocument = try decodeResource("dtc_edc17c69_v1", with: decoder)
        let replaysDoc: ReplaySessionsDocument = try decodeResource("replay_sessions_v1", with: decoder)

        return DiagnosticCatalogBundle(
            variants: variantsDoc.variants,
            modules: modulesDoc.modules,
            parameters: paramsDoc.parameters,
            dtcs: dtcsDoc.dtcs,
            replayDisclaimerIt: replaysDoc.disclaimerIt,
            replaySessions: replaysDoc.sessions
        )
    }

    private static func decodeResource<T: Decodable>(_ name: String, with decoder: JSONDecoder) throws -> T {
        guard let url = Bundle.module.url(forResource: name, withExtension: "json") else {
            throw NSError(
                domain: "StelvioDiagCore.CatalogLoader",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "Risorsa catalogo mancante: \(name).json"]
            )
        }
        let data = try Data(contentsOf: url)
        return try decoder.decode(T.self, from: data)
    }
}
