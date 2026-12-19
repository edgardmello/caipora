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

import Foundation

/// Who this build of Caipora is: its bundle identifier, the repository its
/// releases come from, and where its data lives. Kept in one place so the
/// updater, the About pane, the data folder and the build script never point
/// at different projects.
public enum AppIdentity {
    /// The bundle identifier `build.sh` stamps into Info.plist.
    public static let bundleIdentifier = "io.github.edgardmello.caipora"

    /// Identifiers earlier builds used, newest first: this app under its
    /// earlier name, then the original project. Their Application Support
    /// folders are copied over on first launch.
    public static let legacyBundleIdentifiers = ["io.github.edgardmello.forel", "com.lab421.forel", "com.forel.app"]

    /// The database file and the single-instance lock, in the data folder.
    public static let databaseFileName = "caipora.db"
    public static let lockFileName = "caipora.lock"

    /// What earlier builds called them. A copied database is renamed, and a
    /// copied lock file (which names its old holder) is discarded.
    public static let legacyDatabaseFileName = "forel.db"
    public static let legacyLockFileName = "forel.lock"

    /// `owner/name` of the GitHub repository releases are published to.
    public static let repository = "edgardmello/caipora"

    public static var repositoryURL: URL {
        URL(string: "https://github.com/\(repository)")!
    }

    public static var releasesURL: URL {
        URL(string: "https://github.com/\(repository)/releases")!
    }

    /// Releases from before the rename still live here. Only a disk image
    /// named for Caipora and this tag can update the current app.
    public static func preferredUpdateDiskImage(in names: [String], tag: String, architecture: String) -> String? {
        let base = "Caipora-\(tag)"
        return ["\(base).dmg", "\(base)-darwin-universal.dmg", "\(base)-darwin-\(architecture).dmg"]
            .first(where: names.contains)
    }

    /// The Application Support folder for `bundleIdentifier` under `root`.
    public static func appSupportDirectory(root: URL) -> URL {
        root.appendingPathComponent(bundleIdentifier, isDirectory: true)
    }

    /// Existing legacy folders under `root`, newest identifier first.
    public static func legacyAppSupportDirectories(root: URL, fileManager: FileManager = .default) -> [URL] {
        legacyBundleIdentifiers
            .map { root.appendingPathComponent($0, isDirectory: true) }
            .filter { fileManager.fileExists(atPath: $0.path) }
    }

    /// Returns the data folder, creating it if needed. When it doesn't exist
    /// yet, the newest legacy folder is copied into it first so rules,
    /// history and settings carry over. The legacy folder is left in place
    /// (an older build can still open it), and an existing new folder is
    /// never overwritten.
    @discardableResult
    public static func prepareAppSupportDirectory(root: URL, fileManager: FileManager = .default) throws -> URL {
        let directory = appSupportDirectory(root: root)
        if !fileManager.fileExists(atPath: directory.path),
           let legacy = legacyAppSupportDirectories(root: root, fileManager: fileManager).first {
            try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
            try fileManager.copyItem(at: legacy, to: directory)
            // The copied lock files still name their old holders' PIDs.
            for name in [lockFileName, legacyLockFileName] {
                try? fileManager.removeItem(at: directory.appendingPathComponent(name))
            }
            try renameLegacyDatabase(in: directory, fileManager: fileManager)
        }
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Moves a copied database to its current file name. Its write-ahead log
    /// and shared-memory file move with it: SQLite pairs the three by name,
    /// so leaving them behind would open the new name without them.
    private static func renameLegacyDatabase(in directory: URL, fileManager: FileManager) throws {
        guard !fileManager.fileExists(atPath: directory.appendingPathComponent(databaseFileName).path) else { return }
        for suffix in ["", "-wal", "-shm"] {
            let source = directory.appendingPathComponent(legacyDatabaseFileName + suffix)
            guard fileManager.fileExists(atPath: source.path) else { continue }
            try fileManager.moveItem(at: source, to: directory.appendingPathComponent(databaseFileName + suffix))
        }
    }
}

/// Release version numbers as Caipora tags them (`v1.4.0`, `1.3.5-fork`,
/// `2.0.0-beta.1`). `-fork` is a leftover channel label from when this
/// project shipped alongside the original, not a prerelease, so `1.3.5-fork`
/// and `1.3.5` are the same version.
public enum ReleaseVersion {
    public static let channelSuffixes = ["fork"]

    /// Strips a leading `v` and a channel suffix.
    public static func normalized(_ version: String) -> String {
        var value = version.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("v") || value.hasPrefix("V") { value.removeFirst() }
        for suffix in channelSuffixes where value.lowercased().hasSuffix("-\(suffix)") {
            value.removeLast(suffix.count + 1)
        }
        return value
    }

    public static func isNewer(_ candidate: String, than current: String) -> Bool {
        compare(candidate, current) == .orderedDescending
    }

    /// Semantic-version-style ordering: numeric core first, then a stable
    /// release outranks any prerelease, and prereleases compare identifier
    /// by identifier (numbers numerically), so `alpha.8` < `beta.1`.
    public static func compare(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let (lhsCore, lhsPre) = split(normalized(lhs))
        let (rhsCore, rhsPre) = split(normalized(rhs))
        let coreResult = compareCore(lhsCore, rhsCore)
        guard coreResult == .orderedSame else { return coreResult }
        switch (lhsPre, rhsPre) {
        case (nil, nil): return .orderedSame
        case (nil, _?): return .orderedDescending
        case (_?, nil): return .orderedAscending
        case let (lhsId?, rhsId?): return comparePrerelease(lhsId, rhsId)
        }
    }

