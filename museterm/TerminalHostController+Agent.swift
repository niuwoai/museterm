import AppKit
import Darwin
import SwiftTerm

extension TerminalHostController {
    final class ForegroundObservation {
        fileprivate var pid: pid_t?
        fileprivate var runID = UUID()
        fileprivate var kind: TerminalAgentKind?
        fileprivate var name = ""
        fileprivate var lastSampleUptime: TimeInterval = -.infinity
        fileprivate var pluginEvidence: TerminalPluginScreenEvidence?
    }

    var agentForegroundKind: TerminalAgentKind? { foreground.kind }
    var agentForegroundName: String { foreground.name }

    func sampleAgentForeground(now: Date = Date(), force: Bool = false) {
        guard case .localShell = session?.launchConfiguration else { return }
        let uptime = ProcessInfo.processInfo.systemUptime
        guard force || uptime - foreground.lastSampleUptime >= 1 else { return }
        foreground.lastSampleUptime = uptime
        guard didStart, terminalView.backendIsRunning else { return }
        if session?.runtimeHasActiveAgent == true {
            agentImageUploads.evaluate(now: now)
            if let activeAgent = session?.agentStatus, activeAgent.activity != .exited {
                let screenTitle = TerminalAgentSessionTitleParser.extractFromScreenTop(
                    TerminalAgentScreenReader.liveTop(terminalView),
                    kind: activeAgent.kind
                )
                session?.setObservedAgentScreenTitle(screenTitle)
                session?.refreshWillDeepSessionTitleIfNeeded()
            } else {
                session?.setObservedAgentScreenTitle(nil)
            }
            return
        }
        let pid = runtimeHandle == nil ? tcgetpgrp(terminalView.backendChildFileDescriptor) : (runtimeForegroundPID ?? 0)
        let shellPID = runtimeHandle == nil ? terminalView.backendShellPID : (session?.runtimeInfo?.pid ?? 0)
        if foreground.pid != pid {
            foreground.pid = pid
            foreground.runID = UUID()
        }
        var name = [CChar](repeating: 0, count: 1_024)
        let length = pid > 0 ? proc_name(pid, &name, UInt32(name.count)) : 0
        let executable = length > 0 ? String(cString: name) : ""
        let builtInKind = TerminalAgentScreenRules.kind(executable: executable)
        let screenPlugins = TerminalPluginStore.shared.enabledPlugins(with: "agent.screen.read")
        let aliasKind = builtInKind == nil
            ? TerminalPluginScreenRegistry.aliasKind(forExecutable: executable, plugins: screenPlugins)
            : nil
        let activeCommand = builtInKind == nil && aliasKind == nil && pid > 0 && shellPID > 0 && pid != shellPID
            ? session?.activeObservedAgentCommand() : nil
        let kind = builtInKind ?? aliasKind ?? activeCommand?.kind
        let source: TerminalAgentSource = builtInKind != nil || aliasKind != nil ? .foregroundProcess : .shellCommand
        foreground.kind = kind
        foreground.name = executable
        let runID = activeCommand?.id ?? kind.flatMap { session?.observedAgentCommandID(kind: $0) } ?? foreground.runID
        if foreground.pluginEvidence?.runID != runID || foreground.pluginEvidence?.kind != kind {
            foreground.pluginEvidence = nil
        }
        let screenTitle = kind.flatMap {
            TerminalAgentSessionTitleParser.extractFromScreenTop(
                TerminalAgentScreenReader.liveTop(terminalView),
                kind: $0
            )
        }
        let screen = kind == nil ? "" : liveAgentScreenText()
        var detection: TerminalAgentScreenDetection?
        var hasFreshPluginEvidence = false
        if let kind {
            let builtInDetection = TerminalAgentScreenRules.detect(kind: kind, screen: screen)
            if builtInDetection.activity == .unknown,
               let evidence = foreground.pluginEvidence,
               evidence.matches(runID: runID, kind: kind, screen: screen, now: now) {
                detection = evidence.detection
                hasFreshPluginEvidence = true
            } else {
                detection = builtInDetection
            }
        }
        session?.observeAgentForeground(kind: kind, processRunID: runID,
            screen: screen, source: source, screenTitle: screenTitle, detection: detection, now: now)

        if kind == nil || kind != session?.agentStatus?.kind {
            agentImageUploads.clear()
        } else {
            agentImageUploads.evaluate(now: now)
        }

        if let session, let kind, let detection, let preferences {
            considerAutoRespond(
                session: session,
                kind: kind,
                runID: runID,
                screen: screen,
                detection: detection,
                preferences: preferences
            )
        }

        if let kind, let detection, detection.activity == .unknown, !screen.isEmpty,
           !hasFreshPluginEvidence,
           session?.agentStatus?.source != .integration,
           container.window?.isVisible == true,
           let selection = TerminalPluginScreenRegistry.selection(for: kind, plugins: screenPlugins) {
            let tab = TerminalPluginTabContext(
                id: session?.id.uuidString ?? "",
                targetKind: "local",
                environment: "local",
                targetName: "",
                user: nil,
                host: nil,
                workingDirectory: nil,
                shell: nil
            )
            let tabKey = "\(session?.id.uuidString ?? ""):\(runID.uuidString)"
            TerminalPluginScreenClassifier.shared.classify(
                selection: selection, kind: kind, screen: screen, tab: tab, tabKey: tabKey,
                sandboxContext: TerminalPluginSandbox.context()
            ) { [weak self] pluginDetection in
                guard let self, let session = self.session, self.foreground.pid == pid else { return }
                let currentRunID = session.observedAgentCommandID(kind: kind) ?? self.foreground.runID
                let currentScreen = self.liveAgentScreenText()
                guard currentRunID == runID, currentScreen == screen,
                      TerminalAgentScreenRules.detect(kind: kind, screen: currentScreen).activity == .unknown else {
                    return
                }
                self.foreground.pluginEvidence = TerminalPluginScreenEvidence(
                    runID: runID, kind: kind, screen: screen,
                    detection: pluginDetection, capturedAt: Date()
                )
                session.observeAgentForeground(kind: kind, processRunID: runID,
                    screen: screen, source: source, screenTitle: screenTitle,
                    detection: pluginDetection, now: Date())
            }
        }
    }

