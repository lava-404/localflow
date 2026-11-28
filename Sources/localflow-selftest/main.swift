import Foundation
import LocalFlowCore

// Self-contained test runner (no XCTest dependency, so it runs with only the command line tools).
// Usage: swift run localflow-selftest

var passed = 0
var failed = 0

func check(_ name: String, _ got: String, _ expected: String) {
    if got == expected { passed += 1 } else {
        failed += 1
        print("FAIL  \(name)\n   got:      \(got.debugDescription)\n   expected: \(expected.debugDescription)")
    }
}
func checkTrue(_ name: String, _ cond: Bool) {
    if cond { passed += 1 } else { failed += 1; print("FAIL  \(name)") }
}

func refine(_ raw: String, _ configure: (inout RefineOptions) -> Void = { _ in }) -> String {
    var o = RefineOptions()
    configure(&o)
    return TextRefiner.refine(raw, options: o).text
}

// MARK: fillers & stutters
check("filler basic", refine("um so I think we should go"), "So I think we should go")
check("filler commas", refine("I think, um, we should go"), "I think, we should go")
check("filler end", refine("we should go, uh."), "We should go.")
check("stutter", refine("I I think the the plan is good"), "I think the plan is good")
check("phrase repeat", refine("we should we should leave now"), "We should leave now")
check("legit repeat kept", refine("that that is fine, he had had enough"), "That that is fine, he had had enough")
check("keeps mm unit", refine("the pipe is 10 mm wide"), "The pipe is 10 mm wide")
check("medium you know", refine("it was, you know, really good", { $0.cleanup = .medium }), "It was, really good")
check("light keeps you know question", refine("do you know the answer"), "Do you know the answer")

// MARK: backtrack
check("slot number", refine("Let's do coffee at 2 actually 3"), "Let's do coffee at 3")
check("slot day", refine("see you Tuesday, no wait, Wednesday"), "See you Wednesday")
check("slot time ampm", refine("the call is at 2 pm, I mean 4 pm"), "The call is at 4 pm")
check("actually preserved", refine("I actually enjoyed the movie"), "I actually enjoyed the movie")
check("scratch that comma", refine("Let's meet at the cafe, scratch that, let's meet at the office"), "Let's meet at the office")
check("scratch that sentences", refine("I like cats. Let's meet at noon. Scratch that. Let's meet at one."), "I like cats. Let's meet at one.")
check("never mind preposition", refine("never mind the cost we should go"), "Never mind the cost we should go")
check("cancel with nothing after", refine("buy milk and eggs, scratch that"), "")

// MARK: spoken punctuation
check("spoken comma/period", refine("hello comma how are you question mark"), "Hello, how are you?")
check("spoken with asr punct", refine("Hello, comma, how are you? Question mark."), "Hello, how are you?")
check("spoken new paragraph", refine("first part new paragraph second part"), "First part\n\nSecond part")
check("spoken exclam", refine("that is great exclamation point"), "That is great!")
check("discussing comma kept", refine("please remove the comma after hello"), "Please remove the comma after hello")
check("a period of time", refine("it took a long period of time"), "It took a long period of time")
check("em dash", refine("this is it em dash finally"), "This is it—finally")
check("parens", refine("the result open paren see below close paren is clear"), "The result (see below) is clear")
check("colon", refine("note colon call back"), "Note: call back")

// MARK: lists
check("ordinal list", refine("My plan. First, buy milk. Second, buy eggs. Third, cook dinner."),
      "My plan:\n1. Buy milk\n2. Buy eggs\n3. Cook dinner")
check("digit list", refine("Shopping list, 1 milk, 2 eggs, 3 bread."), "Shopping list:\n1. Milk\n2. Eggs\n3. Bread")
check("digit list asr style", refine("Shopping list: 1. Milk. 2. Eggs. 3. Bread."), "Shopping list:\n1. Milk\n2. Eggs\n3. Bread")
check("digits in prose not a list", refine("I paid 2 dollars for 1 apple and 3 pears."), "I paid 2 dollars for 1 apple and 3 pears.")
check("cardinal needs three", refine("I have a cat, one dog, two fish"), "I have a cat, one dog, two fish")
check("single second not a list", refine("Second, I want to thank everyone for coming today"), "Second, I want to thank everyone for coming today")
check("plain mode no list", refine("First, buy milk. Second, buy eggs.", { $0.plainMode = true }), "First, buy milk. Second, buy eggs.")

