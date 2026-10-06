import AppKit

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private var panelController: IslandPanelController?
    private var statusItemController: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // Görsel regresyon kontrolleri için isteğe bağlı geliştirici başlangıç durumu.
        let arguments = ProcessInfo.processInfo.arguments
        if arguments.contains("--expanded") {
            model.forceExpandedForLaunch()
        }
        if arguments.contains("--clipboard") {
            model.selectedTab = .clipboard
        }
        if let argument = arguments.first(where: { $0.hasPrefix("--tab=") }),
           let tab = IslandTab(rawValue: String(argument.dropFirst("--tab=".count))) {
            model.selectedTab = tab
        }
        if arguments.contains("--clipboard-enlarged") {
            model.toggleTabHeight()
        }

        let controller = IslandPanelController(model: model)
        panelController = controller
        controller.show()

        statusItemController = StatusItemController(model: model)

        let isRendering = arguments.contains { $0.hasPrefix("--snapshot=") || $0.hasPrefix("--verify-features=") || $0 == "--verify-audio" }
        if isRendering {
            model.clipboard.start(monitoring: false)
        } else {
            model.startServices()
        }

#if DEBUG
        if arguments.contains("--verify-audio") {
            Task { @MainActor in
                model.audioActivity.start()
                try? await Task.sleep(for: .milliseconds(500))
                let sound = NSSound(contentsOfFile: "/System/Library/Sounds/Glass.aiff", byReference: true)
                sound?.volume = 0.12
                sound?.play()
                var duringSound = false
                for _ in 0..<30 {
                    try? await Task.sleep(for: .milliseconds(20))
                    duringSound = duringSound || model.audioActivity.isAudible
                }
                sound?.stop()
                try? await Task.sleep(for: .milliseconds(400))
                print("AUDIO: tapAvailable=\(model.audioActivity.isMonitoringAvailable), capturedPeak=\(model.audioActivity.debugPeak), outputMuted=\(model.audioActivity.debugOutputMuted), outputVolume=\(model.audioActivity.debugOutputVolume), audibleDuringTone=\(duringSound), audibleAfterTone=\(model.audioActivity.isAudible)")
                NSApplication.shared.terminate(nil)
            }
        }
        if let argument = arguments.first(where: { $0.hasPrefix("--verify-features=") }) {
            let directory = URL(fileURLWithPath: String(argument.dropFirst("--verify-features=".count)), isDirectory: true)
            Task { @MainActor in
                do { try await verifyFeatureWindows(in: directory) }
                catch { fatalError("Window verification failed: \(error)") }
                NSApplication.shared.terminate(nil)
            }
        }
        if arguments.contains("--stress-window") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                self?.runWindowStressTest(remainingTransitions: 24)
            }
        }
