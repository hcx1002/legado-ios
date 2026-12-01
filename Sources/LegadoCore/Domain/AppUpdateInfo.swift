import Foundation

public struct AppReleaseInfo: Equatable, Sendable {
    public let version: String
    public let buildVersion: String?
    public let date: String?
    public let releaseNotes: String?
    public let downloadURL: URL?
    public let size: Int64?
    public let minOSVersion: String?

    public init(
        version: String,
        buildVersion: String? = nil,
        date: String? = nil,
        releaseNotes: String? = nil,
        downloadURL: URL? = nil,
        size: Int64? = nil,
        minOSVersion: String? = nil
    ) {
        self.version = version
        self.buildVersion = buildVersion
        self.date = date
        self.releaseNotes = releaseNotes
        self.downloadURL = downloadURL
        self.size = size
        self.minOSVersion = minOSVersion
    }
}

public enum AltStoreSourceError: LocalizedError, Equatable {
    case invalidSourceFormat
    case appNotFound
    case noVersionAvailable

    public var errorDescription: String? {
        switch self {
        case .invalidSourceFormat:
            return "应用源数据格式无效"
        case .appNotFound:
            return "应用源中未找到当前应用信息"
        case .noVersionAvailable:
            return "应用源中暂无可用版本信息"
        }
    }
}

public enum AppVersionComparator {
    /// Compares dot-separated numeric version strings such as "0.1.16.2" and "0.1.16.10".
    public static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let leftParts = numericComponents(of: lhs)
        let rightParts = numericComponents(of: rhs)
        let count = max(leftParts.count, rightParts.count)
        for index in 0..<count {
            let left = index < leftParts.count ? leftParts[index] : 0
            let right = index < rightParts.count ? rightParts[index] : 0
            if left < right { return .orderedAscending }
            if left > right { return .orderedDescending }
        }
        return .orderedSame
    }

    public static func isNewer(
        remoteVersion: String,
        remoteBuild: String?,
        currentVersion: String,
        currentBuild: String?
    ) -> Bool {
        let versionOrder = compare(remoteVersion, currentVersion)
        if versionOrder != .orderedSame {
            return versionOrder == .orderedDescending
        }
        guard let remoteBuild, !remoteBuild.isEmpty,
              let currentBuild, !currentBuild.isEmpty else {
            return false
        }
        return compare(remoteBuild, currentBuild) == .orderedDescending
    }

    private static func numericComponents(of raw: String) -> [Int] {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalized = trimmed.hasPrefix("v") || trimmed.hasPrefix("V")
            ? String(trimmed.dropFirst())
            : trimmed
        return normalized.split(separator: ".").map { segment in
            let digits = segment.prefix { $0.isNumber }
            return Int(digits) ?? 0
        }
    }
}

public enum AltStoreSourceParser {
    private struct SourcePayload: Decodable {
        let apps: [AppPayload]
    }

    private struct AppPayload: Decodable {
        let bundleIdentifier: String?
        let versions: [VersionPayload]?
        let version: String?
        let versionDate: String?
        let versionDescription: String?
        let downloadURL: String?
        let size: Int64?
    }

    private struct VersionPayload: Decodable {
        let version: String
        let buildVersion: String?
        let date: String?
        let localizedDescription: String?
        let downloadURL: String?
        let size: Int64?
        let minOSVersion: String?
    }

    public static func parseLatestRelease(
        from data: Data,
        bundleIdentifier: String? = nil
    ) throws -> AppReleaseInfo {
        let payload: SourcePayload
        do {
            payload = try JSONDecoder().decode(SourcePayload.self, from: data)
        } catch {
            throw AltStoreSourceError.invalidSourceFormat
        }

        let targetApp: AppPayload?
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            targetApp = payload.apps.first { $0.bundleIdentifier == bundleIdentifier } ?? payload.apps.first
        } else {
            targetApp = payload.apps.first
        }

        guard let app = targetApp else {
            throw AltStoreSourceError.appNotFound
        }

        if let versions = app.versions, !versions.isEmpty {
            let latest = versions.max { lhs, rhs in
                let order = AppVersionComparator.compare(lhs.version, rhs.version)
                if order != .orderedSame {
                    return order == .orderedAscending
                }
                if let leftBuild = lhs.buildVersion, let rightBuild = rhs.buildVersion {
                    let buildOrder = AppVersionComparator.compare(leftBuild, rightBuild)
                    if buildOrder != .orderedSame {
                        return buildOrder == .orderedAscending
                    }
                }
                return (lhs.date ?? "") < (rhs.date ?? "")
            } ?? versions[0]

            return AppReleaseInfo(
                version: latest.version,
                buildVersion: latest.buildVersion,
                date: latest.date,
                releaseNotes: latest.localizedDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
                downloadURL: latest.downloadURL.flatMap(URL.init(string:)),
                size: latest.size,
                minOSVersion: latest.minOSVersion
            )
        }

        guard let version = app.version, !version.isEmpty else {
            throw AltStoreSourceError.noVersionAvailable
        }

        return AppReleaseInfo(
            version: version,
            buildVersion: nil,
            date: app.versionDate,
            releaseNotes: app.versionDescription?.trimmingCharacters(in: .whitespacesAndNewlines),
            downloadURL: app.downloadURL.flatMap(URL.init(string:)),
            size: app.size,
            minOSVersion: nil
        )
    }
}
