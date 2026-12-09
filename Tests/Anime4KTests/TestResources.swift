import Foundation

/// What `ModuleHost.resourcesDirectory()` returns in the tests: where the package's plugin put Anime4K.metallib.
enum TestResources {
    struct Missing: Error, CustomStringConvertible {
        let description = "no Anime4K.metallib in the tests' bundle; build without --skip-build"
    }

    static func directory() throws -> URL {
        guard let url = Bundle.module.url(forResource: "Anime4K", withExtension: "metallib") else { throw Missing() }
        return url.deletingLastPathComponent()
    }
}
