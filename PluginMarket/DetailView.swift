import SwiftUI
import Translation

/// 技能详情完整内容：全文分块渲染（标题/列表/代码/引用），
/// 按手机系统语言用 iOS 系统翻译（Translation 框架，设备端、免费）翻成系统语言；
/// 系统中文显示中文，系统英文显示原文。每天新抓的技能同样走这条路。
struct SkillDetailContent: View {
    var skill: Skill
    var store: Store
    var pal: Palette

    @State private var originalBlocks: [DetailBlock] = []
    @State private var translatedBlocks: [String: String] = [:]
    @State private var loading = true
    @State private var showTranslated = true
    @State private var translationStatus = ""

    private var targetLanguageID: String {
        store.systemLanguage
    }
    private var needsTranslation: Bool {
        !targetLanguageID.lowercased().hasPrefix("en")
    }
    private var cacheKey: String { "detail:\(skill.name):\(targetLanguageID)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(needsTranslation && showTranslated ? "完整功能（已按系统语言翻译）" : "完整功能")
                    .font(.headline).foregroundStyle(pal.text)
                Spacer()
                if needsTranslation {
                    Button(showTranslated ? "看原文" : "看译文") { showTranslated.toggle() }
                        .font(.caption.weight(.bold)).foregroundStyle(pal.blue)
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(pal.getBg, in: Capsule())
                        .contentShape(Capsule())
                        .buttonStyle(PressStyle())
                }
            }
            if loading {
                HStack(spacing: 8) {
                    ProgressView()
                    Text("正在加载完整内容…").font(.subheadline).foregroundStyle(pal.sub)
                }
            } else if originalBlocks.isEmpty {
                Text(store.displayDescription(skill)).font(.body).foregroundStyle(pal.text)
            } else {
                if needsTranslation && showTranslated && translatedBlocks.isEmpty {
                    Text(translationStatus.isEmpty ? "正在按系统语言翻译，首次可能要下载语言包…" : translationStatus)
                        .font(.caption).foregroundStyle(pal.sub)
                }
                ForEach(originalBlocks) { block in
                    blockView(block)
                }
            }
            if #available(iOS 18.0, *), needsTranslation, !originalBlocks.isEmpty,
               translatedBlocks.isEmpty {
                DetailTranslator(blocks: originalBlocks,
                                 targetLanguageID: targetLanguageID) { result in
                    translatedBlocks = result
                    if result.isEmpty {
                        translationStatus = "系统翻译暂时不可用，先看原文；升级 iOS 18 以上可自动翻译。"
                    } else if let data = try? JSONEncoder().encode(result) {
                        UserDefaults.standard.set(data, forKey: cacheKey)
                    }
                }
                .frame(height: 1)
            }
        }
        .task {
            let full = await store.detailText(for: skill)
            originalBlocks = DetailBlock.parse(full)
            if let data = UserDefaults.standard.data(forKey: cacheKey),
               let cached = try? JSONDecoder().decode([String: String].self, from: data),
               !cached.isEmpty {
                translatedBlocks = cached
            }
            loading = false
        }
    }

    @ViewBuilder
    private func blockView(_ block: DetailBlock) -> some View {
        let text = (needsTranslation && showTranslated)
            ? (translatedBlocks[block.id] ?? block.text)
            : block.text
        switch block.kind {
        case .heading(let level):
            Text(text)
                .font(level <= 1 ? .title3.bold() : level == 2 ? .headline : .subheadline.bold())
                .foregroundStyle(pal.text)
                .padding(.top, level <= 2 ? 8 : 4)
                .textSelection(.enabled)
        case .bullet:
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(pal.blue).frame(width: 6, height: 6).padding(.top, 7)
                Text(text).font(.body).foregroundStyle(pal.text)
                    .textSelection(.enabled)
            }
        case .code:
            Text(block.text)
                .font(.system(.footnote, design: .monospaced))
                .foregroundStyle(pal.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(pal.getBg, in: RoundedRectangle(cornerRadius: 12))
                .textSelection(.enabled)
        case .quote:
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(pal.blue).frame(width: 4)
                Text(text).font(.body).foregroundStyle(pal.sub)
                    .textSelection(.enabled)
            }
        case .paragraph:
            Text(text).font(.body).foregroundStyle(pal.text)
                .textSelection(.enabled)
        }
    }
}

struct DetailBlock: Identifiable {
    enum Kind: Equatable {
        case heading(Int)
        case bullet
        case code
        case quote
        case paragraph
    }
    var id: String
    var kind: Kind
    var text: String
    var translatable: Bool {
        if case .code = kind { return false }
        return text.contains(where: { $0.isLetter })
    }

