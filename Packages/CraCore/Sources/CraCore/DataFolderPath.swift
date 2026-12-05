import Foundation

/// Cra's data folder as Chromium names it. Chromium resolves its user data folder through symbolic links and creates a
/// profile only right inside the resolved one, so a data folder moved to another disk with a link left in its place
/// made every profile but Default fail ("Cannot create profile at path"), with black pages in their spaces (#906).
public enum DataFolderPath {
    public static let craSupportDirectory: URL = {
        // CRA_DATA_DIR runs a second, independent Cra (testing next to the installed one).
        // Finder launches have no shell environment. The dev bundle must still stay
        // out of the signed application's profile when opened directly.
        let folder = Bundle.main.bundleIdentifier == "dk.kildahl.cra.dev" ? "CraDev" : "Cra"
        let base = ProcessInfo.processInfo.environment["CRA_DATA_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent(folder, isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return resolved(base)
    }()

    public static var craChromiumDirectory: URL {
        craSupportDirectory.appendingPathComponent("Chromium", isDirectory: true)
    }

    /// `folder` with every symbolic link resolved, as realpath(3) gives it (/tmp is /private/tmp: Foundation's
    /// resolvingSymlinksInPath drops /private again); a folder that can't be resolved (not there yet) as given.
    public static func resolved(_ folder: URL) -> URL {
        guard let real = realpath(folder.path, nil) else { return folder }
        defer { free(real) }
        return URL(fileURLWithPath: String(cString: real), isDirectory: true)
    }
}
