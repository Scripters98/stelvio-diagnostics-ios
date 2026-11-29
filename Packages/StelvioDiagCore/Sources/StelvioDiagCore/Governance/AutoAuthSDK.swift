import Foundation

// MARK: - Modelli Pubblici AutoAuth (Compatibility & Portal Config)

/// Matrice pubblica Regione/OEM/Strumenti certificati restituita da `getRegionOemToolCompatibility`.
public struct AutoAuthRegionCompatibility: Codable, Sendable, Equatable, Identifiable {
    public var id: String { regionName }
    public let regionName: String
    public let toolSupported: [String]
    public let supportedOems: [AutoAuthOEMCompatibility]

    public init(regionName: String, toolSupported: [String], supportedOems: [AutoAuthOEMCompatibility]) {
        self.regionName = regionName
        self.toolSupported = toolSupported
        self.supportedOems = supportedOems
    }
}

public struct AutoAuthOEMCompatibility: Codable, Sendable, Equatable {
    public let oemName: String
    public let toolSupported: [String]
    public let supportAll: Bool

    public init(oemName: String, toolSupported: [String], supportAll: Bool) {
        self.oemName = oemName
        self.toolSupported = toolSupported
        self.supportAll = supportAll
    }
}

/// Configurazione pubblica del portale AutoAuth restituita da `getUIConfigs`.
public struct AutoAuthPortalUIConfig: Codable, Sendable, Equatable {
    public struct ShopLimits: Codable, Sendable, Equatable {
        public let standardMaxTools: Int
        public let plusMaxTools: Int
        public let plusMaxUsers: Int
        public let standardMaxUsers: Int
    }

    public struct Prices: Codable, Sendable, Equatable {
        public let standardShop: Double
        public let plusShop: Double
        public let standardUserAddon: Double?
        public let plusUserAddon: Double?
        public let oemRegionAddon: Double?
    }

    public let checkBetaCode: Int?
    public let checkInviteCode: Int?
    public let braintreeMode: String?
    public let baseUrl: String?
    public let busDaysToRespond: Int?
    public let shopMaxValues: ShopLimits?
    public let prices: Prices?
}

public struct AutoAuthCompatibilitySnapshot: Codable, Sendable {
    public let snapshotVersion: String
    public let capturedAtUTC: String
    public let verificationMethod: String
    public let endpoints: [String: String]
    public let awsRequestIds: [String: String]
    public let regions: [AutoAuthRegionCompatibility]
    public let uiConfig: AutoAuthPortalUIConfig
}

// MARK: - Configurazione Tool Partner & Contratti API Ufficiali

/// Configurazione runtime del Partner AutoAuth (solo canali approvati dal fornitore; zero segreti salvati su disco).
public struct AutoAuthPartnerConfiguration: Sendable, Equatable {
    public let partnerBaseURL: URL?
    public let clientId: String?
    public let toolManufacturer: String
    public let toolModel: String
    public let toolSerialNumber: String?

    public init(
        partnerBaseURL: URL? = nil,
        clientId: String? = nil,
        toolManufacturer: String = "KONNWEI",
        toolModel: String = "BLE 5.0",
        toolSerialNumber: String? = nil
    ) {
        self.partnerBaseURL = partnerBaseURL
        self.clientId = clientId
        self.toolManufacturer = toolManufacturer
        self.toolModel = toolModel
        self.toolSerialNumber = toolSerialNumber
    }

    public var isPartnerEndpointConfigured: Bool {
        guard let url = partnerBaseURL, url.scheme?.lowercased() == "https" else { return false }
        return !(clientId?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }
}

/// Esito dettagliato della verifica di ammissibilità (Regione, OEM, Produttore Strumento, Seriale VCI e SDK Partner).
public struct AutoAuthEligibilityReport: Sendable, Equatable {
    public let regionEvaluated: String
    public let targetOEM: String
    public let isRegionNorthAmerica: Bool
    public let isOEMSupportedInRegion: Bool
    public let isToolManufacturerCertified: Bool
    public let hasRegistrableVCISerial: Bool
    public let hasPartnerSDKConfiguration: Bool
    public let certifiedNorthAmericaTools: [String]
    public let blockingReasonsIt: [String]
    public let requiredOnboardingArtifactIt: String

    public var isEligibleForOfficialAutoAuthUnlock: Bool {
        blockingReasonsIt.isEmpty
    }
}

public struct AutoAuthTokenRequest: Codable, Sendable, Equatable {
    public let grantType: String
    public let clientId: String
    public let username: String
    public let password: String
    public let toolManufacturer: String
    public let toolSerialNumber: String

    enum CodingKeys: String, CodingKey {
        case grantType = "grant_type"
        case clientId = "client_id"
        case username
        case password
        case toolManufacturer = "tool_manufacturer"
        case toolSerialNumber = "tool_serial_number"
    }
}

public struct AutoAuthTokenResponse: Codable, Sendable, Equatable {
    public let accessToken: String
    public let tokenType: String
    public let expiresIn: Int
    public let scope: String?

    enum CodingKeys: String, CodingKey {
        case accessToken = "access_token"
        case tokenType = "token_type"
        case expiresIn = "expires_in"
        case scope
    }
}

public struct AutoAuthSGWChallengeRequest: Codable, Sendable, Equatable {
    public let oem: String
    public let region: String
    public let vin: String
    public let sgwCanAddress: String
    public let udsSecurityLevel: String
    public let challengeSeedHex: String
    public let toolManufacturer: String
    public let toolSerialNumber: String

