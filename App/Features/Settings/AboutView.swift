import SwiftUI
import UIKit

enum AppIdentity {
    static let name = "幻彩希阅读"
    static let authorName = "幻彩希"
    static let authorURL = URL(string: "https://github.com/hcx1002")!
    static let projectURL = URL(string: "https://github.com/hcx1002/legado-ios")!
    static let releasesURL = URL(string: "https://github.com/hcx1002/legado-ios/releases")!
    static let sourcePageURL = URL(string: "https://hcx1002.github.io/legado-ios/")!
    static let altStoreSourceURLString = "https://raw.githubusercontent.com/hcx1002/legado-ios/main/docs/altstore.json"
    static let altStoreSourceURL = URL(string: altStoreSourceURLString)!
    static let altStoreAddURL = makeClientSourceURL(scheme: "altstore")
    static let sideStoreAddURL = makeClientSourceURL(scheme: "sidestore")
    static let upstreamAuthorName = "Aminark"
    static let upstreamAuthorURL = URL(string: "https://github.com/Aminark")!
    static let upstreamProjectURL = URL(string: "https://github.com/Aminark/legado-ios")!

    private static func makeClientSourceURL(scheme: String) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "source"
        components.queryItems = [URLQueryItem(name: "url", value: altStoreSourceURLString)]
        return components.url ?? sourcePageURL
    }
}

private enum UpdateCheckState: Equatable {
    case idle
    case checking
    case upToDate(AppReleaseInfo)
    case available(AppReleaseInfo)
    case failed(String)
}

