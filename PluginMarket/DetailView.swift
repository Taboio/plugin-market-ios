import SwiftUI

/// 技能详情完整内容：全文分块渲染（标题/列表/代码/引用）。
/// 中文系统优先显示预翻译中文全文（包内 details-zh.json / API 预翻译缓存），
/// 可切换看原文；无预翻译时显示原文（中文简介在详情上方），不弹任何系统翻译窗。
/// 非中文系统显示原文。
struct SkillDetailContent: View {
    var skill: Skill
    var store: Store
    var pal: Palette

    @State private var originalBlocks: [DetailBlock] = []
    @State private var zhBlocks: [DetailBlock] = []
    @State private var loading = true
    @State private var showZh = true

    private var hasZh: Bool { store.prefersChinese && !zhBlocks.isEmpty }
    private var displayBlocks: [DetailBlock] {
        hasZh && showZh ? zhBlocks : originalBlocks
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text(hasZh && showZh ? "完整功能（中文）" : "完整功能")
                    .font(.headline).foregroundStyle(pal.text)
                Spacer()
                if hasZh {
                    Button(showZh ? "看原文" : "看中文") { showZh.toggle() }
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
            } else if displayBlocks.isEmpty {
                Text(store.displayDescription(skill)).font(.body).foregroundStyle(pal.text)
            } else {
                if store.prefersChinese && !hasZh && !skill.zh.isEmpty {
                    Text("暂无中文全文，先看原文；上方是中文简介。")
                        .font(.caption).foregroundStyle(pal.sub)
                }
                ForEach(displayBlocks) { block in
                    blockView(block)
                }
            }
        }
        .task {
            // 包内/缓存预翻译先备好，中文系统直接显示中文全文
            if store.prefersChinese, let zh = store.detailsZh[skill.name], !zh.isEmpty {
                zhBlocks = DetailBlock.parse(zh)
            }
            let full = await store.detailText(for: skill)
            originalBlocks = DetailBlock.parse(full)
            loading = false
            // 无预翻译（多为新技能）：向 API 要中文全文，拿到自动切换，失败静默看原文
            if store.prefersChinese, zhBlocks.isEmpty,
               let zh = await store.fetchDetailZh(for: skill) {
                zhBlocks = DetailBlock.parse(zh)
            }
        }
    }

    @ViewBuilder
    private func blockView(_ block: DetailBlock) -> some View {
        switch block.kind {
        case .heading(let level):
            Text(block.text)
                .font(level <= 1 ? .title3.bold() : level == 2 ? .headline : .subheadline.bold())
                .foregroundStyle(pal.text)
                .padding(.top, level <= 2 ? 8 : 4)
                .textSelection(.enabled)
        case .bullet:
            HStack(alignment: .top, spacing: 8) {
                Circle().fill(pal.blue).frame(width: 6, height: 6).padding(.top, 7)
                Text(block.text).font(.body).foregroundStyle(pal.text)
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
                Text(block.text).font(.body).foregroundStyle(pal.sub)
                    .textSelection(.enabled)
            }
        case .paragraph:
            Text(block.text).font(.body).foregroundStyle(pal.text)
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
