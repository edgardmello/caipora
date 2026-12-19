// Caipora - A native macOS file-automation app
// Copyright (C) 2026  Edgard Mello
//
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <https://www.gnu.org/licenses/>.

import Testing
import Foundation
@testable import CaiporaCore

@Suite struct AppIdentityTests {
    @Test func releasesComeOnlyFromThisRepository() {
        #expect(AppIdentity.repository == "edgardmello/caipora")
        #expect(AppIdentity.repositoryURL.absoluteString == "https://github.com/edgardmello/caipora")
        #expect(!AppIdentity.bundleIdentifier.contains("lab421"))
        #expect(AppIdentity.bundleIdentifier == "io.github.edgardmello.caipora")
        // The app's own earlier name comes first, so its data is what carries over.
        #expect(AppIdentity.legacyBundleIdentifiers.first == "io.github.edgardmello.forel")
    }

    @Test func updateUsesOnlyCaiporaPackagesForTheReleaseAndMac() {
        let oldForel = "Forel-v1.4.0-darwin-arm64.dmg"
        #expect(AppIdentity.preferredUpdateDiskImage(in: [oldForel], tag: "v1.4.0", architecture: "arm64") == nil)

        let arm = "Caipora-v2.1.0-darwin-arm64.dmg"
        let intel = "Caipora-v2.1.0-darwin-x86_64.dmg"
        let universal = "Caipora-v2.1.0-darwin-universal.dmg"
        let canonical = "Caipora-v2.1.0.dmg"
        #expect(AppIdentity.preferredUpdateDiskImage(in: [intel, arm, canonical], tag: "v2.1.0", architecture: "arm64") == canonical)
        #expect(AppIdentity.preferredUpdateDiskImage(in: [arm, universal], tag: "v2.1.0", architecture: "arm64") == universal)
        #expect(AppIdentity.preferredUpdateDiskImage(in: [intel, arm], tag: "v2.1.0", architecture: "arm64") == arm)
        #expect(AppIdentity.preferredUpdateDiskImage(in: [intel, "Caipora-v2.0.0.dmg"], tag: "v2.1.0", architecture: "arm64") == nil)
    }

    @Test func forkLabelIsNotAPrerelease() {
        #expect(ReleaseVersion.compare("1.3.5-fork", "1.3.5") == .orderedSame)
        #expect(ReleaseVersion.isNewer("v1.3.6", than: "1.3.5-fork"))
        #expect(!ReleaseVersion.isNewer("1.3.5", than: "1.3.5-fork"))
        #expect(!ReleaseVersion.isNewer("v1.3.4", than: "1.3.5-fork"))
    }

    @Test func prereleasesStillOrderCorrectly() {
        #expect(ReleaseVersion.isNewer("2.0.0", than: "2.0.0-beta.1"))
        #expect(ReleaseVersion.isNewer("2.0.0-beta.1", than: "2.0.0-alpha.8"))
        #expect(ReleaseVersion.isNewer("2.0.0-beta.10", than: "2.0.0-beta.2"))
        #expect(ReleaseVersion.compare("v1.4", "1.4.0") == .orderedSame)
    }

    @Test func releaseRequirementComesFromTheReleaseFile() {
        let sequoia = OperatingSystemVersion(majorVersion: 15, minorVersion: 6, patchVersion: 1)
        let tahoe = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)

