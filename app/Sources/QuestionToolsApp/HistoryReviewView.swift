import AppKit
import QuestionToolsCore
import SwiftUI

struct HistoryReviewView: View {
    @ObservedObject var state: AppState

    private var selectedRecord: QuestionRecord? {
        if let id = state.selectedRecordId,
           let match = state.historyRecords.first(where: { $0.id == id })
        {
            return match
        }
        return state.latestRecord ?? state.historyRecords.first
    }

    var body: some View {
        HSplitView {
            sidebar
                .frame(minWidth: 250, idealWidth: 280, maxWidth: 360)

            detailPane
                .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var sidebar: some View {
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("搜索题干、答案或解析…", text: $state.historySearchQuery)
                        .textFieldStyle(.plain)
                    if !state.historySearchQuery.isEmpty {
                        Button {
                            state.historySearchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(7)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 8))

                HStack {
                    Toggle("仅看收藏", isOn: $state.favoritesOnly)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                    Spacer()
                    Menu("清理") {
                        Button("清空普通历史（保留收藏）") {
                            state.clearHistory(keepFavorites: true)
                        }
                        Button("清空全部历史", role: .destructive) {
                            state.clearHistory(keepFavorites: false)
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .font(.caption)
                    .fixedSize()
                }
            }
            .padding(10)

            Divider()

            if state.historyRecords.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .font(.largeTitle)
                        .foregroundStyle(.secondary)
                    Text("暂无解析记录")
                        .font(.headline)
                    Text("在任意学习窗口同一位置左键连点 3 次，\n或点击右上角「立即识别」开始。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding()
            } else {
                List(state.historyRecords, id: \.id, selection: $state.selectedRecordId) { record in
                    HistoryRowView(record: record)
                        .tag(record.id)
                        .contextMenu {
                            Button(record.isFavorite ? "取消收藏" : "收藏到错题本") {
                                state.toggleFavorite(record: record)
                            }
                            Divider()
                            Button("删除记录", role: .destructive) {
                                state.deleteRecord(record)
                            }
                        }
                }
                .listStyle(.inset)
            }
        }
    }

    @ViewBuilder
    private var detailPane: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let err = state.lastErrorMessage {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.red)
                        Text(err)
                            .font(.callout)
                            .foregroundStyle(.red)
                        Spacer()
                    }
                    .padding(10)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                }

                if let record = selectedRecord {
                    recordDetailContent(record)
                } else if !state.lastRecognizedText.isEmpty {
                    GroupBox("最近一次 OCR 原文（尚未完成 AI 解析）") {
                        Text(state.lastRecognizedText)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(6)
                    }
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "sparkles.rectangle.stack")
                            .font(.system(size: 42))
                            .foregroundStyle(.secondary)
                        Text("静默学习辅助已就绪")
                            .font(.title3.weight(.semibold))
                        Text("触发方式：在其他学习窗口同一位置「\(state.triggerConfig.button.displayName)连点 \(state.triggerConfig.requiredClicks) 次」。\n结果将直接重绘至 Dock 图标并同步到顶部菜单栏，点击 Dock / 菜单栏或网页右键菜单即可查看完整题目与解析。")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: 460)
                    }
                    .frame(maxWidth: .infinity, minHeight: 360)
                }
            }
            .padding(18)
        }
    }

    private func recordDetailContent(_ record: QuestionRecord) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 12) {
                Text(record.dockLabel)
                    .font(.system(size: 28, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(minWidth: 56, minHeight: 56)
                    .padding(.horizontal, 8)
                    .background(badgeColor(for: record), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(record.menuBarLabel)
                            .font(.title3.bold())
                        Text(record.questionType.displayName)
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.14), in: Capsule())
                        if record.fromCache {
                            Text("命中缓存")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.blue)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.blue.opacity(0.12), in: Capsule())
                        }
                    }

                    Text("\(formatDate(record.createdAtEpochMs))  ·  模型：\(record.modelUsed)\(record.sourceApp.map { "  ·  来源：\($0)" } ?? "")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button {
                    state.toggleFavorite(record: record)
                } label: {
                    Image(systemName: record.isFavorite ? "star.fill" : "star")
                        .foregroundStyle(record.isFavorite ? .yellow : .secondary)
                        .font(.title3)
                }
                .buttonStyle(.plain)
                .help(record.isFavorite ? "取消收藏" : "收藏到错题本")

                Button("复制解析") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(
                        "【答案】\(record.menuBarLabel)\n\n【题目】\n\(record.extractedQuestion)\n\n【解析】\n\(record.explanation)",
                        forType: .string
                    )
                }
            }

            GroupBox("详细解析与知识点") {
                Text(record.explanation)
                    .font(.body)
                    .lineSpacing(4)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
            }

            GroupBox("AI 整理题目") {
                Text(record.extractedQuestion)
                    .font(.callout)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
            }

            GroupBox("原始 OCR / DOM 完整文本") {
                Text(record.recognizedQuestion)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(6)
            }
        }
    }

    private func badgeColor(for record: QuestionRecord) -> Color {
        record.questionType == .shortAnswer ? .purple : .green
    }

    private func formatDate(_ epochMs: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(epochMs) / 1000.0)
        return Self.dateFormatter.string(from: date)
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        return f
    }()
}

private struct HistoryRowView: View {
    let record: QuestionRecord

    var body: some View {
        HStack(spacing: 10) {
            Text(record.dockLabel)
                .font(.system(size: 13, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .frame(minWidth: 34, minHeight: 28)
                .padding(.horizontal, 4)
                .background(record.questionType == .shortAnswer ? Color.purple : Color.green, in: RoundedRectangle(cornerRadius: 7))

            VStack(alignment: .leading, spacing: 3) {
                Text(record.extractedQuestion.replacingOccurrences(of: "\n", with: " "))
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)

                HStack(spacing: 6) {
                    Text(record.questionType.displayName)
                    if let source = record.sourceApp, !source.isEmpty {
                        Text("· \(source)")
                            .lineLimit(1)
                    }
                    Spacer()
                    if record.isFavorite {
                        Image(systemName: "star.fill")
                            .foregroundStyle(.yellow)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}
