import CheryVehicleSDK
import Foundation
import Security

public enum CredentialStoreError: LocalizedError {
    case unavailable
    public var errorDescription: String? { "无法访问本机钥匙串，请解锁设备后重试。未确认指令会继续保留。" }
}

public enum KeychainStore {
    private static let service = "cn.local.CheryControl.v2"

    public static func loadMiniProgramSession() throws -> Session? { try load(account: "mini_program_session", as: Session.self) }
    public static func saveMiniProgramSession(_ value: Session) throws { try save(value.sanitized(), account: "mini_program_session") }
    public static func clearMiniProgramSession() throws { try clear(account: "mini_program_session") }
    public static func loadActiveCherySession() throws -> Session? {
        try UserDefaults.standard.bool(forKey: "chery.miniProgramLogin") ? loadMiniProgramSession() : loadSession()
    }
    public static func loadSession() throws -> Session? {
        try load(account: "session", as: Session.self)
    }

    public static func saveSession(_ session: Session) throws {
        try save(session.sanitized(), account: "session")
    }

    public static func clearSession() throws {
        try clear(account: "session")
    }

    public static func loadTicket() throws -> CommandTicket? {
        try load(account: "pending_ticket", as: CommandTicket.self)
    }

    public static func saveTicket(_ ticket: CommandTicket) throws {
        try save(ticket, account: "pending_ticket")
    }

    public static func clearTicket() throws {
        try clear(account: "pending_ticket")
    }

    public static func loadZhiyunSession() throws -> ZhiyunSession? { try load(account: "zhiyun_session", as: ZhiyunSession.self) }
    public static func saveZhiyunSession(_ session: ZhiyunSession) throws { try save(session, account: "zhiyun_session") }
    public static func loadZhiyunTicket() throws -> CommandTicket? { try load(account: "zhiyun_pending_ticket", as: CommandTicket.self) }
    public static func saveZhiyunTicket(_ ticket: CommandTicket) throws { try save(ticket, account: "zhiyun_pending_ticket") }
    public static func clearZhiyunTicket() throws { try clear(account: "zhiyun_pending_ticket") }

    public static func loadQQSession() throws -> Session? { try load(account: "qq_session", as: Session.self) }
    public static func saveQQSession(_ session: Session) throws { try save(session.sanitized(), account: "qq_session") }
    public static func clearQQSession() throws { try clear(account: "qq_session") }
    public static func loadQQTicket() throws -> CommandTicket? { try load(account: "qq_pending_ticket", as: CommandTicket.self) }
    public static func saveQQTicket(_ ticket: CommandTicket) throws { try save(ticket, account: "qq_pending_ticket") }
    public static func clearQQTicket() throws { try clear(account: "qq_pending_ticket") }
    public static func loadQQBinding() throws -> QQManualBinding? { try load(account: "qq_manual_binding", as: QQManualBinding.self) }
    public static func saveQQBinding(_ value: QQManualBinding?) throws {
        if let value { try save(value, account: "qq_manual_binding") } else { try clear(account: "qq_manual_binding") }
    }
    public static func loadJetourSession() throws -> JSON? { try load(account: "jetour_session", as: JSON.self) }
    public static func saveJetourSession(_ value: JSON) throws { try save(value, account: "jetour_session") }
    public static func loadJetourTicket() throws -> CommandTicket? { try load(account: "jetour_pending_ticket", as: CommandTicket.self) }
    public static func saveJetourTicket(_ value: CommandTicket) throws { try save(value, account: "jetour_pending_ticket") }
    public static func clearJetourTicket() throws { try clear(account: "jetour_pending_ticket") }

    public static func loadJetourControlCode(vin: String) throws -> String? {
        _ = try Vehicle(vin: vin, name: "", platform: "jetour")
        return try load(account: "jetour_control_code." + vin, as: String.self)
    }
    public static func saveJetourControlCode(_ code: String?, vin: String) throws {
        _ = try Vehicle(vin: vin, name: "", platform: "jetour")
        let account = "jetour_control_code." + vin
        guard let code, !code.isEmpty else { try clear(account: account); return }
        guard code.range(of: "^[0-9]{6}$", options: .regularExpression) != nil else { throw CheryError.invalidInput }
        try save(code, account: account)
    }

    /// Queries to try, safest first: no access group at all (the system
    /// default group, which always works for this app's own items), then —
    /// only as a fallback for items an earlier build wrote under a resolved
    /// shared group — the group both embedded profiles grant.
    ///
    /// The grouped query must never go first and must never be fatal: a
    /// re-signing tool can leave the profiles naming a keychain group the
    /// signed entitlements do not actually grant, and naming it then fails
    /// with errSecMissingEntitlement instead of errSecItemNotFound. That
    /// used to abort every credential load (login session included) with
    /// "无法访问本机钥匙串" and leave the home screen with no vehicle.
    private static func queries(account: String) -> [[String: Any]] {
        let base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        guard let group = AppGroupResolver.sharedKeychainAccessGroup else { return [base] }
        var grouped = base
        grouped[kSecAttrAccessGroup as String] = group
        return [base, grouped]
    }

    private static func load<T: Decodable>(account: String, as type: T.Type) throws -> T? {
        var sawNotFound = false
        for var q in queries(account: account) {
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var result: CFTypeRef?
            let status = SecItemCopyMatching(q as CFDictionary, &result)
            if status == errSecSuccess, let data = result as? Data {
                return try JSONDecoder().decode(T.self, from: data)
            }
            if status == errSecItemNotFound { sawNotFound = true }
            // Any other status (e.g. errSecMissingEntitlement from a bogus
            // resolved group) just moves on to the next query.
        }
        // Nothing readable. If the default-group query answered "not found"
        // the credential simply is not stored yet — report nil so the app
        // shows the login flow instead of a keychain error.
        if sawNotFound { return nil }
        throw CredentialStoreError.unavailable
    }

    private static func save<T: Encodable>(_ value: T, account: String) throws {
        let data = try JSONEncoder().encode(value)
        let attrs: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]
        // Write under the default group first; only if that is refused try
        // the resolved shared group.
        for q in queries(account: account) {
            let status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
            if status == errSecSuccess { return }
            if status == errSecItemNotFound {
                let addStatus = SecItemAdd(q.merging(attrs) { _, new in new } as CFDictionary, nil)
                if addStatus == errSecSuccess || addStatus == errSecDuplicateItem {
                    if addStatus == errSecDuplicateItem {
                        // Item exists under this query after all; update it.
                        if SecItemUpdate(q as CFDictionary, attrs as CFDictionary) == errSecSuccess {
                            return
                        }
                        continue
                    }
                    return
                }
            }
        }
        throw CredentialStoreError.unavailable
    }

    private static func clear(account: String) throws {
        var clearedOrAbsent = false
        for q in queries(account: account) {
            let status = SecItemDelete(q as CFDictionary)
            if status == errSecSuccess || status == errSecItemNotFound {
                clearedOrAbsent = true
            }
            // A bogus resolved group failing here must not block logout when
            // the default-group item was already handled.
        }
        guard clearedOrAbsent else { throw CredentialStoreError.unavailable }
    }
}
