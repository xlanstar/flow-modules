import FlowModuleSDK

/// The node type's `rate`.
enum OutputRate: String, CaseIterable {
    case fps60 = "60 fps"
    case fps120 = "120 fps"
    case double = "2x"

    /// The frame rate for a video of `input`. Throws below 1.5 times that.
    func rate(for input: Rational?) throws(ModuleError) -> Rational {
        guard let input, input.numerator > 0, input.denominator > 0 else { throw ModuleError(.failed, "the video's frame rate is unknown") }
        let output: Rational
        switch self {
        case .fps60: output = Self.rate(60, inFamilyOf: input)
        case .fps120: output = Self.rate(120, inFamilyOf: input)
        case .double:
            guard let numerator = Int32(exactly: 2 * Int64(input.numerator)) else { throw ModuleError(.failed, "the video's frame rate is too high") }
            return Rational(numerator, input.denominator)
        }
        // output / input >= 3 / 2
        guard 2 * Int64(output.numerator) * Int64(input.denominator) >= 3 * Int64(input.numerator) * Int64(output.denominator) else {
            throw ModuleError(.failed, "the video already has \((input.perSecond * 1000).rounded() / 1000) fps")
        }
        return output
    }

    /// 60 for 24 and 60/1.001 for 24/1.001 fps, so that every fifth output is an input frame.
    private static func rate(_ perSecond: Int32, inFamilyOf input: Rational) -> Rational {
        func distance(_ value: Double) -> Double { abs(value - value.rounded()) }
        // Containers may give it in milliseconds or as an average, such as 2997/125 or 23.98.
        let scaled = distance(input.perSecond * 1.001)
        return scaled < 0.01 && scaled < distance(input.perSecond) ? Rational(perSecond * 1000, 1001) : Rational(perSecond, 1)
    }
}

extension Rational {
    fileprivate var perSecond: Double { Double(numerator) / Double(denominator) }
}
