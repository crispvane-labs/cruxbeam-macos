import CruxbeamCore
import SwiftUI

struct MonochromeButton: View {
    @Environment(\.colorScheme) private var colorScheme

    let title: String
    let isSelected: Bool
    var fullWidth: Bool = true
    let action: () -> Void

    private var backgroundColor: Color {
        if colorScheme == .dark {
            return isSelected ? .black : .white
        } else {
            return isSelected ? .white : .black
        }
    }

    private var foregroundColor: Color {
        if colorScheme == .dark {
            return isSelected ? .white : .black
        } else {
            return isSelected ? .black : .white
        }
    }

    private var borderColor: Color {
        colorScheme == .dark ? .white : .black
    }

    var body: some View {
        Button(action: action) {
            Text(ButtonLabelFormatter.format(title, isSelected: isSelected))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(foregroundColor)
                .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: 34)
                .padding(.horizontal, 12)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(backgroundColor)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(borderColor, lineWidth: 2)
                )
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}
