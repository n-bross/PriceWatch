//
//  ItemRowView.swift
//  PriceWatch
//
//  Shopping list item row featuring live GSA offer & price-drop badges.
//

import SwiftUI

struct ItemRowView: View {
    let item: ListItem
    let accentColor: Color
    var match: GSAShoppingItemMatch?
    let onToggle: () -> Void
    let onEdit: () -> Void
    let onTapDeals: () -> Void

    private var detailText: String? {
        if let quantity = item.quantity {
            return "\(quantity.formatted())\(item.unit.map { " \($0)" } ?? "")"
        }
        return item.unit
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: item.isChecked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 22))
                    .foregroundStyle(item.isChecked ? accentColor : Color.secondary.opacity(0.65))
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.name) abhaken")
            .accessibilityValue(item.isChecked ? "Erledigt" : "Offen")

            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(item.name)
                        .font(.body.weight(item.isChecked ? .regular : .medium))
                        .strikethrough(item.isChecked)
                        .foregroundStyle(item.isChecked ? .secondary : .primary)

                    if let detailText {
                        Text(detailText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if let match, !item.isChecked, match.hasHighlightableDeal {
                    Button(action: onTapDeals) {
                        dealBadge(for: match)
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer(minLength: 6)

            if let cents = item.priceCents {
                VStack(alignment: .trailing, spacing: 1) {
                    Text(euroString(cents: cents))
                        .font(.subheadline.weight(.medium).monospacedDigit())
                        .foregroundStyle(item.isChecked ? .secondary : .primary)
                        .strikethrough(shouldStrikeSavedPrice)
                    if let match, !item.isChecked, match.isCheaperThanTarget,
                       let better = match.headlinePriceCents {
                        Text(euroString(cents: better))
                            .font(.caption.weight(.bold).monospacedDigit())
                            .foregroundStyle(Color.pwEmerald)
                    }
                }
            }

            Button(action: onEdit) {
                Image(systemName: "slider.horizontal.3")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .padding(6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(item.name) bearbeiten")
        }
        .padding(.vertical, 4)
    }

    private var shouldStrikeSavedPrice: Bool {
        guard !item.isChecked, let match else { return false }
        return match.isCheaperThanTarget
    }

    @ViewBuilder
    private func dealBadge(for match: GSAShoppingItemMatch) -> some View {
        if let offer = match.bestOffer, let price = offer.bestPriceCents {
            let chain = ChainBrand.shortName(for: offer.chain, fallback: offer.chainName)
            HStack(spacing: 5) {
                Image(systemName: "tag.fill")
                    .font(.system(size: 9, weight: .bold))

                if let pct = offer.formattedDiscount {
                    Text(pct)
                        .font(.caption2.weight(.bold).monospacedDigit())
                }

                Text(shouldStrikeSavedPrice ? chain : "\(euroString(cents: price)) · \(chain)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .lineLimit(1)

                if let km = offer.location?.badgeText {
                    Text("· \(km)")
                        .font(.caption2.monospacedDigit())
                        .opacity(0.88)
                }

                if match.offers.count > 1 {
                    Text("+\(match.offers.count - 1)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .padding(.horizontal, 4)
                        .padding(.vertical, 1)
                        .background(.white.opacity(0.22), in: Capsule())
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.pwDeal, in: Capsule())
        } else if match.isCheaperThanTarget,
                  let listing = match.cheapestListing,
                  let price = listing.price?.priceCents {
            let chain = ChainBrand.shortName(for: listing.chain, fallback: listing.chainName)
            HStack(spacing: 5) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 10, weight: .bold))
                Text(shouldStrikeSavedPrice ? "Günstiger · \(chain)" : "Günstiger: \(euroString(cents: price)) · \(chain)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.pwEmerald, in: Capsule())
        }
    }
}
