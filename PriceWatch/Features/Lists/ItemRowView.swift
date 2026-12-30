//
//  ItemRowView.swift
//  PriceWatch
//
//  One item on a list: tick, picture, name, best shop and price.
//

import SwiftUI

struct ItemRowView: View {
    let item: ListItem
    let onToggle: () -> Void
    let onOpen: () -> Void

    @ObservedObject var repo = ShoppingListRepository.shared

    private var match: ItemMatch? { item.isChecked ? nil : repo.match(for: item) }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: onToggle) {
                Image(systemName: item.isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 25, weight: .regular))
                    .foregroundStyle(item.isChecked ? AnyShapeStyle(.tint) : AnyShapeStyle(Color.pwMuted.opacity(0.7)))
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 36, height: 52)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.isChecked ? "\(item.name) wieder öffnen" : "\(item.name) abhaken")

            Button(action: onOpen) {
                HStack(spacing: 12) {
                    if !item.isChecked { Thumbnail(path: match?.picture, symbol: repo.category(of: item).symbol, size: 42) }
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(item.name).font(.pw(17, .medium)).strikethrough(item.isChecked).lineLimit(2)
                            if let amount = item.amountLabel { Text(amount).font(.pw(14)).foregroundStyle(Color.pwMuted) }
                        }
                        .foregroundStyle(item.isChecked ? Color.pwMuted : Color.pwInk)
                        if let detail { Text(detail).font(.pw(14)).foregroundStyle(Color.pwMuted).lineLimit(1) }
                    }
                    Spacer(minLength: 4)
                    price
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Öffnet Preise und Einstellungen")
        }
        .frame(minHeight: 56)
    }

    private var detail: String? {
        guard !item.isChecked else { return nil }
        guard let match else { return item.store.map(ChainBrand.name) }
        if match.isOffer, let validTo = match.validTo { return "\(match.shopName), bis \(germanDateString(sqlDate: validTo))" }
        return match.shopName
    }

    @ViewBuilder
    private var price: some View {
        if !item.isChecked, let cost = repo.cost(of: item) {
            VStack(alignment: .trailing, spacing: 1) {
                PriceText(cents: cost, size: 18).foregroundStyle(Color.pwInk)
                if let percent = match?.discountPercent {
                    Text("−\(percent) %").font(.pw(14, .semibold)).foregroundStyle(Color.pwDown).monospacedDigit()
                } else if match?.isOffer == true {
                    Text("Angebot").font(.pw(13, .semibold)).foregroundStyle(Color.pwDown)
                }
            }
            .fixedSize()
        }
    }
}
