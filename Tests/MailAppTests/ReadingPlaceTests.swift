import AppKit
import SwiftUI
import Testing
import WebKit

@testable import MailApp
@testable import MailCore

@MainActor
@Suite(.serialized)
struct ReadingPlaceTests {
    nonisolated static let wide = CGSize(width: 1220, height: 780)
    nonisolated static let narrow = CGSize(width: 910, height: 578)
    private static let changesWhileReplying: [MailCommand] = [
        .reply, .fold, .reply, .space(.personal), .space(.work), .zen, .zen,
    ]

    @Test(arguments: [false, true], [wide, narrow])
    func aReplyLeavesAShortMessageWhereItWas(reduceMotion: Bool, size: CGSize) async throws {
        let app = try await ReadingWindow(size: size, reduceMotion: reduceMotion)
        defer { app.close() }
        let subject = try #require(try app.subjectTop())
        let before = try app.text()
        for (step, key) in [("open", "r"), ("fold", "\u{1b}"), ("resume", "r")] {
            try app.press(key)
            for frame in 0..<25 {
                #expect(try app.subjectTop() == subject, "\(step), frame \(frame), offset \(app.offset)")
                try await app.nextFrame()
            }
            try await app.settle()
            #expect(app.offset == 0)
            #expect(try app.text() == before, "\(step)")
        }
    }

    @Test(arguments: [false, true], [wide, narrow])
    func theEndStaysInViewThroughAReply(reduceMotion: Bool, size: CGSize) async throws {
        let app = try await ReadingWindow(size: size, reduceMotion: reduceMotion, threads: [.long(markedLine: 59)])
        defer { app.close() }
        app.scroll(to: app.end)
        try #require(try app.markTop() != nil)
        let workspace = app.workspace
        let steps: [(String, () throws -> Void)] = [
            ("open", { try app.press("r") }), ("fold", { try app.press("\u{1b}") }),
            ("resume", { try app.press("r") }), ("enter Zen", { workspace.run(.zen) }),
            ("leave Zen", { workspace.run(.zen) }), ("Personal", { workspace.run(.space(.personal)) }),
            ("Work", { workspace.run(.space(.work)) }),
            ("write", { workspace.editor?.draft.body = "See you at ten." }), ("send", { workspace.send() }),
            ("undo", { workspace.run(.undoSend) }),
        ]
        for (step, act) in steps {
            try act()
            try await app.settle()
            guard workspace.space == .work, step != "send" else { continue }
            #expect(abs(app.offset - app.end) <= 1, "\(step), offset \(app.offset) of \(app.end)")
            #expect(try app.markTop() != nil, "\(step)")
        }
        let lastLine = try #require(try app.markTop())
        let room = try app.scroll.contentView.bounds.height - lastLine
        app.scroll(to: app.end - (room / 2).rounded())
        let place = try #require(try app.markTop())
        try #require(place > lastLine)
        for key in ["\u{1b}", "r"] {
            try app.press(key)
            try await app.settle()
            #expect(app.offset <= app.end)
        }
        #expect(try app.markTop() == place)
    }

    @Test func theLastLineReturnsEvenWhenAResizeStopsOnePointShort() async throws {
        let reader = try await ReadingWindow(size: Self.wide, threads: [.long(markedLine: 59)])
        defer { reader.close() }
        reader.scroll(to: reader.end - 24)
        let offset = reader.offset
        let line = try #require(try reader.markTop())
        for extra in [CGFloat(48), 25, 0] {
            reader.app.window.setContentSize(CGSize(width: Self.wide.width, height: Self.wide.height + extra))
            try await reader.settle()
            #expect(reader.offset == min(offset, reader.end))
        }
        #expect(try reader.markTop() == line)
    }

    @Test(arguments: [false, true], [wide, narrow])
    func aPlaceInTheMiddleSurvivesEveryChange(reduceMotion: Bool, size: CGSize) async throws {
        let app = try await ReadingWindow(size: size, reduceMotion: reduceMotion, threads: [.long(markedLine: 30)])
        defer { app.close() }
        let place = try app.bringMarkIntoView()
        let workspace = app.workspace
        let steps: [(String, () throws -> Void)] = [
            ("open", { try app.press("r") }), ("fold", { try app.press("\u{1b}") }),
            ("resume", { try app.press("r") }), ("enter Zen", { workspace.run(.zen) }),
            ("leave Zen", { workspace.run(.zen) }), ("Personal", { workspace.run(.space(.personal)) }),
            ("Work", { workspace.run(.space(.work)) }), ("fold again", { try app.press("\u{1b}") }),
            ("reply", { try app.press("r") }),
        ]
        for (step, act) in steps {
            try act()
            try await app.settle()
            guard workspace.space == .work else { continue }
            let top = try #require(try app.markTop(), "\(step), offset \(app.offset) of \(app.end)")
            #expect(abs(top - place) <= (workspace.zen ? 24 : 0.5), "\(step)")
        }
        workspace.editor?.draft.body = "See you at ten."
        workspace.send()
        try await app.settle()
        try #require(workspace.inbox.selected?.id == 2)
        #expect(app.offset == 0)
        workspace.run(.undoSend)
        try await app.settle()
        try #require(workspace.editor?.threadID == 1)
        #expect(try app.markTop() == place)
    }

