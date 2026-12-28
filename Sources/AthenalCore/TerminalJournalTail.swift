import Foundation

/// Trims terminal history without cutting through a UTF-8 scalar or an escape
/// sequence. A reset prefix makes replay start from a known terminal state.
enum TerminalJournalTail {
    static let resetPrefix = Data("\u{001B}c\u{001B}[?25h".utf8)

    static func trim(_ data: Data, maxBytes: Int) -> (data: Data, truncated: Bool) {
        guard data.count > maxBytes else { return (data, false) }
        let prefix = resetPrefix.prefix(max(0, maxBytes))
        let tailBudget = max(0, maxBytes - prefix.count)
        let desiredDrop = data.count - tailBudget

        var state = ParserState.ground
        var index = 0
        var cut: Int?
        for byte in data {
            if index >= desiredDrop, state == .ground, byte < 0x80 {
                cut = index
                break
            }
            state = state.next(byte)
            index += 1
        }

        var output = Data(prefix)
        if let cut {
            let tail = data.subdata(in: cut ..< data.count)
            output.append(tail.prefix(tailBudget))
        }
        return (output, true)
    }

    private enum ParserState {
        case ground
        case escape
        case csi
        case osc
        case oscEscape
        case controlString
        case controlStringEscape

        func next(_ byte: UInt8) -> ParserState {
            switch self {
            case .ground:
                return byte == 0x1B ? .escape : .ground
            case .escape:
                switch byte {
                case 0x5B:
                    return .csi
                case 0x5D:
                    return .osc
                case 0x50, 0x58, 0x5E, 0x5F:
                    return .controlString
                case 0x1B, 0x20 ... 0x2F:
                    return .escape
                default:
                    return .ground
                }
            case .csi:
                if byte == 0x1B {
                    return .escape
                }
                return (0x40 ... 0x7E).contains(byte) ? .ground : .csi
            case .osc:
                if byte == 0x07 {
                    return .ground
                }
                if byte == 0x1B {
                    return .oscEscape
                }
                return byte == 0x9C ? .ground : .osc
            case .oscEscape:
                if byte == 0x5C {
                    return .ground
                }
                return byte == 0x1B ? .oscEscape : .osc
            case .controlString:
                if byte == 0x1B {
                    return .controlStringEscape
                }
                return byte == 0x9C ? .ground : .controlString
            case .controlStringEscape:
                if byte == 0x5C {
                    return .ground
                }
                return byte == 0x1B ? .controlStringEscape : .controlString
            }
        }
    }
}
