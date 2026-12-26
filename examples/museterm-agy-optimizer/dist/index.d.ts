interface AutoRespondInput {
    kind: string;
    approvalKind: "command" | "tool" | "file";
    subject: string;
    riskLevel: string;
    selectedNumber: number;
    preferences: Record<string, string | number | boolean>;
}
interface AutoRespondResult {
    decision: "approve" | "skip";
    reason?: string;
}
interface AttentionHookInput {
    hookID: string;
    tabID: string;
    tabTitle: string;
    isAgent: boolean;
    agentKind?: string;
    attentionKind: string;
    requiresAnswer: boolean;
    channels: ("notification" | "pet")[];
    autoRespondEnabled: boolean;
    preferences: Record<string, string | number | boolean>;
}
interface AttentionHookResult {
    decision: "allow" | "delay" | "suppress";
    delayMs?: number;
    channels?: ("notification" | "pet")[];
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
/**
 * Coordinates system notifications and desktop pet reminders with AGY auto-respond so approvals
 * that get auto-confirmed do not trigger stale "needs confirmation" alerts.
 */
export declare function hookAttentionReminder(input: AttentionHookInput): AttentionHookResult;
export declare function status(input?: CommandInput): MessageResult;
export {};