    enum CodingKeys: String, CodingKey {
        case oem
        case region
        case vin
        case sgwCanAddress = "sgw_can_address"
        case udsSecurityLevel = "uds_security_level"
        case challengeSeedHex = "challenge_seed_hex"
        case toolManufacturer = "tool_manufacturer"
        case toolSerialNumber = "tool_serial_number"
    }
}

public struct AutoAuthSGWChallengeResponse: Codable, Sendable, Equatable {
    public let responseKeyHex: String
    public let sessionExpiresAtISO8601: String?
    public let expiresInSeconds: Int?
    public let auditTransactionId: String?

    enum CodingKeys: String, CodingKey {
        case responseKeyHex = "response_key_hex"
        case sessionExpiresAtISO8601 = "session_expires_at"
        case expiresInSeconds = "expires_in_seconds"
        case auditTransactionId = "audit_transaction_id"
    }
}

public struct AutoAuthAPIErrorPayload: Codable, Sendable, Equatable {
    public let error: String?
    public let code: String?
    public let message: String?
}

/// Traccia redatta di ogni chiamata HTTP pubblica/Partner o comando UDS SGW eseguita durante verifica o sblocco.
public struct AutoAuthAPICallTrace: Sendable, Equatable, Identifiable {
    public let id: String
    public let timestamp: Date
    public let stepNameIt: String
    public let methodAndTarget: String
    public let redactedRequestSummary: String
    public let httpOrUDSStatus: String
    public let redactedResponseSummary: String
    public let latencyMs: Double
    public let isSuccess: Bool

    public init(
        id: String = UUID().uuidString,
        timestamp: Date = Date(),
        stepNameIt: String,
        methodAndTarget: String,
        redactedRequestSummary: String,
        httpOrUDSStatus: String,
        redactedResponseSummary: String,
        latencyMs: Double,
        isSuccess: Bool
    ) {
        self.id = id
        self.timestamp = timestamp
        self.stepNameIt = stepNameIt
        self.methodAndTarget = methodAndTarget
        self.redactedRequestSummary = redactedRequestSummary
        self.httpOrUDSStatus = httpOrUDSStatus
        self.redactedResponseSummary = redactedResponseSummary
        self.latencyMs = latencyMs
        self.isSuccess = isSuccess
    }
}

// MARK: - Protocollo Trasporto HTTP & Bridge SDK Nativo

public protocol AutoAuthHTTPTransportProtocol: Sendable {
    func execute(request: URLRequest) async throws -> (Data, HTTPURLResponse)
}

public struct URLSessionAutoAuthHTTPTransport: AutoAuthHTTPTransportProtocol {
    public init() {}

    public func execute(request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        var req = request
        req.timeoutInterval = 8.0
        let (data, response) = try await URLSession.shared.data(for: req)
        guard let http = response as? HTTPURLResponse else {
            throw URLError(.badServerResponse)
        }
        return (data, http)
    }
}

/// Bridge per SDK nativo AutoAuth (es. `.xcframework` fornito agli AutoAuth Tool Partner) o REST Partner configurato.
public protocol AutoAuthNativeSDKBridgeProtocol: Sendable {
    func requestPartnerToken(
        config: AutoAuthPartnerConfiguration,
        username: String,
        passwordSecret: String
    ) async throws -> AutoAuthTokenResponse

    func signSGWChallenge(
        config: AutoAuthPartnerConfiguration,
        bearerToken: String,
        challenge: AutoAuthSGWChallengeRequest
    ) async throws -> AutoAuthSGWChallengeResponse
}

public enum AutoAuthClientError: Error, LocalizedError, Sendable, Equatable {
    case partnerSDKNotConfigured(String)
    case accessDenied(String)
    case sessionExpired(String)
    case serviceOffline(String)
    case invalidServerPayload(String)

    public var errorDescription: String? {
        switch self {
        case .partnerSDKNotConfigured(let msg): return "Configurazione Partner SDK mancante: \(msg)"
        case .accessDenied(let msg): return "Accesso AutoAuth negato: \(msg)"
        case .sessionExpired(let msg): return "Sessione AutoAuth scaduta: \(msg)"
        case .serviceOffline(let msg): return "Servizio AutoAuth non raggiungibile: \(msg)"
        case .invalidServerPayload(let msg): return "Risposta AutoAuth non valida: \(msg)"
        }
    }
}

/// Implementazione standard REST Tool Partner verso un `partnerBaseURL` esplicitamente autorizzato e configurato.
public struct AutoAuthPartnerRESTBridge: AutoAuthNativeSDKBridgeProtocol {
    private let http: AutoAuthHTTPTransportProtocol

    public init(http: AutoAuthHTTPTransportProtocol = URLSessionAutoAuthHTTPTransport()) {
        self.http = http
    }

