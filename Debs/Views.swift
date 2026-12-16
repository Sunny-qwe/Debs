import SwiftUI
import UniformTypeIdentifiers
import UIKit

// Layout metrics matched to the reference video (390pt-wide iPhone):
// large title at left, circular "..." button top-right, search bar below
// title, centered empty state, standard tab bar.

struct EllipsisMenu<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        Menu { content } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.blue)
                .frame(width: 26, height: 26)
                .fixedSize()
                .overlay(Circle().stroke(Color.blue, lineWidth: 1.4))
        }
    }
}

struct EmptyState: View {
    let icon: String
    let message: String
    var body: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle().fill(Color(.systemGray3)).frame(width: 74, height: 74)
                Image(systemName: icon)
                    .font(.system(size: 32, weight: .semibold))
                    .foregroundStyle(.white)
            }
            Text("列表为空").font(.title3.bold())
            Text(message).font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, 60)
    }
}

// MARK: - 越狱源

struct SourcesView: View {
    @EnvironmentObject var store: RepoStore
    @State private var search = ""
    @State private var showingAddChoice = false
    @State private var showingManual = false
    @State private var newURL = ""
    @State private var showingMine = false
    @State private var editMode: EditMode = .inactive
    @State private var allPackages: [(RepoSource, APTPackage)] = []
    @State private var searchingAll = false

