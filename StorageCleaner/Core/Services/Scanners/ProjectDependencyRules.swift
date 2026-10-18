import Foundation

enum ProjectDependencyRules {
    static let packageJSONFileName = "package.json"
    static let composerJSONFileName = "composer.json"
    private static let composerVendorDirectoryName = "vendor"

    /// `true` when a package is declared in a package.json dependency section.
    /// Parsing keys avoids false positives from project names, scripts, and descriptions.
    static func packageJSONContains(
        _ dependency: String,
        at directory: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        packageJSONDependencies(at: directory, fileManager: fileManager).contains(dependency)
    }

    static func packageJSONDependencies(
        at directory: URL,
        fileManager: FileManager = .default
    ) -> Set<String> {
        guard let data = fileManager.contents(atPath: directory.appending(path: packageJSONFileName).path),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        return ["dependencies", "devDependencies", "peerDependencies", "optionalDependencies"]
            .reduce(into: Set<String>()) { packages, section in
                guard let dependencies = object[section] as? [String: Any] else { return }
                packages.formUnion(dependencies.keys)
            }
    }

    /// `composer.json`, or a `vendor/autoload.php` left by Composer. Gated on
    /// the already-read listing so non-PHP directories cost no extra syscalls.
    static func isComposerProject(
        at directory: URL,
        contents: ProjectDirectoryContents,
        fileManager: FileManager = .default
    ) -> Bool {
        if contents.fileNames.contains(composerJSONFileName) { return true }
        guard contents.fileNames.contains(composerVendorDirectoryName) else { return false }
        return fileManager.fileExists(atPath: directory.appending(path: "vendor/autoload.php").path)
    }

    static func composerJSONDependencies(
        at directory: URL,
        fileManager: FileManager = .default
    ) -> Set<String> {
        guard let data = fileManager.contents(atPath: directory.appending(path: composerJSONFileName).path),
              let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return []
        }
        return ["require", "require-dev"].reduce(into: Set<String>()) { packages, section in
            guard let dependencies = object[section] as? [String: Any] else { return }
            packages.formUnion(dependencies.keys)
        }
    }

    static func rubyProjectContainsRails(
        at directory: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        ["Gemfile", "Gemfile.lock"].contains { name in
            guard let data = fileManager.contents(atPath: directory.appending(path: name).path),
                  let text = String(data: data, encoding: .utf8) else {
                return false
            }
            return text.range(
                of: #"(?m)^\s*gem\s+['\"]rails['\"]"#,
                options: [.regularExpression, .caseInsensitive]
            ) != nil || text.range(
                of: #"(?m)^\s{4}rails\s+\("#,
                options: .regularExpression
            ) != nil
        }
    }

    static func isComposerVendorDirectory(_ directory: URL, fileManager: FileManager = .default) -> Bool {
        guard directory.lastPathComponent == composerVendorDirectoryName else { return false }

        let projectRoot = directory.deletingLastPathComponent()
        return fileManager.fileExists(atPath: projectRoot.appending(path: composerJSONFileName).path)
            || fileManager.fileExists(atPath: directory.appending(path: "autoload.php").path)
    }

    static func isDependencyDirectory(
        _ directory: URL,
        for technology: ProjectTechnology,
        projectRoot: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        if technology == .php {
            return isComposerVendorDirectory(directory, fileManager: fileManager)
        }

        if technology == .ruby {
            let components = relativePathComponents(of: directory, under: projectRoot)
            return components == [".bundle"]
                || components.suffix(2).elementsEqual(["vendor", "bundle"])
        }

        let name = directory.lastPathComponent
        guard technology.dependencyDirectoryNames.contains(name) else { return false }
        return isAnchoredDependency(directory, named: name, projectRoot: projectRoot, fileManager: fileManager)
    }

    /// Names that are just as common for hand-written folders (`scripts/build`, `src/dist`,
    /// `tools/bin`). They count only directly under the project root or beside the manifest of
    /// the tool that generates them, so hibernation never removes source that happens to share
    /// a name with build output.
    private static let ambiguousDependencyNames: Set<String> = [
        "build", "dist", ".cache", "bin", "obj", "packages", "vendor", "target"
    ]

    /// Python environment folder names; only a real virtual environment (`pyvenv.cfg`) counts,
    /// never e.g. a `config/env` folder of settings.
    private static let virtualEnvironmentNames: Set<String> = ["venv", ".venv", "env"]

    private static func isAnchoredDependency(
        _ directory: URL,
        named name: String,
        projectRoot: URL,
        fileManager: FileManager
    ) -> Bool {
        if virtualEnvironmentNames.contains(name) {
            return fileManager.fileExists(atPath: directory.appending(path: "pyvenv.cfg").path)
        }
        guard ambiguousDependencyNames.contains(name) else { return true }
        return directory.deletingLastPathComponent().matchesFilesystemURL(projectRoot)
            || RegenerableContentPolicy.isRegenerable(directory, fileManager: fileManager)
    }

    static func isDependencyDirectory(
        _ directory: URL,
        for technologies: Set<ProjectTechnology>,
        projectRoot: URL,
        fileManager: FileManager = .default
    ) -> Bool {
        technologies.contains { technology in
            isDependencyDirectory(
                directory,
                for: technology,
                projectRoot: projectRoot,
                fileManager: fileManager
            )
        }
    }

    private static func relativePathComponents(of url: URL, under root: URL) -> [String] {
        let rootComponents = root.standardizedFileURL.pathComponents
        let components = url.standardizedFileURL.pathComponents
        guard components.starts(with: rootComponents) else { return [] }
        return Array(components.dropFirst(rootComponents.count))
    }

}
