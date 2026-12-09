import CoreImage
import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

@MainActor
final class WebReaderServiceController: ObservableObject {
    static let shared = WebReaderServiceController()

    @Published private(set) var isRunning = false
    @Published private(set) var activePort: UInt16 = 0
    @Published private(set) var lanAddresses: [String] = []
    @Published private(set) var recentLogs: [WebServerLogEntry] = []
    @Published var errorMessage: String?

    @AppStorage("webPort") var configuredPort: Int = 1122
    @AppStorage("webKeepScreenOn") var keepScreenOn: Bool = true {
        didSet { updateIdleTimer() }
    }

    private var server: WebReaderServer?

    var primaryURL: String? {
        guard isRunning, activePort > 0 else { return nil }
        let host = lanAddresses.first ?? "127.0.0.1"
        return "http://\(host):\(activePort)"
    }

    var allURLs: [String] {
        guard isRunning, activePort > 0 else { return [] }
        let hosts = lanAddresses.isEmpty ? ["127.0.0.1"] : lanAddresses
        return hosts.map { "http://\($0):\(activePort)" }
    }

    func refreshAddresses() {
        lanAddresses = LANAddressResolver.wifiIPv4Addresses()
    }

    func start(localBooksDirectory: URL, onBookshelfMutated: @escaping @MainActor () -> Void) async {
        errorMessage = nil
        refreshAddresses()
        let portInt = configuredPort
        guard portInt >= 1024, portInt <= 65535 else {
            errorMessage = WebReaderServerError.invalidPort(portInt).localizedDescription
            return
        }
        do {
            let db = try LegadoDatabase(url: LegadoDatabase.defaultURL())
            let deps = WebReaderServer.Dependencies(
                database: db,
                localBooksDirectory: localBooksDirectory
            )
            let instance = WebReaderServer(dependencies: deps)
            instance.onRequestLogged = { [weak self] entry in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.recentLogs.insert(entry, at: 0)
                    if self.recentLogs.count > 25 {
                        self.recentLogs.removeLast(self.recentLogs.count - 25)
                    }
                }
            }
            instance.onBookshelfMutated = {
                Task { @MainActor in
                    onBookshelfMutated()
                }
            }
            let boundPort = try await instance.start(port: UInt16(portInt))
            server = instance
            activePort = boundPort
            isRunning = true
            refreshAddresses()
            updateIdleTimer()
        } catch {
            errorMessage = error.localizedDescription
            stop()
        }
    }

    func stop() {
        server?.stop()
        server = nil
        isRunning = false
        activePort = 0
        updateIdleTimer()
    }

    func clearLogs() {
        recentLogs.removeAll()
    }

    private func updateIdleTimer() {
        UIApplication.shared.isIdleTimerDisabled = isRunning && keepScreenOn
    }
}

struct WebServiceView: View {
    @EnvironmentObject private var bookLibrary: BookLibraryModel
    @ObservedObject private var controller = WebReaderServiceController.shared
    @State private var portText = ""
    @State private var copiedAddress: String?

    var body: some View {
        Form {
            serviceToggleSection
            if controller.isRunning, let primaryURL = controller.primaryURL {
                addressSection(primaryURL: primaryURL)
            }
            configurationSection
            if !controller.recentLogs.isEmpty {
                recentLogsSection
            }
        }
        .navigationTitle("Web 服务")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            portText = String(controller.configuredPort)
            controller.refreshAddresses()
        }
    }

    private var serviceToggleSection: some View {
        Section {
            Toggle(isOn: serviceBinding) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("开启局域网 Web 阅读服务")
                        .font(.headline)
                    Text(controller.isRunning ? "运行中 · 端口 \(controller.activePort)" : "已停止")
                        .font(.caption)
                        .foregroundStyle(controller.isRunning ? .green : .secondary)
                }
            }

            if let error = controller.errorMessage {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }
        } footer: {
            Text("电脑与手机连接同一 Wi-Fi 后，在电脑浏览器打开下方地址即可直接看书、全网搜书、同步进度以及拖拽传书。由于 iOS 系统限制，切到后台后本地端口会被系统挂起，请保持本应用在前台运行。")
        }
    }

    private var serviceBinding: Binding<Bool> {
        Binding(
            get: { controller.isRunning },
            set: { enabled in
                if enabled {
                    applyPortInput()
                    Task {
                        await controller.start(localBooksDirectory: bookLibrary.localFiles.directory) {
                            Task { await bookLibrary.load() }
                        }
                    }
                } else {
                    controller.stop()
                }
            }
        )
    }

    private func addressSection(primaryURL: String) -> some View {
        Section("电脑访问地址") {
            VStack(spacing: 14) {
                if let qrImage = Self.generateQRCode(for: primaryURL) {
                    Image(uiImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 170, height: 170)
                        .padding(10)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                ForEach(controller.allURLs, id: \.self) { urlString in
                    HStack {
                        Text(urlString)
                            .font(.system(.subheadline, design: .monospaced))
                            .textSelection(.enabled)
                        Spacer()
                        Button(copiedAddress == urlString ? "已复制" : "复制") {
                            UIPasteboard.general.string = urlString
                            copiedAddress = urlString
                        }
                        .font(.caption.weight(.medium))
                        .buttonStyle(.bordered)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 6)
        }
    }

    private var configurationSection: some View {
        Section("服务配置") {
            HStack {
                Text("监听端口")
                Spacer()
                TextField("1122", text: $portText)
                    .keyboardType(.numberPad)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
                    .disabled(controller.isRunning)
                    .onChange(of: portText) { _ in
                        applyPortInput()
                    }
            }
            Toggle("服务运行时保持屏幕常亮", isOn: $controller.keepScreenOn)
            Button("刷新局域网 IP") {
                controller.refreshAddresses()
            }
        }
    }

    private var recentLogsSection: some View {
        Section {
            ForEach(Array(controller.recentLogs.prefix(12))) { entry in
                HStack {
                    Text(entry.method)
                        .font(.caption.monospaced().bold())
                        .foregroundStyle(entry.method == "POST" ? Color.orange : ReadingTheme.accent)
                        .frame(width: 42, alignment: .leading)
                    Text(entry.path)
                        .font(.caption.monospaced())
                        .lineLimit(1)
                    Spacer()
                    Text("\(entry.statusCode)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(entry.statusCode < 400 ? Color.secondary : Color.red)
                }
            }
            Button("清空访问记录", role: .destructive) {
                controller.clearLogs()
            }
            .font(.footnote)
        } header: {
            Text("最近请求")
        }
    }

    private func applyPortInput() {
        if let value = Int(portText.trimmingCharacters(in: .whitespacesAndNewlines)),
           value >= 1024, value <= 65535 {
            controller.configuredPort = value
        }
    }

    private static func generateQRCode(for string: String) -> UIImage? {
        let context = CIContext()
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(string.utf8)
        filter.correctionLevel = "M"
        guard let outputImage = filter.outputImage else { return nil }
        let scaled = outputImage.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        guard let cgImage = context.createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