    var body: some View {
        NavigationStack {
            Group {
                if !search.isEmpty {
                    searchResults
                } else if store.sources.isEmpty {
                    EmptyState(icon: "arrow.up.right",
                               message: "请点击右上角的 '+' 按钮添加越狱源。")
                } else {
                    List {
                        ForEach(store.sources) { source in
                            NavigationLink {
                                PackageListView(source: source)
                            } label: {
                                HStack(spacing: 14) {
                                    AsyncImage(url: source.baseURL?.appendingPathComponent("CydiaIcon.png")) { image in
                                        image.resizable().scaledToFill()
                                    } placeholder: {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 12).fill(Color.blue.gradient)
                                            Image(systemName: "shippingbox.fill")
                                                .font(.title2).foregroundStyle(.white)
                                        }
                                    }
                                    .frame(width: 52, height: 52)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(source.displayName).font(.headline).lineLimit(1)
                                        Text(source.url).font(.caption)
                                            .foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 10)
                            }
                        }
                        .onDelete { store.remove(at: $0) }
                        .onMove { store.move(from: $0, to: $1) }
                    }
                    .listStyle(.insetGrouped)
                    .environment(\.editMode, $editMode)
                }
            }
            .navigationTitle("越狱源")
            .searchable(text: $search, prompt: "搜索所有源中的插件")
            .toolbar {
                EllipsisMenu {
                    Button { showingAddChoice = true } label: {
                        Label("添加越狱源", systemImage: "plus.circle")
                    }
                    Button { showingMine = true } label: {
                        Label("我的越狱源", systemImage: "list.bullet.rectangle")
                    }
                    Button {
                        editMode = editMode == .active ? .inactive : .active
                    } label: { Label("编辑源列表", systemImage: "pencil.and.list.clipboard") }
                    ShareLink(item: store.sources.map(\.url).joined(separator: "\n")) {
                        Label("分享全部源", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .confirmationDialog("添加越狱源", isPresented: $showingAddChoice,
                                titleVisibility: .visible) {
                Button("手动输入") { showingManual = true }
                Button("从剪贴板粘贴") {
                    if let text = UIPasteboard.general.string { store.add(text) }
                }
                Button("取消", role: .cancel) {}
            } message: { Text("选择一种添加方式。") }
            .alert("添加越狱源", isPresented: $showingManual) {
                TextField("https://example.com/", text: $newURL)
                    .autocapitalization(.none).disableAutocorrection(true)
                Button("添加") { store.add(newURL); newURL = "" }
                Button("取消", role: .cancel) { newURL = "" }
            }
            .sheet(isPresented: $showingMine) { MyRepoView() }
            .onChange(of: search) { q in
                if !q.isEmpty && allPackages.isEmpty { Task { await loadAll() } }
            }
        }
    }

    @ViewBuilder var searchResults: some View {
        let q = search.lowercased()
        let hits = allPackages.filter {
            $0.1.name.lowercased().contains(q) || $0.1.package.lowercased().contains(q)
                || $0.1.descriptionText.lowercased().contains(q)
        }
        if searchingAll {
            ProgressView("正在搜索所有源…").frame(maxHeight: .infinity)
        } else if hits.isEmpty {
            EmptyState(icon: "magnifyingglass", message: "没有找到匹配的插件。")
        } else {
            List(hits, id: \.1.id) { source, pkg in
                NavigationLink {
                    PackageDetailView(package: pkg, base: source.baseURL!)
                } label: { PackageRow(pkg: pkg) }
            }
        }
    }

    func loadAll() async {
        searchingAll = true
        var result: [(RepoSource, APTPackage)] = []
        for source in store.sources {
            guard let base = source.baseURL else { continue }
            if let pkgs = try? await APTClient.fetchPackages(base: base) {
                result += pkgs.map { (source, $0) }
            }
        }
        allPackages = result
        searchingAll = false
    }
}

struct MyRepoView: View {
    @Environment(\.dismiss) var dismiss
    @State private var showingBind = false
    @State private var bound = !AppSettings.ghUser.isEmpty && !AppSettings.ghRepo.isEmpty
    var body: some View {
        NavigationStack {
            List {
                if bound {
                    Section("已绑定仓库") {
                        Text("\(AppSettings.ghUser)/\(AppSettings.ghRepo)")
                        Text("上传目录：\(AppSettings.uploadDir.isEmpty ? "根目录" : AppSettings.uploadDir)")
                            .foregroundStyle(.secondary)
                        Button("解除绑定", role: .destructive) {
                            AppSettings.ghUser = ""; AppSettings.ghRepo = ""
                            Keychain.delete(); bound = false
                        }
                    }
                } else {
                    Section {
                        Text("您尚未绑定任何 GitHub 源仓库。\n点击右上角 '+' 使用 Token 绑定仓库。")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("管理我的源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingBind = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showingBind) {
                BindRepoView { bound = true }
            }
        }
    }
}

struct BindRepoView: View {
    @Environment(\.dismiss) var dismiss
    var onBound: () -> Void
    @State private var user = AppSettings.ghUser
    @State private var repo = AppSettings.ghRepo
    @State private var token = ""
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("GitHub 用户名", text: $user)
                        .autocapitalization(.none).disableAutocorrection(true)
                    TextField("仓库名", text: $repo)
                        .autocapitalization(.none).disableAutocorrection(true)
                } header: { Text("仓库信息") } footer: {
                    Text("例如你的项目是 github.com/example/repo，则用户名填 example，仓库名填 repo")
                }
                Section {
                    SecureField("GitHub Token (PAT)", text: $token)
                } header: { Text("身份验证") } footer: {
                    Text("前往 GitHub 网页端 -> Settings -> Developer settings -> Personal access tokens (classic) 生成一个勾选了 'repo' 权限的 Token 粘贴在此处。Token 只保存在本机钥匙串。")
                }
                Section {
                    Button("保存并绑定") {
                        AppSettings.ghUser = user.trimmingCharacters(in: .whitespaces)
                        AppSettings.ghRepo = repo.trimmingCharacters(in: .whitespaces)
                        if !token.isEmpty { Keychain.save(token) }
                        onBound(); dismiss()
                    }
                    .disabled(user.isEmpty || repo.isEmpty || (token.isEmpty && Keychain.load().isEmpty))
                }
            }
            .navigationTitle("绑定 GitHub 仓库")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

struct PackageRow: View {
    let pkg: APTPackage
    var body: some View {
        HStack(spacing: 12) {
            PackageIcon(urlString: pkg.icon)
            VStack(alignment: .leading, spacing: 2) {
                Text(pkg.name).font(.headline).lineLimit(1)
                Text(pkg.descriptionText).font(.caption)
                    .foregroundStyle(.secondary).lineLimit(2)
                Text(pkg.version).font(.caption2).foregroundStyle(.blue)
            }
        }
    }
}

struct PackageListView: View {
    let source: RepoSource
    @EnvironmentObject var store: RepoStore
    @State private var packages: [APTPackage] = []
    @State private var loading = true
    @State private var errorText: String?
    @State private var search = ""
    @State private var sortMode = 0  // 0 name, 1 version asc, 2 version desc

    var filtered: [APTPackage] {
        var list = packages
        if !search.isEmpty {
            let q = search.lowercased()
            list = list.filter {
                $0.name.lowercased().contains(q) || $0.package.lowercased().contains(q)
                    || $0.descriptionText.lowercased().contains(q)
            }
        }
        switch sortMode {
        case 1: list.sort { $0.version.localizedStandardCompare($1.version) == .orderedAscending }
        case 2: list.sort { $0.version.localizedStandardCompare($1.version) == .orderedDescending }
        default: list.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        }
        return list
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                Text(source.displayName)
                    .font(.largeTitle.bold()).lineLimit(2)
                Spacer()
                Menu {
                    sortButton(0, "按名称 (A-Z)")
                    sortButton(1, "版本号（从小到大）")
                    sortButton(2, "版本号（从大到小）")
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.blue)
                        .frame(width: 26, height: 26)
                        .fixedSize()
                        .overlay(Circle().stroke(Color.blue, lineWidth: 1.4))
                }
            }
            .padding(.horizontal, 16).padding(.top, 8)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("搜索插件", text: $search)
                    .autocorrectionDisabled()
                if !search.isEmpty {
                    Button { search = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 10).frame(height: 38)
            .background(RoundedRectangle(cornerRadius: 12)
                .fill(Color(.systemGray6)))
            .padding(.horizontal, 16).padding(.vertical, 10)
            Group {
                if loading {
                    Spacer(); ProgressView("加载插件列表…")
                        .frame(maxWidth: .infinity); Spacer()
                } else if let errorText {
                    Spacer()
                    VStack(spacing: 12) {
                        Text(errorText).foregroundStyle(.secondary)
                        Button("重试") { Task { await load() } }
                    }.padding()
                    Spacer()
                } else {
                    List(filtered) { pkg in
                        NavigationLink {
                            PackageDetailView(package: pkg, base: source.baseURL!)
                        } label: { PackageRow(pkg: pkg) }
                    }
                    .listStyle(.insetGrouped)
                }
            }
        }
        .background(Color(.systemGroupedBackground))
        .navigationTitle("")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder func sortButton(_ mode: Int, _ title: String) -> some View {
        Button { sortMode = mode } label: {
            if sortMode == mode { Label(title, systemImage: "checkmark") }
            else { Text(title) }
        }
    }

    func load() async {
        guard let base = source.baseURL else { errorText = "源地址无效"; loading = false; return }
        loading = true; errorText = nil
        let release = await APTClient.fetchRelease(base: base)
        if let label = release["Label"] ?? release["Origin"] {
            let clean = label.trimmingCharacters(in: .whitespaces)
            if !clean.isEmpty { store.setLabel(clean, for: source.id) }
        }
        do { packages = try await APTClient.fetchPackages(base: base) }
        catch { errorText = error.localizedDescription }
        loading = false
    }
}

struct PackageIcon: View {
    let urlString: String?
    var body: some View {
        Group {
            if let s = urlString, let url = URL(string: s) {
                AsyncImage(url: url) { image in
                    image.resizable().scaledToFit()
                } placeholder: { placeholder }
            } else { placeholder }
        }
        .frame(width: 44, height: 44)
        .clipShape(RoundedRectangle(cornerRadius: 10))
    }
    var placeholder: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(Color.blue.gradient)
            Image(systemName: "shippingbox.fill").foregroundStyle(.white)
        }
    }
}

struct PackageDetailView: View {
    let package: APTPackage
    let base: URL
    @StateObject private var downloader = FileDownloader()
    @State private var message: String?
    var downloading: Bool { downloader.isDownloading }

