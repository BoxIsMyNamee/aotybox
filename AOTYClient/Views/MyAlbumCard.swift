import SwiftUI

/// Your box on an album page. Rated/reviewed: your score with its bar and your review.
/// Not yet: a score field with Rate, and an "Add a review" box with Post. Listen / Like / Save on top.
/// Everything uses AOTY's own button requests with your signed-in session.
struct MyAlbumCard: View {
    @State var box: MyAlbumBox
    let slug: String?
    var album: ShareAlbum? = nil
    @AppStorage("profileUsername") private var myUsername = ""
    @AppStorage(Theme.key) private var accentHex = Theme.defaultHex
    private var accent: Color { Color(hex: accentHex) }
    @State private var scoreText = ""
    @State private var reviewText = ""
    @State private var busy: String?          // which action is running
    @State private var error: String?
    @State private var expanded = false
    @State private var editing = false
    @State private var editingScore = false
    @State private var draftSaved = false
    @State private var draftTick: Task<Void, Never>?
    @State private var loadingFull = false

    /// Your review's page on AOTY: /user/<you>/album/<album>/
    private var reviewPage: String? { box.reviewURL ?? box.userSlug.flatMap { u in slug.map { "/user/\(u)/album/\($0)/" } } }

    private var shareData: ShareCardData? {
        guard let album, let r = box.review, !r.isEmpty else { return nil }
        return ShareCardData(title: album.title, artist: album.artist, cover: album.cover, score: box.rating,
                             text: r, author: box.name ?? myUsername, authorColor: box.nameColor,
                             avatar: box.avatar.flatMap(URL.init(string:)),
                             fullURL: isCut ? reviewPage : nil,
                             pageURL: reviewPage.flatMap { URL(string: $0, relativeTo: URL(string: "https://www.albumoftheyear.org"))?.absoluteURL })
    }

    // MARK: Drafts — what you've typed is kept (even after closing the app) until you post, save or cancel.
    private var draftKey: String { "draft.\(editing ? "edit." : "")\(id)" }
    private func saveDraft() {
        guard !id.isEmpty else { return }
        let t = reviewText
        // An unchanged edit isn't a draft (otherwise the page would reopen in edit mode for nothing).
        if t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || (editing && t == box.review) {
            UserDefaults.standard.removeObject(forKey: draftKey)
        }
        else {
            UserDefaults.standard.set(t, forKey: draftKey)
            // Little "Draft saved" check, shown once you pause typing.
            draftTick?.cancel()
            draftSaved = false
            draftTick = Task {
                try? await Task.sleep(for: .milliseconds(700))
                guard !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { draftSaved = true }
            }
        }
    }
    private func clearDrafts() {
        UserDefaults.standard.removeObject(forKey: "draft.\(id)")
        UserDefaults.standard.removeObject(forKey: "draft.edit.\(id)")
    }
    private func restoreDraft() {
        guard !id.isEmpty, reviewText.isEmpty else { return }
        if let r = box.review, !r.isEmpty {
            // You were editing your review when you left: pick up where you were.
            if let d = UserDefaults.standard.string(forKey: "draft.edit.\(id)") {
                scoreText = box.rating.map { String(Int($0.rounded())) } ?? ""
                instantly { editing = true; reviewText = d }
            }
        } else if let d = UserDefaults.standard.string(forKey: "draft.\(id)") {
            reviewText = d
        }
    }

    /// Copy what you've typed into Notes and jump there to proofread it.
    private func proofIt() {
        let t = reviewText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        saveDraft()
        focus = nil
        UserDefaults.standard.set(t, forKey: "notesText")
        // Fill Notes' album field too, so the track-name check knows the tracklist.
        if let album {
            UserDefaults.standard.set("\(album.artist) \(album.title)", forKey: "notesAlbum")
            UserDefaults.standard.set(true, forKey: "notesAlbumCheck")
        }
        Haptic.impact(.light)
        NotificationCenter.default.post(name: .notesImported, object: nil)
        NotificationCenter.default.post(name: .openNotes, object: nil)
    }

    /// AOTY's album page cuts long reviews with "… read more".
    private static let moreRE = #"\s*(\.\.\.|…)?\s*read more\s*$"#
    private var isCut: Bool { box.review?.range(of: Self.moreRE, options: [.regularExpression, .caseInsensitive]) != nil }
    private var shownReview: String? {
        guard let r = box.review else { return nil }
        return isCut ? r.replacingOccurrences(of: Self.moreRE, with: "…", options: [.regularExpression, .caseInsensitive]) : r
    }

