// SPDX-License-Identifier: GPL-3.0-or-later
// Copyright (C) 2026 Satu Visual

import Foundation
import Testing
@testable import PocketKit

struct PocketPlacesTests {
    private var calendar: Calendar { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "Asia/Jakarta")!; return c }
    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))! }
    private var pinned: PocketPlaces {
        var places = PocketPlaces()
        places.pin(.init(id: "h", name: "Kos", kind: .home, latitude: -6.90, longitude: 107.60)); places.pin(.init(id: "o", name: "Office", kind: .office, latitude: -6.92, longitude: 107.62)); places.pin(.init(id: "l", name: "Laundry", kind: .laundry, latitude: -6.91, longitude: 107.63))
        for index in places.rules.indices { places.rules[index].on = true }
        return places
    }

    @Test func aPlaceIsGivenToTheRemindersThatWaitForIt() {
        #expect(PocketPlaces().rules.allSatisfy { !$0.on && $0.place == nil })
        #expect(pinned.rules.map(\.place) == ["h", "o", "o", "l"])
        #expect(pinned.rules.map { PocketPlacesPresentation.when($0, in: pinned) } == ["When I leave the kos", "When I get to the office", "When I leave the office", "When I pass the laundry"])
    }

    @Test func eachEdgeAsksForItsOwn() {
        var places = pinned
        let morning = places.crossed("h", leaving: true, at: at(30, 8), calendar: calendar); #expect(morning.map(\.id) == ["ac"])
        let arrive = places.crossed("o", leaving: false, at: at(30, 8, 30), calendar: calendar); #expect(arrive.map(\.id) == ["clock"])
        let home = places.crossed("h", leaving: false, at: at(30, 18), calendar: calendar); #expect(home.isEmpty)
        let nowhere = places.crossed("x", leaving: false, at: at(30, 18), calendar: calendar); #expect(nowhere.isEmpty)
    }

    @Test func itDoesNotRepeatItself() {
        var places = pinned
        _ = places.crossed("o", leaving: false, at: at(30, 8, 30), calendar: calendar)
        let lunch = places.crossed("o", leaving: false, at: at(30, 13), calendar: calendar); #expect(lunch.isEmpty)
        let tomorrow = places.crossed("o", leaving: false, at: at(31, 8, 30), calendar: calendar); #expect(tomorrow.map(\.id) == ["clock"])
        _ = places.crossed("h", leaving: true, at: at(30, 8), calendar: calendar); _ = places.crossed("h", leaving: false, at: at(30, 8, 3), calendar: calendar)
        let wobble = places.crossed("h", leaving: true, at: at(30, 8, 5), calendar: calendar); #expect(wobble.isEmpty)
        let evening = places.crossed("h", leaving: true, at: at(30, 19), calendar: calendar); #expect(evening.map(\.id) == ["ac"])
    }

    @Test func laundryGoesQuietOnceItIsHome() {
        var places = pinned
        places.did("laundry"); places.did("ac")
        #expect(places.rules.map(\.on) == [true, true, true, false])
    }

    @Test func takingAPlaceOffTheMapTakesItsRemindersAlong() {
        var places = pinned
        places.keep(.init(id: "mine", place: "o", kind: .office, when: .arrive, text: "Water the plant"))
        places.unpin("o")
        #expect(places.rules.map(\.id) == ["ac", "clock", "rain", "laundry"]); #expect(places.rules.map(\.on) == [true, false, false, true]); #expect(places.places.count == 2)
    }

    @Test func itLearnsTheUsualHour() {
        var places = pinned
        for (day, minute) in [(21, 2), (22, 10), (23, 55)] { _ = places.crossed("h", leaving: true, at: at(day, 8, minute), calendar: calendar) }
        #expect(places.usual("h", leaving: true, calendar: calendar) == 490); #expect(places.usual("h", leaving: false, calendar: calendar) == nil)
        #expect(places.day(calendar: calendar).label(0.2) == "08.10")
    }

    @Test func aDayGoesThroughEveryPlaceAndHomeAgain() {
        let day = pinned.day(calendar: calendar)
        #expect(day.stops.map(\.id) == ["h", "o", "l", "h"]); #expect(day.moments.map(\.rule.id) == ["ac", "clock", "rain", "laundry"])
        #expect(day.moments.map(\.at) == day.moments.map(\.at).sorted())
        #expect(day.position(0)?.latitude == -6.90); #expect(abs((day.position(1)?.latitude ?? 0) + 6.92) < 1e-9); #expect(abs((day.position(3.2)?.longitude ?? 0) - 107.60) < 1e-9)
        #expect([0, 0.5, 1, 2.5].map(day.label) == ["Kos", "To Office", "Office", "To Kos"])
        #expect(PocketPlaces().day().stops.isEmpty); #expect(PocketPlaces().day().position(0) == nil)
    }

    @Test func onlyRealRainSpeaks() {
        let now = 1_798_621_200.0
        func answer(_ chance: [Int], _ mm: [Double]) -> Data { Data("{\"hourly\":{\"time\":[\(chance.indices.map { String(Int(now) + $0 * 3600) }.joined(separator: ","))],\"precipitation_probability\":\(chance),\"precipitation\":\(mm)}}".utf8) }
        let date = Date(timeIntervalSince1970: now)
        #expect(PocketPlacesPresentation.rain(answer([20, 30, 90], [0, 0, 4]), now: date) == nil)
        #expect(PocketPlacesPresentation.rain(answer([80, 20], [1.5, 0]), now: date)?.hasPrefix("Until about ") == true)
        #expect(PocketPlacesPresentation.rain(answer([10, 80, 10], [0, 1, 0]), now: date)?.hasPrefix("From ") == true)
        #expect(PocketPlacesPresentation.rain(answer([80, 80], [2, 2]), now: date) == "It doesn't stop for hours.")
        #expect(PocketPlacesPresentation.rain(Data("nope".utf8), now: date) == nil)
        #expect(PocketPlacesPresentation.rainAddress(latitude: -6.2088, longitude: 106.8456)?.absoluteString.contains("latitude=-6.2&longitude=106.8&") == true)
    }

    @Test(arguments: [("forms.example.com/a", "https://forms.example.com/a"), ("https://x.id", "https://x.id"), ("clock in", nil), ("", nil), ("office", nil)] as [(String, String?)])
    func aLinkIsALink(_ typed: String, _ link: String?) { #expect(PocketPlacesPresentation.link(typed) == link) }

    @Test func theCaptionSaysHowMany() {
        #expect(PocketPlacesPresentation.caption(PocketPlaces()) == "No places yet"); #expect(PocketPlacesPresentation.caption(pinned) == "4 reminders")
    }
}