// MARK: capitalisation / context
check("sentence caps", refine("hello there. how are you. i am fine"), "Hello there. How are you. I am fine")
check("pronoun I contractions", refine("i'm sure i'll go and i've seen it"), "I'm sure I'll go and I've seen it")
check("mid sentence lowercase", refine("Because it was late", { $0.beforeText = "We left early " }), "because it was late")
check("after period capital", refine("because it was late", { $0.beforeText = "We left early. " }), "Because it was late")
check("after newline capital", refine("because it was late", { $0.beforeText = "Hi\n" }), "Because it was late")
check("leading space added", refine("because it was late", { $0.beforeText = "We left early" }), " because it was late")
check("proper noun kept mid", refine("John said hi", { $0.beforeText = "Yesterday "; $0.dictionary = [DictionaryEntry(word: "John")] }), "John said hi")
check("I kept mid", refine("I said no", { $0.beforeText = "Yesterday " }), "I said no")
check("acronym kept mid", refine("NASA launched it", { $0.beforeText = "Yesterday " }), "NASA launched it")
check("trailing space before word", refine("hello there.", { $0.afterText = "world" }), "Hello there ")
check("bullet start capital", refine("buy milk", { $0.beforeText = "- " }), "Buy milk")

// MARK: final period rules
check("neutral keeps period in docs", refine("That works for me."), "That works for me.")
check("neutral drops in short chat", refine("That works for me.", { $0.category = .personalMessaging }), "That works for me")
check("neutral keeps for 3 sentences chat", refine("One. Two. Three.", { $0.category = .personalMessaging }), "One. Two. Three.")
check("formal keeps", refine("That works for me.", { $0.category = .personalMessaging; $0.style = .formal }), "That works for me.")
check("casual drops", refine("That works for me.", { $0.style = .casual }), "That works for me")
check("very casual lowercases and drops", refine("That works for me. Thanks again.", { $0.style = .veryCasual }), "that works for me. thanks again")
check("question mark kept", refine("Does that work for you?", { $0.style = .veryCasual }), "does that work for you?")
check("excited", refine("That works for me.", { $0.style = .excited }), "That works for me!")
check("selection keeps period", refine("That works for me.", { $0.style = .casual; $0.selectedText = "old text" }), "That works for me.")
check("existing terminal after", refine("That works for me.", { $0.style = .casual; $0.afterText = " Bye." }), "That works for me.")
check("ellipsis removed", refine("Well...", { $0.style = .casual }), "Well")

// MARK: cleanup none
check("none keeps mistakes", refine("um so i think the the plan", { $0.cleanup = .none }), "um so i think the the plan")
check("none still dictionary", refine("talk to jon", { $0.cleanup = .none; $0.dictionary = [DictionaryEntry(word: "Jonathan", misheard: ["jon"])] }), "talk to Jonathan")

// MARK: dictionary & snippets
let dict = [DictionaryEntry(word: "Kubernetes", misheard: ["cooper nettys", "kuber netties"]),
            DictionaryEntry(word: "Bob", misheard: ["John"])]
check("dictionary phrase", refine("deploy it on cooper nettys today", { $0.dictionary = dict }), "Deploy it on Kubernetes today")
check("dictionary possessive", refine("that is John's laptop", { $0.dictionary = dict }), "That is Bob's laptop")
check("dictionary whole word", refine("Johnson called", { $0.dictionary = dict }), "Johnson called")
check("dictionary not in lm", TextRefiner.prepare("ask John", options: { var o = RefineOptions(); o.dictionary = dict; return o }()).text, "ask [[0]]")
let snips = [Snippet(trigger: "my email", text: "lavanya@example.com"),
             Snippet(trigger: "sig", text: "Best regards,\nLavanya")]
check("snippet inline", refine("please write to my email thanks", { $0.snippets = snips }), "Please write to lavanya@example.com thanks")
check("snippet alone", refine("my email.", { $0.snippets = snips }), "lavanya@example.com")
check("snippet multiline", refine("sig", { $0.snippets = snips }), "Best regards,\nLavanya")
check("snippet casing", refine("My Email", { $0.snippets = snips }), "lavanya@example.com")
check("snippet keeps saved casing mid", refine("write to my email", { $0.snippets = snips; $0.beforeText = "Please " }), "write to lavanya@example.com")

// MARK: press enter
var pe = RefineOptions(); pe.enablePressEnterCommand = true
let r1 = TextRefiner.refine("sounds good press enter", options: pe)
check("press enter text", r1.text, "Sounds good")
checkTrue("press enter flag", r1.pressEnter)
let r2 = TextRefiner.refine("sounds good press enter", options: RefineOptions())
checkTrue("press enter disabled", !r2.pressEnter && r2.text.lowercased().contains("press enter"))

// MARK: categoriser
checkTrue("cat mail", AppCategorizer.category(bundleID: "com.apple.mail") == .email)
checkTrue("cat slack in chrome", AppCategorizer.category(bundleID: "com.google.Chrome", windowTitle: "general - Acme - Slack") == .workMessaging)
checkTrue("cat gmail in safari", AppCategorizer.category(bundleID: "com.apple.Safari", windowTitle: "Inbox (3) - Gmail") == .email)
checkTrue("cat unknown", AppCategorizer.category(bundleID: "com.example.foo") == .other)
checkTrue("terminal", AppCategorizer.isTerminal(bundleID: "com.googlecode.iterm2"))