    /// 解析 SKILL.md：去掉 frontmatter，标题/列表/代码块/引用/段落分块，内容不截断
    static func parse(_ markdown: String) -> [DetailBlock] {
        var text = markdown
        if text.hasPrefix("---") {
            let parts = text.components(separatedBy: "\n---")
            if parts.count > 1 {
                text = parts.dropFirst().joined(separator: "\n---")
            }
        }
        var blocks: [DetailBlock] = []
        var paragraph: [String] = []
        var code: [String]? = nil
        func flushParagraph() {
            let joined = paragraph.joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            if !joined.isEmpty {
                blocks.append(DetailBlock(id: "b\(blocks.count)", kind: .paragraph,
                                          text: clean(joined)))
            }
            paragraph = []
        }
        func clean(_ s: String) -> String {
            var out = s
            out = out.replacingOccurrences(of: "**", with: "")
            out = out.replacingOccurrences(of: "__", with: "")
            out = out.replacingOccurrences(of: "`", with: "")
            // [文字](链接) 只留文字
            while let open = out.range(of: "]("),
                  let close = out.range(of: ")", range: open.upperBound..<out.endIndex),
                  let bracket = out.range(of: "[", options: .backwards,
                                          range: out.startIndex..<open.lowerBound) {
                let label = String(out[bracket.upperBound..<open.lowerBound])
                out.replaceSubrange(bracket.lowerBound..<close.upperBound, with: label)
            }
            return out.trimmingCharacters(in: .whitespaces)
        }
        for rawLine in text.components(separatedBy: "\n") {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if code != nil {
                    blocks.append(DetailBlock(id: "b\(blocks.count)", kind: .code,
                                              text: code!.joined(separator: "\n")))
                    code = nil
                } else {
                    flushParagraph()
                    code = []
                }
                continue
            }
            if code != nil { code!.append(rawLine); continue }
            if line.isEmpty { flushParagraph(); continue }
            if line.hasPrefix("#") {
                flushParagraph()
                let level = line.prefix(while: { $0 == "#" }).count
                let title = clean(String(line.dropFirst(level)))
                if !title.isEmpty {
                    blocks.append(DetailBlock(id: "b\(blocks.count)",
                                              kind: .heading(level), text: title))
                }
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flushParagraph()
                blocks.append(DetailBlock(id: "b\(blocks.count)", kind: .bullet,
                                          text: clean(String(line.dropFirst(2)))))
            } else if line.hasPrefix(">") {
                flushParagraph()
                blocks.append(DetailBlock(id: "b\(blocks.count)", kind: .quote,
                                          text: clean(String(line.dropFirst()))))
            } else if line.hasPrefix("|") {
                // 表格行转成一行文字，不丢内容
                flushParagraph()
                let cells = line.split(separator: "|")
                    .map { clean(String($0)) }
                    .filter { !$0.isEmpty && !$0.allSatisfy({ $0 == "-" || $0 == ":" }) }
                if !cells.isEmpty {
                    blocks.append(DetailBlock(id: "b\(blocks.count)", kind: .bullet,
                                              text: cells.joined(separator: "：")))
                }
            } else if let first = line.first, first.isNumber,
                      line.contains(". ") {
                flushParagraph()
                let body = line.split(separator: ".", maxSplits: 1).last.map(String.init) ?? line
                blocks.append(DetailBlock(id: "b\(blocks.count)", kind: .bullet,
                                          text: clean(body)))
            } else {
                paragraph.append(line)
            }
        }
        flushParagraph()
        if let code, !code.isEmpty {
            blocks.append(DetailBlock(id: "b\(blocks.count)", kind: .code,
                                      text: code.joined(separator: "\n")))
        }
        return blocks
    }
}

/// iOS 18+ 系统翻译：设备端批量翻译，目标语言 = 手机系统语言
@available(iOS 18.0, *)
struct DetailTranslator: View {
    var blocks: [DetailBlock]
    var targetLanguageID: String
    var onDone: ([String: String]) -> Void
    @State private var configuration: TranslationSession.Configuration?
    @State private var started = false

    var body: some View {
        Color.clear
            .translationTask(configuration) { session in
                guard configuration != nil else { return }
                let targets = blocks.filter(\.translatable)
                var result: [String: String] = [:]
                do {
                    // 分批翻译，避免单批过大
                    for chunkStart in stride(from: 0, to: targets.count, by: 40) {
                        let chunk = Array(targets[chunkStart..<min(chunkStart + 40, targets.count)])
                        let requests = chunk.map {
                            TranslationSession.Request(sourceText: $0.text,
                                                       clientIdentifier: $0.id)
                        }
                        for try await response in session.translate(batch: requests) {
                            if let id = response.clientIdentifier {
                                result[id] = response.targetText
                            }
                        }
                    }
                } catch {
                    // 翻译失败保留原文，onDone 空结果提示
                }
                let finalResult = result
                await MainActor.run { onDone(finalResult) }
            }
            .onAppear {
                guard !started else { return }
                started = true
                configuration = TranslationSession.Configuration(
                    source: Locale.Language(identifier: "en"),
                    target: Locale.Language(identifier: targetLanguageID))
            }
    }
}

/// 列表简介补翻译：中文系统下新抓技能 zh 为空时，设备端翻译并缓存
struct DescriptionTranslator: View {
    var skills: [Skill]
    var store: Store

    private var missing: [Skill] {
        skills.filter {
            $0.zh.isEmpty && store.translatedText["desc:\($0.name)"] == nil
        }
    }

    var body: some View {
        Group {
            if #available(iOS 18.0, *), store.prefersChinese, !missing.isEmpty {
                DetailTranslator(
                    blocks: missing.map {
                        DetailBlock(id: "desc:\($0.name)", kind: .paragraph,
                                    text: $0.description)
                    },
                    targetLanguageID: store.systemLanguage
                ) { result in
                    for (k, v) in result { store.translatedText[k] = v }
                }
                .frame(height: 1)
            }
        }
    }
}
