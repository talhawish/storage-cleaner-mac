import Foundation

/// A language / framework that `ProjectActivityScanner` can recognise from the
/// files present at a project root. Display metadata (symbol, colour, marker
/// list) is computed on the enum so the UI never deals in magic strings.
enum ProjectTechnology: String, CaseIterable, Identifiable, Hashable, Sendable {
    case flutter = "Flutter"
    case reactNative = "React Native"
    case android = "Android"
    case swift = "Swift"
    case dotNet = ".NET"
    case rust = "Rust"
    case golang = "Go"
    case php = "PHP"
    case python = "Python"
    case ruby = "Ruby"
    case nodeJS = "Node.js"
    case kotlin = "Kotlin"
    case java = "Java"

    var id: String { rawValue }

    /// A valid SF Symbol for the technology. Brand glyphs do not exist in SF
    /// Symbols, so distinct lettered symbols are used instead of fake names.
    var symbolName: String {
        switch self {
        case .flutter: "f.square.fill"
        case .reactNative: "r.circle.fill"
        case .android: "a.square.fill"
        case .swift: "swift"
        case .dotNet: "n.circle.fill"
        case .rust: "r.square.fill"
        case .golang: "g.square.fill"
        case .php: "p.circle.fill"
        case .python: "p.square.fill"
        case .ruby: "diamond.fill"
        case .nodeJS: "n.square.fill"
        case .kotlin: "k.square.fill"
        case .java: "j.square.fill"
        }
    }

    /// Brand colour as an RGB hex string (consumed by `Color(hex:)`).
    var color: String {
        switch self {
        case .flutter: "02569B"
        case .reactNative: "61DAFB"
        case .android: "3DDC84"
        case .swift: "F05138"
        case .dotNet: "512BD4"
        case .rust: "CE412B"
        case .golang: "00ADD8"
        case .php: "777BB4"
        case .python: "3776AB"
        case .ruby: "CC342D"
        case .nodeJS: "68A063"
        case .kotlin: "7F52FF"
        case .java: "ED8B00"
        }
    }

    /// Human-readable marker files, derived from the detection rules so the two
    /// never drift apart.
    var markerFiles: [String] {
        ProjectDetector.markers(for: self).map(\.displayName)
    }

    /// Directories that hold downloaded/generated dependencies rather than
    /// hand-written source. Their size is reported separately and excluded from
    /// activity (a dependency install should not make a project look "active").
    var dependencyDirectoryNames: Set<String> {
        switch self {
        case .flutter: [".dart_tool", "build", ".pub-cache", "Pods", ".gradle", ".cxx"]
        case .reactNative: ["node_modules", "Pods", "build", ".gradle", ".cxx", ".expo", ".metro-cache"]
        case .android: ["build", ".gradle", ".cxx"]
        case .swift: [".build", "DerivedData", "Pods", "Carthage"]
        case .dotNet: ["bin", "obj", "packages"]
        case .rust: ["target"]
        case .golang: ["vendor"]
        case .php: ["vendor"]
        case .python: [
            "venv", ".venv", "env", "__pycache__", ".tox", "dist", "build", ".eggs",
            ".mypy_cache", ".pytest_cache", ".ruff_cache"
        ]
        case .ruby: ["bundle", ".bundle"]
        case .nodeJS: [
            "node_modules", ".next", ".nuxt", ".output", ".turbo", ".quasar", ".vite", "dist", "build", ".cache"
        ]
        case .kotlin: ["build", ".gradle"]
        case .java: ["build", ".gradle", "target"]
        }
    }
}

/// The most specific icon identity to show for a project when no real logo file
/// was discovered. It deliberately stays separate from `ProjectTechnology` so
/// hibernation, dependency sizing, and filtering keep using broad platforms.
enum ProjectIconFallback: String, CaseIterable, Identifiable, Hashable, Sendable {
    case flutter = "Flutter"
    case reactNative = "React Native"
    case xcode = "Xcode"
    case androidStudio = "Android Studio"
    case laravel = "Laravel"
    case symfony = "Symfony"
    case php = "PHP"
    case nextJS = "Next.js"
    case nuxt = "Nuxt"
    case nodeJS = "Node.js"
    case django = "Django"
    case python = "Python"
    case rubyOnRails = "Ruby on Rails"
    case golang = "Go"
    case rust = "Rust"
    case dotNet = ".NET"
    case ruby = "Ruby"
    case kotlin = "Kotlin"
    case java = "Java"

