import Foundation

public enum ExecutableLocator {
    /// Where the command line tools usually live. Apps opened from Finder get a bare PATH, so it can't be relied on.
    public static func searchDirectories(home: String, path: String?) -> [String] {
        let usual = [
            "\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/bin",
            "\(home)/.bun/bin", "\(home)/.volta/bin", "\(home)/.npm-global/bin"
        ]
        let inherited = (path ?? "/usr/bin:/bin:/usr/sbin:/sbin").split(separator: ":").map(String.init)
        return usual + inherited.filter { !usual.contains($0) }
    }

    public static func find(
        _ name: String,
        in directories: [String],
        isExecutable: (String) -> Bool = FileManager.default.isExecutableFile(atPath:)
    ) -> String? {
        directories.map { "\($0)/\(name)" }.first(where: isExecutable)
    }
}
