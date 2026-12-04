/// Replaces `{{variable}}` placeholders in rendered ZPL, field by field.
///
/// Each value gets the same treatment it would have had if it had been passed to
/// the element's initializer, which depends on the kind of field it lands in.
/// All escaping also neutralizes `^`, `~` and `_`, so a value cannot inject
/// commands.
///
/// Substitution runs in a single left-to-right pass, so a substituted VALUE is
/// never re-scanned: a value containing `{{otherKey}}` stays literal instead of
/// pulling in another substitution's data.
struct TemplateSubstitution {
    /// Placeholder text (as it can appear in rendered ZPL) to raw value.
    private let values: [String: String]

    init(_ substitutions: [String: String]) {
        var values: [String: String] = [:]
        for (key, value) in substitutions {
            values["{{\(key)}}"] = value
            // The placeholder may have been emitted inside a field that escaped
            // special characters (e.g. an underscore in the key becomes `_5F`),
            // so match both the raw and the rendered/escaped form of the key.
            values["{{\(escapeZPLFieldData(key).escaped)}}"] = value
        }
        self.values = values
    }

    /// The commands that determine how the current field's data is encoded.
    private struct Field {
        var isCode128 = false
        var isBlock = false
        var isHex = false
    }

    /// Substitutes every placeholder in one element's rendered commands.
    func apply(to zpl: String) -> String {
        guard zpl.firstRange(of: "{{") != nil else { return zpl }

        var result = ""
        var field = Field()
        var rest = Substring(zpl)
        while !rest.isEmpty {
            // One segment is a command and its parameters: everything up to the
            // next command prefix. Escaped field data never contains either.
            let end = rest.dropFirst().firstIndex { $0 == "^" || $0 == "~" } ?? rest.endIndex
            let segment = rest[..<end]
            rest = rest[end...]

            if segment.hasPrefix("^BC") {
                field.isCode128 = true
            } else if segment.hasPrefix("^FB") {
                field.isBlock = true
            } else if segment.hasPrefix("^FH") {
                field.isHex = true
            } else if segment.hasPrefix("^FS") || segment.hasPrefix("^XA") || segment.hasPrefix("^XZ") {
                field = Field()
            }
            result += substitute(in: segment, field: field)
        }
        return result
    }

    private func substitute(in segment: Substring, field: Field) -> String {
        let isSerial = segment.hasPrefix("^SN")
        // Only field data can be switched into hex mode.
        let canEnterHexMode = !field.isHex && (isSerial || segment.hasPrefix("^FD"))

        var literals: [Substring] = []
        var inserted: [String] = []
        var needsHexMode = false
        var literalStart = segment.startIndex
        var searchStart = segment.startIndex

        while let open = segment[searchStart...].firstRange(of: "{{"),
              let close = segment[open.upperBound...].firstRange(of: "}}") {
            guard var value = values[String(segment[open.lowerBound..<close.upperBound])] else {
                // Not a known placeholder. Retry one character later so that
                // stray braces can't swallow a real one (`{{{name}}}`).
                searchStart = segment.index(after: open.lowerBound)
                continue
            }
            if isSerial {
                // Commas delimit ^SN parameters and cannot be escaped there.
                value = value.replacingAll(",", with: "")
            } else if field.isCode128 {
                value = Barcode128.escapingInvocationCodes(value)
            } else if field.isBlock {
                value = TextBlock.escapingBlockText(value)
            }
            let escaped = escapeZPLFieldData(value)
            needsHexMode = needsHexMode || escaped.needsHexMode

            literals.append(segment[literalStart..<open.lowerBound])
            inserted.append(escaped.escaped)
            literalStart = close.upperBound
            searchStart = close.upperBound
        }
        literals.append(segment[literalStart...])

        var prefix = ""
        if needsHexMode && canEnterHexMode {
            prefix = "^FH"
            // Underscores already in the field were literal until now. (Built-in
            // elements have none here, but a custom element might.)
            literals = literals.map { Substring($0.replacingAll("_", with: "_5F")) }
        }

        var result = prefix
        for (index, value) in inserted.enumerated() {
            result += literals[index]
            result += value
        }
        result += literals[inserted.count]
        return result
    }
}