    @Test func returningToASpaceNeverShowsAnotherPlaceFirst() async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 30)])
        defer { app.close() }
        let place = try app.bringMarkIntoView()
        app.workspace.run(.space(.personal))
        try await app.settle()
        app.workspace.run(.space(.work))
        for _ in 0..<5 {
            try await app.nextFrame()
            #expect(try app.markTop() == place)
        }
    }

    @Test func repliesKeepTheirHeightWhenSpacesShareAThreadNumber() async throws {
        let thread = MailThread.long(markedLine: 30, subject: "Paper samples for the gallery and the morning light")
        let app = try await ReadingWindow(size: Self.narrow, threads: [thread])
        defer { app.close() }
        let workspace = app.workspace
        workspace.categorize(thread: thread.id, as: "Travel")
        try await app.settle()
        workspace.run(.reply)
        try await app.settle()
        let reply = try app.reply
        for frames in [0, 1, 5] {
            workspace.run(.space(.personal))
            try #require(workspace.inbox.selected?.id == thread.id)
            for _ in 0..<frames { try await app.nextFrame() }
            workspace.run(.space(.work))
            try await app.settle()
            #expect(try app.reply == reply, "Returned after \(frames) frames")
        }
        workspace.select(2)
        try await app.nextFrame()
        workspace.select(thread.id)
        workspace.run(.reply)
        try await app.settle()
        #expect(try app.reply == reply)
    }

    @Test func scrollingAndSelectingAnotherConversationStartAfresh() async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 30)])
        defer { app.close() }
        _ = try app.bringMarkIntoView()
        app.workspace.run(.zen)
        try await app.settle()
        let chosen = app.offset - 400
        app.scroll(to: chosen)
        try await app.settle()
        #expect(app.offset == chosen)
        app.workspace.run(.zen)
        app.workspace.run(.space(.personal))
        try await app.settle()
        app.workspace.run(.space(.work))
        try await app.settle()
        #expect(app.offset > 0)
        #expect(try app.markTop() == nil)

        app.workspace.run(.next)
        try await app.settle()
        #expect(app.offset == 0)
        app.workspace.run(.previous)
        try await app.settle()
        #expect(app.offset == 0)
        app.workspace.run(.space(.personal))
        try await app.settle()
        app.workspace.run(.space(.work))
        try await app.settle()
        #expect(app.offset == 0)
    }

    @Test func aLiveScrollIsLeftAlone() async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 59)])
        defer { app.close() }
        app.scroll(to: app.end)
        let (scroll, offset) = (try app.scroll, app.offset)
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        try app.press("r")
        try await app.settle()
        #expect(app.offset == offset)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        try await app.settle()
        #expect(app.offset == offset)
    }

    @Test func anExpandedEarlierMessageKeepsItsPlace() async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 30, earlier: 12)])
        defer { app.close() }
        try app.expandAll()
        try await app.settle()
        let place = try app.bringMarkIntoView()
        for command in [MailCommand.reply, .fold, .zen, .zen, .space(.personal), .space(.work)] {
            app.workspace.run(command)
            try await app.settle { app.workspace.space == .personal || (try? app.markTop()) != nil }
            guard app.workspace.space == .work else { continue }
            #expect(try abs(#require(app.markTop()) - place) <= (app.workspace.zen ? 24 : 0.5), "\(command)")
        }
    }

    @Test(arguments: [wide, narrow])
    func aLongHTMLMessageKeepsItsPlace(size: CGSize) async throws {
        let app = try await ReadingWindow(size: size, threads: [.longHTML])
        defer { app.close() }
        try await app.settle { app.end > 3_000 }
        app.scroll(to: try await app.markTopFromPage() - 100)
        try #require(abs(try await app.markTopFromPage() - 100) < 1)
        let place = try await app.markTopInWindow()
        for command in Self.changesWhileReplying {
            let before = app.extent
            app.workspace.run(command)
            try await app.settle(after: command, from: before)
            guard app.workspace.space == .work else { continue }
            try await app.settle { app.end > 3_000 }
            let top = try await app.markTopInWindow()
            #expect(abs(top - place) <= 0.5, "\(command)")
        }
        app.scroll(to: app.end)
        for command in Self.changesWhileReplying {
            let before = app.extent
            app.workspace.run(command)
            try await app.settle(after: command, from: before)
            guard app.workspace.space == .work else { continue }
            try await app.settle { app.end > 3_000 }
            #expect(abs(app.offset - app.end) <= 1, "\(command), offset \(app.offset) of \(app.end)")
        }
    }

    @Test(arguments: [VerticalEdge?.none, .bottom])
    func aLightPageKeepsItsPlaceInTheDark(edge: VerticalEdge?) async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.lightHTML])
        defer { app.close() }
        app.app.window.appearance = NSAppearance(named: .aqua)
        try await app.settle { app.end > 3_000 }
        let end = app.end
        app.scroll(to: edge == .bottom ? end : try await app.markTopFromPage() - 100)
        let place = try await app.markTopInWindow()
        for (name, margins) in [(NSAppearance.Name.darkAqua, CGFloat(2)), (.aqua, 0), (.darkAqua, 2)] {
            app.app.window.appearance = NSAppearance(named: name)
            try await app.settle { app.end == end + margins * MailTheme(density: .comfortable).pageMargin }
            if edge == .bottom {
                #expect(abs(app.offset - app.end) <= 1)
            } else {
                #expect(try await abs(app.markTopInWindow() - place) <= 0.5, "\(name.rawValue)")
            }
        }
        let placeInTheDark = try await app.markTopInWindow()
        for command in Self.changesWhileReplying {
            let before = app.extent
            app.workspace.run(command)
            try await app.settle(after: command, from: before)
            guard app.workspace.space == .work else { continue }
            try await app.settle { app.end > 3_000 }
            if edge == .bottom {
                #expect(abs(app.offset - app.end) <= 1, "\(command)")
            } else {
                #expect(try await abs(app.markTopInWindow() - placeInTheDark) <= 0.5, "\(command)")
            }
        }
    }

    @Test(arguments: [false, true], [VerticalEdge?.none, .bottom])
    func aReplyBelowAWrappedSubjectStaysPutAcrossSpaces(html: Bool, edge: VerticalEdge?) async throws {
        let first = html ? MailThread.longHTML : .long(markedLine: 30)
        let wrapped = MailThread(
            id: 3, subject: "Paper samples for the gallery and the morning light", preview: "", unread: false,
            latest: first.latest)
        let app = try await ReadingWindow(size: Self.narrow, threads: [wrapped, first])
        defer { app.close() }
        let workspace = app.workspace
        let threadInBothSpaces = first.id
        try #require(workspace.personal.mail.inbox.selected?.id == threadInBothSpaces)
        workspace.categorize(thread: threadInBothSpaces, as: "Travel")
        try await app.settle { app.end > 3_000 }
        app.scroll(to: edge == .bottom ? app.end : (app.end / 2).rounded())
        workspace.run(.reply)
        try await app.settle()
        let (offset, viewport, reply) = try (app.offset, app.scroll.frame, app.reply)
        let returning = [MailCommand.space(.personal), .space(.work)]
        for command in [.fold, .reply] + returning + returning + [.zen, .zen] {
            let before = app.extent
            workspace.run(command)
            for frame in 0..<5 where command == .space(.work) {
                try await app.nextFrame()
                #expect(try app.reply == reply, "Frame \(frame)")
            }
            try await app.settle(after: command, from: before)
            guard workspace.space == .work, workspace.editor != nil, !workspace.zen else { continue }
            try await app.settle { app.end > 3_000 }
            #expect(try app.scroll.frame == viewport, "\(command)")
            #expect(try app.reply == reply, "\(command)")
            #expect(abs(app.offset - (edge == .bottom ? app.end : offset)) <= 1, "\(command)")
        }
    }

    @Test(arguments: [wide, narrow])
    func everyExpandedMessageComesBack(size: CGSize) async throws {
        let app = try await ReadingWindow(size: size, threads: [.long(markedLine: 59, earlier: 12)])
        defer { app.close() }
        try app.expandAll()
        try await app.settle()
        _ = try app.bringMarkIntoView()
        try await app.settle()
        let messageAndTheNext = try app.text()
        let workspace = app.workspace
        for command in [MailCommand.space(.personal), .space(.work), .reply, .space(.personal), .space(.work)] {
            workspace.run(command)
            try await app.settle { workspace.space == .personal || (try? app.markTop()) != nil }
            guard workspace.space == .work else { continue }
            #expect(try app.text() == messageAndTheNext, "\(command), offset \(app.offset) of \(app.end)")
        }
        workspace.editor?.draft.body = "See you at ten."
        workspace.send()
        try await app.settle()
        workspace.run(.undoSend)
        try await app.settle { (try? app.markTop()) != nil }
        #expect(try app.text() == messageAndTheNext, "Undo Send, offset \(app.offset) of \(app.end)")
    }

    @Test func messagesExpandedWithoutScrollingComeBack() async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 59, earlier: 12)])
        defer { app.close() }
        let collapsed = app.end
        try app.expandAll()
        try await app.settle()
        try #require(app.end > collapsed + 1_000)
        app.workspace.run(.space(.personal))
        try await app.settle()
        app.workspace.run(.space(.work))
        try await app.settle()
        #expect(app.offset == 0)
        #expect(app.end > collapsed + 1_000)
    }

    @Test(arguments: [[MailCommand.undo, .undoSend], [.undoSend, .undo]], [false, true])
    func bothUndoOrdersReturnToThePlace(commands: [MailCommand], focused: Bool) async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 30, earlier: 12)])
        defer { app.close() }
        let workspace = app.workspace
        if focused {
            for newer in 9...12 { workspace.session.mail.correctFocus(thread: 1, message: newer, include: false) }
        }
        try app.expandAll()
        try await app.settle()
        let place = try app.bringMarkIntoView()
        workspace.run(.reply)
        workspace.editor?.draft.body = "See you at ten."
        try await app.settle()
        workspace.send()
        try await app.settle()
        try #require(workspace.inbox.selected?.id == 2)
        for command in commands {
            workspace.run(command)
            try await app.settle { (try? app.markTop()) != nil }
            try #require(workspace.inbox.selected?.id == 1)
            #expect(try app.markTop() == place, "\(command), offset \(app.offset) of \(app.end)")
        }
        #expect(workspace.editor?.draft.body == "See you at ten.")
    }

    @Test func undoSendFromAllMailReturnsToThePlaceInFocus() async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 59, earlier: 12)])
        defer { app.close() }
        let workspace = app.workspace
        workspace.session.mail.correctFocus(thread: 1, message: 12, include: false)
        workspace.choose(.allMail)
        workspace.select(1)
        try await app.settle()
        try app.expandAll()
        try await app.settle()
        _ = try app.bringMarkIntoView()
        try await app.settle()
        let messageAndTheNext = try app.text()
        workspace.run(.reply)
        workspace.editor?.draft.body = "See you at ten."
        try await app.settle()
        workspace.send()
        workspace.select(2)
        try await app.settle()
        try #require(workspace.inbox.selected?.id == 2)
        workspace.run(.undoSend)
        try await app.settle()
        try #require(workspace.inbox.selected?.id == 1)
        #expect(try app.text() == messageAndTheNext, "Undo Send, offset \(app.offset) of \(app.end)")
        try #require(workspace.mailbox == .inbox)
        try #require(workspace.inbox.selected.map { workspace.session.mail.focusRow(for: $0).message.id } == 11)
        #expect(workspace.editor?.draft.body == "See you at ten.")
        for command in [MailCommand.fold, .space(.personal), .space(.work)] {
            workspace.run(command)
            try await app.settle()
            guard workspace.space == .work else { continue }
            #expect(try app.text() == messageAndTheNext, "\(command), offset \(app.offset) of \(app.end)")
        }
    }

    @Test(arguments: [wide, narrow])
    func replyingInZenKeepsScrolledTextAtTheSameWindowPosition(size: CGSize) async throws {
        let app = try await ReadingWindow(size: size, threads: [.longHTML])
        defer { app.close() }
        app.workspace.run(.zen)
        try await app.settle { app.end > 3_000 }
        app.scroll(to: try await app.markTopInWindow() - 160)
        try await app.settle()
        let place = try await app.markTopInWindow()
        try #require(abs(place - 160) < 1)
        for key in ["r", "\u{1b}", "r"] {
            try app.press(key)
            try await app.settle()
            try #require(app.workspace.zen && (app.workspace.editor != nil) == (key == "r"))
            let top = try await app.markTopInWindow()
            #expect(abs(top - place) <= 0.5, "Expected the line at \(place), found it at \(top)")
        }
    }

    @Test(arguments: [CGFloat(0), 3])
    func leavingZenKeepsTheFirstLineOfAParagraphAtTheTop(clipped: CGFloat) async throws {
        let paragraph = String(repeating: "The paper samples are ready for the gallery. ", count: 6)
        let text = ["Sample notes", ReadingWindow.mark + " " + paragraph, String(repeating: paragraph, count: 15)]
            .joined(separator: "\n\n")
        let thread = MailThread(
            id: 1, subject: "Paper", preview: "", unread: false,
            latest: MailMessage(
                id: 1, sender: "Ari", address: "ari@example.com", timestamp: "", body: .plain(text)))
        let app = try await ReadingWindow(size: Self.narrow, threads: [thread])
        defer { app.close() }
        app.workspace.run(.zen)
        try await app.settle()
        let top = try app.bringMarkIntoView()
        app.scroll(to: app.offset + top + clipped)
        try await app.settle()
        let visible = try #require(try app.markTop())
        try #require(visible <= 1)
        app.workspace.run(.zen)
        try await app.settle()
        #expect(try app.markTop() == visible)
        app.scroll(to: app.offset - 80)
        try await app.settle()
        let restored = try #require(try app.markTop())
        #expect(abs(restored - (80 - clipped)) <= 1)
    }

    @Test func aVisibleParagraphStaysPutIfItFitsAfterReflow() {
        let before = Landmarks(tops: [0, 200, 400], height: 500)
        let after = Landmarks(tops: [0, 100, 300], height: 400)
        func offset(_ top: CGFloat, depth: CGFloat = 100) -> CGFloat {
            before.follow(top / before.height, to: after, anchorDepth: depth) * after.height
        }
        #expect(offset(125) == 25)
        #expect(offset(125, depth: 50) == 62.5)
        #expect(offset(50, depth: 200) == 25)
        #expect(offset(200, depth: 250) == 100)
        #expect(offset(201, depth: 250) == 101)
        #expect(offset(450) == 350)
    }

    @Test func aHeadingStaysWhenSectionsTradeHeights() async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.responsiveHTML])
        defer { app.close() }
        try await app.settle { app.end > 3_000 }
        app.scroll(to: try await app.markTopFromPage() + 1)
        let end = app.end
        let height = try app.webPage.bounds.height
        for command in [MailCommand.zen, .zen, .zen] {
            let before = app.offset
            app.workspace.run(command)
            let shifted = before + (app.workspace.zen ? 1_200 : -1_200)
            try await app.settle {
                let top = try await app.markTopFromPage()
                return abs(app.offset - shifted) <= 1 && abs(top + 1) <= 1
            }
            #expect(app.end == end)
            #expect(try app.webPage.bounds.height == height)
            let top = try await app.markTopFromPage()
            #expect(abs(top + 1) <= 1, "Zen \(app.workspace.zen), offset \(app.offset)")
        }
    }

    @Test(arguments: [0, 1, 2, 3, 8])
    func scrollingOnArrivalContinuesFromThePlace(framesShown: Int) async throws {
        try await checkArrival(framesShown: framesShown, scrollBar: NSScroller.preferredScrollerStyle)
    }

    @Test func scrollingOnArrivalContinuesWithAlwaysVisibleScrollBars() async throws {
        try await checkArrival(framesShown: 0, scrollBar: .legacy)
    }

    private func checkArrival(framesShown: Int, scrollBar: NSScroller.Style) async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 30, earlier: 12)])
        defer { app.close() }
        try app.scroll.scrollerStyle = scrollBar
        try app.expandAll()
        try await app.settle()
        let place = try app.bringMarkIntoView()
        app.workspace.run(.space(.personal))
        try await app.settle()
        app.workspace.run(.space(.work))
        app.layOut()
        try app.scroll.scrollerStyle = scrollBar
        for frame in 0..<framesShown {
            try await app.nextFrame()
            #expect(try app.markTop() == place, "Frame \(frame), offset \(app.offset)")
        }
        for _ in 0..<8 {
            try app.wheel(5)
            try await app.nextFrame()
        }
        try await app.settle()
        let scrolled = place - (try #require(try app.markTop(), "Offset \(app.offset) of \(app.end)"))
        #expect(framesShown == 0 ? (30...40).contains(scrolled) : scrolled == 40)
    }

    @Test(arguments: [130, 364, 520] as [Int32])
    func earlierMessagesAreThereAfterReturning(tick: Int32) async throws {
        let thread = MailThread.long(markedLine: 59, earlier: 12, marking: [6, 8])
        let app = try await ReadingWindow(size: Self.narrow, threads: [thread])
        defer { app.close() }
        try app.expandAll()
        try await app.settle()
        _ = try app.bringMarkIntoView()
        let earlier = app.offset
        _ = try app.bringMarkIntoView(startingAt: earlier + app.scroll.bounds.height)
        try await app.settle()
        let later = app.offset
        let distance = Int32((later - earlier).rounded())
        try #require(distance > 6_000)
        let place = try #require(try app.markTop())
        func wheelToTheEarlierMark() async throws -> CGFloat {
            for remaining in stride(from: distance, to: 0, by: -Int(tick)) {
                try app.wheel(-min(tick, remaining))
                try await app.nextFrame()
            }
            try await app.settle()
            return try #require(try app.markTop(), "Offset \(app.offset) of \(app.end)")
        }
        let before = try await wheelToTheEarlierMark()
        app.scroll(to: later)
        try await app.settle()
        try #require(try app.markTop() == place)
        app.workspace.run(.space(.personal))
        try await app.settle()
        app.workspace.run(.space(.work))
        try await app.settle()
        #expect(try app.markTop() == place)
        #expect(try await abs(wheelToTheEarlierMark() - before) <= 1)
    }

    @Test(arguments: [1, 2, 8], [MailCommand.zen, .space(.work)])
    func aKeyOnArrivalScrollsAndStays(framesShown: Int, command: MailCommand) async throws {
        try await checkScroll(.long(markedLine: 30, earlier: 12), command: command, framesShown: framesShown)
    }

    @Test(arguments: [1, 2, 8])
    func aKeyInALongHistoryScrollsTheTextAsZenOpens(framesShown: Int) async throws {
        let thread = MailThread.long(markedLine: 30, earlier: 40, marking: [21])
        try await checkScroll(thread, command: .zen, framesShown: framesShown)
    }

    @Test(arguments: [1, 2, 8])
    func aKeyInAMixedHistoryScrollsTheTextAsZenOpens(framesShown: Int) async throws {
        let thread = MailThread.long(markedLine: 30, earlier: 40, marking: [21], htmlNote: 1)
        try await checkScroll(thread, command: .zen, framesShown: framesShown)
    }

    @Test func pagingAsZenOpensKeepsTheSameLineAfterClosing() async throws {
        let thread = MailThread.long(markedLine: 30, earlier: 40, marking: [21], htmlNote: 1)
        func afterPaging(immediately: Bool) async throws -> [SampledColor] {
            let app = try await ReadingWindow(size: Self.narrow, threads: [thread])
            defer { app.close() }
            try app.expandAll()
            try await app.settle()
            _ = try app.bringMarkIntoView()
            let height = try app.scroll.bounds.height
            app.scroll(to: app.offset - 3 * height)
            try await app.settle()
            app.workspace.run(.zen)
            app.layOut()
            if immediately { try await app.nextFrame() } else { try await app.settle() }
            try app.scrollWithKey(121)
            try await app.settle()
            let place = try #require(app.workspace.session.readingPlaces.saved.last?.place)
            #expect(place.message == 21 && place.gap == 0)
            app.workspace.run(.zen)
            try await app.settle()
            return try app.text()
        }
        let early = try await afterPaging(immediately: true)
        let late = try await afterPaging(immediately: false)
        let sameLine = early.elementsEqual(late)
        #expect(sameLine)
    }

    private func checkScroll(_ thread: MailThread, command: MailCommand, framesShown: Int) async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [thread])
        defer { app.close() }
        try app.expandAll()
        try await app.settle()
        if command != .zen { app.workspace.run(.zen) }
        try await app.settle()
        let original = try app.bringMarkIntoView()
        if command != .zen { app.workspace.run(.space(.personal)) }
        try await app.settle()
        app.workspace.run(command)
        app.layOut()
        for _ in 0..<framesShown { try await app.nextFrame() }
        let before = app.offset
        try app.scrollWithKey(125)
        #expect(app.offset == before + 40)
        try await app.settle()
        let settled = try #require(try app.markTop())
        #expect(abs(settled - (original - 40)) <= 1)
    }

    @Test func zenDuringTheEndOfAScrollKeepsThePlace() async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 30)])
        defer { app.close() }
        let start = try app.bringMarkIntoView()
        for _ in 0..<4 {
            try app.wheel(5)
            try await app.nextFrame()
        }
        let place = try #require(try app.markTop())
        try #require(place < start)
        app.workspace.run(.zen)
        try await app.settle()
        #expect(try app.markTop() != nil)
        app.workspace.run(.zen)
        try await app.settle()
        #expect(try app.markTop() == place)
    }

    @Test func zenFindsAMessageAmongManyExpandedOnes() async throws {
        let thread = MailThread.long(markedLine: 30, earlier: 40, marking: [21])
        let app = try await ReadingWindow(size: Self.narrow, threads: [thread])
        defer { app.close() }
        try app.expandAll()
        try await app.settle()
        let place = try app.bringMarkIntoView()
        for command in [MailCommand.zen, .zen, .zen, .zen] {
            app.workspace.run(command)
            try await app.settle { (try? app.markTop()) != nil }
            let top = try #require(try app.markTop())
            #expect(abs(top - place) <= (app.workspace.zen ? 24 : 0.5), "Zen \(app.workspace.zen)")
        }
    }

    @Test func messagesCanLeaveAfterReturning() async throws {
        let thread = MailThread.long(markedLine: 30, earlier: 12)
        let app = try await ReadingWindow(size: Self.narrow, threads: [thread])
        defer { app.close() }
        try app.expandAll()
        try await app.settle()
        _ = try app.bringMarkIntoView()
        app.workspace.run(.space(.personal))
        try await app.settle()
        app.workspace.run(.space(.work))
        try await app.settle()
        let end = app.end
        let shorter = MailThread(
            id: 1, subject: "Paper", preview: "", unread: false, earlier: Array(thread.messages.prefix(2)),
            latest: thread.latest)
        app.workspace.session.mail = AccountMail(space: .work, threads: [shorter])
        try await app.settle()
        try #require(app.workspace.inbox.selected?.messages.count == 3)
        #expect(app.end < end)
        #expect(app.offset <= app.end)
    }

    @Test func aPlaceChosenAfterReturningIsKept() async throws {
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 30, earlier: 12)])
        defer { app.close() }
        try app.expandAll()
        try await app.settle()
        let place = try app.bringMarkIntoView()
        app.workspace.run(.space(.personal))
        try await app.settle()
        app.workspace.run(.space(.work))
        try await app.settle()
        app.scroll(to: app.offset - 60)
        for command in [MailCommand.reply, .fold, .zen, .zen, .space(.personal), .space(.work)] {
            app.workspace.run(command)
            try await app.settle { app.workspace.space == .personal || (try? app.markTop()) != nil }
            guard app.workspace.space == .work, !app.workspace.zen else { continue }
            #expect(try app.markTop() == place + 60, "\(command)")
        }
    }

    @Test func theTopStaysAtTheTop() async throws {
        let subject = String(repeating: "Paper samples for the gallery ", count: 5)
        let app = try await ReadingWindow(size: Self.narrow, threads: [.long(markedLine: 30, subject: subject)])
        defer { app.close() }
        app.workspace.run(.zen)
        try await app.settle()
        app.scroll(to: 400)
        app.scroll(to: 0)
        for command in [MailCommand.zen, .reply, .fold, .space(.personal), .space(.work), .zen, .zen] {
            app.workspace.run(command)
            try await app.settle()
            #expect(app.offset == 0, "\(command)")
        }
    }

    @Test func onlyRecentPlacesAreKept() throws {
        func conversation(_ id: Int, latest: Int = 1, focusTarget: Int? = nil) -> ReadingPlaces.Conversation {
            ReadingPlaces.Conversation(thread: id, latest: latest, focusTarget: focusTarget)
        }
        let place = ReadingPlace(message: 1, offset: 50, in: CGRect(x: 0, y: 0, width: 100, height: 200))
        var places = ReadingPlaces()
        for id in 1...50 {
            places.save(.init(conversation: conversation(id), place: place, history: ThreadHistory()))
            places.save(.init(conversation: conversation(id), place: place, history: ThreadHistory()))
        }
        #expect(places.saved.map(\.conversation.thread) == Array(31...50))
        #expect(places.reopen(conversation(1), replying: true) == nil)
        #expect(places.reopen(conversation(50), replying: true)?.place == place)
        #expect(places.reopen(conversation(50), replying: false)?.place == place)
        #expect(places.reopen(conversation(50, focusTarget: 3), replying: true)?.place == place)
        #expect(places.reopen(conversation(50, focusTarget: 3), replying: false)?.place == place)
        #expect(places.reopen(conversation(50, focusTarget: 4), replying: false) == nil)
        #expect(places.reopen(conversation(48), replying: true)?.place == place)
        #expect(places.reopen(conversation(48, latest: 2), replying: true) == nil)
        #expect(places.reopen(conversation(49), replying: false) == nil)
        #expect(places.reopen(conversation(49), replying: true) == nil)
    }
}