    var body: some View {
        List {
            Section {
                HStack(spacing: 12) {
                    PackageIcon(urlString: package.icon)
                    VStack(alignment: .leading) {
                        Text(package.name).font(.title3.bold())
                        Text("\(package.package) · \(package.version)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button { Task { await download() } } label: {
                    if downloading { ProgressView() }
                    else { Label("下载 .deb", systemImage: "arrow.down.circle.fill") }
                }
                .disabled(downloading || package.filename.isEmpty)
                if downloading { DownloadProgressView(downloader: downloader) }
                if let message { Text(message).font(.caption).foregroundStyle(.secondary) }
            }
            if !package.descriptionText.isEmpty {
                Section("描述") { Text(package.descriptionText) }
            }
            Section("信息") {
                row("作者", package.author)
                row("分类", package.section)
                row("架构", package.architecture)
                if package.size > 0 {
                    row("大小", ByteCountFormatter.string(fromByteCount: package.size, countStyle: .file))
                }
                row("文件", package.filename)
                if let dep = package.fields["Depends"] { row("依赖", dep) }
            }
        }
        .navigationTitle(package.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder func row(_ k: String, _ v: String) -> some View {
        if !v.isEmpty {
            HStack { Text(k).foregroundStyle(.secondary); Spacer(); Text(v).multilineTextAlignment(.trailing) }
        }
    }

    func download() async {
        downloader.meta = DownloadMeta(name: package.name, bundleID: package.package,
                                       version: package.version, iconURL: package.icon ?? "")
        message = nil
        do {
            let url = try await APTClient.download(package, base: base, downloader: downloader)
            message = "已下载到 管理文件/\(url.lastPathComponent)"
        } catch let e as URLError where e.code == .cancelled {
            message = "已取消下载"
        } catch { message = error.localizedDescription }
    }
}

// MARK: - Debs 项目

struct DebToolView: View {
    @State private var refresh = 0
    @State private var search = ""
    @State private var editMode: EditMode = .inactive
    @State private var selection = Set<String>()

    var projects: [URL] {
        FileStore.list(FileStore.extractedDir).filter { url in
            var isDir: ObjCBool = false
            FileManager.default.fileExists(atPath: url.path, isDirectory: &isDir)
            return isDir.boolValue
        }.filter { search.isEmpty || $0.lastPathComponent.lowercased().contains(search.lowercased()) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if projects.isEmpty && search.isEmpty {
                    EmptyState(icon: "hammer.fill",
                               message: "请从“管理文件”页面解压一个 Deb 文件。")
                } else {
                    List(selection: $selection) {
                        ForEach(projects, id: \.path) { url in
                            NavigationLink {
                                ProjectDetailView(root: url)
                            } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "hammer.fill").foregroundStyle(.blue)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(url.lastPathComponent).font(.headline).lineLimit(1)
                                        Text(FileStore.sizeText(url))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .tag(url.path)
                        }
                        .onDelete { offsets in
                            for i in offsets { try? FileManager.default.removeItem(at: projects[i]) }
                            refresh += 1
                        }
                    }
                    .environment(\.editMode, $editMode)
                }
            }
            .navigationTitle("Debs 项目")
            .searchable(text: $search, prompt: "搜索项目")
            .toolbar {
                if editMode == .active {
                    Button("删除所选", role: .destructive) {
                        for path in selection { try? FileManager.default.removeItem(atPath: path) }
                        selection = []; editMode = .inactive; refresh += 1
                    }
                    Button("完成") { editMode = .inactive }
                } else {
                    EllipsisMenu {
                        NavigationLink { PackDebView() } label: {
                            Label("打包 Deb", systemImage: "plus.square")
                        }
                        Button { editMode = .active } label: {
                            Label("批量编辑", systemImage: "pencil.and.list.clipboard")
                        }
                    }
                }
            }
            .id(refresh)
            .onAppear { refresh += 1 }
        }
    }
}

struct ProjectDetailView: View {
    let root: URL
    @State private var controlText = ""
    @State private var status: String?
    @State private var fileList: [String] = []

    var body: some View {
        List {
            Section("control（可编辑）") {
                TextEditor(text: $controlText)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 160)
                Button { saveControl() } label: {
                    Label("保存 control", systemImage: "square.and.arrow.down")
                }
            }
            Section {
                Button { repack() } label: {
                    Label("重新打包为 .deb", systemImage: "archivebox")
                }
                if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
            }
            Section("项目文件（\(fileList.count)）") {
                ForEach(fileList, id: \.self) { Text($0).font(.caption) }
            }
        }
        .navigationTitle(root.lastPathComponent)
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            controlText = (try? String(contentsOf: root.appendingPathComponent("DEBIAN/control"),
                                       encoding: .utf8)) ?? ""
            fileList = FileStore.collectEntries(root: root, prefix: "")
                .map(\.path).sorted()
        }
    }