    public func requestPartnerToken(
        config: AutoAuthPartnerConfiguration,
        username: String,
        passwordSecret: String
    ) async throws -> AutoAuthTokenResponse {
        guard let baseURL = config.partnerBaseURL,
              let clientId = config.clientId, !clientId.isEmpty,
              let serial = config.toolSerialNumber, !serial.isEmpty else {
            throw AutoAuthClientError.partnerSDKNotConfigured(
                "Servono `partnerBaseURL` HTTPS, `clientId` Partner e `toolSerialNumber` registrato."
            )
        }

        let endpoint = baseURL.appendingPathComponent("v1/oauth/token")
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        let body = AutoAuthTokenRequest(
            grantType: "password",
            clientId: clientId,
            username: username,
            password: passwordSecret,
            toolManufacturer: config.toolManufacturer,
            toolSerialNumber: serial
        )
        req.httpBody = try JSONEncoder().encode(body)

        let (data, httpResp) = try await performTransportCall(req)
        try validateHTTPStatus(httpResp.statusCode, data: data)
        do {
            return try JSONDecoder().decode(AutoAuthTokenResponse.self, from: data)
        } catch {
            throw AutoAuthClientError.invalidServerPayload("Decodifica TokenResponse fallita")
        }
    }

    public func signSGWChallenge(
        config: AutoAuthPartnerConfiguration,
        bearerToken: String,
        challenge: AutoAuthSGWChallengeRequest
    ) async throws -> AutoAuthSGWChallengeResponse {
        guard let baseURL = config.partnerBaseURL else {
            throw AutoAuthClientError.partnerSDKNotConfigured("`partnerBaseURL` non configurato.")
        }

        let endpoint = baseURL.appendingPathComponent("v1/sgw/fca/unlock")
        var req = URLRequest(url: endpoint)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        req.httpBody = try JSONEncoder().encode(challenge)

        let (data, httpResp) = try await performTransportCall(req)
        try validateHTTPStatus(httpResp.statusCode, data: data)
        do {
            return try JSONDecoder().decode(AutoAuthSGWChallengeResponse.self, from: data)
        } catch {
            throw AutoAuthClientError.invalidServerPayload("Decodifica SGWChallengeResponse fallita")
        }
    }

    private func performTransportCall(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        do {
            return try await http.execute(request: request)
        } catch let urlErr as URLError {
            throw AutoAuthClientError.serviceOffline("Errore rete (\(urlErr.code.rawValue)): \(urlErr.localizedDescription)")
        } catch let authErr as AutoAuthClientError {
            throw authErr
        } catch {
            throw AutoAuthClientError.serviceOffline(error.localizedDescription)
        }
    }

