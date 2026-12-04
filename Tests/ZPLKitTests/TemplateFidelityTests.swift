import Testing
@testable import ZPLKit

/// Substituting a value into a `{{x}}` placeholder must produce the same ZPL as
/// building the element with that value in the first place.
@Suite("Template substitution fidelity")
struct TemplateFidelityTests {
    static let values = [
        "plain", "Jürgen", "AB_12", "a^XZb", "x~JAy", "_", "50% > 40%",
        "line1\nline2", "line1\r\nline2", "C:\\temp", "日本",
    ]

    private func label(_ element: @autoclosure () -> any ZPLElement) -> ZPLLabel {
        let element = element()
        return ZPLLabel(width: 4, height: 2) { element }
    }

    private func expectEquivalent(
        _ value: String,
        _ make: (String) -> any ZPLElement,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let substituted = label(make("{{x}}")).render(substituting: ["x": value])
        let direct = label(make(value)).render()
        #expect(substituted == direct, sourceLocation: sourceLocation)
    }

    @Test(arguments: values)
    func text(value: String) {
        expectEquivalent(value) { Text($0, at: .dots(10, 10)) }
    }

    @Test(arguments: values)
    func textBlock(value: String) {
        expectEquivalent(value) { TextBlock($0, at: .dots(10, 10), width: .dots(400)) }
    }

    @Test(arguments: values)
    func qrCode(value: String) {
        expectEquivalent(value) { QRCode($0, at: .dots(10, 10)) }
    }

    @Test(arguments: values)
    func otherTwoDimensionalCodes(value: String) {
        expectEquivalent(value) { DataMatrix($0, at: .dots(10, 10)) }
        expectEquivalent(value) { PDF417($0, at: .dots(10, 10)) }
        expectEquivalent(value) { Aztec($0, at: .dots(10, 10)) }
    }

    @Test(arguments: ["plain", "AB_12", "PRICE>5", "a^b~c"])
    func code128(value: String) throws {
        let template = try #require(Barcode128("{{x}}", at: .dots(10, 10)))
        let direct = try #require(Barcode128(value, at: .dots(10, 10)))
        #expect(label(template).render(substituting: ["x": value]) == label(direct).render())
    }

    @Test(arguments: ["001", "AB_001", "Nº1", "1,2", "a^b"])
    func serialNumber(value: String) {
        expectEquivalent(value) { SerialNumber($0, at: .dots(10, 10)) }
    }

    @Test func literalTextAroundThePlaceholderSurvives() {
        expectEquivalent("Zoë") { Text("To: \($0) (VIP)", at: .dots(10, 10)) }
    }

    @Test func onlyTheAffectedFieldEntersHexMode() {
        let zpl = ZPLLabel(width: 4, height: 2) {
            Text("{{a}}", at: .dots(0, 0))
            Text("{{b}}", at: .dots(0, 50))
        }.render(substituting: ["a": "A_1", "b": "B1"])
        #expect(zpl.contains("^FH^FDA_5F1^FS"))
        #expect(zpl.contains(",30,30^FDB1^FS"))
        #expect(!zpl.contains("^CI28"))
    }

    @Test func prettyPrintedNonASCIIValueSelectsUTF8() {
        let zpl = label(Text("{{x}}", at: .dots(0, 0)))
            .render(substituting: ["x": "é"], prettyPrint: true)
        #expect(zpl.contains("\n^CI28\n^FO0,0"))
    }

    @Test func unusedNonASCIIValueDoesNotSelectUTF8() {
        let zpl = label(Text("{{x}}", at: .dots(0, 0)))
            .render(substituting: ["x": "ok", "unused": "é"])
        #expect(!zpl.contains("^CI28"))
    }

    /// A custom element may emit raw field data. Entering hex mode on its behalf
    /// must not turn its literal underscores into escapes.
    @Test func literalUnderscoreInCustomElementIsPreserved() {
        struct Raw: ZPLElement {
            func render(context: ZPLRenderContext) -> String { "^FO0,0^FDid_41:{{x}}^FS" }
        }
        let zpl = label(Raw()).render(substituting: ["x": "é"])
        #expect(zpl.contains("^FH^FDid_5F41:_C3_A9^FS"))
    }

    @Test func strayBracesDoNotSwallowALaterPlaceholder() {
        let zpl = ZPLLabel(width: 4, height: 2) {
            Text("open {{ only", at: .dots(0, 0))
            Text("{{name}}", at: .dots(0, 50))
            Text("{{{name}}}", at: .dots(0, 100))
        }.render(substituting: ["name": "ACME"])
        #expect(zpl.contains("^FDopen {{ only^FS"))
        #expect(zpl.contains("^FDACME^FS"))
        #expect(zpl.contains("^FD{ACME}^FS"))
    }
}
