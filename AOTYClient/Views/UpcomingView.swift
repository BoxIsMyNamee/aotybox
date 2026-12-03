import SwiftUI

/// Full Upcoming screen: Popular (Highly Anticipated) and All (collapsible by day).
struct UpcomingView: View {
    enum Tab: String, CaseIterable, Identifiable {
        case popular = "Popular", all = "All"
        var id: String { rawValue }
    }

    @State private var tab: Tab = .popular

    var body: some View {
        SlidingPager(items: Tab.allCases, selection: $tab) { t in
            switch t {
            case .popular: PopularUpcomingList()
            case .all: AllUpcomingList()
            }
        }
        .safeAreaInset(edge: .bottom) {
            GlassSegmented(selection: $tab, items: Tab.allCases.map { ($0, $0.rawValue) })
                .frame(maxWidth: 260)
                .padding(.bottom, 8)
        }
        .navigationTitle("Upcoming")
        .inlineNavTitle()
        #if os(macOS)
        .toolbar { MacSearchToolbarItem() }
        #endif
    }
}

#if os(macOS)
/// Embedded Upcoming feed for macOS Releases tab: defaults to Popular (Highly Anticipated)
/// with a top segmented toggle to switch to All (collapsible by day).
struct MacUpcomingFeedView: View {
    @State private var tab: UpcomingView.Tab = .popular
    @State private var loadedAll = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Picker("Upcoming", selection: $tab) {
                    ForEach(UpcomingView.Tab.allCases) { t in
                        Text(t.rawValue).tag(t)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(maxWidth: 240)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 10)
            .padding(.bottom, 6)

            ZStack {
                PopularUpcomingList()
                    .opacity(tab == .popular ? 1 : 0)
                    .allowsHitTesting(tab == .popular)

                if loadedAll || tab == .all {
                    AllUpcomingList()
                        .opacity(tab == .all ? 1 : 0)
                        .allowsHitTesting(tab == .all)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onChange(of: tab) {
            if tab == .all { loadedAll = true }
        }
    }
}
#endif

// MARK: - Popular (Highly Anticipated)

struct PopularUpcomingList: View {
    @ObservedObject private var genreStore = GenreStore.shared
    @State private var albums: [AlbumBlock] = []
    @State private var loading = false
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        #if os(macOS)
        ScrollView {
            if let error, albums.isEmpty {
                ErrorView(message: error) { await reload() }.padding(.top, 40)
            } else if albums.isEmpty && !loading && loaded {
                ContentUnavailableView("Nothing here yet", systemImage: "calendar", description: Text("Try refreshing in a moment."))
                    .padding(.top, 40)
            } else {
                LazyVGrid(columns: macAlbumGridColumns, spacing: 28) {
                    ForEach(albums) { album in
                        MacAlbumCard(
                            value: album,
                            artist: album.artist,
                            title: album.title,
                            cover: album.coverURL,
                            subtitle: album.releaseDate ?? genreStore.date(for: album.slug),
                            accentSubtitle: true,
                            genres: genreStore.label(for: album.slug)
                        )
                        .onAppear { genreStore.appeared(album.slug) }
                        .onDisappear { genreStore.disappeared(album.slug) }
                    }
                }
                .padding(.top, 12)
                .padding(.bottom, 24)
            }
            if loading { ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24) }
        }
        .macPagePadding()
        .refreshable { await refresh() }
        .task { if !loaded { await reload() } }
        .onReceive(NotificationCenter.default.publisher(for: .aotyReady)) { _ in
            if albums.isEmpty || error != nil { Task { await reload() } }
        }
        #else
        List {
            if let error, albums.isEmpty {
                ErrorView(message: error) { await reload() }
            } else if albums.isEmpty && !loading && loaded {
                ContentUnavailableView("Nothing here yet", systemImage: "calendar", description: Text("Pull to refresh."))
            }

            ForEach(albums) { album in
                NavRow(value: album, artist: album.artist, album: album.title, cover: album.coverURL) {
                    AlbumRow(
                        artist: album.artist,
                        title: album.title,
                        cover: album.coverURL,
                        subtitle: album.releaseDate ?? genreStore.date(for: album.slug),
                        coverSize: 72,
                        genres: genreStore.label(for: album.slug),
                        reserveLines: false
                    )
                }
                .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                .listRowSeparator(album == albums.first ? .hidden : .visible, edges: .top)
                .onAppear { genreStore.appeared(album.slug) }
                .onDisappear { genreStore.disappeared(album.slug) }
            }

            if loading {
                ProgressView().frame(maxWidth: .infinity).listRowSeparator(.hidden).listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .refreshable { await refresh() }
        .task { if !loaded { await reload() } }
        .onReceive(NotificationCenter.default.publisher(for: .aotyReady)) { _ in
            if albums.isEmpty || error != nil { Task { await reload() } }
        }
        #endif
    }

    private func reload() async {
        error = nil
        loading = true
        defer { loading = false; loaded = true }
        do {
            var seen = Set<String>()
            let list = try await AOTYAPI.shared.anticipated().filter { seen.insert($0.id).inserted }
            await ImageCache.shared.warm(list.prefix(8).map(\.coverURL), timeout: 0.6)
            albums = list
            Task { await ImageCache.shared.warm(list.dropFirst(8).map(\.coverURL), timeout: 20) }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
            albums = []
        }
    }

    private func refresh() async {
        AOTYScraper.shared.bypassCache()
        let started = Date()
        var seen = Set<String>()
        if let list = try? await AOTYAPI.shared.anticipated().filter({ seen.insert($0.id).inserted }), !list.isEmpty {
            await ImageCache.shared.warm(list.prefix(8).map(\.coverURL), timeout: 0.6)
            let wait = 0.5 - Date().timeIntervalSince(started)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { albums = list; error = nil }
        }
    }
}

// MARK: - All (Collapsible by Day)

private struct UpcomingDayGroup: Identifiable {
    let day: String
    let albums: [AlbumBlock]
    var id: String { day }
}

struct AllUpcomingList: View {
    @ObservedObject private var genreStore = GenreStore.shared
    @State private var albums: [AlbumBlock] = []
    @State private var expandedDays: Set<String> = []
    @State private var page = 1
    @State private var canLoadMore = true
    @State private var loading = false
    @State private var loaded = false
    @State private var error: String?

    private var dayGroups: [UpcomingDayGroup] {
        var order: [String] = []
        var map: [String: [AlbumBlock]] = [:]
        for album in albums {
            let key = Self.dayKey(for: album)
            if map[key] == nil { order.append(key) }
            map[key, default: []].append(album)
        }
        return order.map { UpcomingDayGroup(day: $0, albums: map[$0] ?? []) }
    }

    var body: some View {
        #if os(macOS)
        ScrollView {
            if let error, albums.isEmpty {
                ErrorView(message: error) { await reload() }.padding(.top, 40)
            } else if albums.isEmpty && !loading && loaded {
                ContentUnavailableView("Nothing here yet", systemImage: "calendar", description: Text("Try refreshing in a moment."))
                    .padding(.top, 40)
            } else {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(dayGroups) { group in
                        let isExpanded = expandedDays.contains(group.day)
                        VStack(alignment: .leading, spacing: 14) {
                            Button {
                                withAnimation(.snappy(duration: 0.22)) {
                                    if isExpanded { expandedDays.remove(group.day) }
                                    else { expandedDays.insert(group.day) }
                                }
                            } label: {
                                HStack(spacing: 10) {
                                    Text(group.day)
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    Spacer()
                                    Text(group.albums.count == 1 ? "1 release" : "\(group.albums.count) releases")
                                        .font(.subheadline.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.tertiary)
                                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 12)
                                .background(Color.platformSecondaryGroupedBackground, in: RoundedRectangle(cornerRadius: 12))
                                .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.white.opacity(0.08), lineWidth: 1))
                                .contentShape(RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                            .onAppear {
                                if group.day == dayGroups.last?.day {
                                    Task { await loadMore() }
                                }
                            }

                            if isExpanded {
                                LazyVGrid(columns: macAlbumGridColumns, spacing: 28) {
                                    ForEach(group.albums) { album in
                                        MacAlbumCard(
                                            value: album,
                                            artist: album.artist,
                                            title: album.title,
                                            cover: album.coverURL,
                                            subtitle: Self.formatLabel(for: album),
                                            accentSubtitle: true,
                                            genres: genreStore.label(for: album.slug),
                                            isSingle: album.mediaType?.lowercased().contains("single") ?? false
                                        )
                                        .onAppear { genreStore.appeared(album.slug) }
                                        .onDisappear { genreStore.disappeared(album.slug) }
                                    }
                                }
                                .padding(.horizontal, 4)
                                .padding(.bottom, 8)
                            }
                        }
                    }

                    if loading {
                        ProgressView().frame(maxWidth: .infinity).padding(.vertical, 24)
                    } else if canLoadMore && !albums.isEmpty {
                        Button {
                            Task { await loadMore() }
                        } label: {
                            Text("Load more days")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.tint)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 10)
                .padding(.bottom, 24)
            }
        }
        .macPagePadding()
        .refreshable { await refresh() }
        .task { if !loaded { await reload() } }
        .onReceive(NotificationCenter.default.publisher(for: .aotyReady)) { _ in
            if albums.isEmpty || error != nil { Task { await reload() } }
        }
        #else
        List {
            if let error, albums.isEmpty {
                ErrorView(message: error) { await reload() }
            } else if albums.isEmpty && !loading && loaded {
                ContentUnavailableView("Nothing here yet", systemImage: "calendar", description: Text("Pull to refresh."))
            }

            ForEach(dayGroups) { group in
                let isExpanded = expandedDays.contains(group.day)
                Button {
                    withAnimation(.snappy(duration: 0.22)) {
                        if isExpanded { expandedDays.remove(group.day) }
                        else { expandedDays.insert(group.day) }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Text(group.day)
                            .font(.headline)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(group.albums.count == 1 ? "1 release" : "\(group.albums.count) releases")
                            .font(.subheadline.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.tertiary)
                            .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    }
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onAppear {
                    if group.day == dayGroups.last?.day {
                        Task { await loadMore() }
                    }
                }

                if isExpanded {
                    ForEach(group.albums) { album in
                        NavRow(
                            value: album,
                            artist: album.artist,
                            album: album.title,
                            isSingle: album.mediaType?.lowercased().contains("single") ?? false,
                            cover: album.coverURL
                        ) {
                            AlbumRow(
                                artist: album.artist,
                                title: album.title,
                                cover: album.coverURL,
                                subtitle: Self.formatLabel(for: album),
                                coverSize: 72,
                                genres: genreStore.label(for: album.slug),
                                reserveLines: false
                            )
                        }
                        .listRowInsets(EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16))
                        .onAppear { genreStore.appeared(album.slug) }
                        .onDisappear { genreStore.disappeared(album.slug) }
                    }
                }
            }

            if loading {
                ProgressView()
                    .frame(maxWidth: .infinity)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            } else if canLoadMore && !albums.isEmpty {
                Button {
                    Task { await loadMore() }
                } label: {
                    Text("Load more days")
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.tint)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .refreshable { await refresh() }
        .task { if !loaded { await reload() } }
        .onReceive(NotificationCenter.default.publisher(for: .aotyReady)) { _ in
            if albums.isEmpty || error != nil { Task { await reload() } }
        }
        #endif
    }

    private func reload() async {
        page = 1
        canLoadMore = true
        error = nil
        loading = true
        defer { loading = false; loaded = true }
        do {
            var seen = Set<String>()
            let list = try await AOTYAPI.shared.upcoming(page: 1, singles: false).filter { seen.insert($0.id).inserted }
            albums = list
            Task { await ImageCache.shared.warm(list.prefix(12).map(\.coverURL), timeout: 10) }
        } catch is CancellationError {
        } catch {
            self.error = error.localizedDescription
            albums = []
        }
    }

    private func refresh() async {
        AOTYScraper.shared.bypassCache()
        let started = Date()
        var seen = Set<String>()
        if let list = try? await AOTYAPI.shared.upcoming(page: 1, singles: false).filter({ seen.insert($0.id).inserted }), !list.isEmpty {
            let wait = 0.5 - Date().timeIntervalSince(started)
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            var t = Transaction(); t.disablesAnimations = true
            withTransaction(t) { albums = list; page = 1; canLoadMore = true; error = nil }
        }
    }

    private func loadMore() async {
        guard !loading, canLoadMore else { return }
        loading = true
        defer { loading = false }
        do {
            let fresh = try await AOTYAPI.shared.upcoming(page: page + 1, singles: false)
                .filter { n in !albums.contains { $0.id == n.id } }
            if fresh.isEmpty {
                canLoadMore = false
            } else {
                albums += fresh
                page += 1
            }
        } catch {
            canLoadMore = false
            Task { try? await Task.sleep(for: .seconds(5)); canLoadMore = true }
        }
    }

    private static func dayKey(for album: AlbumBlock) -> String {
        guard let raw = album.releaseDate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return "TBA"
        }
        let day = raw.components(separatedBy: " • ").first?
            .components(separatedBy: " · ").first?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return day.isEmpty ? "TBA" : day
    }

    private static func formatLabel(for album: AlbumBlock) -> String? {
        if let raw = album.releaseDate {
            let parts = raw.components(separatedBy: " • ")
            if parts.count > 1 { return parts.dropFirst().joined(separator: " • ") }
            let alt = raw.components(separatedBy: " · ")
            if alt.count > 1 { return alt.dropFirst().joined(separator: " · ") }
        }
        return album.mediaType?.uppercased()
    }
}