extension MailThread {
    private static let sentence = "We can compare the paper samples in the gallery and hang them in the morning light. "

    private static func proseThenShortLines(markedLine: Int?) -> [String] {
        (0..<60).map { line in
            line == markedLine
                ? ReadingWindow.mark : "\(line). " + String(repeating: sentence, count: line < 30 ? 4 : 0)
        }
    }

    fileprivate static func long(
        markedLine: Int, earlier: Int = 0, marking: Set<Int> = [8], htmlNote: Int? = nil, subject: String = "Paper"
    ) -> MailThread {
        let messages = (0...earlier).map { id in
            let marked = earlier == 0 || marking.contains(id) ? markedLine : nil
            let body: MessageBody =
                if id == htmlNote { .html("<p>Note</p>") } else if marked != nil || id % 3 == 0 {
                    .plain(proseThenShortLines(markedLine: marked).joined(separator: "\n\n"))
                } else { .plain("Note") }
            return MailMessage(id: id, sender: "Ari", address: "ari@example.com", timestamp: "", body: body)
        }
        return MailThread(
            id: 1, subject: subject, preview: "", unread: false, earlier: messages.dropLast(),
            latest: messages[earlier])
    }

    fileprivate static var longHTML: MailThread { html() }

    fileprivate static var lightHTML: MailThread {
        html(before: "<div style=\"color: #111111\">Notes", after: "<div>Until Saturday</div></div>")
    }