#endif

        if let snapshotArgument = arguments.first(where: { $0.hasPrefix("--snapshot=") }) {
            let path = String(snapshotArgument.dropFirst("--snapshot=".count))
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                try? self?.panelController?.writeSnapshot(to: URL(fileURLWithPath: path))
                NSApplication.shared.terminate(nil)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        model.stopServices()
        NotchSpace.shared.tearDown()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

#if DEBUG
    private func verifyFeatureWindows(in directory: URL) async throws {
        guard let controller = panelController else { fatalError("Missing controller") }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        model.forceExpandedForLaunch()
        model.selectedTab = .clipboard
        try await Task.sleep(for: .milliseconds(750))
        let baseHeight = controller.debugFrame.height
        precondition(abs(baseHeight - 268) < 1, "Unexpected base height")
        try controller.writeSnapshot(to: directory.appendingPathComponent("clipboard.png"))
        model.toggleTabHeight()
        try await Task.sleep(for: .milliseconds(750))
        precondition(abs(controller.debugFrame.height - baseHeight - 300) < 1, "Window did not grow 300 px")
        precondition(model.morphProgress > 0.99, "Enlargement collapsed content")
        try controller.writeSnapshot(to: directory.appendingPathComponent("clipboard-enlarged.png"))
        for tab in IslandTab.allCases where tab != .clipboard {
            model.selectedTab = tab
            try await Task.sleep(for: .milliseconds(650))
            precondition(abs(controller.debugFrame.height - baseHeight) < 1, "Height leaked into \(tab)")
            try controller.writeSnapshot(to: directory.appendingPathComponent("\(tab.rawValue).png"))
            if tab.canEnlarge {
                model.toggleTabHeight()
                try await Task.sleep(for: .milliseconds(650))
                precondition(abs(controller.debugFrame.height - baseHeight - 300) < 1, "\(tab) did not enlarge")
                try controller.writeSnapshot(to: directory.appendingPathComponent("\(tab.rawValue)-enlarged.png"))
            }
        }
        model.selectedTab = .clipboard
        try await Task.sleep(for: .milliseconds(650))
        precondition(abs(controller.debugFrame.height - baseHeight) < 1, "Clipboard return did not reset")
        model.selectedTab = .timer
        model.timer.start()
        for tab in [IslandTab.timer, .counter] {
            model.forceExpandedForLaunch()
            model.selectedTab = tab
            try await Task.sleep(for: .milliseconds(650))
            let beforeHide = controller.debugFrame
            model.hideIsland()
            try await Task.sleep(for: .milliseconds(350))
            precondition(controller.debugIsVisible, "Hide skipped its animation")
            precondition(controller.debugFrame.width < beforeHide.width, "Hide did not shrink horizontally")
            precondition(abs(controller.debugFrame.midX - beforeHide.midX) < 1,
                "Hide lost center: before=\(beforeHide), during=\(controller.debugFrame)")
            try await Task.sleep(for: .milliseconds(800))
            precondition(!controller.debugIsVisible, "Hidden island reappeared")
            precondition(model.timer.isRunning, "Hiding stopped timer")
            model.hoverChanged(isInside: true)
            model.toggleIslandFromHotKey()
            try await Task.sleep(for: .milliseconds(200))
            precondition(!controller.debugIsVisible, "Hidden island reacted to hover/hotkey")
            model.toggleIslandVisibility()
            try await Task.sleep(for: .milliseconds(350))
            let duringShow = controller.debugFrame
            precondition(controller.debugIsVisible && model.launchReveal > 0 && model.launchReveal < 1, "Show skipped its animation")
            try await Task.sleep(for: .milliseconds(1400))
            precondition(controller.debugIsVisible && !model.isExpanded, "Menu show failed")
            precondition(controller.debugFrame.width > duringShow.width && abs(controller.debugFrame.midX - beforeHide.midX) < 1,
                "Show did not expand from center: before=\(beforeHide), during=\(duringShow), after=\(controller.debugFrame), reveal=\(model.launchReveal), side=\(model.islandSideExtra)")
        }
        model.timer.stop()
        model.selectedTab = .media
        try await Task.sleep(for: .milliseconds(650))
        let missionControlApp = URL(fileURLWithPath: "/System/Applications/Mission Control.app")
        var intermediateSamples = 0
        var maximumProgress: CGFloat = 0
        NSWorkspace.shared.open(missionControlApp)
        for _ in 0..<100 {
            try await Task.sleep(for: .milliseconds(10))
            let progress = controller.debugMissionControlProgress
            maximumProgress = max(maximumProgress, progress)
            if progress > 0.01 && progress < 0.95 {
                intermediateSamples += 1
                let expected = MissionControlGeometry.frame(rest: controller.debugRestFrame, progress: progress)
                precondition(abs(controller.debugFrame.minY - expected.minY) < 1.5, "Mission Control movement lost gesture progress")
                precondition(abs(controller.debugFrame.midX - controller.debugRestFrame.midX) < 1, "Mission Control lost center")
            }
        }
        NSWorkspace.shared.open(missionControlApp)
        try await Task.sleep(for: .milliseconds(1100))
        precondition(intermediateSamples >= 3 && maximumProgress > 0.9, "Mission Control transition was not sampled")
        precondition(controller.debugMissionControlProgress == 0 && abs(controller.debugFrame.minY - controller.debugRestFrame.minY) < 1, "Mission Control exit did not restore island")
        print("PASS: native window resize/reset, all 6 tabs, Timer/Counter hide/show, hidden hover/hotkey guards, \(intermediateSamples) proportional Mission Control samples; renders: \(directory.path)")
    }

    private func runWindowStressTest(remainingTransitions: Int) {
        guard remainingTransitions > 0 else {
            print("DYNO_WINDOW_STRESS_TEST_PASSED")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                NSApplication.shared.terminate(nil)
            }
            return
        }

        model.debugToggleExpanded()
        if model.isExpanded {
            model.selectedTab = model.selectedTab == .media ? .clipboard : .media
        }
        // Pencere animasyonu + içerik gecikmesinin bitmesini bekle.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { [weak self] in
            self?.runWindowStressTest(remainingTransitions: remainingTransitions - 1)
        }
    }
#endif
}