    var id: String { rawValue }

    init(technology: ProjectTechnology) {
        self = Self.byTechnology[technology, default: .nodeJS]
    }

    init(frameworks: Set<ProjectFramework>, technology: ProjectTechnology) {
        let framework = ProjectFramework.primary(in: frameworks)
        self = framework.flatMap { Self.byFramework[$0] }
            ?? Self.byTechnology[technology, default: .nodeJS]
    }

    var symbolName: String {
        switch self {
        case .flutter: "f.square.fill"
        case .reactNative: "atom"
        case .xcode: "hammer.fill"
        case .androidStudio: "a.square.fill"
        case .laravel: "l.square.fill"
        case .symfony: "s.square.fill"
        case .php: "p.circle.fill"
        case .nextJS: "n.circle"
        case .nuxt: "n.square"
        case .nodeJS: "n.square.fill"
        case .django: "d.square.fill"
        case .python: "p.square.fill"
        case .rubyOnRails: "tram.fill"
        case .golang: "g.square.fill"
        case .rust: "r.square.fill"
        case .dotNet: "number.square.fill"
        case .ruby: "diamond.fill"
        case .kotlin: "k.square.fill"
        case .java: "j.square.fill"
        }
    }

    var color: String {
        switch self {
        case .flutter: "02569B"
        case .reactNative: "61DAFB"
        case .xcode: "147EFB"
        case .androidStudio: "3DDC84"
        case .laravel: "FF2D20"
        case .symfony: "5C5C5C"
        case .php: "777BB4"
        case .nextJS: "111111"
        case .nuxt: "00DC82"
        case .nodeJS: "68A063"
        case .django: "092E20"
        case .python: "3776AB"
        case .rubyOnRails: "D30001"
        case .golang: "00ADD8"
        case .rust: "CE412B"
        case .dotNet: "512BD4"
        case .ruby: "CC342D"
        case .kotlin: "7F52FF"
        case .java: "ED8B00"
        }
    }

    private static let byFramework: [ProjectFramework: ProjectIconFallback] = [
        .nextJS: .nextJS,
        .nuxt: .nuxt,
        .laravel: .laravel,
        .symfony: .symfony,
        .django: .django,
        .rubyOnRails: .rubyOnRails
    ]

    private static let byTechnology: [ProjectTechnology: ProjectIconFallback] = [
        .flutter: .flutter,
        .reactNative: .reactNative,
        .android: .androidStudio,
        .swift: .xcode,
        .dotNet: .dotNet,
        .rust: .rust,
        .golang: .golang,
        .php: .php,
        .python: .python,
        .ruby: .ruby,
        .nodeJS: .nodeJS,
        .kotlin: .kotlin,
        .java: .java
    ]
}

/// A single signal that a directory belongs to a technology.
enum ProjectMarker: Hashable, Sendable {
    /// An exact file name present in the directory (e.g. `Package.swift`).
    case file(String)
    /// Any entry with this extension is present (e.g. `csproj` matches `App.csproj`).
    case fileExtension(String)
    /// A nested path that exists relative to the directory (e.g. `app/build.gradle`).
    case relativePath(String)
    /// A Composer PHP project, identified by `composer.json` or `vendor/autoload.php`.
    case composerProject
    /// A `package.json` file that contains the given string in any of its values
    /// (e.g. `"react-native"` to detect React Native projects).
    case packageJSONWithDependency(String)

    var displayName: String {
        switch self {
        case let .file(name): name
        case let .fileExtension(ext): "*.\(ext)"
        case let .relativePath(path): path
        case .composerProject: "composer.json or vendor/autoload.php"
        case let .packageJSONWithDependency(dep): "package.json with \"\(dep)\""
        }
    }