    private static func html(before: String = "", after: String = "") -> MailThread {
        let body = proseThenShortLines(markedLine: 30).map { line in
            line == ReadingWindow.mark
                ? "<p id=\"mark\">Mark</p>" : "<p>\(line)</p>"
        }
        return MailThread(
            id: 1, subject: "Paper", preview: "", unread: false,
            latest: MailMessage(
                id: 1, sender: "Ari", address: "ari@example.com", timestamp: "",
                body: .html(before + body.joined() + after)))
    }
}

extension MailThread {
    fileprivate static var responsiveHTML: MailThread {
        let markup = """
            <style>
            .first { height: 1200px } .second { height: 2400px }
            @media (min-width: 600px) { .first { height: 2400px } .second { height: 1200px } }
            </style>
            <div class="first">First</div><h2 id="mark">Mark</h2><div class="second">Second</div>
            """
        return MailThread(
            id: 1, subject: "Paper", preview: "", unread: false,
            latest: MailMessage(
                id: 1, sender: "Ari", address: "ari@example.com", timestamp: "", body: .html(markup)))
    }
}

@MainActor
private final class ReadingWindow {
    nonisolated static let mark = String(repeating: "█", count: 12)
    private static let pageOverlap: CGFloat = 40
    private static let longestWebKitReflow = Duration.seconds(15)
    let app: TestWindow
    var workspace: Workspace { app.workspace }
    private let size: CGSize
    private var viewportTop: CGFloat { 49 + FocusRing.clearance }

