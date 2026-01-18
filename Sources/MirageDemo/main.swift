import SwiftUI
import MirageKit
#if os(macOS)
import AppKit
#endif

@main
struct MirageDemoApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
                .frame(minWidth: 900, minHeight: 600)
        }
    }
}

@MainActor
struct RootView: View {
    enum Mode: String, CaseIterable, Identifiable {
        case host = "Host"
        case client = "Client"

        var id: String { rawValue }
    }

    @State private var mode: Mode = .host

    var body: some View {
        VStack(spacing: 0) {
            Picker("Mode", selection: $mode) {
                ForEach(Mode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .padding()

            Divider()

            switch mode {
            case .host:
                HostView()
            case .client:
                ClientView()
            }
        }
    }
}

// MARK: - Host

@MainActor
struct HostView: View {
    @State private var hostService = MirageHostService()
    @State private var isHosting = false
    @State private var selectedWindowID: WindowID?
    @State private var selectedClientID: UUID?
    @State private var errorMessage: String?
    @State private var hostInputCount: Int = 0
    @State private var hostLastInput: String = "—"

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Host Status:")
                    Text(hostStatusText)
                        .foregroundStyle(isHosting ? .green : .secondary)
                }

                HStack(spacing: 12) {
                    Button(isHosting ? "Stop Hosting" : "Start Hosting") {
                        Task {
                            if isHosting {
                                await hostService.stop()
                                isHosting = false
                            } else {
                                do {
                                    try await hostService.start()
                                    try await hostService.refreshWindows()
                                    isHosting = true
                                } catch {
                                    errorMessage = error.localizedDescription
                                }
                            }
                        }
                    }

                    Button("Refresh Windows") {
                        Task {
                            do {
                                try await hostService.refreshWindows()
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }

                    Button("Request Accessibility") {
                        _ = hostService.permissionManager.checkAndPromptIfNeeded()
                    }
                }

                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .font(.callout)
                }

                Text("Connected Clients")
                    .font(.headline)
                List(hostService.connectedClients, selection: $selectedClientID) { client in
                    VStack(alignment: .leading) {
                        Text(client.name)
                        Text(client.deviceType.displayName)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 140)

                Text("Available Windows")
                    .font(.headline)
                List(hostService.availableWindows, selection: $selectedWindowID) { window in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(window.displayName)
                        Text(window.application?.name ?? "Unknown App")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding()

            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Button("Start Stream to Client") {
                        Task {
                            guard let window = selectedWindow else { return }
                            guard let client = selectedClient else { return }
                            do {
                                _ = try await hostService.startStream(for: window, to: client)
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .disabled(selectedWindow == nil || selectedClient == nil)

                    Button("Stop All Streams") {
                        Task {
                            for stream in hostService.activeStreams {
                                await hostService.stopStream(stream)
                            }
                        }
                    }
                    .disabled(hostService.activeStreams.isEmpty)
                }

                Text("Active Streams")
                    .font(.headline)
                List(hostService.activeStreams) { session in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(session.window.displayName)
                        Text("Client: \(session.client.name)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text("Last input received: \(hostLastInput)")
                        .font(.caption)
                    Text("Input count: \(hostInputCount)")
                        .font(.caption)
                }
            }
            .padding()
        }
        .onAppear {
            hostService.onInputReceived = { _, event, _, _ in
                hostInputCount += 1
                hostLastInput = String(describing: event)
            }
        }
    }

    private var hostStatusText: String {
        switch hostService.state {
        case .idle:
            return "Idle"
        case .starting:
            return "Starting..."
        case .advertising(let controlPort, let dataPort):
            return "Advertising (TCP \(controlPort), UDP \(dataPort))"
        case .error(let message):
            return "Error: \(message)"
        }
    }

    private var selectedWindow: MirageWindow? {
        guard let selectedWindowID else { return nil }
        return hostService.availableWindows.first { $0.id == selectedWindowID }
    }

    private var selectedClient: MirageConnectedClient? {
        guard let selectedClientID else { return nil }
        return hostService.connectedClients.first { $0.id == selectedClientID }
    }
}

// MARK: - Client

@MainActor
struct ClientView: View {
    @State private var discovery = MirageDiscovery()
    @State private var clientService = MirageClientService()
    @StateObject private var windowManager = StreamWindowManager()
    @State private var selectedHostID: UUID?
    @State private var selectedWindowID: WindowID?
    @State private var errorMessage: String?
    @State private var allowInputWhenBlocked: Bool = true
    @State private var useContentRectForInput: Bool = true
    @State private var clientInputCount: Int = 0
    @State private var clientBlockedCount: Int = 0
    @State private var clientLastInput: String = "—"

    var body: some View {
        HSplitView {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Client Status:")
                    Text(clientStatusText)
                        .foregroundStyle(isConnected ? .green : .secondary)
                }

                HStack(spacing: 12) {
                    Button("Start Discovery") {
                        discovery.startDiscovery()
                    }
                    Button("Stop Discovery") {
                        discovery.stopDiscovery()
                    }
                    Button("Refresh") {
                        discovery.refresh()
                    }
                }

                Toggle("Allow input when decoder blocked", isOn: $allowInputWhenBlocked)
                    .onChange(of: allowInputWhenBlocked) { _, newValue in
                        clientService.allowInputWhenBlocked = newValue
                    }

                Toggle("Map input using contentRect", isOn: $useContentRectForInput)

                VStack(alignment: .leading, spacing: 4) {
                    Text("Last input sent: \(clientLastInput)")
                        .font(.caption)
                    Text("Input sent: \(clientInputCount)  Blocked: \(clientBlockedCount)")
                        .font(.caption)
                }

                Text("Discovered Hosts")
                    .font(.headline)
                List(discovery.discoveredHosts, selection: $selectedHostID) { host in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(host.name)
                        Text(host.endpoint.debugDescription)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 160)

                HStack(spacing: 12) {
                    Button("Connect") {
                        Task {
                            guard let host = selectedHost else { return }
                            do {
                                try await clientService.connect(to: host)
                                try await clientService.requestWindowList()
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .disabled(selectedHost == nil || !clientService.connectionState.canConnect)

                    Button("Disconnect") {
                        Task {
                            await clientService.disconnect()
                            windowManager.closeAll()
                        }
                    }
                    .disabled(!isConnected)

                    Button("Request Window List") {
                        Task {
                            do {
                                try await clientService.requestWindowList()
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .disabled(!isConnected)
                }

                Text("Available Windows")
                    .font(.headline)
                List(clientService.availableWindows, selection: $selectedWindowID) { window in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(window.displayName)
                        Text(window.application?.name ?? "Unknown App")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minHeight: 200)

                HStack(spacing: 12) {
                    Button("Start Stream") {
                        Task {
                            guard let window = selectedWindow else { return }
                            do {
                                _ = try await clientService.startViewing(window: window)
                            } catch {
                                errorMessage = error.localizedDescription
                            }
                        }
                    }
                    .disabled(selectedWindow == nil || !isConnected)

                    Button("Stop Stream") {
                        Task {
                            guard let streamID = windowManager.activeStreamIDs.first else { return }
                            await windowManager.stopStream(streamID)
                        }
                    }
                    .disabled(windowManager.activeStreamIDs.isEmpty)
                }

                if let errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .font(.callout)
                }
            }
            .padding()

            VStack(spacing: 12) {
                Text("Streams open in separate windows.")
                    .foregroundStyle(.secondary)
                Text("Use the controls on the left to start/stop streams.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black.opacity(0.05))
        }
        .onAppear {
            discovery.startDiscovery()
            clientService.allowInputWhenBlocked = allowInputWhenBlocked
            windowManager.configure(clientService: clientService, sessionStore: clientService.sessionStore)
            clientService.onInputSent = { _, event in
                clientInputCount += 1
                clientLastInput = String(describing: event)
            }
            clientService.onInputBlocked = { _, event in
                clientBlockedCount += 1
                clientLastInput = "BLOCKED \(String(describing: event))"
            }
            clientService.onStreamStartedDetailed = { started in
                let window = clientService.availableWindows.first { $0.id == started.windowID }
                    ?? MirageWindow(
                        id: started.windowID,
                        title: "Remote Window",
                        application: nil,
                        frame: .zero,
                        isOnScreen: false,
                        windowLayer: 0
                    )
                let hostName = connectedHostName ?? "Host"
                let pixelSize = CGSize(width: started.width, height: started.height)
                let minSize = CGSize(width: started.minWidth ?? 400, height: started.minHeight ?? 300)
                windowManager.useContentRectForInput = useContentRectForInput
                windowManager.openStreamWindow(
                    streamID: started.streamID,
                    window: window,
                    hostName: hostName,
                    pixelSize: pixelSize,
                    minSize: minSize
                )
            }
        }
        .onDisappear {
            discovery.stopDiscovery()
            windowManager.closeAll()
        }
    }

    private var clientStatusText: String {
        switch clientService.connectionState {
        case .disconnected:
            return "Disconnected"
        case .connecting:
            return "Connecting..."
        case .connected(let host):
            return "Connected to \(host)"
        case .reconnecting:
            return "Reconnecting..."
        case .error(let message):
            return "Error: \(message)"
        }
    }

    private var isConnected: Bool {
        if case .connected = clientService.connectionState {
            return true
        }
        return false
    }

    private var selectedHost: MirageHost? {
        guard let selectedHostID else { return nil }
        return discovery.discoveredHosts.first { $0.id == selectedHostID }
    }

    private var selectedWindow: MirageWindow? {
        guard let selectedWindowID else { return nil }
        return clientService.availableWindows.first { $0.id == selectedWindowID }
    }

    private var connectedHostName: String? {
        if case .connected(let hostName) = clientService.connectionState {
            return hostName
        }
        return nil
    }

}

// MARK: - Stream Window Manager (macOS)

@MainActor
final class StreamWindowManager: NSObject, NSWindowDelegate, ObservableObject {
    private weak var clientService: MirageClientService?
    private weak var sessionStore: MirageClientSessionStore?
    private var windowsByStream: [StreamID: NSWindowController] = [:]
    private var streamByWindow: [NSWindow: StreamID] = [:]
    private var sessionIDByStream: [StreamID: StreamSessionID] = [:]

    var useContentRectForInput: Bool = true

    var activeStreamIDs: [StreamID] {
        Array(windowsByStream.keys)
    }

    func configure(clientService: MirageClientService, sessionStore: MirageClientSessionStore) {
        self.clientService = clientService
        self.sessionStore = sessionStore
    }

    func openStreamWindow(
        streamID: StreamID,
        window: MirageWindow,
        hostName: String,
        pixelSize: CGSize,
        minSize: CGSize
    ) {
        guard windowsByStream[streamID] == nil,
              let sessionStore,
              let clientService else { return }

        let scale = NSScreen.main?.backingScaleFactor ?? 2.0
        let sizeInPoints = CGSize(
            width: max(400, pixelSize.width / scale),
            height: max(300, pixelSize.height / scale)
        )

        let sessionID = sessionStore.createSession(
            streamID: streamID,
            window: window,
            hostName: hostName,
            minSize: minSize
        )
        sessionIDByStream[streamID] = sessionID

        let contentView = MirageStreamContentView(
            session: sessionStore.session(for: sessionID)!,
            sessionStore: sessionStore,
            clientService: clientService,
            isDesktopStream: false,
            useContentRectForInput: useContentRectForInput
        )

        let hostingView = NSHostingView(rootView: contentView)
        let windowFrame = NSRect(origin: .zero, size: sizeInPoints)
        let nsWindow = NSWindow(
            contentRect: windowFrame,
            styleMask: [.titled, .closable, .resizable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        nsWindow.title = window.displayName
        nsWindow.minSize = minSize
        nsWindow.contentView = hostingView
        nsWindow.delegate = self
        nsWindow.center()
        nsWindow.makeKeyAndOrderFront(nil)

        let controller = NSWindowController(window: nsWindow)
        windowsByStream[streamID] = controller
        streamByWindow[nsWindow] = streamID
    }

    func stopStream(_ streamID: StreamID) async {
        guard let clientService else { return }
        if let session = clientService.activeStreams.first(where: { $0.id == streamID }) {
            await clientService.stopViewing(session)
        }
        if let sessionID = sessionIDByStream[streamID] {
            sessionStore?.removeSession(sessionID)
            sessionIDByStream.removeValue(forKey: streamID)
        }
        if let windowController = windowsByStream[streamID] {
            if let window = windowController.window {
                streamByWindow.removeValue(forKey: window)
            }
            windowController.close()
            windowsByStream.removeValue(forKey: streamID)
        }
    }

    func closeAll() {
        for streamID in Array(windowsByStream.keys) {
            Task { await stopStream(streamID) }
        }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow,
              let streamID = streamByWindow[window] else { return }
        Task { await stopStream(streamID) }
    }
}
