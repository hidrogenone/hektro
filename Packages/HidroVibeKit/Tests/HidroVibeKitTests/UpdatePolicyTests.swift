import Foundation
import Testing
@testable import HidroVibeKit

@Suite("UpdatePolicy")
struct UpdatePolicyTests {
    @Test func betaIsOnlyForThoseWhoOptIn() {
        #expect(UpdatePolicy.allowedChannels(receiveBeta: false).isEmpty)
        #expect(UpdatePolicy.allowedChannels(receiveBeta: true) == ["beta"])
    }

    @Test func workingAndNeedsYouCountOthersDoNot() {
        #expect(UpdatePolicy.workingCount([.ready, .error, .exited]) == 0)
        #expect(UpdatePolicy.workingCount([.working, .needsYou, .ready]) == 2)
        #expect(UpdatePolicy.workingCount([]) == 0)
    }

    @Test func everyConsoleButAnExitedOneIsOpen() {
        #expect(UpdatePolicy.openCount([.ready, .working, .needsYou, .error, .exited]) == 4)
        #expect(UpdatePolicy.openCount([.exited, .exited]) == 0)
        #expect(UpdatePolicy.openCount([]) == 0)
    }

    @Test func noConsoleOpenDefaultsToRestart() {
        #expect(UpdatePolicy.choices(open: 0) == [.restartNow, .later, .whatsNew])
    }

    @Test func returnWhileAnyConsoleIsOpenNeverRestarts() {
        // an idle console may run a deploy or build in the background,
        // so even a single open console at its prompt makes "Install on Quit" the default.
        for open in [1, 2, 9] {
            #expect(UpdatePolicy.choices(open: open).first == .installOnQuit)
            #expect(UpdatePolicy.choices(open: open).contains(.restartNow))
        }
    }

    @Test func promptNamesTheBuildTheAgentsAndTheOpenConsoles() {
        let none = UpdatePolicy.prompt(build: "245", working: 0, open: 0)
        #expect(none.title == "Hektro build 245 is ready")
        #expect(!none.detail.contains("agent is working"))
        #expect(!none.detail.contains("open"))
        let one = UpdatePolicy.prompt(build: "245", working: 1, open: 1).detail
        #expect(one.hasPrefix("1 agent is working. Restarting now stops it;"))
        #expect(UpdatePolicy.prompt(build: "245", working: 3, open: 5).detail.hasPrefix("3 agents are working. Restarting now stops them;"))
        let idle = UpdatePolicy.prompt(build: "245", working: 0, open: 1).detail
        #expect(idle.hasPrefix("1 console is open. Restarting now closes it,"))
        #expect(idle.contains("installs when you quit Hektro"))
        #expect(UpdatePolicy.prompt(build: "245", working: 0, open: 4).detail.hasPrefix("4 consoles are open. Restarting now closes them,"))
    }

    @Test func buttonTitles() {
        #expect(UpdatePolicy.Choice.restartNow.title == "Restart Now")
        #expect(UpdatePolicy.Choice.installOnQuit.title == "Install on Quit")
        #expect(UpdatePolicy.Choice.later.title == "Later")
        #expect(UpdatePolicy.Choice.whatsNew.title == "What's New")
    }

    @Test func whatsNewOpensOnlyHektroNotes() {
        let feed = "https://downloads.hektro.com/appcast.xml"
        let opens = { (url: String) in UpdatePolicy.opensNotes(URL(string: url)!, feed: feed) }
        #expect(opens("https://downloads.hektro.com/updates/Hektro-12.html"))
        #expect(opens("HTTPS://Downloads.Hektro.com/updates/Hektro-12.html"))
        #expect(!opens("http://downloads.hektro.com/updates/Hektro-12.html"))
        #expect(!opens("https://evil.example/notes.html"))
        #expect(!opens("https://downloads.hektro.com.evil.example/notes.html"))
        #expect(!opens("https://downloads.hektro.com@evil.example/notes.html"))
        #expect(!opens("file:///System/Applications/Calculator.app"))
        #expect(!opens("http://127.0.0.1:8977/updates/Hektro-3.html")) // only a rehearsal app trusts the local server
    }

    @Test func aRehearsalAppAlsoOpensTheLocalServer() {
        let feed = "http://127.0.0.1:8977/appcast.xml"
        let opens = { (url: String) in UpdatePolicy.opensNotes(URL(string: url)!, feed: feed) }
        #expect(opens("http://127.0.0.1:8977/updates/Hektro-3.html"))
        #expect(opens("https://downloads.hektro.com/updates/Hektro-3.html"))
        #expect(!opens("http://localhost:8977/updates/Hektro-3.html"))
        #expect(!opens("http://evil.example/notes.html"))
        #expect(!opens("file:///etc/hosts"))
        #expect(!UpdatePolicy.opensNotes(URL(string: "http://127.0.0.1:8977/x.html")!, feed: ""))
    }
}

@Suite("UpdatePill")
struct UpdatePillTests {
    @Test func readyShowsTheBuild() {
        let pill = UpdatePill.hidden.applying(.ready(build: "245"))
        #expect(pill == .ready(build: "245"))
        #expect(pill.label == "Update · build 245")
        #expect(pill.build == "245")
    }

    @Test func postponedBecomesOnQuit() {
        let pill = UpdatePill.ready(build: "245").applying(.postponed)
        #expect(pill == .onQuit(build: "245"))
        #expect(pill.label == "Update on quit · build 245")
    }

    @Test func postponedWithNothingPendingStaysHidden() {
        #expect(UpdatePill.hidden.applying(.postponed) == .hidden)
    }

    @Test func aNewerDownloadKeepsTheOnQuitChoice() {
        #expect(UpdatePill.onQuit(build: "245").applying(.ready(build: "246")) == .onQuit(build: "246"))
        #expect(UpdatePill.ready(build: "245").applying(.ready(build: "246")) == .ready(build: "246"))
    }

    @Test func clearedHidesFromAnyState() {
        for pill in [UpdatePill.hidden, .ready(build: "1"), .onQuit(build: "1")] {
            #expect(pill.applying(.cleared) == .hidden)
        }
        #expect(UpdatePill.hidden.label == nil && UpdatePill.hidden.build == nil)
    }
}