    func saveControl() {
        do {
            try controlText.write(to: root.appendingPathComponent("DEBIAN/control"),
                                  atomically: true, encoding: .utf8)
            status = "control 已保存"
        } catch { status = error.localizedDescription }
    }

    func repack() {
        saveControl()
        do {
            let control = FileStore.collectEntries(
                root: root.appendingPathComponent("DEBIAN"), prefix: "./")
            var data = FileStore.collectEntries(root: root, prefix: "./")
            data.removeAll { $0.path.hasPrefix("./DEBIAN") }
            let deb = try DebArchive.repack(control: control, data: data)
            try FileManager.default.createDirectory(
                at: FileStore.repackedDir, withIntermediateDirectories: true)
            let name = root.lastPathComponent + ".deb"
            try deb.write(to: FileStore.repackedDir.appendingPathComponent(name))
            status = "已打包：管理文件/\(name)（\(deb.count) 字节）"
        } catch { status = error.localizedDescription }
    }
}

// MARK: - Deb 打包

enum PackScheme: String, CaseIterable, Identifiable {
    case rootful = "有根 (arm)"
    case rootless = "无根 (arm64)"
    case roothide = "隐根 (arm64e)"
    var id: String { rawValue }
    var architecture: String {
        switch self {
        case .rootful: return "iphoneos-arm"
        case .rootless: return "iphoneos-arm64"
        case .roothide: return "iphoneos-arm64e"
        }
    }
    var injectDir: String {
        switch self {
        case .rootful, .roothide: return "Library/MobileSubstrate/DynamicLibraries"
        case .rootless: return "var/jb/usr/lib/TweakInject"
        }
    }
    var explanation: String {
        switch self {
        case .rootful:
            return "有根：/Library/MobileSubstrate/DynamicLibraries（Substrate）。"
        case .rootless:
            return "无根：前缀 /var/jb，注入目录 /usr/lib/TweakInject（ElleKit）。"
        case .roothide:
            return "RootHide"
        }
    }
}

struct DylibItem: Identifiable {
    let id = UUID()
    var name: String
    var data: Data
    var target: String = "com.apple.springboard"
}

struct PackDebView: View {
    @State private var packageID = ""
    @State private var displayName = ""
    @State private var version = ""
    @State private var author = ""
    @State private var desc = ""
    @State private var maintainer = ""
    @State private var scheme: PackScheme = .rootless
    @State private var dylibs: [DylibItem] = []
    @State private var showingImporter = false
    @State private var showingRoothideWarning = false
    @State private var status: String?
    @State private var packedURL: URL?

