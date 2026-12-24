import XCTest
@testable import AhaKeyConfigShared
@testable import AhaKeyConfigAgent

/// C5JR1：Codex 审批策略兼容（字节保真 TOML 定位 + typed fail-closed）。
///
/// 所有测试只经 `CodexConfigLeverSync.apply(switchStateAuto:configURL:)` 这一条 seam
/// （raw-policy 写入口在产品里是 `private`，编译期不可达），并在临时目录 fixture 上运行，
/// **绝不触碰**用户真实 `~/.codex/config.toml`。
///
/// 永久反例是表驱动的：每行断言 Outcome + 精确字节（成功行）或零字节变化（fail-closed 行），
/// 覆盖 CRLF/CR、非规范空格、行尾注释、多行 basic/literal string、跨行 array / inline table、
/// 空文件、重复 key 与未闭合输入。
final class CodexConfigLeverSyncTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("c5jr1-codex-lever-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let root {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
            try? FileManager.default.removeItem(at: root)
        }
        try super.tearDownWithError()
    }

    // MARK: - fixture 帮助

    private typealias Outcome = CodexConfigLeverSync.Outcome

    private func writeFixture(_ text: String, name: String = "config.toml") throws -> URL {
        let url = root.appendingPathComponent(name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func text(of url: URL) throws -> String {
        String(decoding: try Data(contentsOf: url), as: UTF8.self)
    }

    private func bytes(of url: URL) throws -> Data {
        try Data(contentsOf: url)
    }

    private func apply(auto: Bool, to url: URL) -> Outcome {
        CodexConfigLeverSync.apply(switchStateAuto: auto, configURL: url)
    }

    // MARK: - 永久表驱动反例

    private enum FailureKind {
        case duplicate
        case unsupported
    }

    private enum Expectation {
        /// Outcome 精确等于给定值，且文件字节**零变化**。
        case unchanged(Outcome)
        /// 必须 typed fail-closed（重复 key / unsupported），且文件字节**零变化**。
        case failClosed(FailureKind)
        /// Outcome 精确等于给定值，且文件字节精确等于给定文本。
        case result(Outcome, String)
    }

    private struct Row {
        let id: String
        let input: String
        let auto: Bool
        let expectation: Expectation
    }

    private static let rows: [Row] = [
        // ---- 基本迁移 ----
        Row(id: "lf.untrusted.manual",
            input: "approval_policy = \"untrusted\"\nmodel = \"gpt-5\"\n",
            auto: false,
            expectation: .result(.replaced, "approval_policy = \"on-request\"\nmodel = \"gpt-5\"\n")),
        Row(id: "lf.untrusted.auto",
            input: "approval_policy = \"untrusted\"\nmodel = \"gpt-5\"\n",
            auto: true,
            expectation: .result(.replaced, "approval_policy = \"never\"\nmodel = \"gpt-5\"\n")),
        Row(id: "lf.legal.toggle.manual",
            input: "approval_policy = \"never\"\nmodel = \"gpt-5\"\n",
            auto: false,
            expectation: .result(.replaced, "approval_policy = \"on-request\"\nmodel = \"gpt-5\"\n")),
        Row(id: "lf.no-trailing-newline.manual",
            input: "approval_policy = \"untrusted\"",
            auto: false,
            expectation: .result(.replaced, "approval_policy = \"on-request\"")),

        // ---- 换行保真：CRLF / CR ----
        Row(id: "crlf.untrusted.manual",
            input: "# c\r\napproval_policy = \"untrusted\"\r\nmodel = \"gpt-5\"\r\n",
            auto: false,
            expectation: .result(.replaced, "# c\r\napproval_policy = \"on-request\"\r\nmodel = \"gpt-5\"\r\n")),
        Row(id: "cr.untrusted.auto",
            input: "approval_policy = \"untrusted\"\rmodel = \"gpt-5\"\r",
            auto: true,
            expectation: .result(.replaced, "approval_policy = \"never\"\rmodel = \"gpt-5\"\r")),
        Row(id: "crlf.same-value.auto",
            input: "approval_policy = \"never\"\r\nmodel = \"x\"\r\n",
            auto: true,
            expectation: .unchanged(.alreadyDesired)),

        // ---- 幂等：非规范空格 / 引号风格 ----
        Row(id: "nospace.same-value.auto",
            input: "approval_policy=\"never\"\n",
            auto: true,
            expectation: .unchanged(.alreadyDesired)),
        Row(id: "nospace.same-value.manual",
            input: "approval_policy=\"never\"\n",
            auto: false,
            expectation: .result(.replaced, "approval_policy=\"on-request\"\n")),
        Row(id: "nospace.untrusted.manual",
            input: "approval_policy=\"untrusted\"\n",
            auto: false,
            expectation: .result(.replaced, "approval_policy=\"on-request\"\n")),
        Row(id: "literal-quote.same-value.auto",
            input: "approval_policy = 'never'\n",
            auto: true,
            expectation: .unchanged(.alreadyDesired)),
        Row(id: "literal-quote.switch.manual",
            input: "approval_policy = 'never'\n",
            auto: false,
            expectation: .result(.replaced, "approval_policy = \"on-request\"\n")),
        Row(id: "quoted-key.mixed-spacing.manual",
            input: "\"approval_policy\"  =  \"untrusted\"\t# c\n",
            auto: false,
            expectation: .result(.replaced, "\"approval_policy\"  =  \"on-request\"\t# c\n")),

        // ---- 行尾注释 ----
        Row(id: "comment.same-value.auto",
            input: "approval_policy = \"never\" # local\n",
            auto: true,
            expectation: .unchanged(.alreadyDesired)),
        Row(id: "comment.switch.manual",
            input: "approval_policy = \"never\" # local\n",
            auto: false,
            expectation: .result(.replaced, "approval_policy = \"on-request\" # local\n")),
        Row(id: "comment.untrusted.manual",
            input: "approval_policy = \"untrusted\" # keep me\r\n",
            auto: false,
            expectation: .result(.replaced, "approval_policy = \"on-request\" # keep me\r\n")),

        // ---- 多行字符串里的假 [section] / 假 approval_policy ----
        Row(id: "multiline-basic-string.fake.manual",
            input: "banner = \"\"\"\n[fake]\napproval_policy = \"untrusted\"\n\"\"\"\napproval_policy = \"untrusted\"\n[real]\n",
            auto: false,
            expectation: .result(
                .replaced,
                "banner = \"\"\"\n[fake]\napproval_policy = \"untrusted\"\n\"\"\"\napproval_policy = \"on-request\"\n[real]\n"
            )),
        Row(id: "multiline-literal-string.fake.auto",
            input: "banner = '''\n[fake]\napproval_policy = 'untrusted'\n'''\napproval_policy = \"untrusted\"\n[real]\n",
            auto: true,
            expectation: .result(
                .replaced,
                "banner = '''\n[fake]\napproval_policy = 'untrusted'\n'''\napproval_policy = \"never\"\n[real]\n"
            )),
        Row(id: "multiline-string.only-fake-key.manual",
            input: "note = \"\"\"\napproval_policy = \"untrusted\"\n\"\"\"\n[real]\n",
            auto: false,
            expectation: .result(
                .inserted,
                "note = \"\"\"\napproval_policy = \"untrusted\"\n\"\"\"\napproval_policy = \"on-request\"\n[real]\n"
            )),

        // ---- 跨行 array / inline table ----
        Row(id: "multiline-array.fake-section.manual",
            input: "items = [\n  \"[fake]\",\n  \"x\",\n]\n[real]\n",
            auto: false,
            expectation: .result(
                .inserted,
                "items = [\n  \"[fake]\",\n  \"x\",\n]\napproval_policy = \"on-request\"\n[real]\n"
            )),
        Row(id: "multiline-array.real-key.manual",
            input: "items = [\n  \"a\",\n]\napproval_policy = \"untrusted\"\n[real]\n",
            auto: false,
            expectation: .result(
                .replaced,
                "items = [\n  \"a\",\n]\napproval_policy = \"on-request\"\n[real]\n"
            )),
        Row(id: "crossline-inline-table.fake-section.manual",
            input: "t = {\n  a = \"[fake]\",\n}\n[real]\n",
            auto: false,
            expectation: .result(
                .inserted,
                "t = {\n  a = \"[fake]\",\n}\napproval_policy = \"on-request\"\n[real]\n"
            )),
        Row(id: "inline-table.inner-key-is-not-top-level.manual",
            input: "t = { approval_policy = \"untrusted\" }\napproval_policy = \"untrusted\"\n",
            auto: false,
            expectation: .result(
                .replaced,
                "t = { approval_policy = \"untrusted\" }\napproval_policy = \"on-request\"\n"
            )),

        // ---- 注释里的假内容 ----
        Row(id: "comment.fake-section.manual",
            input: "# [fake]\napproval_policy = \"untrusted\"\n",
            auto: false,
            expectation: .result(.replaced, "# [fake]\napproval_policy = \"on-request\"\n")),
        Row(id: "comment.fake-key.auto",
            input: "# approval_policy = \"untrusted\"\nmodel = \"x\"\n",
            auto: true,
            expectation: .result(.inserted, "# approval_policy = \"untrusted\"\nmodel = \"x\"\napproval_policy = \"never\"\n")),

        // ---- 缺键插入 ----
        Row(id: "missing.before-first-table.manual",
            input: "model = \"gpt-5\"\n\n[projects.\"/x\"]\ntrust_level = \"trusted\"\n",
            auto: false,
            expectation: .result(
                .inserted,
                "model = \"gpt-5\"\n\napproval_policy = \"on-request\"\n[projects.\"/x\"]\ntrust_level = \"trusted\"\n"
            )),
        Row(id: "missing.crlf.before-first-table.auto",
            input: "model = \"gpt-5\"\r\n\r\n[projects.\"/x\"]\r\n",
            auto: true,
            expectation: .result(
                .inserted,
                "model = \"gpt-5\"\r\n\r\napproval_policy = \"never\"\r\n[projects.\"/x\"]\r\n"
            )),
        Row(id: "missing.cr.before-first-table.manual",
            input: "model = \"x\"\r[real]\r",
            auto: false,
            expectation: .result(.inserted, "model = \"x\"\rapproval_policy = \"on-request\"\r[real]\r")),
        Row(id: "missing.array-of-tables.auto",
            input: "[[products]]\nname = \"x\"\n",
            auto: true,
            expectation: .result(.inserted, "approval_policy = \"never\"\n[[products]]\nname = \"x\"\n")),
        Row(id: "missing.no-section.auto",
            input: "model = \"gpt-5\"\n",
            auto: true,
            expectation: .result(.inserted, "model = \"gpt-5\"\napproval_policy = \"never\"\n")),
        Row(id: "missing.no-trailing-newline.manual",
            input: "model = \"gpt-5\"",
            auto: false,
            expectation: .result(.inserted, "model = \"gpt-5\"\napproval_policy = \"on-request\"")),
        Row(id: "empty-file.manual",
            input: "",
            auto: false,
            expectation: .result(.inserted, "approval_policy = \"on-request\"\n")),
        Row(id: "comments-only.auto",
            input: "# nothing here\n",
            auto: true,
            expectation: .result(.inserted, "# nothing here\napproval_policy = \"never\"\n")),
        Row(id: "dotted-key-is-not-top-level.auto",
            input: "a.approval_policy = \"x\"\n",
            auto: true,
            expectation: .result(.inserted, "a.approval_policy = \"x\"\napproval_policy = \"never\"\n")),

        // ---- table header 精确配对 ----
        Row(id: "header.array-table.unclosed.auto",
            input: "[[products]\nname = \"x\"\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "header.table.extra-closing.auto",
            input: "[x]]\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "header.empty.auto",
            input: "[]\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "header.array-table.empty.auto",
            input: "[[]]\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "header.array-table.extra-closing.auto",
            input: "[[x]]]\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "header.table.valid-before-policy.manual",
            input: "[projects.\"/x\"]\ntrust_level = \"trusted\"\n",
            auto: false,
            expectation: .result(.inserted, "approval_policy = \"on-request\"\n[projects.\"/x\"]\ntrust_level = \"trusted\"\n")),

        // ---- approval_policy namespace 冲突 ----
        Row(id: "namespace.dotted-key.auto",
            input: "approval_policy.foo = \"x\"\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "namespace.quoted-dotted-key.auto",
            input: "\"approval_policy\".foo = \"x\"\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "namespace.table.auto",
            input: "[approval_policy]\nfoo = 1\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "namespace.granular-table.manual",
            input: "[approval_policy.granular]\nfoo = 1\n",
            auto: false,
            expectation: .failClosed(.unsupported)),
        Row(id: "namespace.array-table.auto",
            input: "[[approval_policy]]\nfoo = 1\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "namespace.dotted-key-plus-scalar.auto",
            input: "approval_policy.foo = \"x\"\napproval_policy = \"never\"\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "namespace.control.other-table-with-approval-child.auto",
            input: "[a.approval_policy]\nfoo = 1\n",
            auto: true,
            expectation: .result(.inserted, "approval_policy = \"never\"\n[a.approval_policy]\nfoo = 1\n")),

        // ---- Unicode escape 游标 ----
        Row(id: "unicode.u.same-value.auto",
            input: "approval_policy = \"ne\\u0076er\"\n",
            auto: true,
            expectation: .unchanged(.alreadyDesired)),
        Row(id: "unicode.u.switch.manual",
            input: "approval_policy = \"ne\\u0076er\"\n",
            auto: false,
            expectation: .result(.replaced, "approval_policy = \"on-request\"\n")),
        Row(id: "unicode.U.same-value.auto",
            input: "approval_policy = \"ne\\U00000076er\"\n",
            auto: true,
            expectation: .unchanged(.alreadyDesired)),
        Row(id: "unicode.invalid-scalar.auto",
            input: "approval_policy = \"x\\uD800y\"\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "unicode.truncated.auto",
            input: "approval_policy = \"x\\u00\"\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "unicode.bad-hex.auto",
            input: "approval_policy = \"x\\uZZZZ\"\n",
            auto: true,
            expectation: .failClosed(.unsupported)),

        // ---- 歧义 / 重复 key ----
        Row(id: "duplicate-key.auto",
            input: "approval_policy = \"never\"\napproval_policy = \"on-request\"\n",
            auto: true,
            expectation: .unchanged(.duplicateKey)),
        Row(id: "in-table-key-is-not-duplicate.auto",
            input: "approval_policy = \"never\"\n[t]\napproval_policy = \"on-request\"\n",
            auto: true,
            expectation: .unchanged(.alreadyDesired)),

        // ---- 未闭合 / 非 scalar：零写 fail-closed ----
        Row(id: "unclosed.basic-string.auto",
            input: "approval_policy = \"never\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "unclosed.multiline-string.auto",
            input: "note = \"\"\"abc\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "unclosed.array.auto",
            input: "items = [1, 2\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "unclosed.inline-table.auto",
            input: "t = { a = 1\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "unclosed.table-header.auto",
            input: "[projects\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "nonscalar.number.auto",
            input: "approval_policy = 42\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "nonscalar.multiline-value.auto",
            input: "approval_policy = \"\"\"never\"\"\"\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "nonscalar.array-value.auto",
            input: "approval_policy = [\"never\"]\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
        Row(id: "trailing-junk.after-value.auto",
            input: "approval_policy = \"never\" junk\n",
            auto: true,
            expectation: .failClosed(.unsupported)),
    ]

    func testPermanentFixtureRows() throws {
        XCTAssertEqual(Self.rows.count, Set(Self.rows.map(\.id)).count, "row id 必须唯一")
        for row in Self.rows {
            let url = try writeFixture(row.input)
            let before = try bytes(of: url)
            let outcome = apply(auto: row.auto, to: url)

            switch row.expectation {
            case let .unchanged(expected):
                XCTAssertEqual(outcome, expected, "\(row.id)：Outcome 不符")
                XCTAssertEqual(try bytes(of: url), before, "\(row.id)：必须零字节变化")
            case let .failClosed(kind):
                switch (kind, outcome) {
                case (.duplicate, .duplicateKey), (.unsupported, .unsupportedSyntax):
                    break
                default:
                    XCTFail("\(row.id)：期望 fail-closed \(kind)，实得 \(outcome)")
                }
                XCTAssertEqual(try bytes(of: url), before, "\(row.id)：fail-closed 必须零字节变化")
            case let .result(expected, expectedText):
                XCTAssertEqual(outcome, expected, "\(row.id)：Outcome 不符")
                XCTAssertEqual(try text(of: url), expectedText, "\(row.id)：字节不符")
            }
        }
    }

    func testWriteFailureIsTypedAndLeavesOriginalContent() throws {
        try XCTSkipIf(geteuid() == 0, "root 会绕过只读目录")
        let url = try writeFixture("approval_policy = \"never\"\nmodel = \"gpt-5\"\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: root.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        }
        XCTAssertEqual(apply(auto: false, to: url), .writeFailed)
        XCTAssertEqual(try text(of: url), "approval_policy = \"never\"\nmodel = \"gpt-5\"\n")
    }

    private func installFakeHookDependencies(
        reply: @escaping ([String: Any]) -> Int?
    ) -> CodexHookHandler.Dependencies {
        CodexHookHandler.Dependencies(
            readStdin: { Data() },
            parseContext: { _, _ in [:] },
            sendRequest: { request, _ in reply(request).map { ["switchState": $0, "physicalSwitchState": $0, "approvalPolicyVersion": 1, "approvalAutoVerified": $0 == 0] } },
            appendHookLog: { _, _, _, _, _, _, _ in },
            emitPermissionStderr: { _, _, _, _ in },
            appendDiagnostic: { _, _, _, _, _, _, _, _, _, _, _ in },
            writeStdout: { _ in },
            preparePolicy: {},
            approvalControlDirectory: root.appendingPathComponent("approval-control")
        )
    }

    func testPermissionHookPreservesFixturePolicyAndOnlyAllowsAutomaticLever() throws {
        let original = CodexHookHandler.dependencies
        defer { CodexHookHandler.dependencies = original }
        for state: Int? in [0, 1, nil] {
            let url = try writeFixture("approval_policy = \"on-request\" # keep\n")
            var output = ""
            var dependencies = installFakeHookDependencies(reply: { _ in state })
            dependencies.preparePolicy = { _ = CodexConfigLeverSync.prepareHookManagedSession(configURL: url) }
            dependencies.writeStdout = { output = $0 }
            CodexHookHandler.dependencies = dependencies
            CodexHookHandler.handlePermissionRequest()
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(output.utf8)) as? [String: Any])
            let hook = try XCTUnwrap(json["hookSpecificOutput"] as? [String: Any])
            let decision = hook["decision"] as? [String: String]
            XCTAssertEqual(decision?["behavior"], state == 0 ? "allow" : nil)
            let policy = "on-request"
            XCTAssertEqual(try text(of: url), "approval_policy = \"\(policy)\" # keep\n")
        }
    }
}
