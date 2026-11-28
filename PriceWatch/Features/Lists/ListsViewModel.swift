//
//  ListsViewModel.swift
//  PriceWatch
//

import Foundation
import Supabase

@MainActor
final class ListsViewModel: ObservableObject {
    @Published var lists: [ShoppingList] = []
    @Published var errorMessage: String?

    /// Incremented per reload; only the newest reload may publish its result,
    /// so a slow, older snapshot can't overwrite a newer one.
    private var loadGeneration = 0

    /// ID of the signed-in user (nil while signed out).
    var currentUserId: UUID? { supabase.auth.currentUser?.id }

    func isOwner(of list: ShoppingList) -> Bool {
        list.ownerId == currentUserId
    }

    /// Keeps the overview in sync for as long as the calling task runs
    /// (call it from the view's `.task`, which cancels on disappear).
    ///
    /// The realtime subscription is established *before* the initial snapshot
    /// so changes committed in between are not lost. The channel is removed
    /// when the task ends, including cancellation during setup.
    func run() async {
        // Unique topic per run, so a quick re-appearance never reuses a channel
        // that is still being torn down.
        let channel = supabase.realtimeV2.channel("shopping_lists_changes_\(UUID().uuidString)")
        let changes = channel.postgresChange(AnyAction.self, schema: "public", table: "shopping_lists")

        try? await channel.subscribeWithError()

        if !Task.isCancelled {
            await loadLists()
            for await _ in changes {
                await loadLists()
            }
        }

        // Unstructured so the cleanup isn't affected by our own cancellation.
        Task { await supabase.realtimeV2.removeChannel(channel) }
    }

    func loadLists() async {
        loadGeneration += 1
        let generation = loadGeneration
        do {
            let fetched: [ShoppingList] = try await supabase
                .from("shopping_lists")
                .select()
                .order("created_at")
                .execute()
                .value
            guard generation == loadGeneration else { return }
            lists = fetched
        } catch {
            guard generation == loadGeneration, !(error is CancellationError) else { return }
            errorMessage = error.localizedDescription
        }
    }

    /// Creates a list. Throws so the caller can keep its draft on failure.
    func createList(name: String, color: String, icon: String) async throws {
        let session = try await supabase.auth.session
        try await supabase
            .from("shopping_lists")
            .insert(NewShoppingList(ownerId: session.user.id, name: name, color: color, icon: icon))
            .execute()
        await loadLists()
    }

    /// Deletes a list. Only the owner may delete (enforced by RLS, which
    /// silently filters a non-owner's DELETE), so check up front and verify
    /// that a row was actually removed.
    func deleteList(_ list: ShoppingList) async {
        guard isOwner(of: list) else {
            errorMessage = "Nur der Besitzer kann diese Liste löschen."
            return
        }
        do {
            let deleted: [ShoppingList] = try await supabase
                .from("shopping_lists")
                .delete()
                .eq("id", value: list.id)
                .select()
                .execute()
                .value
            if deleted.isEmpty {
                errorMessage = "Die Liste konnte nicht gelöscht werden."
            }
            await loadLists()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