    var canPack: Bool {
        !dylibs.isEmpty && !packageID.isEmpty && !version.isEmpty
    }

    var body: some View {
        Form {
            Section("插件元数据") {
                TextField("包名 (com.example.tweak)", text: $packageID)
                    .autocapitalization(.none).disableAutocorrection(true)
                TextField("Sileo 显示名称", text: $displayName)
                TextField("版本", text: $version)
                    .autocapitalization(.none).disableAutocorrection(true)
                TextField("作者", text: $author)
                TextField("描述", text: $desc)
                TextField("维护者 (可选)", text: $maintainer)
            }
            Section("打包方案") {
                Picker("打包方案", selection: $scheme) {
                    ForEach(PackScheme.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .onChange(of: scheme) { new in
                    if new == .roothide { showingRoothideWarning = true }
                }
                Text(scheme.explanation).font(.caption).foregroundStyle(.secondary)
            }
            Section("导入的 DYLIB 及注入目标") {
                ForEach($dylibs) { $item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: "doc.fill").foregroundStyle(.blue)
                            Text(item.name).lineLimit(1)
                            Spacer()
                            Button(role: .destructive) {
                                dylibs.removeAll { $0.id == item.id }
                            } label: { Image(systemName: "trash") }
                        }
                        TextField("注入目标 Bundle ID", text: $item.target)
                            .font(.caption).autocapitalization(.none)
                            .disableAutocorrection(true)
                    }
                }
                Button { showingImporter = true } label: {
                    Label("添加 .dylib 文件", systemImage: "plus.circle.fill")
                }
            }
            Section {
                Button { pack() } label: {
                    Text(dylibs.isEmpty ? "请先导入 Dylib" : "生成 .deb")
                        .frame(maxWidth: .infinity)
                }
                .disabled(!canPack)
                if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
                if let packedURL {
                    ShareLink(item: packedURL) {
                        Label("分享 \(packedURL.lastPathComponent)",
                              systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .navigationTitle("Deb 打包")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showingImporter,
                      allowedContentTypes: [UTType(filenameExtension: "dylib") ?? .data],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                for url in urls {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    if let data = try? Data(contentsOf: url) {
                        dylibs.append(DylibItem(name: url.lastPathComponent, data: data))
                    }
                }
            }
        }
        .alert("注意", isPresented: $showingRoothideWarning) {
            Button("取消", role: .cancel) { scheme = .rootless }
            Button("确定") {}
        } message: {
            Text("隐根目前打包有些问题，注入目标只按官方应用生效，多开无效，并且部分动态库所需依赖可能不会加载导致插件失效！如需使用多动态库打包，建议使用无根打包后使用 patcher 转换即可正常使用。")
        }
    }

    func pack() {
        do {
            let name = displayName.isEmpty ? packageID : displayName
            var control = """
            Package: \(packageID)
            Name: \(name)
            Version: \(version)
            Architecture: \(scheme.architecture)
            Description: \(desc.isEmpty ? name : desc)
            Author: \(author)
            Maintainer: \(maintainer.isEmpty ? author : maintainer)
            Section: Tweaks
            Depends: mobilesubstrate

            """
            control = control.replacingOccurrences(of: "\n\n", with: "\n")
            let controlEntries = [TarEntry(path: "./control", data: Data(control.utf8),
                                           mode: 0o644, isDirectory: false,
                                           linkName: nil, typeFlag: 0x30)]
            var dataEntries: [TarEntry] = []
            for item in dylibs {
                let base = (item.name as NSString).deletingPathExtension
                dataEntries.append(TarEntry(
                    path: "./\(scheme.injectDir)/\(item.name)", data: item.data,
                    mode: 0o755, isDirectory: false, linkName: nil, typeFlag: 0x30))
                let plist = """
                <?xml version="1.0" encoding="UTF-8"?>
                <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
                <plist version="1.0">
                <dict>
                    <key>Filter</key>
                    <dict>
                        <key>Bundles</key>
                        <array>
                            <string>\(item.target)</string>
                        </array>
                    </dict>
                </dict>
                </plist>
                """
                dataEntries.append(TarEntry(
                    path: "./\(scheme.injectDir)/\(base).plist", data: Data(plist.utf8),
                    mode: 0o644, isDirectory: false, linkName: nil, typeFlag: 0x30))
            }
            let deb = try DebArchive.repack(control: controlEntries, data: dataEntries)
            try FileManager.default.createDirectory(
                at: FileStore.repackedDir, withIntermediateDirectories: true)
            let fileName = "\(packageID)_\(version)_\(scheme.architecture).deb"
            let dest = FileStore.repackedDir.appendingPathComponent(fileName)
            try deb.write(to: dest)
            packedURL = dest
            status = "已生成：管理文件/\(fileName)（\(deb.count) 字节）"
        } catch { status = error.localizedDescription }
    }
}

// MARK: - 管理文件

struct FilesView: View {
    @State private var refresh = 0
    @State private var search = ""
    @State private var showingSettings = false
    @State private var showingImporter = false
    @State private var editMode: EditMode = .inactive
    @State private var selection = Set<String>()
    @State private var status: String?

    var files: [URL] {
        let dirs = [FileStore.downloadsDir, FileStore.repackedDir]
        let all = dirs.flatMap { FileStore.list($0) }
        return all.filter {
            search.isEmpty || $0.lastPathComponent.lowercased().contains(search.lowercased())
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    var body: some View {
        NavigationStack {
            Group {
                if files.isEmpty {
                    List {
                        Text("还没有文件。").foregroundStyle(.secondary)
                    }
                } else {
                    List(selection: $selection) {
                        ForEach(files, id: \.path) { url in
                            HStack(spacing: 12) {
                                Image(systemName: url.pathExtension == "deb"
                                      ? "shippingbox.fill" : "doc.fill")
                                    .foregroundStyle(.blue)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(url.lastPathComponent).lineLimit(1)
                                    Text(FileStore.sizeText(url))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Menu {
                                    ShareLink(item: url) {
                                        Label("分享", systemImage: "square.and.arrow.up")
                                    }
                                    if url.pathExtension == "deb" {
                                        Button { unpackToProject(url) } label: {
                                            Label("解压为项目", systemImage: "archivebox")
                                        }
                                        Button { Task { await upload(url) } } label: {
                                            Label("上传到我的源", systemImage: "icloud.and.arrow.up")
                                        }
                                    }
                                    Button(role: .destructive) {
                                        try? FileManager.default.removeItem(at: url)
                                        refresh += 1
                                    } label: { Label("删除", systemImage: "trash") }
                                } label: {
                                    Image(systemName: "ellipsis.circle").foregroundStyle(.blue)
                                }
                            }
                            .tag(url.path)
                            .swipeActions {
                                Button(role: .destructive) {
                                    try? FileManager.default.removeItem(at: url)
                                    refresh += 1
                                } label: { Label("删除", systemImage: "trash") }
                            }
                        }
                    }
                    .environment(\.editMode, $editMode)
                }
            }
            .navigationTitle("管理文件")
            .searchable(text: $search, prompt: "搜索文件")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showingSettings = true } label: {
                        Image(systemName: "gearshape.fill")
                    }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    if editMode == .active {
                        Button("删除所选", role: .destructive) {
                            for path in selection {
                                try? FileManager.default.removeItem(atPath: path)
                            }
                            selection = []; editMode = .inactive; refresh += 1
                        }
                    } else {
                        EllipsisMenu {
                            Button { showingImporter = true } label: {
                                Label("导入文件", systemImage: "plus.circle")
                            }
                            Button { editMode = .active } label: {
                                Label("批量编辑", systemImage: "pencil.and.list.clipboard")
                            }
                            Button(role: .destructive) { clearCache() } label: {
                                Label("清理缓存", systemImage: "trash")
                            }
                        }
                    }
                }
            }
            .sheet(isPresented: $showingSettings) { SettingsView() }
            .fileImporter(isPresented: $showingImporter,
                          allowedContentTypes: [.data],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    for url in urls { importFile(url) }
                    refresh += 1
                }
            }
            .alert("提示", isPresented: Binding(
                get: { status != nil }, set: { if !$0 { status = nil } })) {
                Button("确定", role: .cancel) {}
            } message: { Text(status ?? "") }
            .id(refresh)
            .onAppear { refresh += 1 }
        }
    }

