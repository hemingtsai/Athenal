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
        let bytes = [UInt8](data)

        var state = ParserState.ground
        var cut: Int?
        for (index, byte) in bytes.enumerated() {
            if index >= desiredDrop, state == .ground, (byte & 0xC0) != 0x80 {
                cut = index
                break
            }
            state = state.next(byte)
        }
        if cut == nil {
            // An unterminated control string can leave the parser out of
            // ground state for the rest of a large history. Preserve the newest
            // bytes at a UTF-8 scalar boundary rather than discarding all of
            // them; the reset prefix makes replay start from ground state.
            cut = bytes[desiredDrop...].firstIndex { ($0 & 0xC0) != 0x80 }
        }

        var output = Data(prefix)
        if let cut {
            output.append(contentsOf: bytes[cut...].prefix(tailBudget))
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
