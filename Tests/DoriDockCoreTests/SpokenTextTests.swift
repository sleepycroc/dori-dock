import DoriDockCore
import Testing

struct SpokenTextTests {
    @Test func skipsFencesTablesAndRules() {
        let reply = """
        Before
        ```swift
        print("hidden")
        ~~~
        ```
        | name | value |
        | --- | --- |
        ---
        * * *
        ___
        ~~~text
        hidden
        ~~~
        After
        """
        #expect(SpokenText.sentences(reply) == ["Before.", "After."])
    }

    @Test func keepsLinkLabelsButOmitsImagesAndAddresses() {
        let reply = "See [the docs](https://example.org/a(b)) ![diagram](image.png) http://a.org <https://b.org> now!"
        #expect(SpokenText.sentences(reply) == ["See the docs now!"])
    }

    @Test func removesFormattingWithoutBreakingIdentifiers() {
        let reply = """
        ## **Summary**
        > - `snake_case_name` and _more_
        * first\t  **bold**
        + ~~old~~ *new*
        12. __last_item__
        Use `a * b` and `_private`
        """
        #expect(SpokenText.sentences(reply) == [
            "Summary.", "snake_case_name and more.", "first bold.", "old new.", "last_item.",
            "Use a * b and _private.",
        ])
    }

    @Test func removesEmojiClustersButKeepsIssueNumbers() {
        #expect(SpokenText.sentences("✅ Fix #25 👩🏽‍💻 ❤️ ☀️") == ["Fix #25."])
    }

    @Test(arguments: [" \t\n", "```swift\nhidden", "https://example.org", "🎉", "![alt](url)"])
    func silentRepliesHaveNoSentences(_ reply: String) {
        #expect(SpokenText.sentences(reply).isEmpty)
    }

    @Test func splitsKoreanAndPreservesInternalPeriods() {
        let hello = "\u{C548}\u{B155}"
        let done = "\u{C644}\u{B8CC}"
        let reply = "\(hello)?\(done)! 3.5 in v1.2.3. Package.swift。Next\nLast"
        #expect(SpokenText.sentences(reply) == [
            "\(hello)?", "\(done)!", "3.5 in v1.2.3.", "Package.swift。", "Next.", "Last.",
        ])
    }

    @Test func stopsAtLastWholeSentenceThatFits() {
        let first = String(repeating: "a", count: 590) + "."
        #expect(SpokenText.sentences(first + " Short! Too long. End.") == [first, "Short!"])
    }

    @Test func truncatesOversizedFirstSentence() {
        let reply = String(repeating: "a", count: 620) + ". Next."
        #expect(SpokenText.sentences(reply) == [String(repeating: "a", count: 600)])
    }
}