    func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            try FileManager.default.createDirectory(
                at: FileStore.downloadsDir, withIntermediateDirectories: true)
            let dest = FileStore.downloadsDir.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.copyItem(at: url, to: dest)
            if dest.pathExtension == "deb" { unpackToProject(dest, silent: true) }
        } catch { status = error.localizedDescription }
    }

    func unpackToProject(_ url: URL, silent: Bool = false) {
        do {
            let data = try Data(contentsOf: url)
            let unpacked = try DebArchive.unpack(data)
            let name = url.deletingPathExtension().lastPathComponent
            let root = FileStore.extractedDir.appendingPathComponent(name, isDirectory: true)
            try? FileManager.default.removeItem(at: root)
            try FileStore.extract(unpacked.control, to: root.appendingPathComponent("DEBIAN"))
            try FileStore.extract(unpacked.data, to: root)
            if !silent { status = "已解压为项目：\(name)，在 Debs 页查看" }
        } catch { status = error.localizedDescription }
    }

    func upload(_ url: URL) async {
        do {
            let path = try await GitHubUploader.upload(file: url)
            status = "已上传到 \(AppSettings.ghUser)/\(AppSettings.ghRepo)/\(path)"
        } catch { status = error.localizedDescription }
    }

    func clearCache() {
        URLCache.shared.removeAllCachedResponses()
        let tmp = FileManager.default.temporaryDirectory
        for item in (try? FileManager.default.contentsOfDirectory(atPath: tmp.path)) ?? [] {
            try? FileManager.default.removeItem(at: tmp.appendingPathComponent(item))
        }
        status = "缓存已清理"
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) var dismiss
    @State private var nameByPlugin = AppSettings.nameByPlugin
    @State private var uploadDir = AppSettings.uploadDir
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("以插件名称命名下载文件", isOn: $nameByPlugin)
                        .onChange(of: nameByPlugin) { v in AppSettings.nameByPlugin = v }
                } header: { Text("下载设置") } footer: {
                    Text("开启后，下载的 .deb 文件将自动重命名为“插件名-版本号.deb”，方便识别。关闭则保留原始文件名。")
                }
                Section {
                    HStack {
                        Text("上传目录")
                        Spacer()
                        TextField("debs", text: $uploadDir)
                            .multilineTextAlignment(.trailing)
                            .autocapitalization(.none).disableAutocorrection(true)
                            .onChange(of: uploadDir) { v in AppSettings.uploadDir = v }
                    }
                } header: { Text("上传越狱源设置") } footer: {
                    Text("配置全局快捷上传越狱源时的目标文件夹。留空为根目录。")
                }
                Section("关于") {
                    HStack { Text("作者"); Spacer(); Text("樹小沢").foregroundStyle(.secondary) }
                    HStack { Text("版本号"); Spacer(); Text("1.1.4").foregroundStyle(.secondary) }
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 软件源 (AltStore source.json), separate from 越狱源

struct AppSourcesView: View {
    @EnvironmentObject var store: RepoStore
    @State private var search = ""
    @State private var showingAddChoice = false
    @State private var showingManual = false
    @State private var newURL = ""
    @State private var editMode: EditMode = .inactive
    @State private var allApps: [(AppSourceEntry, AltApp)] = []
    @State private var searchingAll = false

    var body: some View {
        NavigationStack {
            Group {
                if !search.isEmpty {
                    searchResults
                } else if store.appSources.isEmpty {
                    EmptyState(icon: "square.grid.2x2",
                               message: "请点击右上角的菜单添加软件源。")
                } else {
                    List {
                        ForEach(store.appSources) { source in
                            NavigationLink {
                                AppListView(source: source)
                            } label: {
                                HStack(spacing: 14) {
                                    AsyncImage(url: source.baseURL?.appendingPathComponent("CydiaIcon.png")) { image in
                                        image.resizable().scaledToFill()
                                    } placeholder: {
                                        ZStack {
                                            RoundedRectangle(cornerRadius: 12).fill(Color.blue.gradient)
                                            Image(systemName: "shippingbox.fill")
                                                .font(.title2).foregroundStyle(.white)
                                        }
                                    }
                                    .frame(width: 52, height: 52)
                                    .clipShape(RoundedRectangle(cornerRadius: 12))
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(source.displayName).font(.headline).lineLimit(1)
                                        Text(source.url).font(.caption)
                                            .foregroundStyle(.secondary).lineLimit(1)
                                    }
                                    Spacer()
                                }
                                .padding(.vertical, 10)
                            }
                        }
                        .onDelete { store.removeAppSources(at: $0) }
                    }
                    .environment(\.editMode, $editMode)
                }
            }
            .navigationTitle("软件源")
            .searchable(text: $search, prompt: "搜索所有软件源中的应用")
            .toolbar {
                EllipsisMenu {
                    Button { showingAddChoice = true } label: {
                        Label("添加软件源", systemImage: "plus.circle")
                    }
                    Button {
                        editMode = editMode == .active ? .inactive : .active
                    } label: { Label("编辑源列表", systemImage: "pencil.and.list.clipboard") }
                    ShareLink(item: store.appSources.map(\.url).joined(separator: "\n")) {
                        Label("分享全部源", systemImage: "square.and.arrow.up")
                    }
                }
            }
            .confirmationDialog("添加软件源", isPresented: $showingAddChoice,
                                titleVisibility: .visible) {
                Button("手动输入") { showingManual = true }
                Button("从剪贴板粘贴") {
                    if let text = UIPasteboard.general.string { store.addAppSource(text) }
                }
                Button("取消", role: .cancel) {}
            } message: { Text("选择一种添加方式。") }
            .alert("添加软件源", isPresented: $showingManual) {
                TextField("https://example.com/source.json", text: $newURL)
                    .autocapitalization(.none).disableAutocorrection(true)
                Button("添加") { store.addAppSource(newURL); newURL = "" }
                Button("取消", role: .cancel) { newURL = "" }
            }
            .onChange(of: search) { q in
                if !q.isEmpty && allApps.isEmpty { Task { await loadAll() } }
            }
        }
    }

    @ViewBuilder var searchResults: some View {
        let q = search.lowercased()
        let hits = allApps.filter {
            $0.1.name.lowercased().contains(q)
                || $0.1.bundleIdentifier.lowercased().contains(q)
                || $0.1.descriptionText.lowercased().contains(q)
        }
        if searchingAll {
            ProgressView("正在搜索所有软件源…").frame(maxHeight: .infinity)
        } else if hits.isEmpty {
            EmptyState(icon: "magnifyingglass", message: "没有找到匹配的应用。")
        } else {
            List(hits, id: \.1.id) { _, app in
                NavigationLink { AppDetailView(app: app) } label: { AppRow(app: app) }
            }
        }
    }

    func loadAll() async {
        searchingAll = true
        var result: [(AppSourceEntry, AltApp)] = []
        for source in store.appSources {
            guard let url = URL(string: source.url) else { continue }
            if let fetched = try? await AltStoreClient.fetch(url: url) {
                result += fetched.apps.map { (source, $0) }
            }
        }
        allApps = result
        searchingAll = false
    }
}

