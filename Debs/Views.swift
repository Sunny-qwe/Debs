import SwiftUI
import UniformTypeIdentifiers

// MARK: - 越狱源

struct SourcesView: View {
    @EnvironmentObject var store: RepoStore
    @State private var newURL = ""
    @State private var showingAdd = false

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.sources) { source in
                    NavigationLink {
                        PackageListView(source: source)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(source.displayName).font(.headline)
                            Text(source.url).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { store.remove(at: $0) }
            }
            .navigationTitle("越狱源")
            .toolbar {
                Button { showingAdd = true } label: { Image(systemName: "plus") }
            }
            .alert("添加越狱源", isPresented: $showingAdd) {
                TextField("https://example.com/", text: $newURL)
                    .autocapitalization(.none).disableAutocorrection(true)
                Button("添加") { store.add(newURL); newURL = "" }
                Button("取消", role: .cancel) { newURL = "" }
            } message: {
                Text("输入 APT 源地址，例如 https://wkkyy00.github.io/")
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

    var filtered: [APTPackage] {
        guard !search.isEmpty else { return packages }
        let q = search.lowercased()
        return packages.filter {
            $0.name.lowercased().contains(q) || $0.package.lowercased().contains(q)
                || $0.descriptionText.lowercased().contains(q)
        }
    }

    var body: some View {
        Group {
            if loading {
                ProgressView("加载插件列表…")
            } else if let errorText {
                VStack(spacing: 12) {
                    Text(errorText).foregroundStyle(.secondary)
                    Button("重试") { Task { await load() } }
                }.padding()
            } else {
                List(filtered) { pkg in
                    NavigationLink {
                        PackageDetailView(package: pkg, base: source.baseURL!)
                    } label: {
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
                .searchable(text: $search, prompt: "搜索插件")
            }
        }
        .navigationTitle(source.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    func load() async {
        guard let base = source.baseURL else { errorText = "源地址无效"; loading = false; return }
        loading = true; errorText = nil
        let release = await APTClient.fetchRelease(base: base)
        if let label = release["Label"] ?? release["Origin"] {
            let clean = label.trimmingCharacters(in: .whitespaces)
            if !clean.isEmpty { store.setLabel(clean, for: source.id) }
        }
        do {
            packages = try await APTClient.fetchPackages(base: base)
        } catch {
            errorText = error.localizedDescription
        }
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
    @State private var downloading = false
    @State private var message: String?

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
                Button {
                    Task { await download() }
                } label: {
                    if downloading { ProgressView() }
                    else { Label("下载 .deb", systemImage: "arrow.down.circle.fill") }
                }
                .disabled(downloading || package.filename.isEmpty)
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
        downloading = true; message = nil
        do {
            let url = try await APTClient.download(package, base: base)
            message = "已下载到 管理文件/Downloads/\(url.lastPathComponent)"
        } catch {
            message = error.localizedDescription
        }
        downloading = false
    }
}

// MARK: - Debs 工具

struct DebToolView: View {
    @State private var showingImporter = false
    @State private var status: String?
    @State private var controlText = ""
    @State private var currentName: String?
    @State private var extractedRoot: URL?
    @State private var fileList: [String] = []

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { showingImporter = true } label: {
                        Label("导入 .deb 并解包", systemImage: "shippingbox")
                    }
                    if let currentName { Text("当前：\(currentName)").font(.caption) }
                    if let status { Text(status).font(.caption).foregroundStyle(.secondary) }
                }
                if extractedRoot != nil {
                    Section("control（可编辑）") {
                        TextEditor(text: $controlText)
                            .font(.system(.caption, design: .monospaced))
                            .frame(minHeight: 160)
                        Button { saveControl() } label: {
                            Label("保存 control", systemImage: "square.and.arrow.down")
                        }
                    }
                    Section("重新打包") {
                        Button { repack() } label: {
                            Label("打包为 .deb", systemImage: "archivebox")
                        }
                    }
                    Section("包内文件（\(fileList.count)）") {
                        ForEach(fileList, id: \.self) { Text($0).font(.caption) }
                    }
                }
            }
            .navigationTitle("Debs")
            .fileImporter(isPresented: $showingImporter,
                          allowedContentTypes: [UTType(filenameExtension: "deb") ?? .data]) { result in
                if case .success(let url) = result { unpack(url) }
            }
        }
    }

    func unpack(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let unpacked = try DebArchive.unpack(data)
            let name = url.deletingPathExtension().lastPathComponent
            let root = FileStore.extractedDir.appendingPathComponent(name, isDirectory: true)
            try? FileManager.default.removeItem(at: root)
            try FileStore.extract(unpacked.control, to: root.appendingPathComponent("DEBIAN"))
            try FileStore.extract(unpacked.data, to: root)
            extractedRoot = root
            currentName = url.lastPathComponent
            let controlURL = root.appendingPathComponent("DEBIAN/control")
            controlText = (try? String(contentsOf: controlURL, encoding: .utf8)) ?? ""
            fileList = (unpacked.control.map { "DEBIAN/" + $0.path }
                        + unpacked.data.map { $0.path }).sorted()
            status = "解包完成：\(unpacked.data.count) 个数据文件，已存到 管理文件/Extracted/\(name)"
        } catch {
            status = error.localizedDescription
        }
    }

    func saveControl() {
        guard let root = extractedRoot else { return }
        do {
            try controlText.write(to: root.appendingPathComponent("DEBIAN/control"),
                                  atomically: true, encoding: .utf8)
            status = "control 已保存"
        } catch { status = error.localizedDescription }
    }

    func repack() {
        guard let root = extractedRoot, let currentName else { return }
        saveControl()
        do {
            let control = FileStore.collectEntries(
                root: root.appendingPathComponent("DEBIAN"), prefix: "./")
            var data = FileStore.collectEntries(root: root, prefix: "./")
            data.removeAll { $0.path.hasPrefix("./DEBIAN") }
            let deb = try DebArchive.repack(control: control, data: data)
            try FileManager.default.createDirectory(
                at: FileStore.repackedDir, withIntermediateDirectories: true)
            let dest = FileStore.repackedDir.appendingPathComponent(currentName)
            try deb.write(to: dest)
            status = "已打包：管理文件/Repacked/\(currentName)（\(deb.count) 字节）"
        } catch { status = error.localizedDescription }
    }
}

// MARK: - 管理文件

struct FilesView: View {
    @State private var refresh = 0
    var body: some View {
        NavigationStack {
            List {
                section("Downloads（下载的插件）", FileStore.downloadsDir)
                section("Extracted（解包目录）", FileStore.extractedDir)
                section("Repacked（重新打包）", FileStore.repackedDir)
            }
            .navigationTitle("管理文件")
            .toolbar {
                Button { refresh += 1 } label: { Image(systemName: "arrow.clockwise") }
            }
            .id(refresh)
        }
    }

    @ViewBuilder func section(_ title: String, _ dir: URL) -> some View {
        let items = FileStore.list(dir)
        Section(title) {
            if items.isEmpty {
                Text("空").foregroundStyle(.secondary)
            } else {
                ForEach(items, id: \.path) { url in
                    HStack {
                        Image(systemName: url.hasDirectoryPath ? "folder.fill" : "doc.fill")
                            .foregroundStyle(.blue)
                        VStack(alignment: .leading) {
                            Text(url.lastPathComponent).lineLimit(1)
                            Text(FileStore.sizeText(url)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            try? FileManager.default.removeItem(at: url)
                            refresh += 1
                        } label: { Label("删除", systemImage: "trash") }
                    }
                }
            }
        }
    }
}
