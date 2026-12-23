import Foundation
import LoomCore

/// Compiles trusted app screens for one host profile. The prelude, theme
/// and module resolution policy are fixed. Libraries still belong to callers.
@_spi(LoomTools) public final class LoomAppCompiler {
    private let prelude: LoomCompiler.PreparedPrelude
    private let theme: LoomThemeVocabulary
    private let moduleResolver: (URL) -> LoomModuleResolver
    private let documents = NSCache<NSData, Compiled>()

    public init(prelude: String, theme: LoomThemeVocabulary, capacity: Int = 32,
                moduleResolver: @escaping (URL) -> LoomModuleResolver) throws {
        self.prelude = try LoomCompiler.PreparedPrelude(prelude)
        self.theme = theme
        self.moduleResolver = moduleResolver
        documents.countLimit = capacity
        documents.totalCostLimit = 16 * 1024 * 1024
    }

    private struct Dependency {
        let path: String
        let importer: String?
        let source: LoomModuleSource

        func matches(_ resolve: LoomModuleResolver) -> Bool {
            guard let current = try? resolve(path, importer) else { return false }
            return current.id.utf8.elementsEqual(source.id.utf8) && sameSourceBytes(current.text, source.text)
        }
    }

    private final class Compiled {
        let document: Document
        let warnings: [CompileError]
        let dependencies: [Dependency]
        let declarations: [String: LoomLibrary]
        let modules: [String: String]

        init(_ document: Document, _ warnings: [CompileError], _ dependencies: [Dependency], _ libraries: LoomLibraries) {
            self.document = document
            self.warnings = warnings
            self.dependencies = dependencies
            self.declarations = libraries.libraries
            self.modules = libraries.modules
        }

        func isCurrent(in directory: URL?, libraries: LoomLibraries, resolver: (URL) -> LoomModuleResolver) -> Bool {
            guard declarations == libraries.libraries, modules.count == libraries.modules.count else { return false }
            for (name, text) in modules {
                guard let current = libraries.modules[name], sameSourceBytes(current, text) else { return false }
            }
            guard !dependencies.isEmpty else { return true }
            guard let directory else { return false }
            // Reapply the same root, symlink and size checks on every hit.
            let resolve = resolver(directory)
            return dependencies.allSatisfy { $0.matches(resolve) }
        }

        // Profilers can annotate the reference-typed symbols. Even the first
        // caller needs an independent copy, while the program stays shared.
        func copyDocument() -> Document {
            guard let original = document.symbols else { return document }
            let symbols = LoomDebugSymbols()
            symbols.exprs = original.exprs
            symbols.calls = original.calls
            symbols.nodeCalls = original.nodeCalls
            symbols.nodeSites = original.nodeSites
            var copy = document
            copy.symbols = symbols
            return copy
        }
    }

    public func compile(_ source: String, directory: URL?, libraries: LoomLibraries, reusable: Bool = true,
                        warnings: ((CompileError) -> Void)? = nil) throws -> Document {
        // String equality folds equivalent Unicode spellings. Literal bytes
        // and source locations must both remain exact.
        let key = reusable && !libraries.refusesSensitive && source.utf8.count <= 512 * 1024 ? Data(source.utf8) as NSData : nil
        if let key, let cached = documents.object(forKey: key),
           cached.isCurrent(in: directory, libraries: libraries, resolver: moduleResolver) {
            if let warnings { cached.warnings.forEach(warnings) }
            return cached.copyDocument()
        }

        var dependencies: [Dependency] = []
        let modules: LoomModuleResolver? = directory.map { root in
            let resolve = moduleResolver(root)
            return { path, importer in
                let module = try resolve(path, importer)
                dependencies.append(Dependency(path: path, importer: importer, source: module))
                return module
            }
        }
        var diagnostics: [CompileError] = []
        let compiled = try LoomCompiler.compile(
            source, prelude: prelude, libraries: libraries, trust: .app,
            resources: directory.map { LoomSVG.fileResolver(base: $0) }, modules: modules,
            theme: theme, warnings: { diagnostics.append($0); warnings?($0) })
        // Vectors can refer to files and contain a mutable render cache.
        guard let key, compiled.vectors.isEmpty else { return compiled }
        let entry = Compiled(compiled, diagnostics, dependencies, libraries)
        let cost = key.length + dependencies.reduce(0) { $0 + $1.source.text.utf8.count } +
            compiled.nodes.count * 256 + compiled.exprs.reduce(0) { $0 + 256 + $1.code.count * MemoryLayout<Instr>.stride }
        if cost > documents.totalCostLimit { return compiled }
        documents.setObject(entry, forKey: key, cost: cost)
        return entry.copyDocument()
    }
}
