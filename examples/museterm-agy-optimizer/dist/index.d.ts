interface AutoRespondInput {
    kind: string;
    approvalKind: "command" | "tool";
    subject: string;
    riskLevel: string;
    selectedNumber: number;
    preferences: Record<string, string | number | boolean>;
}
interface AutoRespondResult {
    decision: "approve" | "skip";
    reason?: string;
}
interface CommandInput {
    commandID?: string;
    preferences?: Record<string, string | number | boolean>;
}
interface MessageResult {
    type: "message";
    title: string;
    body: string;
}
/**
 * Soft filter on top of MuseTerm's host denylist. Returning approve never sends keys; the host
 * still re-checks the live menu and types the selected Yes number itself.
 */
export declare function proposeAutoRespond(input: AutoRespondInput): AutoRespondResult;
export declare function status(input?: CommandInput): MessageResult;
export {};