    private static func split(_ version: String) -> (core: [Int], prerelease: String?) {
        let parts = version.split(separator: "-", maxSplits: 1)
        guard let first = parts.first else { return ([0], nil) }
        let core = first.split(separator: ".").map { Int($0) ?? 0 }
        let prerelease = parts.count > 1 ? String(parts[1]) : nil
        return (core, prerelease)
    }

    private static func compareCore(_ lhs: [Int], _ rhs: [Int]) -> ComparisonResult {
        let count = max(lhs.count, rhs.count)
        for index in 0..<count {
            let lhsPart = index < lhs.count ? lhs[index] : 0
            let rhsPart = index < rhs.count ? rhs[index] : 0
            if lhsPart != rhsPart { return lhsPart < rhsPart ? .orderedAscending : .orderedDescending }
        }
        return .orderedSame
    }

    private static func comparePrerelease(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let lhsIds = lhs.split(separator: ".").map(String.init)
        let rhsIds = rhs.split(separator: ".").map(String.init)
        let count = max(lhsIds.count, rhsIds.count)
        for index in 0..<count {
            guard index < lhsIds.count else { return .orderedAscending }
            guard index < rhsIds.count else { return .orderedDescending }
            let lhsId = lhsIds[index]
            let rhsId = rhsIds[index]
            if let lhsNumber = Int(lhsId), let rhsNumber = Int(rhsId) {
                if lhsNumber != rhsNumber { return lhsNumber < rhsNumber ? .orderedAscending : .orderedDescending }
            } else if lhsId != rhsId {
                return lhsId < rhsId ? .orderedAscending : .orderedDescending
            }
        }
        return .orderedSame
    }
}

/// The oldest macOS a release runs on, as its `release.json` asset states it
/// (`{"minSystemVersion": "26.0"}`). The updater reads it before offering a
/// release: installing one that needs a newer macOS would replace a working
/// app with a bundle the system refuses to open.
///
/// Releases published before this file existed carry none and run wherever
/// they ran before, so *no file at all* means no requirement. A file that is
/// present but unreadable is another matter: nobody can tell what the
/// release needs, so it counts as unsupported — the safest mistake is a
/// missed update prompt, not an app that no longer launches. The release
/// workflow uploads `release.json` before the disk image for the same
/// reason: by the time anything is installable, its requirement is known.
public enum SystemRequirement {
    /// Name of the JSON asset the release workflow attaches to every release.
    public static let releaseFileName = "release.json"

    public enum Verdict: Equatable {
        /// No requirement is published, or this Mac satisfies it.
        case supported
        /// The release needs macOS `minimum` or later.
        case needsNewerSystem(minimum: String)
        /// A requirement is published but couldn't be read. Treat the
        /// release as not installable until it can.
        case unknown
    }

    /// Whether a Mac on `systemVersion` can run a release whose
    /// `release.json` is `data` (nil: the file exists but its contents
    /// couldn't be fetched).
    public static func verdict(systemVersion: OperatingSystemVersion, releaseFile data: Data?) -> Verdict {
        guard let data else { return .unknown }
        guard let minimum = parseMinimumSystemVersion(from: data) else { return .unknown }
        return isSupported(systemVersion: systemVersion, minimumSystemVersion: minimum)
            ? .supported
            : .needsNewerSystem(minimum: minimum)
    }

    /// `26` on a Mac running macOS 26.0, `26.0.1` on 26.0.1 — the way macOS
    /// versions are written in "About This Mac", without a trailing `.0`.
    public static func displayName(_ version: String) -> String {
        displayName(parseVersion(version))
    }

    /// The same format for the running system.
    public static func displayName(_ systemVersion: OperatingSystemVersion) -> String {
        displayName([systemVersion.majorVersion, systemVersion.minorVersion, systemVersion.patchVersion])
    }

    private static func displayName(_ parts: [Int]) -> String {
        var parts = parts
        while parts.count > 1, parts.last == 0 { parts.removeLast() }
        return parts.map(String.init).joined(separator: ".")
    }

    private static func isSupported(systemVersion: OperatingSystemVersion, minimumSystemVersion: String) -> Bool {
        let running = [systemVersion.majorVersion, systemVersion.minorVersion, systemVersion.patchVersion]
        let minimum = parseVersion(minimumSystemVersion)
        let count = max(running.count, minimum.count)
        for index in 0..<count {
            let runningPart = index < running.count ? running[index] : 0
            let minimumPart = index < minimum.count ? minimum[index] : 0
            if runningPart != minimumPart { return runningPart > minimumPart }
        }
        return true
    }

    /// `minSystemVersion` from the release file's bytes, or nil when it is
    /// missing, not a string or number, or not a version number.
    private static func parseMinimumSystemVersion(from data: Data) -> String? {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let fields = object as? [String: Any] else { return nil }
        let raw: String?
        if let text = fields["minSystemVersion"] as? String {
            raw = text
        } else if let number = fields["minSystemVersion"] as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID() {
            raw = number.stringValue
        } else {
            raw = nil
        }
        guard let raw, !parseVersion(raw).isEmpty else { return nil }
        return raw
    }

    /// Numeric components of a version string, or an empty array when any
    /// component isn't a number (`26`, `26.0`, `26.0.1` are fine;
    /// `Tahoe`, `26.x` are not).
    private static func parseVersion(_ version: String) -> [Int] {
        let parts = version.trimmingCharacters(in: .whitespaces).split(separator: ".")
        guard !parts.isEmpty else { return [] }
        let numbers = parts.map { Int($0) }
        return numbers.allSatisfy { $0 != nil } ? numbers.map { $0! } : []
    }
}