    func matches(
        in directory: URL,
        contents: ProjectDirectoryContents,
        fileExtensions: inout Set<String>?,
        fileManager: FileManager
    ) -> Bool {
        switch self {
        case let .file(name):
            return contents.fileNames.contains(name)
        case let .fileExtension(ext):
            if fileExtensions == nil {
                fileExtensions = contents.fileExtensions()
            }
            return fileExtensions?.contains(ext) == true
        case let .relativePath(path):
            // Stat only when the path's first component is in the listing —
            // most directories walked are not projects and have no `app/`/`src/`.
            guard contents.containsFirstComponent(of: path) else { return false }
            return fileManager.fileExists(atPath: directory.appendingPathComponent(path).path)
        case .composerProject:
            return ProjectDependencyRules.isComposerProject(at: directory, contents: contents, fileManager: fileManager)
        case let .packageJSONWithDependency(dep):
            guard contents.fileNames.contains(ProjectDependencyRules.packageJSONFileName) else { return false }
            return ProjectDependencyRules.packageJSONContains(dep, at: directory, fileManager: fileManager)
        }
    }
}

/// One directory listing shared by all marker checks for a candidate project.
/// Extension markers build one shared index lazily, only when exact-name and
/// path markers have not already identified a technology.
struct ProjectDirectoryContents: Sendable {
    let fileNames: Set<String>

    init(fileNames: [String]) {
        self.fileNames = Set(fileNames)
    }

    /// `true` when the first component of a relative marker path (e.g. `app`
    /// in `app/build.gradle`) is listed, so nested markers can only exist then.
    func containsFirstComponent(of relativePath: String) -> Bool {
        let firstComponent = relativePath.split(separator: "/", maxSplits: 1).first.map(String.init) ?? relativePath
        return fileNames.contains(firstComponent)
    }

    func fileExtensions() -> Set<String> {
        fileNames.reduce(into: Set<String>()) { extensions, fileName in
            guard let separator = fileName.lastIndex(of: ".") else { return }
            extensions.insert(String(fileName[fileName.index(after: separator)...]))
        }
    }
}

/// A technology paired with the markers that identify it. The first rule whose
/// markers match wins, so rules are ordered most-specific first.
struct ProjectDetectionRule: Sendable {
    let technology: ProjectTechnology
    let markers: [ProjectMarker]
}

/// Pure, testable project detection. Decoupled from the filesystem-walking
/// scanner so it can be exercised against fixtures without a full scan.
enum ProjectDetector {
    /// Priority-ordered detection rules. Framework-specific markers (Flutter,
    /// Android) precede the generic build tools they are layered on top of
    /// (Gradle → Kotlin/Java), so an Android project is never misread as plain
    /// Java and a Flutter project is never misread as Android.
    static let rules: [ProjectDetectionRule] = [
        ProjectDetectionRule(technology: .flutter, markers: [
            .file("pubspec.yaml")
        ]),
        ProjectDetectionRule(technology: .reactNative, markers: [
            .packageJSONWithDependency("react-native")
        ]),
        ProjectDetectionRule(technology: .android, markers: [
            .relativePath("app/src/main/AndroidManifest.xml"),
            .relativePath("src/main/AndroidManifest.xml"),
            .file("AndroidManifest.xml"),
            .relativePath("app/build.gradle"),
            .relativePath("app/build.gradle.kts")
        ]),
        ProjectDetectionRule(technology: .swift, markers: [
            .file("Package.swift"),
            .fileExtension("xcodeproj"),
            .fileExtension("xcworkspace")
        ]),
        ProjectDetectionRule(technology: .dotNet, markers: [
            .fileExtension("sln"),
            .fileExtension("csproj"),
            .fileExtension("fsproj"),
            .fileExtension("vbproj"),
            .file("global.json")
        ]),
        ProjectDetectionRule(technology: .rust, markers: [
            .file("Cargo.toml")
        ]),
        ProjectDetectionRule(technology: .golang, markers: [
            .file("go.mod")
        ]),
        ProjectDetectionRule(technology: .php, markers: [
            .composerProject
        ]),
        ProjectDetectionRule(technology: .python, markers: [
            .file("pyproject.toml"),
            .file("requirements.txt"),
            .file("setup.py"),
            .file("setup.cfg"),
            .file("Pipfile"),
            .file("environment.yml")
        ]),
        ProjectDetectionRule(technology: .ruby, markers: [
            .file("Gemfile"),
            .fileExtension("gemspec")
        ]),
        ProjectDetectionRule(technology: .nodeJS, markers: [
            .file("package.json")
        ]),
        ProjectDetectionRule(technology: .kotlin, markers: [
            .file("build.gradle.kts"),
            .file("settings.gradle.kts")
        ]),
        ProjectDetectionRule(technology: .java, markers: [
            .file("pom.xml"),
            .file("build.gradle"),
            .file("settings.gradle"),
            .file("build.xml")
        ])
    ]