    /// Fetch the whole review from your review page. Returns false if it couldn't.
    @discardableResult private func loadFull() async -> Bool {
        guard isCut, let preview = box.review else { return true }
        let url = box.reviewURL ?? box.userSlug.flatMap { u in slug.map { "/user/\(u)/album/\($0)/" } }
        guard let url else { return false }
        loadingFull = true; defer { loadingFull = false }
        if let full = try? await AOTYAPI.shared.fullReview(url: url, preview: preview) {
            instantly { box.review = full }
            return true
        }
        return false
    }
    @FocusState private var focus: Field?
    private enum Field { case score, review }

    private var id: String {
        if let aid = box.albumID { return String(aid) }
        if let first = slug?.split(separator: "-").first, !first.isEmpty, first.allSatisfy(\.isNumber) { return String(first) }
        return ""
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Avatar(url: box.avatar.flatMap(URL.init(string:)), name: box.name ?? myUsername, size: 40)
                VStack(alignment: .leading, spacing: 6) {
                    Text(box.name ?? myUsername).font(.subheadline.weight(.semibold)).lineLimit(1)
                        .foregroundStyle(box.nameColor.map { Color(hex: $0) } ?? .primary)
                    scoreArea
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let review = shownReview, !review.isEmpty, !editing {
                VStack(alignment: .leading, spacing: 8) {
                    Text(linkified(review))
                        #if os(macOS)
                        .font(.system(size: 16))
                        .lineSpacing(4)
                        #else
                        .font(.body)
                        #endif
                        .foregroundStyle(.primary)
                        .lineLimit(expanded ? nil : 14)
                        .fixedSize(horizontal: false, vertical: true)
                        .transaction { $0.animation = nil }
                    if isCut {
                        Button { Task { if !(await loadFull()) { error = "Couldn't load the rest of your review." } } } label: {
                            HStack(spacing: 4) {
                                Text("Show more")
                                if loadingFull { ProgressView().controlSize(.mini) }
                                else { Image(systemName: "chevron.down").font(.caption2.weight(.bold)) }
                            }
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .font(.subheadline.weight(.semibold)).buttonStyle(.borderless)
                    } else if review.count > 700 {
                        Button { instantly { expanded.toggle() } } label: {
                            HStack(spacing: 4) {
                                Text(expanded ? "Show less" : "Show more")
                                Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption2.weight(.bold))
                            }
                            .font(.subheadline.weight(.semibold))
                            .padding(.vertical, 2)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                    }
                }
                #if os(macOS)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.platformTertiaryFill, in: RoundedRectangle(cornerRadius: 12))
                #else
                .padding(.top, 8)   // match the gap below it, above the Listen/Like/Save row
                #endif
            } else if editing || (box.canReview ?? true) {
                reviewComposer
            }

            // Quiet footer: Listen / Like / Save, and Edit when there's a review.
            if !editing {
                HStack(spacing: 14) {
                    actionButton("Listen", on: "Listened", icon: "headphones", flag: box.listened ?? false,
                                 add: "insertListened.php", remove: "deleteListened.php") { box.listened = $0 }
                    actionButton("Like", on: "Liked", icon: "heart", flag: box.liked ?? false,
                                 add: "insertAlbumLike.php", remove: "deleteAlbumLike.php") { box.liked = $0 }
                    actionButton("Save", on: "Saved", icon: "plus", flag: box.saved ?? false,
                                 add: "addSpinList.php", remove: "removeSpinList.php") { box.saved = $0 }
                    Spacer(minLength: 0)
                    if let review = box.review, !review.isEmpty {
                        Button {
                            Task {
                                // Never edit a cut-off copy: saving it would chop your review.
                                guard await loadFull(), let whole = box.review else {
                                    error = "Couldn't load your full review to edit. Try again."; return
                                }
                                reviewText = UserDefaults.standard.string(forKey: "draft.edit.\(id)") ?? whole
                                scoreText = box.rating.map { String(Int($0.rounded())) } ?? ""
                                error = nil
                                instantly { editing = true }
                                focus = .review
                            }
                        } label: {
                            Label("Edit", systemImage: "pencil").font(.subheadline.weight(.medium))
                                .lineLimit(1).fixedSize()
                                .foregroundStyle(.secondary)
                                #if os(macOS)
                                .padding(.horizontal, 12).padding(.vertical, 6)
                                .background(Color.platformTertiaryFill, in: Capsule())
                                #else
                                .padding(.vertical, 6)
                                #endif
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(loadingFull)
                    }
                }
                .padding(.top, 2)
            }

            if let error { Text(error).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task { await loadFull() }      // show your whole review, not AOTY's cut-off copy
        .onAppear { restoreDraft() }
        .onChange(of: reviewText) { saveDraft() }
        .reviewShareMenu(editing ? nil : shareData)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                if focus == .score {
                    Button("Rate") { Task { await rate() } }.bold()
                        .disabled(Int(scoreText).map { !(0...100).contains($0) } ?? true)
                }
                Button("Done") { focus = nil }
            }
        }
    }

    // MARK: Score

    @ViewBuilder private var scoreArea: some View {
        if let r = box.rating, !editing, !editingScore {
            Button {
                scoreText = String(Int(r.rounded()))
                error = nil
                withAnimation(.snappy(duration: 0.2)) { editingScore = true }
                focus = .score
            } label: {
                HStack(spacing: 8) {
                    Text(String(Int(r.rounded())))
                        .font(.system(.title3, design: .rounded).weight(.bold).monospacedDigit())
                        .foregroundStyle(.primary)
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(scoreColor(r)).frame(width: 44 * r / 100)
                    }
                    .frame(width: 44, height: 4)
                    Image(systemName: "pencil")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Edit score")
        } else {
            HStack(spacing: 8) {
                TextField("0–100", text: $scoreText)
                    .numberKeyboard()
                    .focused($focus, equals: .score)
                    .multilineTextAlignment(.center)
                    .font(.subheadline.monospacedDigit())
                    .frame(width: 64, height: 32)
                    .background(Color.platformTertiaryFill, in: RoundedRectangle(cornerRadius: 8))
                Button { Task { await rate() } } label: {
                    Group {
                        if busy == "rate" { ProgressView().controlSize(.mini) } else { Text(box.rating == nil ? "Rate" : "Save") }
                    }
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 54, height: 32)
                    .background(Color.platformTertiaryFill, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                .disabled(busy != nil || Int(scoreText).map { !(0...100).contains($0) } ?? true)
                if editingScore && !editing {
                    Button {
                        focus = nil; error = nil
                        withAnimation(.snappy(duration: 0.2)) { editingScore = false }
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 28, height: 32)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Cancel score edit")
                }
            }
        }
    }

    private func rate() async {
        guard let v = Int(scoreText), (0...100).contains(v) else { error = "Score must be 0–100."; return }
        guard !id.isEmpty else { error = "Couldn't find album ID. Try refreshing."; return }
        focus = nil; error = nil; busy = "rate"
        defer { busy = nil }
        if await AOTYAPI.shared.setRating(albumID: id, value: v, replacingExisting: box.rating != nil, slug: slug) != nil {
            Haptic.impact(.medium)
            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) {
                box.rating = Double(v)
                editingScore = false
            }
            forgetPage()
        } else {
            error = "AOTY didn't accept the rating. Try again."
        }
    }

    // MARK: Review

    private var reviewComposer: some View {
        VStack(alignment: .trailing, spacing: 10) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $reviewText)
                    .focused($focus, equals: .review)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(6)
                if reviewText.isEmpty {
                    Text("Add a review").font(.body).foregroundStyle(.tertiary)
                        .padding(.horizontal, 11).padding(.vertical, 14)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 90, maxHeight: 180)
            .background(Color.platformTertiaryFill, in: RoundedRectangle(cornerRadius: 12))

            HStack {
                Button { proofIt() } label: {
                    Text("Proof").bold()
                        .frame(width: 76, height: 34)
                        .background(Color.yellow.opacity(reviewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.35 : 1), in: Capsule())
                        .foregroundStyle(.black)
                }
                .buttonStyle(.plain)
                .disabled(reviewText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Proofread in Notes")
                if !reviewText.isEmpty && reviewText.trimmingCharacters(in: .whitespacesAndNewlines).count < 3 {
                    Text("At least 3 characters").font(.caption).foregroundStyle(.secondary)
                } else if draftSaved && !reviewText.isEmpty {
                    Label("Draft saved", systemImage: "checkmark")
                        .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .transition(.opacity)
                }
                Spacer(minLength: 0)
            if editing {
                Button("Cancel") {
                    focus = nil; error = nil
                    UserDefaults.standard.removeObject(forKey: "draft.edit.\(id)")
                    instantly { editing = false; reviewText = "" }
                }
                    .buttonStyle(.borderless).foregroundStyle(.secondary).padding(.trailing, 6)
            }
            Button { Task { if editing { await saveEdit() } else { await post() } } } label: {
                Group {
                    if busy == "post" { ProgressView().controlSize(.small).tint(.white) } else { Text(editing ? "Save" : "Post").bold() }
                }
                .frame(width: 76, height: 34)
                .background(reviewText.trimmingCharacters(in: .whitespacesAndNewlines).count >= 3 ? accent : Color.gray.opacity(0.4),
                            in: Capsule())
                .foregroundStyle(.white)
            }
            .buttonStyle(.plain)
            .disabled(busy != nil || reviewText.trimmingCharacters(in: .whitespacesAndNewlines).count < 3)
            }
        }
    }

    private func post() async {
        let text = reviewText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 3 else { return }
        focus = nil; error = nil; busy = "post"
        defer { busy = nil }
        let reply = await AOTYAPI.shared.albumAction("insertReview.php", ["albumID": id, "text": text])
        if let reply, !reply.contains("type=\"password\"") {   // a login form back means the session lapsed
            Haptic.impact(.medium)
            clearDrafts()
            instantly { box.review = text; reviewText = "" }
            forgetPage()
        } else {
            let said = reply.map { $0.replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines).prefix(120) } ?? ""
            error = "AOTY didn't accept the review" + (said.isEmpty ? "." : ": \(said)") + " Your text is still here."
        }
    }

    /// Edit mode's Save: re-rate if the score changed, then update the review text.
    private func saveEdit() async {
        let text = reviewText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.count >= 3 else { return }
        focus = nil; error = nil; busy = "post"
        defer { busy = nil }
        if let v = Int(scoreText), (0...100).contains(v), Double(v) != box.rating {
            guard await AOTYAPI.shared.setRating(albumID: id, value: v, replacingExisting: box.rating != nil, slug: slug) != nil else {
                error = "AOTY didn't accept the new score. Your text is still here."; return
            }
            box.rating = Double(v)
        }
        if text != box.review {
            guard await AOTYAPI.shared.updateReview(albumID: id, text: text) else {
                error = "AOTY didn't accept the edit. Your text is still here — try again."; return
            }
        }
        Haptic.impact(.medium)
        clearDrafts()
        instantly { box.review = text; reviewText = ""; editing = false }
        forgetPage()
    }

    // MARK: Listen / Like / Save

    private func actionButton(_ title: String, on: String, icon: String, flag: Bool,
                              add: String, remove: String, set: @escaping (Bool) -> Void) -> some View {
        Button {
            Task {
                let new = !flag
                set(new)                                   // optimistic
                Haptic.impact(.light)
                if await AOTYAPI.shared.albumAction(new ? add : remove, ["albumID": id]) == nil {
                    set(flag)
                    error = "Couldn't update \(title.lowercased()). Try again."
                } else { forgetPage() }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: flag ? (icon == "plus" ? "checkmark" : icon == "heart" ? "heart.fill" : icon) : icon)
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(flag ? accent : Color.secondary)
                    .contentTransition(.symbolEffect(.replace))
                Text(flag ? on : title)
                    #if os(macOS)
                    .font(.subheadline.weight(.medium))
                    #else
                    .font(.caption.weight(.medium))
                    #endif
                    .lineLimit(1).fixedSize()
                    .foregroundStyle(flag ? accent : Color.secondary)
            }
            #if os(macOS)
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(flag ? accent.opacity(0.16) : Color.platformTertiaryFill, in: Capsule())
            #else
            .padding(.vertical, 6)
            #endif
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(flag ? on : title)
    }

    /// Height changes inside a List row look smeary when animated (the old and new text cross-fade
    /// while the row resizes), so these swaps happen in one clean step.
    private func instantly(_ change: () -> Void) {
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t, change)
    }

    /// So the next visit shows the change instead of a saved copy.
    private func forgetPage() {
        Task {
            if let slug { await AOTYScraper.shared.forget("/album/\(slug).php") }
            let u = (box.userSlug?.isEmpty == false ? box.userSlug : nil) ?? (myUsername.isEmpty ? nil : myUsername)
            if let u {
                await AOTYScraper.shared.forget("/user/\(u)/")
                await AOTYScraper.shared.forget("/user/\(u)/ratings/")
            }
        }
    }
}
