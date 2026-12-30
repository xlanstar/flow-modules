import CoreVideo
@testable import DRBA
import FlowModuleSDK
import FlowModuleSDKTesting
import Foundation
import Metal
import Testing

/// The module in a fake Flow.
@MainActor @Suite(.serialized)
struct ModuleTests {
    private static let id = "dev.lanstar.drba"
    private let host: TestHost
    private let type: TestNodeType
    private let size = PixelSize(width: 200, height: 120)
    private let color = ColorInfo(matrix: 1)

    init() throws {
        host = try TestHost(DRBAModule.self, resources: Bundle.module.resourceURL)
        try host.activate()
        type = try #require(host.nodeType("interpolate"))
    }

    private func node(_ rate: OutputRate = .fps60) throws -> TestFilterNode {
        let nodes = try type.makeFilterNodes(["rate": .string(rate.rawValue)])
        try #require(nodes.count == 1)
        return nodes[0]
    }

    // MARK: Node type

    @Test func hasOneTypeWithARate() throws {
        #expect(host.nodeTypes.map(\.id) == ["\(Self.id).interpolate"])
        #expect(type.title == "DRBA")
        #expect(type.graph == .frame)
        #expect(type.parameters == [
            NodeParameter(name: "rate", title: "Frame Rate", kind: .choice(["60 fps", "120 fps", "2x"]), defaultValue: .string("60 fps")),
        ])
    }

    @Test func readsTheThreeNearestFrames() throws {
        let node = try node()
        #expect(node.id == "\(Self.id).interpolate")
        #expect(node.window == FrameWindow(before: 1, after: 2))
        #expect(node.passesInputFrames)
        #expect(node.pixelFormats == SourceLayout.pixelFormats)
    }

    @Test func needsAFlowWithWindows() throws {
        let host = try TestHost(DRBAModule.self, capabilities: Capability.all.subtracting([.frameNodeWindow]), resources: Bundle.module.resourceURL)
        try host.activate()
        let type = try #require(host.nodeType("interpolate"))
        #expect(throws: ModuleError(.incompatible, "Flow lacks frame.node.window")) { try type.makeFilterNodes() }
    }

    // MARK: Frame rates

    @Test(arguments: [
        (Rational(24000, 1001), Rational(60000, 1001), Rational(120_000, 1001), Rational(48000, 1001)),
        // As containers without a fraction give 24000/1001.
        (Rational(2997, 125), Rational(60000, 1001), Rational(120_000, 1001), Rational(5994, 125)),
        (Rational(30000, 1001), Rational(60000, 1001), Rational(120_000, 1001), Rational(60000, 1001)),
        (Rational(40000, 1001), Rational(60000, 1001), Rational(120_000, 1001), Rational(80000, 1001)),
        (Rational(24, 1), Rational(60, 1), Rational(120, 1), Rational(48, 1)),
        (Rational(25, 1), Rational(60, 1), Rational(120, 1), Rational(50, 1)),
        (Rational(5, 1), Rational(60, 1), Rational(120, 1), Rational(10, 1)),
        (Rational(25, 2), Rational(60, 1), Rational(120, 1), Rational(50, 2)),
        (Rational(40, 1), Rational(60, 1), Rational(120, 1), Rational(80, 1)),
        (Rational(48, 1), nil, Rational(120, 1), Rational(96, 1)),
        (Rational(50, 1), nil, Rational(120, 1), Rational(100, 1)),
        (Rational(60000, 1001), nil, Rational(120_000, 1001), Rational(120_000, 1001)),
        (Rational(100, 1), nil, nil, Rational(200, 1)),
        (Rational(.max, 1), nil, nil, nil),
        (nil, nil, nil, nil),
    ] as [(Rational?, Rational?, Rational?, Rational?)])
    func keepsTheFamilyOfTheInput(input: Rational?, fps60: Rational?, fps120: Rational?, double: Rational?) {
        for (rate, expected) in [(OutputRate.fps60, fps60), (.fps120, fps120), (.double, double)] {
            #expect((try? rate.rate(for: input)) == expected, "\(rate)")
        }
    }

    @Test(.requiresMetal4) func raisesOnlyTheFrameRate() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let input = StreamSpec(size: size, pixelFormat: .nv12, color: color, frameRate: Rational(24000, 1001))
        for (rate, expected) in [(OutputRate.fps60, Rational(60000, 1001)), (.fps120, Rational(120_000, 1001)), (.double, Rational(48000, 1001))] {
            var output = input
            output.frameRate = expected
            #expect(try node(rate).prepare(input: input, device: device) == output)
        }
    }

    @Test func refusesWhatItCannotInterpolate() throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        var input = StreamSpec(size: size, pixelFormat: .nv12, color: color, frameRate: Rational(50, 1))
        #expect(throws: ModuleError(.failed, "the video already has 50.0 fps")) { try node().prepare(input: input, device: device) }
        input.frameRate = nil
        #expect(throws: ModuleError(.failed, "the video's frame rate is unknown")) { try node().prepare(input: input, device: device) }
        input.frameRate = Rational(24, 1)
        input.color.matrix = 0
        #expect(throws: ModuleError(.failed, "it reads only Y'CbCr")) { try node().prepare(input: input, device: device) }
        input = StreamSpec(size: size, pixelFormat: .gray, color: color, frameRate: Rational(24, 1))
        #expect(throws: ModuleError.self) { try node().prepare(input: input, device: device) }
    }

    // MARK: Frames

    /// What it keeps of the frames changes nothing where all of the picture moves: an output is, bit by bit, what it is with
    /// frames all new, and what the interpolator that GoldenTests checks makes of them.
    @Test(.requiresMetal4, arguments: [VideoPixelFormat.nv12, .p010]) func keepsOnlyWhatDependsOnTheFrames(_ pixelFormat: VideoPixelFormat) throws {
        let pictures = (0..<12).map { Planes.moving(size, pixelFormat, frame: $0) }
        let frames = try pictures.map { try $0.pixelBuffer() }
        let kept = try node().makeSegment(input: frames[0], color: color, frameRate: Rational(24, 1))
        let new = try node().makeSegment(input: frames[0], color: color, frameRate: Rational(24, 1))
        let direct = try InterpolatorRun(size: size, pixelFormat: pixelFormat, color: color)
        let textures = try pictures.map(direct.upload)

        // 24 to 60 fps from the start.
        var outputs: [(window: [Int], position: Double)] = []
        for current in 0..<5 {
            for position in current % 2 == 0 ? [0.4, 0.8] : [0.2, 0.6] {
                outputs.append(([max(current - 1, 0), current, current + 1, current + 2], position))
            }
        }
        outputs += [
            // The end of a stream or the frame before a gap, and the frames after it or after a seek.
            ([4, 5, 6, 6], 0.4), ([4, 5, 6, 6], 0.8), ([5, 6, 6, 6], 0.4),
            ([7, 7, 8, 9], 0.3), ([7, 7, 8, 9], 0.7), ([7, 8, 9, 10], 0.1),
            // Only one new frame, and one that skips some.
            ([8, 9, 10, 11], 0.6), ([9, 10, 11, 11], 0.7), ([9, 10, 11, 11], 0.49),
        ]
        for (number, output) in outputs.enumerated() {
            let buffers = output.window.map { frames[$0] }
            // Numbers after the seventh frame skip some.
            let keptIndices = output.window.map { UInt64($0 < 7 ? $0 : $0 + 40) }
            let newIndices = output.window.map { UInt64(1000 * (number + 1) + $0) }
            let result = try Planes(kept.encode(buffers, indices: keptIndices, position: output.position).output, pixelFormat: pixelFormat)
            let expected = try Planes(new.encode(buffers, indices: newIndices, position: output.position).output, pixelFormat: pixelFormat)
            #expect(result.samples == expected.samples, "\(output)")
            try direct.run(output.window.map { textures[$0] }, indices: newIndices, position: output.position)
            #expect(result.samples == direct.result().samples, "\(output)")
        }
    }

    /// After a seek back, frames of the same place have new indices: those of the old ones must not be used.
    @Test(.requiresMetal4) func forgetsTheFramesBeforeASeek() throws {
        let frames = try (0..<8).map { try Planes.moving(size, .nv12, frame: 3 * $0).pixelBuffer() }
        let segment = try node().makeSegment(input: frames[0], color: color, frameRate: Rational(24, 1))
        let before = try Planes(segment.encode(Array(frames[0..<4]), indices: [1, 2, 3, 4], position: 0.4).output, pixelFormat: .nv12)
        // The next frames reuse the buffers.
        let after = try Planes(segment.encode(Array(frames[4..<8]), indices: [6, 7, 8, 9], position: 0.4).output, pixelFormat: .nv12)
        #expect(before.samples != after.samples)
        let again = try Planes(segment.encode(Array(frames[0..<4]), indices: [11, 12, 13, 14], position: 0.4).output, pixelFormat: .nv12)
        #expect(before.samples == again.samples)
    }

    /// Across a cut the nearest frame repeats, and a cut beyond the interval is like the end of the stream.
    @Test(.requiresMetal4, arguments: [VideoPixelFormat.nv12, .p010]) func doesNotInterpolateAcrossACut(_ pixelFormat: VideoPixelFormat) throws {
        var pictures = (0..<4).map { Planes.moving(size, pixelFormat, frame: $0) }
        let (black, white): (UInt16, UInt16) = Planes.is8Bit(pixelFormat) ? (16, 235) : (4096, 60160)
        for index in 2..<4 {
            pictures[index].samples[0] = (0..<size.width * size.height).map { ($0 % size.width / 24 + $0 / size.width / 24) % 2 == 0 ? black : white }
        }
        let frames = try pictures.map { try $0.pixelBuffer() }
        let segment = try node().makeSegment(input: frames[0], color: color, frameRate: Rational(24, 1))
        func output(_ window: [Int], _ position: Double) throws -> [[UInt16]] {
            let made = try segment.encode(window.map { frames[$0] }, indices: window.map { UInt64($0 + 1) }, position: position)
            return Planes(made.output, pixelFormat: pixelFormat).samples
        }
        for (position, nearest) in [(0.2, 1), (0.4, 1), (0.6, 2), (0.8, 2)] {
            #expect(try output([0, 1, 2, 3], position) == pictures[nearest].samples, "\(position)")
        }
        // The interval before the cut.
        for position in [0.4, 0.8] {
            let result = try output([0, 0, 1, 2], position)
            #expect(try result == output([0, 0, 1, 1], position), "\(position)")
            #expect(result != pictures[0].samples && result != pictures[1].samples, "\(position)")
        }
    }

    // MARK: Encoding

    @Test(.requiresMetal4, .requiresNoDebugLayer) func encodeDoesNotAllocate() throws {
        for pixelFormat in [VideoPixelFormat.nv12, .p010] {
            let frames = try (0..<4).map { try Planes.moving(size, pixelFormat, frame: $0).pixelBuffer() }
            let segment = try node().makeSegment(input: frames[0], color: color, frameRate: Rational(24, 1))
            #expect(try segment.encodeAllocations(frames, position: 0) == 0)
            // Metal extends its own lists about every 85 dispatches of a command buffer, and these are the second 96 of a
            // new one, as every frame is new. InterpolatorTests counts none for the outputs that follow in Flow.
            for position in [0.4, 0.6] {
                #expect(try segment.encodeAllocations(frames, position: position) <= 2, "\(pixelFormat) at \(position)")
            }
        }
    }

    @Test(.requiresMetal4, .timeLimit(.minutes(1))) func releasesEverythingAfterDeactivation() async throws {
        let device = try #require(MTLCreateSystemDefaultDevice())
        let host = try TestHost(DRBAModule.self, resources: Bundle.module.resourceURL)
        try host.activate()
        for node in try #require(host.nodeType("interpolate")).makeFilterNodes() {
            _ = try node.prepare(input: StreamSpec(size: size, pixelFormat: .nv12, color: color, frameRate: Rational(24, 1)), device: device)
        }
        host.retire()
        while !host.isDestroyed {
            try await Task.sleep(for: .milliseconds(5))
        }
        #expect(host.liveReferences == 0)
    }
}