struct AppRow: View {
    let app: AltApp
    var body: some View {
        HStack(spacing: 12) {
            AsyncImage(url: URL(string: app.iconURL)) { image in
                image.resizable().scaledToFill()
            } placeholder: {
                Image(systemName: "app.fill").foregroundStyle(.secondary)
            }
            .frame(width: 44, height: 44)
            .clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 2) {
                Text(app.name).font(.headline).lineLimit(1)
                Text(app.subtitle.isEmpty ? app.developerName : app.subtitle)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(app.version).font(.caption).foregroundStyle(.blue)
            }
        }
    }
}

struct AppListView: View {
    @EnvironmentObject var store: RepoStore
    let source: AppSourceEntry
    @State private var apps: [AltApp] = []
    @State private var loading = true
    @State private var errorText = ""
    @State private var search = ""

    var body: some View {
        Group {
            if loading {
                ProgressView("正在加载…").frame(maxHeight: .infinity)
            } else if !errorText.isEmpty {
                EmptyState(icon: "exclamationmark.triangle", message: errorText)
            } else {
                List(filtered) { app in
                    NavigationLink { AppDetailView(app: app) } label: { AppRow(app: app) }
                }
            }
        }
        .navigationTitle(source.displayName)
        .searchable(text: $search, prompt: "搜索应用")
        .task { await load() }
        .refreshable { await load() }
    }

