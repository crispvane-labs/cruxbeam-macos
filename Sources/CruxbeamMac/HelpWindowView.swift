import CruxbeamCore
import SwiftUI

struct HelpWindowView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State var searchText: String = ""
    @State var selectedTopic: HelpTopic?

    init(initialTopic: HelpTopic? = nil) {
        _selectedTopic = State(initialValue: initialTopic)
    }

    private var windowBackground: Color {
        colorScheme == .dark ? .black : .white
    }

    private var textColor: Color {
        colorScheme == .dark ? .white : .black
    }

    private var matchingTopics: [HelpTopic] {
        HelpCatalog.search(searchText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Search Help")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(textColor)

            TextField("Search Help (AND, OR, NOT, \"phrase\")", text: $searchText)
                .textFieldStyle(.plain)
                .padding(8)
                .foregroundStyle(textColor)
                .background(windowBackground)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(textColor, lineWidth: 1.5)
                )

            if let topic = selectedTopic {
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        MonochromeButton(title: "Back to Help", isSelected: false, fullWidth: false) {
                            selectedTopic = nil
                        }
                        Text(topic.title)
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(textColor)
                        ForEach(topic.paragraphs, id: \.self) { para in
                            Text(para)
                                .font(.system(size: 13))
                                .foregroundStyle(textColor)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if matchingTopics.isEmpty {
                            Text("No matching Help topics found.")
                                .font(.system(size: 13))
                                .foregroundStyle(textColor)
                        } else {
                            ForEach(matchingTopics) { topic in
                                MonochromeButton(title: topic.title, isSelected: false) {
                                    selectedTopic = topic
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(20)
        .frame(minWidth: 420, idealWidth: 460, minHeight: 420)
        .background(windowBackground.ignoresSafeArea())
        .foregroundStyle(textColor)
    }
}
