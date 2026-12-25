extension AccountSession {
    public func resolveUserDisplayAccount(acct: String, sharesRequests: Bool = true) async throws -> Account {
        let requested = acct.hasPrefix("@") ? String(acct.dropFirst()) : acct
        let client = client
        // 保存するときのキーで比べる。同じサーバーの人は、ハンドルのサーバー名で書かれているときだけ受け取る。
        let isRequested: @MainActor (Account) async throws -> Bool = { [self] found in
            let prepared = try await prepareUserDisplay(found, sharesRequests: sharesRequests)
            guard let key = settings.userDisplayKey(acct: requested) else { return false }
            return settings.userDisplayKey(acct: prepared.acct) == key
        }
        let found: Account?
        if sharesRequests {
            found = try await accounts.resolve(handle: requested, isRequested: isRequested) { try await client.resolveAccount(requested) }
        } else if let searched = try await client.resolveAccount(requested), try await isRequested(searched) {
            found = accounts.latest(of: searched)
        } else {
            found = nil
        }
        guard let found else { throw ProfileNotFound(acct: acct) }
        return found
    }

    public func prepareUserDisplay(_ account: Account, sharesRequests: Bool = true) async throws -> Account {
        if !account.acct.contains("@"), settings.userDisplayDomain == nil {
            if sharesRequests {
                guard await loadUserDisplayDomain() != nil else { throw UserDisplayError.missingServer }
            } else {
                let domain = try await client.accountDomain()
                try Task.checkCancellation()
                settings.setUserDisplayDomain(domain)
            }
        }
        try Task.checkCancellation()
        return account
    }
}