    private func validateHTTPStatus(_ statusCode: Int, data: Data) throws {
        if (200...299).contains(statusCode) { return }
        let parsedErr = try? JSONDecoder().decode(AutoAuthAPIErrorPayload.self, from: data)
        let codeStr = (parsedErr?.code ?? parsedErr?.error ?? "").uppercased()
        let msg = parsedErr?.message ?? "HTTP \(statusCode)"

        if statusCode == 401 && codeStr.contains("EXPIRED") {
            throw AutoAuthClientError.sessionExpired(msg)
        }
        if statusCode == 401 || statusCode == 403 {
            throw AutoAuthClientError.accessDenied("\(msg) [HTTP \(statusCode)]")
        }
        if statusCode >= 500 || statusCode == 429 {
            throw AutoAuthClientError.serviceOffline("Servizio non disponibile [HTTP \(statusCode)]: \(msg)")
        }
        throw AutoAuthClientError.invalidServerPayload("HTTP \(statusCode): \(msg)")
    }
}

/// Trasporto HTTP mock deterministico per test CLI/XCTest e simulazione scenari in UI senza chiamare server non autorizzati.
public actor MockAutoAuthHTTPTransport: AutoAuthHTTPTransportProtocol {
    public enum Scenario: Sendable, Equatable {
        case successFullUnlock
        case accessDenied401
        case sessionExpiredOnUnlock401
        case serviceOffline
        case uncertifiedTool403
    }

    private let scenario: Scenario

    public init(scenario: Scenario) {
        self.scenario = scenario
    }

    public func execute(request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        guard let url = request.url else {
            throw URLError(.badURL)
        }

        if scenario == .serviceOffline {
            throw URLError(.notConnectedToInternet)
        }

        let path = url.path
        if path.hasSuffix("/v1/oauth/token") {
            switch scenario {
            case .accessDenied401:
                return jsonResponse(url: url, statusCode: 401, payload: [
                    "error": "invalid_client_or_credentials",
                    "code": "ACCESS_DENIED",
                    "message": "Credenziali operatore o abbonamento officina non validi."
                ])
            case .uncertifiedTool403:
                return jsonResponse(url: url, statusCode: 403, payload: [
                    "error": "tool_not_registered",
                    "code": "TOOL_NOT_REGISTERED",
                    "message": "Seriale strumento non censito nel portale AutoAuth Tools."
                ])
            case .successFullUnlock, .sessionExpiredOnUnlock401:
                return jsonResponse(url: url, statusCode: 200, payload: [
                    "access_token": "mock_jwt_partner_secret_token_value",
                    "token_type": "Bearer",
                    "expires_in": 900,
                    "scope": "sgw:fca:nafta"
                ])
            case .serviceOffline:
                throw URLError(.notConnectedToInternet)
            }
        }

        if path.hasSuffix("/v1/sgw/fca/unlock") {
            switch scenario {
            case .sessionExpiredOnUnlock401:
                return jsonResponse(url: url, statusCode: 401, payload: [
                    "error": "token_expired",
                    "code": "TOKEN_EXPIRED",
                    "message": "Token Partner AutoAuth scaduto prima della firma challenge SGW."
                ])
            case .successFullUnlock:
                return jsonResponse(url: url, statusCode: 200, payload: [
                    "response_key_hex": "CAFEBABE",
                    "session_expires_at": "2026-11-27T16:00:00Z",
                    "expires_in_seconds": 900,
                    "audit_transaction_id": "AA-NA-SIM-949001"
                ])
            default:
                return jsonResponse(url: url, statusCode: 403, payload: [
                    "error": "access_denied",
                    "code": "ACCESS_DENIED",
                    "message": "Sblocco VIN non autorizzato."
                ])
            }
        }

        return jsonResponse(url: url, statusCode: 404, payload: ["error": "not_found"])
    }

    private func jsonResponse(url: URL, statusCode: Int, payload: [String: Any]) -> (Data, HTTPURLResponse) {
        let data = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data()
        let resp = HTTPURLResponse(
            url: url,
            statusCode: statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        return (data, resp)
    }
}

// MARK: - Client SDK AutoAuth Nord America

/// Gestore integrato AutoAuth Nord America: verifica endpoint pubblici di compatibilità, valuta idoneità e orchestra UDS `$27` + Cloud Partner SDK senza mai eseguire retry sulle scritture.
public actor AutoAuthSDKClient {
    public static let publicCompatibilityURL = URL(string: "https://te3hog68tb.execute-api.us-west-2.amazonaws.com/dev/ui/getRegionOemToolCompatibility")!
    public static let publicUIConfigsURL = URL(string: "https://te3hog68tb.execute-api.us-west-2.amazonaws.com/dev/ui/getUIConfigs")!

    private let publicHTTP: AutoAuthHTTPTransportProtocol
    private let partnerBridge: AutoAuthNativeSDKBridgeProtocol

    public init(
        publicHTTP: AutoAuthHTTPTransportProtocol = URLSessionAutoAuthHTTPTransport(),
        partnerBridge: AutoAuthNativeSDKBridgeProtocol? = nil
    ) {
        self.publicHTTP = publicHTTP
        self.partnerBridge = partnerBridge ?? AutoAuthPartnerRESTBridge(http: publicHTTP)
    }

    /// Carica lo snapshot verificato dal repository (`autoauth_compatibility_snapshot_v1.json`).
    public static func loadBundledSnapshot() throws -> AutoAuthCompatibilitySnapshot {
        guard let url = Bundle.module.url(forResource: "autoauth_compatibility_snapshot_v1", withExtension: "json") else {
            throw NSError(
                domain: "StelvioDiagCore.AutoAuthSDK",
                code: 404,
                userInfo: [NSLocalizedDescriptionKey: "Snapshot autoauth_compatibility_snapshot_v1.json mancante"]
            )
        }
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode(AutoAuthCompatibilitySnapshot.self, from: data)
    }

    /// Esegue una verifica GET reale e di sola lettura sugli endpoint pubblici CORS del portale AutoAuth.
    /// In assenza di rete (es. sandbox offline), ripiega in modo trasparente sullo snapshot bundled dichiarandolo.
    public func verifyPublicEndpointsLive() async -> (
        regions: [AutoAuthRegionCompatibility],
        uiConfig: AutoAuthPortalUIConfig?,
        traces: [AutoAuthAPICallTrace],
        usedFallbackSnapshot: Bool
    ) {
        var traces: [AutoAuthAPICallTrace] = []
        var liveRegions: [AutoAuthRegionCompatibility]?
        var liveConfig: AutoAuthPortalUIConfig?
        var usedFallback = false

        // 1. GET getRegionOemToolCompatibility
        let t0 = Date()
        do {
            var req = URLRequest(url: Self.publicCompatibilityURL)
            req.httpMethod = "GET"
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, httpResp) = try await publicHTTP.execute(request: req)
            let latMs = Date().timeIntervalSince(t0) * 1000.0
            let decoded = try JSONDecoder().decode([AutoAuthRegionCompatibility].self, from: data)
            liveRegions = decoded
            let reqId = httpResp.value(forHTTPHeaderField: "x-amzn-requestid") ?? "-"
            let naToolsCount = decoded.first(where: { $0.regionName == "North America" })?.toolSupported.count ?? 0
            traces.append(
                AutoAuthAPICallTrace(
                    stepNameIt: "Verifica Pubblica Regioni/OEM/Strumenti",
                    methodAndTarget: "GET /dev/ui/getRegionOemToolCompatibility",
                    redactedRequestSummary: "Header Accept: application/json (CORS pubblico)",
                    httpOrUDSStatus: "HTTP \(httpResp.statusCode)",
                    redactedResponseSummary: "\(decoded.count) regioni; Nord America = \(naToolsCount) tool partner; AWS RequestId: \(reqId)",
                    latencyMs: latMs,
                    isSuccess: (200...299).contains(httpResp.statusCode)
                )
            )
        } catch {
            let latMs = Date().timeIntervalSince(t0) * 1000.0
            usedFallback = true
            traces.append(
                AutoAuthAPICallTrace(
                    stepNameIt: "Verifica Pubblica Regioni/OEM/Strumenti (Fallback Snapshot)",
                    methodAndTarget: "GET /dev/ui/getRegionOemToolCompatibility",
                    redactedRequestSummary: "Header Accept: application/json",
                    httpOrUDSStatus: "OFFLINE / FALLBACK",
                    redactedResponseSummary: "Rete assente (\(error.localizedDescription)); caricato snapshot verificato 2026-11-27.",
                    latencyMs: latMs,
                    isSuccess: false
                )
            )
        }

        // 2. GET getUIConfigs
        let t1 = Date()
        do {
            var req = URLRequest(url: Self.publicUIConfigsURL)
            req.httpMethod = "GET"
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            let (data, httpResp) = try await publicHTTP.execute(request: req)
            let latMs = Date().timeIntervalSince(t1) * 1000.0
            let decoded = try JSONDecoder().decode(AutoAuthPortalUIConfig.self, from: data)
            liveConfig = decoded
            let stdPrice = decoded.prices.map { String(format: "$%.0f", $0.standardShop) } ?? "-"
            traces.append(
                AutoAuthAPICallTrace(
                    stepNameIt: "Verifica Pubblica Configurazione Portale",
                    methodAndTarget: "GET /dev/ui/getUIConfigs",
                    redactedRequestSummary: "Header Accept: application/json (CORS pubblico)",
                    httpOrUDSStatus: "HTTP \(httpResp.statusCode)",
                    redactedResponseSummary: "Piano Standard \(stdPrice), max \(decoded.shopMaxValues?.standardMaxTools ?? 0) tool; braintreeMode=\(decoded.braintreeMode ?? "-")",
                    latencyMs: latMs,
                    isSuccess: (200...299).contains(httpResp.statusCode)
                )
            )
        } catch {
            let latMs = Date().timeIntervalSince(t1) * 1000.0
            usedFallback = true
            traces.append(
                AutoAuthAPICallTrace(
                    stepNameIt: "Verifica Pubblica Configurazione Portale (Fallback Snapshot)",
                    methodAndTarget: "GET /dev/ui/getUIConfigs",
                    redactedRequestSummary: "Header Accept: application/json",
                    httpOrUDSStatus: "OFFLINE / FALLBACK",
                    redactedResponseSummary: "Rete assente (\(error.localizedDescription)); caricato snapshot verificato 2026-11-27.",
                    latencyMs: latMs,
                    isSuccess: false
                )
            )
        }

        let snapshot = try? Self.loadBundledSnapshot()
        let finalRegions = liveRegions ?? snapshot?.regions ?? []
        let finalConfig = liveConfig ?? snapshot?.uiConfig
        return (finalRegions, finalConfig, traces, usedFallback)
    }

    /// Valuta l'ammissibilità esatta per vettura, mercato, produttore adattatore, seriale VCI e SDK Partner.
    public nonisolated func evaluateEligibility(
        context: SGWAssessmentContext,
        config: AutoAuthPartnerConfiguration,
        regions: [AutoAuthRegionCompatibility]
    ) -> AutoAuthEligibilityReport {
        let naRegion = regions.first { $0.regionName.caseInsensitiveCompare("North America") == .orderedSame }
        let euRegion = regions.first { $0.regionName.caseInsensitiveCompare("Europe") == .orderedSame }
        let naTools = naRegion?.toolSupported ?? []

        let isNorthAmerica = context.marketOrigin == .northAmerica
        let selectedRegion = isNorthAmerica ? naRegion : euRegion
        let oemSupported = selectedRegion?.supportedOems.contains(where: {
            $0.oemName.localizedCaseInsensitiveContains("Stellantis") || $0.oemName.localizedCaseInsensitiveContains("FCA")
        }) ?? false

        let normalizedMfr = config.toolManufacturer.trimmingCharacters(in: .whitespacesAndNewlines)
        let isCertifiedTool = naTools.contains { tool in
            tool.caseInsensitiveCompare(normalizedMfr) == .orderedSame
                || tool.localizedCaseInsensitiveContains(normalizedMfr)
        }
        let hasSerial = !(config.toolSerialNumber?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
        let hasPartnerConfig = config.isPartnerEndpointConfigured || context.hasOfficialPartnerSDK

        var blockers: [String] = []
        if context.modelYear < 2018 {
            return AutoAuthEligibilityReport(
                regionEvaluated: context.marketOrigin.rawValue,
                targetOEM: "Stellantis/FCA",
                isRegionNorthAmerica: isNorthAmerica,
                isOEMSupportedInRegion: true,
                isToolManufacturerCertified: isCertifiedTool,
                hasRegistrableVCISerial: hasSerial,
                hasPartnerSDKConfiguration: hasPartnerConfig,
                certifiedNorthAmericaTools: naTools,
                blockingReasonsIt: [],
                requiredOnboardingArtifactIt: "Veicolo pre-SGW (MY < 2018): AutoAuth non richiesto."
            )
        }

        if !isNorthAmerica {
            let euOems = euRegion?.supportedOems.map(\.oemName).joined(separator: ", ") ?? "Nissan"
            blockers.append("Mercato \(context.marketOrigin.rawValue): AutoAuth Europe copre solo [\(euOems)] e NON Stellantis/FCA. Su Stelvio EMEA 2018+ lo sblocco ufficiale richiede Stellantis Technical Information / wiTECH 2.0.")
        } else if !oemSupported {
            blockers.append("OEM Stellantis/FCA non risultante attivo nella regione selezionata.")
        }

        if !isCertifiedTool {
            blockers.append("Adattatore '\(normalizedMfr) \(config.toolModel)' NON presente nella lista ufficiale dei \(naTools.count) AutoAuth Tool Partners (tra cui Launch, Autel US Inc, Topdon, Bosch, Snap-on).")
        }

        if !hasSerial {
            blockers.append("Seriale hardware VCI registrabile mancante (obbligatorio su portale AutoAuth -> Tools).")
        }

        if !hasPartnerConfig {
            blockers.append("Mancano `partnerBaseURL` HTTPS e `clientId` ottenuti firmando l'accordo ufficiale AutoAuth Tool Partner (https://info.autoauth.com/toolvendor/tool-partner-autoauth/).")
        }

        return AutoAuthEligibilityReport(
            regionEvaluated: isNorthAmerica ? "North America" : "Europe",
            targetOEM: "Stellantis/FCA",
            isRegionNorthAmerica: isNorthAmerica,
            isOEMSupportedInRegion: oemSupported,
            isToolManufacturerCertified: isCertifiedTool,
            hasRegistrableVCISerial: hasSerial,
            hasPartnerSDKConfiguration: hasPartnerConfig,
            certifiedNorthAmericaTools: naTools,
            blockingReasonsIt: blockers,
            requiredOnboardingArtifactIt: "Contratto ISS AutoAuth Tool Partner + registrazione seriale VCI certificato + iscrizione tecnico/officina su webapp.autoauth.com"
        )
    }

    /// Esegue la sequenza end-to-end ufficiale AutoAuth Nord America (OAuth2 Partner -> UDS 10 03 -> UDS 27 01 -> Cloud Challenge Sign -> UDS 27 02) senza mai ritentare scritture e preservando sempre le letture in caso di errore.
    public func performSGWUnlock(
        driver: ELM327SessionDriver,
        context: SGWAssessmentContext,
        config: AutoAuthPartnerConfiguration,
        operatorUsername: String,
        operatorPasswordSecret: String,
        vin: String,
        sgwRequestHeader: String = "18DADAF1",
        sgwResponseHeader: String = "18DAF1DA",
        compatibilityRegions: [AutoAuthRegionCompatibility]? = nil
    ) async -> (state: SGWUnlockState, traces: [AutoAuthAPICallTrace]) {
        var traces: [AutoAuthAPICallTrace] = []
        let redactedVIN = Self.redactVIN(vin)

        if context.modelYear < 2018 {
            return (.notRequiredOrPreSGW, traces)
        }

        let regions: [AutoAuthRegionCompatibility]
        if let provided = compatibilityRegions {
            regions = provided
        } else {
            regions = (try? Self.loadBundledSnapshot().regions) ?? []
        }

        let eligibility = evaluateEligibility(context: context, config: config, regions: regions)
        guard eligibility.isEligibleForOfficialAutoAuthUnlock else {
            let firstReason = eligibility.blockingReasonsIt.joined(separator: " | ")
            traces.append(
                AutoAuthAPICallTrace(
                    stepNameIt: "0. Preflight Ammissibilità AutoAuth",
                    methodAndTarget: "LOCAL + Compatibility Matrix",
                    redactedRequestSummary: "Regione=\(eligibility.regionEvaluated), Tool=\(config.toolManufacturer), VIN=\(redactedVIN)",
                    httpOrUDSStatus: "BLOCCATO",
                    redactedResponseSummary: firstReason,
                    latencyMs: 0,
                    isSuccess: false
                )
            )
            if !eligibility.isRegionNorthAmerica {
                return (.lockedReadOnlyPermitted(reasonIt: firstReason), traces)
            }
            return (.autoAuthRequiredMissingPartner(requirementIt: firstReason), traces)
        }

        guard !operatorUsername.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !operatorPasswordSecret.isEmpty else {
            let reason = "Credenziali operatore AutoAuth mancanti; letture OBD/UDS invariate."
            return (.lockedReadOnlyPermitted(reasonIt: reason), traces)
        }

        // Passo 1: Autenticazione Partner OAuth2 / Bearer JWT
        let tAuth = Date()
        let tokenResp: AutoAuthTokenResponse
        do {
            tokenResp = try await partnerBridge.requestPartnerToken(
                config: config,
                username: operatorUsername,
                passwordSecret: operatorPasswordSecret
            )
            traces.append(
                AutoAuthAPICallTrace(
                    stepNameIt: "1. Autenticazione Partner OAuth2",
                    methodAndTarget: "POST \(config.partnerBaseURL?.host ?? "partner-api")/v1/oauth/token",
                    redactedRequestSummary: "client_id=\(config.clientId ?? "-"), user=\(operatorUsername), password=***, tool=\(config.toolManufacturer), serial=\(config.toolSerialNumber ?? "-")",
                    httpOrUDSStatus: "HTTP 200",
                    redactedResponseSummary: "token=Bearer ***, expires_in=\(tokenResp.expiresIn)s, scope=\(tokenResp.scope ?? "-")",
                    latencyMs: Date().timeIntervalSince(tAuth) * 1000.0,
                    isSuccess: true
                )
            )
        } catch let authErr as AutoAuthClientError {
            traces.append(
                AutoAuthAPICallTrace(
                    stepNameIt: "1. Autenticazione Partner OAuth2",
                    methodAndTarget: "POST \(config.partnerBaseURL?.host ?? "partner-api")/v1/oauth/token",
                    redactedRequestSummary: "client_id=\(config.clientId ?? "-"), user=\(operatorUsername), password=***",
                    httpOrUDSStatus: "ERRORE AUTH",
                    redactedResponseSummary: authErr.localizedDescription,
                    latencyMs: Date().timeIntervalSince(tAuth) * 1000.0,
                    isSuccess: false
                )
            )
            return (mapClientErrorToSGWState(authErr), traces)
        } catch {
            return (.serviceOffline(reasonIt: error.localizedDescription), traces)
        }

        // Passo 2: UDS Extended Session (`10 03`) verso SGW
        let tSess = Date()
        do {
            let sessMsgs = try await driver.sendRawUDS(
                requestHeader: sgwRequestHeader,
                responseHeader: sgwResponseHeader,
                hexCommand: "1003",
                timeoutSec: 2.0
            )
            guard let first = sessMsgs.first, first.payload.first == 0x50 else {
                let errDesc = sessMsgs.first?.errorReasonIt ?? "Nessuna risposta 0x50 a 10 03 su \(sgwRequestHeader)"
                traces.append(
                    AutoAuthAPICallTrace(
                        stepNameIt: "2. Sessione Estesa SGW (UDS 10 03)",
                        methodAndTarget: "CAN \(sgwRequestHeader) -> \(sgwResponseHeader)",
                        redactedRequestSummary: "10 03",
                        httpOrUDSStatus: "UDS FALLITO",
                        redactedResponseSummary: errDesc,
                        latencyMs: Date().timeIntervalSince(tSess) * 1000.0,
                        isSuccess: false
                    )
                )
                return (.lockedReadOnlyPermitted(reasonIt: errDesc), traces)
            }
            traces.append(
                AutoAuthAPICallTrace(
                    stepNameIt: "2. Sessione Estesa SGW (UDS 10 03)",
                    methodAndTarget: "CAN \(sgwRequestHeader) -> \(sgwResponseHeader)",
                    redactedRequestSummary: "10 03",
                    httpOrUDSStatus: "UDS 50 03",
                    redactedResponseSummary: first.payloadHex,
                    latencyMs: Date().timeIntervalSince(tSess) * 1000.0,
                    isSuccess: true
                )
            )
        } catch {
            return (.serviceOffline(reasonIt: "Errore bus OBD durante 10 03 SGW: \(error.localizedDescription)"), traces)
        }

        // Passo 3: UDS Request Seed (`27 01`) -> `67 01 <seed>`
        let tSeed = Date()
        let seedHex: String
        do {
            let seedMsgs = try await driver.sendRawUDS(
                requestHeader: sgwRequestHeader,
                responseHeader: sgwResponseHeader,
                hexCommand: "2701",
                timeoutSec: 2.0
            )
            guard let msg = seedMsgs.first,
                  msg.payload.count >= 4,
                  msg.payload[0] == 0x67,
                  msg.payload[1] == 0x01 else {
                let rawErr = seedMsgs.first?.payloadHex ?? seedMsgs.first?.errorReasonIt ?? "Nessuna risposta 67 01"
                traces.append(
                    AutoAuthAPICallTrace(
                        stepNameIt: "3. Richiesta Challenge Seed SGW (UDS 27 01)",
                        methodAndTarget: "CAN \(sgwRequestHeader) -> \(sgwResponseHeader)",
                        redactedRequestSummary: "27 01",
                        httpOrUDSStatus: "UDS NEGATIVO",
                        redactedResponseSummary: rawErr,
                        latencyMs: Date().timeIntervalSince(tSeed) * 1000.0,
                        isSuccess: false
                    )
                )
                return (.accessDenied(reasonIt: "SGW ha rifiutato 27 01: \(rawErr)"), traces)
            }
            let seedBytes = Array(msg.payload.dropFirst(2))
            seedHex = seedBytes.map { String(format: "%02X", $0) }.joined()
            traces.append(
                AutoAuthAPICallTrace(
                    stepNameIt: "3. Richiesta Challenge Seed SGW (UDS 27 01)",
                    methodAndTarget: "CAN \(sgwRequestHeader) -> \(sgwResponseHeader)",
                    redactedRequestSummary: "27 01",
                    httpOrUDSStatus: "UDS 67 01",
                    redactedResponseSummary: "Seed dinamico \(seedBytes.count)B = \(seedHex)",
                    latencyMs: Date().timeIntervalSince(tSeed) * 1000.0,
                    isSuccess: true
                )
            )
        } catch {
            return (.serviceOffline(reasonIt: "Errore bus OBD durante 27 01 SGW: \(error.localizedDescription)"), traces)
        }

        // Passo 4: Firma Cloud Challenge-Response (`POST /v1/sgw/fca/unlock`)
        let tCloud = Date()
        let challengeResp: AutoAuthSGWChallengeResponse
        do {
            let challengeReq = AutoAuthSGWChallengeRequest(
                oem: "Stellantis/FCA",
                region: "North America",
                vin: vin,
                sgwCanAddress: sgwRequestHeader,
                udsSecurityLevel: "0x01",
                challengeSeedHex: seedHex,
                toolManufacturer: config.toolManufacturer,
                toolSerialNumber: config.toolSerialNumber ?? ""
            )
            challengeResp = try await partnerBridge.signSGWChallenge(
                config: config,
                bearerToken: tokenResp.accessToken,
                challenge: challengeReq
            )
            traces.append(
                AutoAuthAPICallTrace(
                    stepNameIt: "4. Firma Challenge-Response Cloud Partner",
                    methodAndTarget: "POST \(config.partnerBaseURL?.host ?? "partner-api")/v1/sgw/fca/unlock",
                    redactedRequestSummary: "Authorization: Bearer ***, vin=\(redactedVIN), sgw=\(sgwRequestHeader), seed=\(seedHex)",
                    httpOrUDSStatus: "HTTP 200",
                    redactedResponseSummary: "key=***(\(challengeResp.responseKeyHex.count / 2)B), tx=\(challengeResp.auditTransactionId ?? "-")",
                    latencyMs: Date().timeIntervalSince(tCloud) * 1000.0,
                    isSuccess: true
                )
            )
        } catch let authErr as AutoAuthClientError {
            traces.append(
                AutoAuthAPICallTrace(
                    stepNameIt: "4. Firma Challenge-Response Cloud Partner",
                    methodAndTarget: "POST \(config.partnerBaseURL?.host ?? "partner-api")/v1/sgw/fca/unlock",
                    redactedRequestSummary: "Authorization: Bearer ***, vin=\(redactedVIN), seed=\(seedHex)",
                    httpOrUDSStatus: "ERRORE CLOUD",
                    redactedResponseSummary: authErr.localizedDescription,
                    latencyMs: Date().timeIntervalSince(tCloud) * 1000.0,
                    isSuccess: false
                )
            )
            return (mapClientErrorToSGWState(authErr), traces)
        } catch {
            return (.serviceOffline(reasonIt: error.localizedDescription), traces)
        }

        // Passo 5: Invio Key UDS (`27 02 <key>`) senza MAI retry automatici
        let cleanKeyHex = challengeResp.responseKeyHex
            .replacingOccurrences(of: " ", with: "")
            .uppercased()
        let tKey = Date()
        do {
            let keyMsgs = try await driver.sendRawUDS(
                requestHeader: sgwRequestHeader,
                responseHeader: sgwResponseHeader,
                hexCommand: "2702\(cleanKeyHex)",
                timeoutSec: 2.0
            )
            guard let keyMsg = keyMsgs.first,
                  keyMsg.payload.count >= 2,
                  keyMsg.payload[0] == 0x67,
                  keyMsg.payload[1] == 0x02 else {
                let nrcDesc = keyMsgSummary(keyMsgs.first)
                traces.append(
                    AutoAuthAPICallTrace(
                        stepNameIt: "5. Verifica Key SGW (UDS 27 02) [0 retry]",
                        methodAndTarget: "CAN \(sgwRequestHeader) -> \(sgwResponseHeader)",
                        redactedRequestSummary: "27 02 ***(\(cleanKeyHex.count / 2)B)",
                        httpOrUDSStatus: "UDS RIFIUTATO",
                        redactedResponseSummary: nrcDesc,
                        latencyMs: Date().timeIntervalSince(tKey) * 1000.0,
                        isSuccess: false
                    )
                )
                return (.accessDenied(reasonIt: "SGW ha rifiutato la chiave 27 02 (\(nrcDesc)); nessun retry automatico eseguito."), traces)
            }

            let ttl = TimeInterval(challengeResp.expiresInSeconds ?? tokenResp.expiresIn)
            traces.append(
                AutoAuthAPICallTrace(
                    stepNameIt: "5. Verifica Key SGW (UDS 27 02) [0 retry]",
                    methodAndTarget: "CAN \(sgwRequestHeader) -> \(sgwResponseHeader)",
                    redactedRequestSummary: "27 02 ***(\(cleanKeyHex.count / 2)B)",
                    httpOrUDSStatus: "UDS 67 02 (SBLOCCATO)",
                    redactedResponseSummary: "SGW sbloccato per \(Int(ttl))s; tx=\(challengeResp.auditTransactionId ?? "-")",
                    latencyMs: Date().timeIntervalSince(tKey) * 1000.0,
                    isSuccess: true
                )
            )
            return (.autoAuthAuthenticated(sessionExpiresAt: Date().addingTimeInterval(ttl)), traces)
        } catch {
            return (.serviceOffline(reasonIt: "Errore bus OBD su 27 02 (nessun retry): \(error.localizedDescription)"), traces)
        }
    }

    private func mapClientErrorToSGWState(_ error: AutoAuthClientError) -> SGWUnlockState {
        switch error {
        case .partnerSDKNotConfigured(let msg):
            return .autoAuthRequiredMissingPartner(requirementIt: msg)
        case .accessDenied(let msg):
            return .accessDenied(reasonIt: msg)
        case .sessionExpired(let msg):
            return .sessionExpired(reasonIt: msg)
        case .serviceOffline(let msg):
            return .serviceOffline(reasonIt: msg)
        case .invalidServerPayload(let msg):
            return .serviceOffline(reasonIt: msg)
        }
    }

    private func keyMsgSummary(_ msg: ReassembledISOTPMessage?) -> String {
        guard let msg else { return "Timeout / nessuna risposta" }
        if !msg.payload.isEmpty { return msg.payloadHex }
        return msg.errorReasonIt ?? "Errore sconosciuto"
    }

    public static func redactVIN(_ vin: String) -> String {
        let trimmed = vin.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > 6 else { return "***********" }
        return String(trimmed.prefix(6)) + String(repeating: "*", count: trimmed.count - 6)
    }
}