        #expect(SystemRequirement.verdict(systemVersion: sequoia, releaseFile: json(#"{"minSystemVersion": "26.0"}"#))
            == .needsNewerSystem(minimum: "26.0"))
        #expect(SystemRequirement.verdict(systemVersion: tahoe, releaseFile: json(#"{"minSystemVersion": "26.0"}"#)) == .supported)
        // Minor and patch components count, in both directions.
        #expect(SystemRequirement.verdict(systemVersion: tahoe, releaseFile: json(#"{"minSystemVersion": "26.0.1"}"#))
            == .needsNewerSystem(minimum: "26.0.1"))
        let tahoePointOne = OperatingSystemVersion(majorVersion: 26, minorVersion: 1, patchVersion: 0)
        #expect(SystemRequirement.verdict(systemVersion: tahoePointOne, releaseFile: json(#"{"minSystemVersion": "26.0.1"}"#)) == .supported)
        #expect(SystemRequirement.verdict(systemVersion: tahoe, releaseFile: json(#"{"minSystemVersion": 26}"#)) == .supported)
        // A lower requirement than this Mac runs is fine.
        #expect(SystemRequirement.verdict(systemVersion: tahoe, releaseFile: json(#"{"minSystemVersion": "13.0"}"#)) == .supported)
    }

    @Test func unreadableRequirementIsNeverTreatedAsSupported() {
        let tahoe = OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)
        // Published but not fetched.
        #expect(SystemRequirement.verdict(systemVersion: tahoe, releaseFile: nil) == .unknown)
        // Not JSON, not an object, key missing, key of the wrong type, not a version number.
        #expect(SystemRequirement.verdict(systemVersion: tahoe, releaseFile: Data("not json".utf8)) == .unknown)
        #expect(SystemRequirement.verdict(systemVersion: tahoe, releaseFile: json(#"["26.0"]"#)) == .unknown)
        #expect(SystemRequirement.verdict(systemVersion: tahoe, releaseFile: json(#"{"version": "2.0.0"}"#)) == .unknown)
        #expect(SystemRequirement.verdict(systemVersion: tahoe, releaseFile: json(#"{"minSystemVersion": true}"#)) == .unknown)
        #expect(SystemRequirement.verdict(systemVersion: tahoe, releaseFile: json(#"{"minSystemVersion": "Tahoe"}"#)) == .unknown)
        #expect(SystemRequirement.releaseFileName == "release.json")
    }

    @Test func systemVersionsReadLikeAboutThisMac() {
        #expect(SystemRequirement.displayName("26.0") == "26")
        #expect(SystemRequirement.displayName("26") == "26")
        #expect(SystemRequirement.displayName("26.0.1") == "26.0.1")
        #expect(SystemRequirement.displayName("26.1") == "26.1")
        #expect(SystemRequirement.displayName(OperatingSystemVersion(majorVersion: 15, minorVersion: 6, patchVersion: 1)) == "15.6.1")
        #expect(SystemRequirement.displayName(OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0)) == "26")
        #expect(SystemRequirement.displayName(OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 1)) == "26.0.1")
    }

    private func json(_ text: String) -> Data {
        Data(text.utf8)
    }

    @Test func firstLaunchCopiesTheNewestLegacyDataFolder() throws {
        let root = TempDir()
        let fork = (root.path as NSString).appendingPathComponent("io.github.edgardmello.forel")
        let lab = (root.path as NSString).appendingPathComponent("com.lab421.forel")
        let older = (root.path as NSString).appendingPathComponent("com.forel.app")
        for folder in [fork, lab, older] {
            try FileManager.default.createDirectory(atPath: folder, withIntermediateDirectories: true)
        }
        try "fork".write(toFile: fork + "/forel.db", atomically: true, encoding: .utf8)
        try "123".write(toFile: fork + "/forel.lock", atomically: true, encoding: .utf8)
        try "lab".write(toFile: lab + "/forel.db", atomically: true, encoding: .utf8)
        try "old".write(toFile: older + "/forel.db", atomically: true, encoding: .utf8)

        let directory = try AppIdentity.prepareAppSupportDirectory(root: URL(fileURLWithPath: root.path))

        #expect(directory.lastPathComponent == AppIdentity.bundleIdentifier)
        #expect(try String(contentsOfFile: directory.path + "/caipora.db", encoding: .utf8) == "fork")
        #expect(!FileManager.default.fileExists(atPath: directory.path + "/caipora.lock"))
        // The old folder stays for older builds.
        #expect(FileManager.default.fileExists(atPath: fork + "/forel.db"))
    }

    @Test func copiedDatabaseIsRenamedWithItsWriteAheadLog() throws {
        let root = TempDir()
        let fork = (root.path as NSString).appendingPathComponent("io.github.edgardmello.forel")
        try FileManager.default.createDirectory(atPath: fork, withIntermediateDirectories: true)
        // What an older build leaves behind when it didn't close the database.
        for name in ["forel.db", "forel.db-wal", "forel.db-shm", "forel.lock"] {
            try name.write(toFile: fork + "/" + name, atomically: true, encoding: .utf8)
        }

        let directory = try AppIdentity.prepareAppSupportDirectory(root: URL(fileURLWithPath: root.path))

        for name in ["caipora.db", "caipora.db-wal", "caipora.db-shm"] {
            #expect(try String(contentsOfFile: directory.path + "/" + name, encoding: .utf8)
                == name.replacingOccurrences(of: "caipora", with: "forel"))
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
            == ["caipora.db", "caipora.db-shm", "caipora.db-wal"])
    }

    @Test func existingDataFolderIsNeverOverwritten() throws {
        let root = TempDir()
        let rootURL = URL(fileURLWithPath: root.path)
        let lab = (root.path as NSString).appendingPathComponent("com.lab421.forel")
        try FileManager.default.createDirectory(atPath: lab, withIntermediateDirectories: true)
        try "legacy".write(toFile: lab + "/forel.db", atomically: true, encoding: .utf8)
        let current = AppIdentity.appSupportDirectory(root: rootURL)
        try FileManager.default.createDirectory(at: current, withIntermediateDirectories: true)
        try "current".write(toFile: current.path + "/caipora.db", atomically: true, encoding: .utf8)

        _ = try AppIdentity.prepareAppSupportDirectory(root: rootURL)

        #expect(try String(contentsOfFile: current.path + "/caipora.db", encoding: .utf8) == "current")
    }

    @Test func freshInstallCreatesAnEmptyFolder() throws {
        let root = TempDir()
        let directory = try AppIdentity.prepareAppSupportDirectory(root: URL(fileURLWithPath: root.path))
        var isDir: ObjCBool = false
        #expect(FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDir) && isDir.boolValue)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }
}
