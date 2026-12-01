import XCTest
@testable import LegadoCore

final class AppUpdateInfoTests: XCTestCase {
    func testVersionComparatorHandlesMultiSegmentSemanticVersions() {
        XCTAssertEqual(AppVersionComparator.compare("0.1.16.2", "0.1.16.10"), .orderedAscending)
        XCTAssertEqual(AppVersionComparator.compare("0.1.17", "0.1.16.9"), .orderedDescending)
        XCTAssertEqual(AppVersionComparator.compare("v1.2.0", "1.2"), .orderedSame)
        XCTAssertTrue(AppVersionComparator.isNewer(
            remoteVersion: "0.1.16.3",
            remoteBuild: "33",
            currentVersion: "0.1.16.2",
            currentBuild: "32"
        ))
        XCTAssertTrue(AppVersionComparator.isNewer(
            remoteVersion: "0.1.16.2",
            remoteBuild: "33",
            currentVersion: "0.1.16.2",
            currentBuild: "32"
        ))
        XCTAssertFalse(AppVersionComparator.isNewer(
            remoteVersion: "0.1.16.2",
            remoteBuild: "32",
            currentVersion: "0.1.16.2",
            currentBuild: "32"
        ))
    }

    func testParserSelectsHighestVersionForMatchingBundleID() throws {
        let json = """
        {
          "apps": [
            {
              "bundleIdentifier": "vip.huancaixi.legado",
              "versions": [
                {
                  "version": "0.1.16.2",
                  "buildVersion": "32",
                  "date": "2026-11-27T03:33:33Z",
                  "localizedDescription": "旧版说明",
                  "downloadURL": "https://example.com/old.ipa",
                  "size": 1024,
                  "minOSVersion": "15.0"
                },
                {
                  "version": "0.1.16.10",
                  "buildVersion": "40",
                  "date": "2026-12-01T08:00:00Z",
                  "localizedDescription": "  新版更新说明  ",
                  "downloadURL": "https://example.com/new.ipa",
                  "size": 2048,
                  "minOSVersion": "15.0"
                }
              ]
            }
          ]
        }
        """
        let release = try AltStoreSourceParser.parseLatestRelease(
            from: Data(json.utf8),
            bundleIdentifier: "vip.huancaixi.legado"
        )
        XCTAssertEqual(release.version, "0.1.16.10")
        XCTAssertEqual(release.buildVersion, "40")
        XCTAssertEqual(release.releaseNotes, "新版更新说明")
        XCTAssertEqual(release.downloadURL?.absoluteString, "https://example.com/new.ipa")
        XCTAssertEqual(release.size, 2048)
    }

    func testParserFallsBackToLegacyTopLevelFields() throws {
        let json = """
        {
          "apps": [
            {
              "bundleIdentifier": "vip.huancaixi.legado",
              "version": "0.2.0",
              "versionDate": "2026-12-02T00:00:00Z",
              "versionDescription": "兼容旧格式",
              "downloadURL": "https://example.com/legacy.ipa",
              "size": 4096
            }
          ]
        }
        """
        let release = try AltStoreSourceParser.parseLatestRelease(
            from: Data(json.utf8),
            bundleIdentifier: "vip.huancaixi.legado"
        )
        XCTAssertEqual(release.version, "0.2.0")
        XCTAssertEqual(release.releaseNotes, "兼容旧格式")
        XCTAssertEqual(release.size, 4096)
    }

    func testParserThrowsOnMalformedOrEmptySource() {
        XCTAssertThrowsError(try AltStoreSourceParser.parseLatestRelease(from: Data("{}".utf8))) { error in
            XCTAssertEqual(error as? AltStoreSourceError, .invalidSourceFormat)
        }
        XCTAssertThrowsError(try AltStoreSourceParser.parseLatestRelease(from: Data("{\"apps\":[]}".utf8))) { error in
            XCTAssertEqual(error as? AltStoreSourceError, .appNotFound)
        }
    }
}
