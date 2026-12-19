import Foundation
import AhaKeyConfigShared

enum CursorHookHandler {
    static func standardOutput(for switchState: Int?) -> String? {
        switchState == 0 ? #"{"permission":"allow"}"# : nil
    }

    static func handleToolPermission(hookEvent: String) {
        let stdinData = HookSupport.readAllStdinSilently()
        _ = CursorPermissionsJsonLeverSync.removeLegacyGeneratedPermissionsIfSafe()
        let ctx = HookSupport.parseStdinContext(stdinData, label: "Cursor")
        let request = WS3TaskMetadata.enrich(["cmd": "permission", "value": Int(HookSupport.permissionLedValue)],
            client: .cursor, event: hookEvent, stdin: stdinData)
        let reply = HookSupport.sendJsonRequest(request, timeout: HookSupport.permissionRequestTimeout)
        let switchState = HookSupport.approvalSwitchState(reply, client: .cursor)
        let isAuto = switchState == 0

        if !isAuto {
            HookSupport.emitPermissionStderr(
                ide: "Cursor",
                hookName: hookEvent,
                reply: reply,
                switchState: switchState
            )
        }

        let output = standardOutput(for: switchState)
        if let output { print(output) }

        let cursorDebug = HookSupport.buildCursorHookDebug(
            stdinData: stdinData,
            commandPreview: ctx["commandPreview"] as? String
        )
        HookSupport.appendDiagnostic(
            ide: "cursor",
            hookEvent: hookEvent,
            toolContext: ctx,
            reply: reply,
            switchState: switchState,
            isAuto: isAuto,
            claudeBehavior: nil,
            cursorPermission: output == nil ? nil : "allow",
            cursorDebug: cursorDebug,
            kimiPreToolDecision: nil
        )
    }
}