    /// The markers used to detect a given technology.
    static func markers(for technology: ProjectTechnology) -> [ProjectMarker] {
        rules.first { $0.technology == technology }?.markers ?? []
    }

    /// Detect the technology of the project rooted at `directory`, or `nil` if
    /// the directory contains no recognised project markers.
    static func detect(at directory: URL, fileManager: FileManager = .default) -> ProjectTechnology? {
        guard let contents = directoryContents(at: directory, fileManager: fileManager) else { return nil }
        return detect(at: directory, contents: contents, fileManager: fileManager)
    }

    static func directoryContents(
        at directory: URL,
        fileManager: FileManager = .default
    ) -> ProjectDirectoryContents? {
        guard let entries = try? fileManager.contentsOfDirectory(atPath: directory.path) else { return nil }
        return ProjectDirectoryContents(fileNames: entries)
    }

    static func detect(
        at directory: URL,
        contents: ProjectDirectoryContents,
        fileManager: FileManager = .default
    ) -> ProjectTechnology? {
        guard !contents.fileNames.isEmpty else { return nil }

        var fileExtensions: Set<String>?
        for rule in rules where matches(
            rule,
            at: directory,
            contents: contents,
            fileExtensions: &fileExtensions,
            fileManager: fileManager
        ) {
            return rule.technology
        }
        return nil
    }

    /// Detect every independently useful stack rooted in the same directory.
    /// Priority-only wrappers are collapsed so Flutter does not also appear as
    /// Android and React Native does not also appear as plain Node.js.
    static func detectAll(
        at directory: URL,
        fileManager: FileManager = .default
    ) -> Set<ProjectTechnology> {
        guard let contents = directoryContents(at: directory, fileManager: fileManager) else { return [] }
        return detectAll(at: directory, contents: contents, fileManager: fileManager)
    }

    static func detectAll(
        at directory: URL,
        contents: ProjectDirectoryContents,
        fileManager: FileManager = .default
    ) -> Set<ProjectTechnology> {
        guard !contents.fileNames.isEmpty else { return [] }
        var fileExtensions: Set<String>?
        var technologies = Set<ProjectTechnology>()
        for rule in rules where matches(
            rule,
            at: directory,
            contents: contents,
            fileExtensions: &fileExtensions,
            fileManager: fileManager
        ) {
            technologies.insert(rule.technology)
        }

        if technologies.contains(.flutter) {
            technologies.remove(.android)
        }
        if technologies.contains(.reactNative) {
            technologies.remove(.nodeJS)
        }
        if technologies.contains(.android) {
            technologies.subtract([.kotlin, .java])
        } else if technologies.contains(.kotlin) {
            technologies.remove(.java)
        }
        return technologies
    }

    private static func matches(
        _ rule: ProjectDetectionRule,
        at directory: URL,
        contents: ProjectDirectoryContents,
        fileExtensions: inout Set<String>?,
        fileManager: FileManager
    ) -> Bool {
        for marker in rule.markers where marker.matches(
            in: directory,
            contents: contents,
            fileExtensions: &fileExtensions,
            fileManager: fileManager
        ) {
            return true
        }
        return false
    }

    static func primaryTechnology(in technologies: Set<ProjectTechnology>) -> ProjectTechnology? {
        rules.first { technologies.contains($0.technology) }?.technology
    }
}
