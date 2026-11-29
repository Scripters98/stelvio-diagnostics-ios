import Foundation

public enum MarketRegion: String, Codable, Sendable, CaseIterable {
    case emeaEurope = "EMEA / Europa (Italia)"
    case northAmerica = "Nord America (AutoAuth)"
    case other = "Altro mercato"
}

public enum SGWUnlockState: Codable, Sendable, Equatable {
    case notRequiredOrPreSGW
    case lockedReadOnlyPermitted(reasonIt: String)
    case autoAuthRequiredMissingPartner(requirementIt: String)
    case autoAuthAuthenticated(sessionExpiresAt: Date)
    case accessDenied(reasonIt: String)
    case sessionExpired(reasonIt: String)
    case serviceOffline(reasonIt: String)

    public var allowsProtectedWrites: Bool {
        switch self {
        case .notRequiredOrPreSGW, .autoAuthAuthenticated: return true
        default: return false
        }
    }

    public var labelIt: String {
        switch self {
        case .notRequiredOrPreSGW: return "SGW assente o sbloccato (scritture subordinate a prerequisiti ODX)"
        case .lockedReadOnlyPermitted(let r): return "SGW attivo — Solo letture consentite (\(r))"
        case .autoAuthRequiredMissingPartner(let r): return "SGW Nord America — Partner AutoAuth richiesto (\(r))"
        case .autoAuthAuthenticated: return "SGW sbloccato via sessione AutoAuth autorizzata"
        case .accessDenied(let r): return "Accesso SGW negato (\(r)) — Letture consentite attive"
        case .sessionExpired(let r): return "Sessione SGW scaduta (\(r)) — Letture consentite attive"
        case .serviceOffline(let r): return "Servizio SGW offline (\(r)) — Letture consentite attive"
        }
    }
}

public struct SGWAssessmentContext: Codable, Sendable, Equatable {
    public let modelYear: Int
    public let marketOrigin: MarketRegion
    public let countryOfUse: String
    public let sgwBypassInstalled: Bool
    public let hasOfficialPartnerSDK: Bool
    public let hasOperatorRegistration: Bool
    public let toolManufacturer: String
    public let toolSerialNumber: String?

    public init(
        modelYear: Int,
        marketOrigin: MarketRegion,
        countryOfUse: String,
        sgwBypassInstalled: Bool = false,
        hasOfficialPartnerSDK: Bool = false,
        hasOperatorRegistration: Bool = false,
        toolManufacturer: String = "KONNWEI",
        toolSerialNumber: String? = nil
    ) {
        self.modelYear = modelYear
        self.marketOrigin = marketOrigin
        self.countryOfUse = countryOfUse
        self.sgwBypassInstalled = sgwBypassInstalled
        self.hasOfficialPartnerSDK = hasOfficialPartnerSDK
        self.hasOperatorRegistration = hasOperatorRegistration
        self.toolManufacturer = toolManufacturer
        self.toolSerialNumber = toolSerialNumber
    }
}

/// Gestore dedicato al Secure Gateway (denominazione ufficiale SGW) con distinzione EMEA / Nord America AutoAuth.
public struct SGWManager: Sendable {
    public init() {}

    public func evaluate(context: SGWAssessmentContext, simulatedServerFailure: String? = nil) -> SGWUnlockState {
        // Letture OBD/UDS ($01, $03, $07, $19, $22) restano SEMPRE permesse anche con SGW attivo.
        if context.modelYear < 2018 {
            return .notRequiredOrPreSGW
        }

        if let failure = simulatedServerFailure {
            switch failure {
            case "access_denied":
                return .accessDenied(reasonIt: "Credenziali operatore o VIN non autorizzati dal server SGW")
            case "session_expired":
                return .sessionExpired(reasonIt: "Token di sessione SGW scaduto; ripetere autenticazione")
            case "offline":
                return .serviceOffline(reasonIt: "Impossibile raggiungere il server di autenticazione SGW")
            default:
                break
            }
        }

        switch context.marketOrigin {
        case .northAmerica:
            let regions = (try? AutoAuthSDKClient.loadBundledSnapshot().regions) ?? []
            let partnerConfig = AutoAuthPartnerConfiguration(
                partnerBaseURL: context.hasOfficialPartnerSDK ? URL(string: "https://partner.example.invalid") : nil,
                clientId: context.hasOfficialPartnerSDK ? "configured" : nil,
                toolManufacturer: context.toolManufacturer,
                toolModel: context.toolManufacturer == "KONNWEI" ? "BLE 5.0" : "VCI",
                toolSerialNumber: context.toolSerialNumber
            )
            let client = AutoAuthSDKClient()
            let report = client.evaluateEligibility(context: context, config: partnerConfig, regions: regions)
            if !report.isToolManufacturerCertified {
                return .autoAuthRequiredMissingPartner(
                    requirementIt: "Adattatore '\(context.toolManufacturer)' NON certificato tra i \(report.certifiedNorthAmericaTools.count) AutoAuth Tool Partners (manca seriale VCI registrabile e accordo Tool Partner su info.autoauth.com/toolvendor/tool-partner-autoauth/)."
                )
            }
            guard context.hasOfficialPartnerSDK else {
                return .autoAuthRequiredMissingPartner(
                    requirementIt: "Manca certificazione Tool Partner e SDK/API ufficiali AutoAuth (https://info.autoauth.com/toolvendor/tool-partner-autoauth/)."
                )
            }
            if !report.hasRegistrableVCISerial {
                return .lockedReadOnlyPermitted(reasonIt: "Seriale hardware VCI non inserito/registrato nei Tools officina AutoAuth.")
            }
            guard context.hasOperatorRegistration else {
                return .lockedReadOnlyPermitted(reasonIt: "Registrazione tecnico/officina su portale AutoAuth mancante.")
            }
            return .autoAuthAuthenticated(sessionExpiresAt: Date().addingTimeInterval(900))

        case .emeaEurope, .other:
            return .lockedReadOnlyPermitted(
                reasonIt: "Su veicoli 2018+ (EMEA/Italia) lo sblocco ufficiale richiede diagnostica autorizzata Stellantis Technical Information / wiTECH 2.0 (technicalinformation.fiat.com). L'app preserva tutte le letture e blocca le scritture se lo SGW non è sbloccato."
            )
        }
    }
}
