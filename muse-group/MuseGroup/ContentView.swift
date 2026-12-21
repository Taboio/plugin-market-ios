import SwiftUI

/// 服务器地址处理：没写协议时自动补 https://，只认 http/https。
enum ServerURL {
    static func normalized(_ raw: String) -> URL? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            text = "https://" + text
        }
        guard let url = URL(string: text),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty,
              host == "localhost" || host.contains(".")
        else { return nil }
        return url
    }
}

struct ContentView: View {
    @AppStorage("serverURL") private var serverURLString = ""
    @State private var showSettings = false
    @State private var reloadToken = 0
    @State private var isLoading = false
    @State private var loadError: String?

    var body: some View {
        Group {
            if let url = ServerURL.normalized(serverURLString) {
                ZStack(alignment: .topTrailing) {
                    WebView(url: url,
                            reloadToken: reloadToken,
                            isLoading: $isLoading,
                            loadError: $loadError)
                        .ignoresSafeArea(.keyboard, edges: .bottom)

                    if isLoading {
                        ProgressView()
                            .controlSize(.small)
                            .padding(8)
                            .background(.black.opacity(0.25), in: Circle())
                            .tint(.white)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .padding(.top, 6)
                            .padding(.leading, 10)
                    }

                    // 右上角小齿轮：改服务器地址入口，小而半透明，不挡网页内容。
                    Button {
                        showSettings = true
                    } label: {
                        Image(systemName: "gearshape.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 30, height: 30)
                            .background(.black.opacity(0.28), in: Circle())
                    }
                    .accessibilityLabel("设置")
                    .padding(.top, 6)
                    .padding(.trailing, 10)

                    if let loadError {
                        errorCard(message: loadError)
                    }
                }
            } else {
                SetupView(initial: serverURLString) { saved in
                    serverURLString = saved
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(
                current: serverURLString,
                onSave: { saved in
                    serverURLString = saved
                    loadError = nil
                    reloadToken += 1
                    showSettings = false
                },
                onReload: {
                    loadError = nil
                    reloadToken += 1
                    showSettings = false
                },
                onClear: {
                    serverURLString = ""
                    loadError = nil
                    showSettings = false
                }
            )
        }
    }

    private func errorCard(message: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: "wifi.exclamationmark")
                .font(.system(size: 34))
                .foregroundStyle(.secondary)
            Text("打不开群聊服务器")
                .font(.headline)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("修改地址") { showSettings = true }
                    .buttonStyle(.bordered)
                Button("重新加载") {
                    loadError = nil
                    reloadToken += 1
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.15))
    }
}

/// 首次打开填服务器地址。
struct SetupView: View {
    let initial: String
    let onSave: (String) -> Void

    @State private var text = ""
    @State private var errorText: String?
    @FocusState private var fieldFocused: Bool

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 48)

                ZStack {
                    RoundedRectangle(cornerRadius: 24)
                        .fill(LinearGradient(
                            colors: [Color(red: 0.04, green: 0.82, blue: 0.42),
                                     Color(red: 0.02, green: 0.68, blue: 0.34)],
                            startPoint: .top, endPoint: .bottom))
                        .frame(width: 92, height: 92)
                    Image(systemName: "message.fill")
                        .font(.system(size: 42))
                        .foregroundStyle(.white)
                }
                .shadow(color: .black.opacity(0.15), radius: 12, y: 6)

                VStack(spacing: 8) {
                    Text("叠号群聊")
                        .font(.largeTitle.bold())
                    Text("填一下群聊服务器地址，之后打开就直接进群聊。")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("服务器地址")
                        .font(.subheadline.weight(.semibold))
                    TextField("https://group.example.com", text: $text)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .submitLabel(.go)
                        .focused($fieldFocused)
                        .onSubmit(save)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 13)
                        .background(Color(.secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 12))
                    if let errorText {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }

                Button(action: save) {
                    Text("进入群聊")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)

                Text("地址只保存在这台手机上。登录令牌不用在这里填，打开网页后在网页里填。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)

                Spacer(minLength: 24)
            }
            .padding(.horizontal, 28)
        }
        .onAppear {
            if text.isEmpty { text = initial }
        }
    }

    private func save() {
        guard let url = ServerURL.normalized(text) else {
            errorText = "地址不对，检查一下再试，例如 https://group.example.com"
            return
        }
        errorText = nil
        fieldFocused = false
        onSave(url.absoluteString)
    }
}

/// 设置：改地址 / 刷新 / 清除。
struct SettingsView: View {
    let onSave: (String) -> Void
    let onReload: () -> Void
    let onClear: () -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var errorText: String?

    init(current: String,
         onSave: @escaping (String) -> Void,
         onReload: @escaping () -> Void,
         onClear: @escaping () -> Void) {
        self.onSave = onSave
        self.onReload = onReload
        self.onClear = onClear
        _text = State(initialValue: current)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("https://group.example.com", text: $text)
                        .keyboardType(.URL)
                        .textContentType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    if let errorText {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                } header: {
                    Text("服务器地址")
                } footer: {
                    Text("改完点「保存并打开」。登录令牌在网页里填，不用在这里填。")
                }

                Section {
                    Button("保存并打开") { save() }
                    Button("刷新网页") { onReload() }
                }

                Section {
                    Button("清除地址", role: .destructive) { onClear() }
                } footer: {
                    Text("清除后下次打开要重新填地址。网页里保存的登录状态不会被清掉。")
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func save() {
        guard let url = ServerURL.normalized(text) else {
            errorText = "地址不对，检查一下再试，例如 https://group.example.com"
            return
        }
        errorText = nil
        onSave(url.absoluteString)
    }
}