    var filtered: [AltApp] {
        guard !search.isEmpty else { return apps }
        let q = search.lowercased()
        return apps.filter {
            $0.name.lowercased().contains(q)
                || $0.bundleIdentifier.lowercased().contains(q)
                || $0.descriptionText.lowercased().contains(q)
        }
    }

    func load() async {
        loading = true
        errorText = ""
        guard let url = URL(string: source.url) else {
            errorText = "源地址无效"; loading = false; return
        }
        do {
            let fetched = try await AltStoreClient.fetch(url: url)
            apps = fetched.apps
            if !fetched.name.isEmpty { store.setAppSourceName(fetched.name, for: source.id) }
        } catch {
            errorText = error.localizedDescription
        }
        loading = false
    }
}

struct AppDetailView: View {
    let app: AltApp
    @StateObject private var downloader = FileDownloader()
    @State private var status = ""
    var downloading: Bool { downloader.isDownloading }

    var body: some View {
        List {
            Section {
                HStack(spacing: 14) {
                    AsyncImage(url: URL(string: app.iconURL)) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Image(systemName: "app.fill").foregroundStyle(.secondary)
                    }
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(app.name).font(.title3.bold())
                        Text(app.developerName).font(.subheadline).foregroundStyle(.secondary)
                        Text("版本 \(app.version)").font(.caption).foregroundStyle(.blue)
                    }
                }
            }
            if !app.descriptionText.isEmpty {
                Section("介绍") { Text(app.descriptionText).font(.subheadline) }
            }
            Section {
                Button {
                    Task { await download() }
                } label: {
                    if downloading {
                        HStack { ProgressView(); Text("正在下载…") }
                    } else {
                        Label("下载 IPA 到管理文件", systemImage: "arrow.down.circle")
                    }
                }
                .disabled(downloading)
                if downloading { DownloadProgressView(downloader: downloader) }
                if !status.isEmpty {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle(app.name)
        .navigationBarTitleDisplayMode(.inline)
    }

    func download() async {
        downloader.meta = DownloadMeta(name: app.name, bundleID: app.bundleIdentifier,
                                       version: app.version, iconURL: app.iconURL)
        status = ""
        do {
            let dest = try await AltStoreClient.downloadIPA(app, downloader: downloader)
            status = "已下载：管理文件/\(dest.lastPathComponent)"
        } catch let e as URLError where e.code == .cancelled {
            status = "已取消下载"
        } catch {
            status = error.localizedDescription
        }
    }
}