struct AboutView: View {
    private var name: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? AppIdentity.name }
    private var bundleIdentifier: String? { Bundle.main.bundleIdentifier }
    private var version: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—" }
    private var build: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "—" }
    private var diagnosticSummary: String {
        "\(name) \(version) (\(build))\niOS \(UIDevice.current.systemVersion)\n数据库版本 \(LegadoDatabase.schemaVersion)"
    }

    @State private var updateState: UpdateCheckState = .idle
    @State private var copiedSourceURL = false
    @State private var presentedRelease: AppReleaseInfo?
    @State private var clientOpenAlertMessage: String?

    var body: some View {
        List {
            Section {
                VStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(ReadingTheme.prismGradient.opacity(0.22))
                            .frame(width: 88, height: 88)
                            .blur(radius: 14)
                        Image("BrandIcon").resizable().scaledToFit()
                            .frame(width: 82, height: 82)
                            .clipShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 19, style: .continuous)
                                    .strokeBorder(ReadingTheme.prismBorderGradient, lineWidth: 0.85)
                            }
                            .shadow(color: ReadingTheme.prismLavender.opacity(0.18), radius: 10, x: 0, y: 5)
                    }
                    Text(name).font(.title2.weight(.semibold))
                    Text("快速搜书，自由阅读").font(.subheadline).foregroundStyle(.secondary)
                    Text("兼容阅读书源的 iOS 阅读应用")
                        .font(.footnote).foregroundStyle(.secondary)
                }.frame(maxWidth: .infinity).padding(.vertical, 16)
                ReadingLabeledContent("版本", value: version)
                ReadingLabeledContent("构建", value: build)
                ReadingLabeledContent("系统", value: "iOS \(UIDevice.current.systemVersion)")
                ReadingShareLink(item: diagnosticSummary) { Label("分享版本信息", systemImage: "square.and.arrow.up") }
            }
            Section {
                Button {
                    Task { await checkForUpdates() }
                } label: {
                    HStack {
                        Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        updateStatusAccessory
                    }
                }
                .disabled(updateState == .checking)

                if case .available(let release) = updateState {
                    Button {
                        presentedRelease = release
                    } label: {
                        HStack {
                            Label("查看 v\(release.version) 更新内容", systemImage: "sparkles")
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Button {
                    openStoreClient(url: AppIdentity.altStoreAddURL, clientName: "AltStore Classic")
                } label: {
                    Label("添加到 AltStore Classic", systemImage: "plus.app")
                }

                Button {
                    openStoreClient(url: AppIdentity.sideStoreAddURL, clientName: "SideStore")
                } label: {
                    Label("添加到 SideStore", systemImage: "plus.app.fill")
                }

                Button {
                    copySourceURL()
                } label: {
                    HStack {
                        Label("复制应用源地址", systemImage: "doc.on.doc")
                        Spacer()
                        if copiedSourceURL {
                            Text("已复制")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Link(destination: AppIdentity.sourcePageURL) {
                    Label("打开应用源页面", systemImage: "safari")
                }
            } header: {
                Text("应用源与更新")
            } footer: {
                Text("添加 AltStore Classic / SideStore / LiveContainer 应用源后，可在发版时直接获取更新。检查更新仅请求公开的应用源 JSON 文件。")
            }
            Section {
                Link(destination: AppIdentity.authorURL) {
                    Label("开发者 · \(AppIdentity.authorName)", systemImage: "person.crop.circle")
                }
                Link(destination: AppIdentity.projectURL) {
                    Label("项目源码 · hcx1002/legado-ios", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                Link(destination: AppIdentity.releasesURL) {
                    Label("发布版本 · GitHub Releases", systemImage: "shippingbox")
                }
                ReadingShareLink(item: AppIdentity.projectURL) {
                    Label("分享项目地址", systemImage: "square.and.arrow.up")
                }
                ReadingLabeledContent("许可证", value: "GPL-3.0")
                ReadingLabeledContent("安装方式", value: "AltStore / SideStore / IPA")
            } header: {
                Text("项目与开发者")
            } footer: {
                Text("可通过 AltStore / SideStore 应用源安装更新，或从项目 GitHub Releases 获取未签名 IPA 自行签名安装。")
            }
            Section {
                Link(destination: AppIdentity.upstreamAuthorURL) {
                    Label("原作者 · \(AppIdentity.upstreamAuthorName)", systemImage: "person.crop.circle")
                }
                Link(destination: AppIdentity.upstreamProjectURL) {
                    Label("原项目源码 · Aminark/legado-ios", systemImage: "chevron.left.forwardslash.chevron.right")
                }
            } header: {
                Text("上游开源项目")
            } footer: {
                Text("基于 \(AppIdentity.upstreamAuthorName) 开源的 legado-ios 二次开发与维护。")
            }
            Section("开源许可") {
                NavigationLink("开源许可") { OpenSourceLicensesView() }
            }
            Section("免责协议") {
                Text("幻彩希阅读不提供、内置或分发网络书源，也不提供在线书库。书源由用户自行从网络公开分享获取，或自行编写后导入；在线书籍及订阅内容由对应的第三方网站提供。")
                Text("书籍正文、封面、简介等内容的版权归原作者或合法权利人所有。书源可被导入、内容可被访问，不代表已获得版权授权；请仅在获得授权或法律允许的范围内使用，并支持正版阅读。")
                Text("第三方书源及其内容不受本应用控制，可能因网站调整、网络环境等原因失效。本应用不保证第三方内容的准确性、完整性、安全性或书源的持续可用性，请自行核实来源。")
                Text("用户应对自行导入的书源及使用行为负责，遵守适用法律法规和来源网站的使用规则，不得利用本应用侵犯他人权益、传播违法内容或未经授权复制、分发作品。")
                Text("如发现涉嫌侵权内容，请停止访问、删除相关书源及本地缓存，并向内容来源网站反馈。本协议不免除任何一方依法应承担的责任。")
            }
            .font(.footnote)
            .lineSpacing(4)
            .textSelection(.enabled)
            Section("数据与隐私") {
                Text("书架、阅读进度、书源和诊断日志保存在本机。导入书源、阅读在线内容和刷新订阅时，会连接相应来源的网站。")
                Text("应用不会自动上传诊断日志；可在日志页面手动导出。")
                Text("应用不提供内置网络书源或在线书库。请使用你有权访问的内容与书源。")
            }.font(.footnote)
        }
        .navigationTitle("关于")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $presentedRelease) { release in
            ReleaseNotesSheet(
                release: release,
                onOpenAltStore: { openStoreClient(url: AppIdentity.altStoreAddURL, clientName: "AltStore Classic") },
                onOpenSideStore: { openStoreClient(url: AppIdentity.sideStoreAddURL, clientName: "SideStore") }
            )
        }
        .alert(
            "无法直接打开客户端",
            isPresented: Binding(
                get: { clientOpenAlertMessage != nil },
                set: { if !$0 { clientOpenAlertMessage = nil } }
            )
        ) {
            Button("复制应用源地址") { copySourceURL() }
            Button("知道了", role: .cancel) {}
        } message: {
            Text(clientOpenAlertMessage ?? "")
        }
    }

    @ViewBuilder
    private var updateStatusAccessory: some View {
        switch updateState {
        case .idle:
            EmptyView()
        case .checking:
            ProgressView()
        case .upToDate(let release):
            Text("已是最新 v\(release.version)")
                .font(.footnote)
                .foregroundStyle(.secondary)
        case .available(let release):
            Text("新版本 v\(release.version)")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.tint)
        case .failed(let message):
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    @MainActor
    private func checkForUpdates() async {
        updateState = .checking
        var request = URLRequest(
            url: AppIdentity.altStoreSourceURL,
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 15
        )
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
                updateState = .failed("HTTP \(http.statusCode)")
                return
            }
            let release = try AltStoreSourceParser.parseLatestRelease(
                from: data,
                bundleIdentifier: bundleIdentifier
            )
            if AppVersionComparator.isNewer(
                remoteVersion: release.version,
                remoteBuild: release.buildVersion,
                currentVersion: version,
                currentBuild: build
            ) {
                updateState = .available(release)
                presentedRelease = release
            } else {
                updateState = .upToDate(release)
            }
        } catch let error as AltStoreSourceError {
            updateState = .failed(error.errorDescription ?? "解析失败")
        } catch {
            updateState = .failed("网络不可用")
        }
    }

    private func openStoreClient(url: URL, clientName: String) {
        UIApplication.shared.open(url, options: [:]) { success in
            guard !success else { return }
            DispatchQueue.main.async {
                clientOpenAlertMessage = "未检测到 \(clientName)，请先安装客户端，或复制应用源地址后在客户端「Sources → +」中手动添加。"
            }
        }
    }

    private func copySourceURL() {
        UIPasteboard.general.string = AppIdentity.altStoreSourceURLString
        copiedSourceURL = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
            copiedSourceURL = false
        }
    }
}

extension AppReleaseInfo: Identifiable {
    public var id: String { "\(version)-\(buildVersion ?? "")" }
}

private struct ReleaseNotesSheet: View {
    let release: AppReleaseInfo
    let onOpenAltStore: () -> Void
    let onOpenSideStore: () -> Void
    @Environment(\.dismiss) private var dismiss

    private var formattedSize: String? {
        guard let size = release.size, size > 0 else { return nil }
        return ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    var body: some View {
        ReadingNavigationStack {
            List {
                Section("版本信息") {
                    ReadingLabeledContent("最新版本", value: "v\(release.version)")
                    if let build = release.buildVersion, !build.isEmpty {
                        ReadingLabeledContent("构建号", value: build)
                    }
                    if let size = formattedSize {
                        ReadingLabeledContent("安装包大小", value: size)
                    }
                    if let minOS = release.minOSVersion, !minOS.isEmpty {
                        ReadingLabeledContent("最低系统", value: "iOS \(minOS)")
                    }
                }
                if let notes = release.releaseNotes, !notes.isEmpty {
                    Section("更新说明") {
                        Text(notes)
                            .font(.footnote)
                            .lineSpacing(4)
                            .textSelection(.enabled)
                    }
                }
                Section("获取更新") {
                    Button {
                        dismiss()
                        onOpenAltStore()
                    } label: {
                        Label("在 AltStore Classic 中更新", systemImage: "arrow.down.circle")
                    }
                    Button {
                        dismiss()
                        onOpenSideStore()
                    } label: {
                        Label("在 SideStore 中更新", systemImage: "arrow.down.circle.fill")
                    }
                    Link(destination: release.downloadURL ?? AppIdentity.releasesURL) {
                        Label("前往 GitHub Releases 下载 IPA", systemImage: "safari")
                    }
                }
            }
            .navigationTitle("发现新版本")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }
}

private struct OpenSourceLicensesView: View {
    var body: some View {
        List {
            license("幻彩希阅读 / Legado", resource: "Legado-LICENSE", detail: "GNU GPL v3")
            license("SwiftSoup", resource: "SwiftSoup-LICENSE", detail: "MIT License")
            license("Kanna", resource: "Kanna-LICENSE", detail: "MIT License")
            license("Readium 及其依赖", resource: "Readium-LICENSE", detail: "组件、依赖与字体许可证")
            license("ZIPFoundation", resource: "ZIPFoundation-LICENSE", detail: "MIT License")
        }.navigationTitle("开源许可").navigationBarTitleDisplayMode(.inline)
    }

    private func license(_ title: String, resource: String, detail: String) -> some View {
        NavigationLink {
            ScrollView {
                Text((Bundle.main.url(forResource: resource, withExtension: "txt")
                    .flatMap { try? String(contentsOf: $0, encoding: .utf8) }) ?? "许可文件无法读取")
                    .font(.system(.footnote, design: .monospaced)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding()
            }.navigationTitle(title).navigationBarTitleDisplayMode(.inline)
        } label: { ReadingLabeledContent(title, value: detail) }
    }
}