    init(size: CGSize, reduceMotion: Bool = false, threads: [MailThread]? = nil) async throws {
        self.size = size
        let next = MailThread(
            id: 2, subject: "Next", preview: "", unread: false,
            latest: MailMessage(id: 1, sender: "Sam", address: "sam@example.com", timestamp: "", body: .plain("Hello")))
        app = TestWindow(
            workspace: threads.map { Workspace(threads: $0 + [next]) } ?? Workspace(), reduceMotion: reduceMotion,
            accessibility: true)
        app.window.setContentSize(size)
        try await settle()
    }

    func close() { app.close() }

    var scroll: NSScrollView {
        get throws {
            func scrolls(in view: NSView) -> [NSScrollView] {
                view.subviews.flatMap { ($0 as? NSScrollView).map { [$0] } ?? scrolls(in: $0) }
            }
            return try #require(
                scrolls(in: app.host).first { scroll in
                    let frame = app.host.convert(scroll.bounds, from: scroll)
                    return frame.minY == viewportTop && abs(frame.maxX - size.width) < 1
                })
        }
    }
    var offset: CGFloat { (try? scroll.contentView.bounds.minY) ?? -1 }
    var end: CGFloat {
        guard let clip = try? scroll.contentView else { return -1 }
        return clip.documentRect.height - clip.bounds.height
    }

    var reply: CGRect {
        get throws { app.frame(of: try #require(workspace.editor?.bodyView.enclosingScrollView)) }
    }

    func scroll(to offset: CGFloat) {
        guard let scroll = try? scroll else { return }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: offset))
        scroll.reflectScrolledClipView(scroll.contentView)
        layOut()
    }

    func scrollWithKey(_ code: UInt16) throws {
        let key = try #require(
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
                characters: "", charactersIgnoringModifiers: "", isARepeat: false, keyCode: code))
        #expect(try scroll.scrollsReader(with: key))
    }

    func wheel(_ distance: Int32) throws {
        let event = try #require(
            CGEvent(
                scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: -distance, wheel2: 0, wheel3: 0))
        try scroll.scrollWheel(with: try #require(NSEvent(cgEvent: event)))
    }

    func press(_ key: String) throws { try app.press(key, key == "r" ? 15 : 53, key == "r" ? .command : []) }

    func expandAll() throws {
        try scroll.historyButton("all earlier messages").control.press()
        layOut()
    }

    func nextFrame() async throws {
        try await Task.sleep(for: .milliseconds(8))
        layOut()
    }

    func settle(
        until ready: () async throws -> Bool = { true }, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        var steady = 0
        var last = CGRect.null
        while steady < 6, ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(25))
            layOut()
            let bounds = (try? scroll.contentView.bounds) ?? .null
            let laidOut = try await ready()
            steady = bounds == last && laidOut ? steady + 1 : 0
            last = bounds
        }
        try #require(steady == 6, "\(extent)", sourceLocation: sourceLocation)
    }

    func settle(
        after command: MailCommand, from before: Extent, sourceLocation: SourceLocation = #_sourceLocation
    ) async throws {
        guard command == .zen else { return try await settle(sourceLocation: sourceLocation) }
        try #require(workspace.zen != before.zen, "Zen didn’t change", sourceLocation: sourceLocation)
        try await waitForReflow(from: before, sourceLocation: sourceLocation)
        try await settle(until: { hasReflowed(from: before) }, sourceLocation: sourceLocation)
    }

    private func waitForReflow(from before: Extent, sourceLocation: SourceLocation) async throws {
        var nextWake = ContinuousClock.now
        let deadline = nextWake + Self.longestWebKitReflow
        while !hasReflowed(from: before), ContinuousClock.now < deadline {
            try await nextFrame()
            guard ContinuousClock.now >= nextWake else { continue }
            deliverResizeToHiddenPage()
            nextWake = ContinuousClock.now + .milliseconds(80)
        }
        try #require(
            hasReflowed(from: before), "Zen \(workspace.zen), \(extent), before \(before)",
            sourceLocation: sourceLocation)
    }

    private func deliverResizeToHiddenPage() {
        guard let reader = try? scroll, let page = webView(in: reader) else { return }
        // WebKit can defer resize events for an offscreen window until the page does work.
        page.evaluateJavaScript("0", in: nil, in: .defaultClient)
    }

    private func hasReflowed(from before: Extent) -> Bool {
        let now = extent
        let fillsWindow = now.width >= size.width - 1
        guard fillsWindow == workspace.zen, now.end != before.end else { return false }
        guard case .html = workspace.inbox.selected?.latest.body else { return true }
        guard now.end > 3_000, let page = now.page, let pageBefore = before.page else { return false }
        let theme = MailTheme(density: .comfortable)
        let column = min(theme.readerWidth, now.width - 2 * theme.readerInset)
        return abs(page.width - column) < 1 && page.height != pageBefore.height
    }

    struct Extent {
        let zen: Bool
        let offset: CGFloat
        let end: CGFloat
        let width: CGFloat
        let page: CGSize?
    }

    var extent: Extent {
        let reader = try? scroll
        return Extent(
            zen: workspace.zen, offset: offset, end: end, width: reader?.frame.width ?? 0,
            page: reader.flatMap { webView(in: $0) }?.frame.size)
    }

    func layOut() {
        app.host.needsLayout = true
        app.host.layoutSubtreeIfNeeded()
    }

    func subjectTop() throws -> CGFloat? {
        let strip = try strip(height: 72)
        return strip.first { image, row, background in
            image.strongestColor(in: row, on: background).differs(from: background)
        }
    }

    func markTop() throws -> CGFloat? {
        let scrollHeight = try scroll.bounds.height
        let strip = try strip(height: scrollHeight)
        return strip.first { image, row, background in
            stride(from: CGFloat(2), to: 90, by: 4).allSatisfy { column in
                [0, 5, 10].allSatisfy { line in
                    let point = CGPoint(
                        x: row.minX + column, y: min(row.minY + line, scrollHeight - 0.5))
                    let color = image.color(at: point)
                    let isPlainBackground = color == background
                    return !isPlainBackground && color.contrast(with: background) > 4
                }
            }
        }
    }

    func text() throws -> [SampledColor] {
        let image = try strip(height: 172).image
        let points = (0..<172).flatMap { row in (0..<240).map { CGPoint(x: $0, y: row) } }
        return points.map { image.color(at: $0) }
    }

    @MainActor
    private struct Strip {
        let image: SurfaceImage
        let height: CGFloat

        func first(where found: (SurfaceImage, CGRect, SampledColor) -> Bool) -> CGFloat? {
            let background = image.color(at: CGPoint(x: 4, y: 4))
            return stride(from: 0.5, to: height, by: 0.5).first { top in
                found(image, CGRect(x: 20, y: top, width: 200, height: 0.5), background)
            }
        }
    }

    private func strip(height: CGFloat) throws -> Strip {
        let scroll = try scroll
        let pane = app.host.convert(scroll.bounds, from: scroll)
        let text = pane.minX + max(0, (pane.width - 736) / 2) + 28
        let area = CGRect(x: (text - 20).rounded(), y: viewportTop, width: 240, height: height)
        return Strip(image: try SurfaceImage(app.host, in: area), height: height)
    }

    private func webView(in view: NSView) -> WKWebView? {
        (view as? WKWebView) ?? view.subviews.lazy.compactMap { self.webView(in: $0) }.first
    }

    var webPage: WKWebView {
        get throws { try #require(webView(in: scroll)) }
    }

    func markTopFromPage() async throws -> CGFloat {
        try await markTopInWindow() - viewportTop
    }

    func markTopInWindow() async throws -> CGFloat {
        let page = try webPage
        let script = "document.getElementById('mark').getBoundingClientRect().top"
        let value = try await page.evaluateJavaScript(script, contentWorld: .defaultClient)
        let top = try #require(value as? Double)
        return app.host.convert(page.bounds, from: page).minY + top
    }

    private var textLayoutPutsMarkOnPage: Bool {
        get throws {
            let scroll = try scroll
            let document = try #require(scroll.documentView)
            let page = scroll.contentView.bounds.insetBy(dx: 0, dy: -Self.pageOverlap)
            let messages = try #require(workspace.inbox.selected?.messages)
            func showsMark(_ view: NSView) -> Bool {
                guard let body = view as? ReadingMark.Mark else { return view.subviews.contains(where: showsMark) }
                let frame = body.convert(body.bounds, to: document)
                guard frame.intersects(page),
                    case .plain(let text)? = messages.first(where: { $0.id == body.message })?.body,
                    let mark = text.range(of: Self.mark)
                else { return false }
                let start = (character: NSRange(mark, in: text).location, below: CGFloat(0))
                let fraction = WrappedText(text, width: frame.width).fraction(at: start)
                return (page.minY...page.maxY).contains(frame.minY + fraction * frame.height)
            }
            return showsMark(document)
        }
    }

    func bringMarkIntoView(startingAt start: CGFloat = 0) throws -> CGFloat {
        let page = try scroll.bounds.height - Self.pageOverlap
        for offset in stride(from: start, to: end + page, by: page) {
            scroll(to: min(offset, end))
            guard try textLayoutPutsMarkOnPage, let top = try markTop() else { continue }
            scroll(to: (self.offset + top - 50).rounded())
            return try #require(try markTop())
        }
        let missing: CGFloat? = nil
        return try #require(missing, "The mark never came into view")
    }
}