    func liveAgentScreenText() -> String {
        TerminalAgentScreenReader.liveTail(terminalView)
    }

    private func considerAutoRespond(
        session: TerminalSession,
        kind: TerminalAgentKind,
        runID: UUID,
        screen: String,
        detection: TerminalAgentScreenDetection,
        preferences: TerminalPreferences
    ) {
        let action = TerminalAgentAutoRespondCoordinator.shared.evaluate(
            session: session,
            kind: kind,
            runID: runID,
            screen: screen,
            detection: detection,
            preferences: preferences
        )
        guard case let .send(choice, prompt, fingerprint, tabKey) = action else { return }
        let liveScreen = liveAgentScreenText()
        guard TerminalAgentAutoRespondCoordinator.shared.confirmStillSendable(
            kind: kind,
            liveScreen: liveScreen,
            prompt: prompt
        ) else {
            TerminalAgentAutoRespondCoordinator.shared.abortPendingSend(tabKey: tabKey)
            return
        }
        // Sync path only needs a stable authorize owner; it does not take a lease.
        let syncOwner = "\(TerminalAgentAutoRespondCoordinator.ownerPrefix):\(kind.rawValue)"
        let bytes = Array("\(choice)\r".utf8)
        do {
            if runtimeHandle != nil {
                // Local Mobile Control rejects the sync PTY write path. Use the same
                // short-lease contract as the assistant fill (`requested: nil`): it
                // sets assistantLeaseOwner, keeps aiRequiresTakeover false, and asks
                // the caller to release after ACK. A named owner would arm retake and
                // permanently break the next auto-respond on this tab.
                let lease = try session.runtimeToolInputOwner(requested: nil)
                do {
                    try enqueueRuntimeToolInput(
                        bytes,
                        owner: lease.owner,
                        completion: { result in
                            switch result {
                            case .success:
                                TerminalAgentAutoRespondCoordinator.shared.markSent(
                                    tabKey: tabKey,
                                    fingerprint: fingerprint,
                                    prompt: prompt
                                )
                            case .failure(let error):
                                TerminalAgentAutoRespondCoordinator.shared.clearPendingSend(tabKey: tabKey)
                                TerminalAgentAutoRespondCoordinator.shared.markSendFailed(
                                    reason: error.localizedDescription
                                )
                            }
                        },
                        afterSettled: lease.releaseAfterWrite ? { [weak session] in
                            guard let session, session.aiLease?.owner == lease.owner else { return }
                            session.releaseAIControl(reason: "plugin-auto-respond")
                        } : nil
                    )
                } catch {
                    if lease.releaseAfterWrite {
                        session.releaseAIControl(reason: "plugin-auto-respond")
                    }
                    throw error
                }
            } else {
                try sendToolInput(bytes: bytes, owner: syncOwner)
                TerminalAgentAutoRespondCoordinator.shared.markSent(
                    tabKey: tabKey,
                    fingerprint: fingerprint,
                    prompt: prompt
                )
            }
        } catch {
            TerminalAgentAutoRespondCoordinator.shared.clearPendingSend(tabKey: tabKey)
            TerminalAgentAutoRespondCoordinator.shared.markSendFailed(reason: error.localizedDescription)
        }
    }

    func configureAgentKeyRemapping() {
        terminalView.remapKeyEvent = { [weak self] event in
            guard let self, let session = self.session else { return nil }
            self.agentImageUploads.cancelPendingPaste()
            let isLocalShell: Bool
            if case .localShell = session.launchConfiguration {
                isLocalShell = true
            } else {
                isLocalShell = false
            }
            let plugins = TerminalPluginStore.shared.plugins
            let hasMarkedText = self.terminalView.hasMarkedText()
            if let match = TerminalAgentKeyRemapCoordinator.resolve(
                event: event,
                agentStatus: session.agentStatus,
                isLocalShell: isLocalShell,
                isAttachOnly: session.runtimeAttachOnly,
                hasMarkedText: hasMarkedText,
                plugins: plugins
            ) {
                if !event.isARepeat,
                   match.remap.shouldPreviewClipboardImage {
                    self.agentImageUploads.prepareClipboardPaste()
                }
                return match.remap.to
            }
            if TerminalAgentKeyRemapCoordinator.shouldTriggerDirectGalleryUploadPreview(
                   event: event,
                   agentStatus: session.agentStatus,
                   isLocalShell: isLocalShell,
                   isAttachOnly: session.runtimeAttachOnly,
                   hasMarkedText: hasMarkedText,
                   plugins: plugins
               ) {
                self.agentImageUploads.prepareClipboardPaste()
            }
            return nil
        }
    }
}