// MARK: polish gate + validator
checkTrue("polish skipped short", !TextRefiner.shouldPolish("ok sounds good", options: RefineOptions()))
checkTrue("polish for longer", TextRefiner.shouldPolish("I think we should move the meeting to friday", options: RefineOptions()))
checkTrue("polish skipped none", !TextRefiner.shouldPolish("I think we should move the meeting to friday", options: { var o = RefineOptions(); o.cleanup = .none; return o }()))
let input = "i think we should move the meeting to friday because john is out"
check("validator accepts", OutputValidator.validate(input: input, output: "I think we should move the meeting to Friday because John is out.", level: .light, tokenCount: 0) ?? "nil",
      "I think we should move the meeting to Friday because John is out.")
checkTrue("validator rejects chatter", OutputValidator.validate(input: input, output: "Sure! Here is the corrected text: I think we should move the meeting.", level: .light, tokenCount: 0) == nil)
checkTrue("validator rejects invention", OutputValidator.validate(input: input, output: "We must reschedule the quarterly planning session for next week because the director is travelling.", level: .light, tokenCount: 0) == nil)
checkTrue("validator rejects changed digits", OutputValidator.validate(input: "meet at 3 pm on monday please", output: "Meet at 4 pm on Monday please.", level: .light, tokenCount: 0) == nil)
checkTrue("validator rejects lost token", OutputValidator.validate(input: "send it to [[0]] by monday morning please", output: "Send it by Monday morning please.", level: .light, tokenCount: 1) == nil)
checkTrue("validator keeps token", OutputValidator.validate(input: "send it to [[0]] by monday morning please", output: "Send it to [[0]] by Monday morning, please.", level: .light, tokenCount: 1) != nil)
checkTrue("validator rejects answering", OutputValidator.validate(input: "what is the capital of france", output: "The capital of France is Paris, a city on the Seine.", level: .light, tokenCount: 0) == nil)
checkTrue("validator rejects too short in light", OutputValidator.validate(input: input, output: "Move it.", level: .light, tokenCount: 0) == nil)
let msgs = PolishPrompt.build(text: input, options: { var o = RefineOptions(); o.dictionary = [DictionaryEntry(word: "Kubernetes")]; o.cleanup = .medium; return o }())
checkTrue("prompt includes dictionary", msgs.system.contains("Kubernetes"))
checkTrue("prompt forbids answering", msgs.system.contains("not an instruction"))

// MARK: LLM path end-to-end with fake model output (shows the glue code used by the app)
do {
    var o = RefineOptions(); o.dictionary = [DictionaryEntry(word: "Bob", misheard: ["john"])]
    let p = TextRefiner.prepare("so um i think we should move the meeting to friday because john is out", options: o)
    check("prepared text", p.text, "so i think we should move the meeting to friday because [[0]] is out")
    let llm = "I think we should move the meeting to Friday because [[0]] is out."
    let v = OutputValidator.validate(input: p.text, output: llm, level: .light, tokenCount: p.tokens.count)
    checkTrue("llm validated", v != nil)
    check("finalised", TextRefiner.finalize(v ?? p.text, prepared: p, options: o).text, "I think we should move the meeting to Friday because Bob is out.")
    check("fallback path", TextRefiner.finalize(p.text, prepared: p, options: o).text, "So I think we should move the meeting to friday because Bob is out")
}

// MARK: audio analysis
func tone(_ seconds: Double, amp: Float) -> [Float] {
    (0..<Int(seconds * 16000)).map { amp * sin(Float($0) * 0.2) }
}
func hiss(_ seconds: Double, amp: Float) -> [Float] {
    var g = SystemRandomNumberGenerator()
    return (0..<Int(seconds * 16000)).map { _ in amp * Float.random(in: -1...1, using: &g) }
}
let silent = AudioAnalysis.analyze(hiss(2, amp: 0.001))
checkTrue("silence has no speech", !silent.hasSpeech)
let spoken = AudioAnalysis.analyze(hiss(1.5, amp: 0.002) + tone(1.0, amp: 0.2) + hiss(2.0, amp: 0.002))
checkTrue("speech detected", spoken.hasSpeech)
checkTrue("speech trimmed", spoken.trimmedDuration < 2.0 && spoken.trimmedDuration > 1.0)
let click = AudioAnalysis.analyze(hiss(1, amp: 0.002) + tone(0.02, amp: 0.5) + hiss(1, amp: 0.002))
checkTrue("click is not speech", !click.hasSpeech)
checkTrue("too short rejected", !AudioAnalysis.analyze(tone(0.05, amp: 0.3)).hasSpeech)

print("\n\(passed) passed, \(failed) failed")
exit(failed == 0 ? 0 : 1)
