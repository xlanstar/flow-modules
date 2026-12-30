public import FlowModuleSDK

/// The entry point: Flow calls it once, on the main thread.
@_cdecl("flow_module_v0")
public func flowModuleV0(host: UnsafeRawPointer?, module: UnsafeMutableRawPointer?, error: UnsafeMutableRawPointer?) -> Int32 {
    FlowModuleSDK.entry(DRBAModule.self, host: host, module: module, error: error)
}

final class DRBAModule: FlowModule {
    let host: ModuleHost

    init(host: ModuleHost) {
        self.host = host
    }

    func activate(_ components: ComponentRegistry) throws {
        try components.register(DRBAInterpolateType(host: host))
    }
}

/// Raises the frame rate.
struct DRBAInterpolateType: NodeType {
    let host: ModuleHost

    var id: String { host.componentID("interpolate") }
    var title: String { "DRBA" }
    var graph: NodeGraph { .frame }
    var parameters: [NodeParameter] {
        [NodeParameter(name: "rate", title: "Frame Rate", kind: .choice(OutputRate.allCases.map(\.rawValue)), defaultValue: .string(OutputRate.fps60.rawValue))]
    }

    func make(_ arguments: [String: PropertyValue]) throws -> [any RenderNode] {
        let rate = OutputRate.allCases.first { .string($0.rawValue) == arguments["rate"] }
        guard let rate else { throw ModuleError(.failed, "no such rate") }
        return [DRBANode(rate: rate, host: host)]
    }
}
