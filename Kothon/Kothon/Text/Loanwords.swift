import Foundation

/// English words that speech engines write in Bengali letters, mapped back to English.
/// Used by the pre-pass when the text came from an engine that can't keep English in Latin
/// script (Gemini Transcribe 1 alone, ElevenLabs, Apple).
///
/// Left out on purpose — they are also everyday Bangla words: বল (ball/say), কাট (cut), কল (call/tap),
/// মানি (money/I accept), ডান (done/right side), গোল (goal/round), পুল (pull/bridge), ইট (it/brick),
/// সেল, নিড, হিট, কাপ, কুল, লং, ফুল (flower), রং (colour), ট্রাক (truck).
enum Loanwords {
    static let bengaliToEnglish: [String: String] = {
        var m: [String: String] = [:]
        func add(_ english: String, _ spellings: String) {
            for s in spellings.split(separator: " ") { m[String(s)] = english }
        }
        // Little words of code-switched speech
        add("I", "আই"); add("think", "থিংক থিঙ্ক"); add("like", "লাইক"); add("right", "রাইট")
        add("so", "সো"); add("also", "অলসো"); add("but", "বাট"); add("this", "দিস"); add("that", "দ্যাট")
        add("basically", "বেসিক্যালি বেসিকালি"); add("actually", "অ্যাকচুয়ালি একচুয়ালি অ্যাকচুয়ালী")
        add("honestly", "অনেস্টলি"); add("seriously", "সিরিয়াসলি"); add("obviously", "অবভিয়াসলি")
        add("please", "প্লিজ প্লীজ"); add("sorry", "সরি"); add("thanks", "থ্যাংকস থ্যাঙ্কস"); add("thank", "থ্যাংক")
        add("you", "ইউ"); add("yes", "ইয়েস"); add("no", "নো"); add("okay", "ওকে ওকেই"); add("anyway", "এনিওয়ে")
        add("next", "নেক্সট"); add("last", "লাস্ট"); add("first", "ফার্স্ট"); add("week", "উইক")
        add("month", "মান্থ"); add("today", "টুডে"); add("tomorrow", "টুমরো"); add("weekend", "উইকেন্ড")
        add("exactly", "এক্সাক্টলি"); add("maybe", "মেবি"); add("just", "জাস্ট"); add("only", "অনলি")
        add("really", "রিয়েলি"); add("very", "ভেরি"); add("much", "মাচ"); add("same", "সেম"); add("different", "ডিফারেন্ট")
        add("important", "ইম্পর্ট্যান্ট ইমপর্টেন্ট ইম্পরট্যান্ট"); add("urgent", "আর্জেন্ট")
        add("explain", "এক্সপ্লেইন এক্সপ্লেন"); add("information", "ইনফরমেশন ইনফর্মেশন"); add("info", "ইনফো")

        // Verbs used with করা / হওয়া
        add("change", "চেঞ্জ"); add("check", "চেক"); add("send", "সেন্ড"); add("share", "শেয়ার শেয়ার")
        add("upload", "আপলোড"); add("download", "ডাউনলোড"); add("install", "ইনস্টল ইন্সটল")
        add("select", "সিলেক্ট"); add("click", "ক্লিক"); add("save", "সেভ"); add("delete", "ডিলিট")
        add("edit", "এডিট"); add("remove", "রিমুভ"); add("fix", "ফিক্স"); add("build", "বিল্ড")
        add("deploy", "ডিপ্লয় ডিপলয়"); add("push", "পুশ"); add("merge", "মার্জ"); add("try", "ট্রাই")
        add("use", "ইউজ"); add("start", "স্টার্ট"); add("stop", "স্টপ"); add("finish", "ফিনিশ")
        add("finalize", "ফাইনালাইজ"); add("confirm", "কনফার্ম"); add("cancel", "ক্যান্সেল ক্যানসেল")
        add("reply", "রিপ্লাই"); add("follow", "ফলো"); add("move", "মুভ"); add("copy", "কপি"); add("paste", "পেস্ট")
        add("print", "প্রিন্ট"); add("login", "লগইন"); add("logout", "লগআউট"); add("record", "রেকর্ড")
        add("play", "প্লে"); add("pause", "পজ"); add("refresh", "রিফ্রেশ"); add("reset", "রিসেট")
        add("restart", "রিস্টার্ট"); add("update", "আপডেট"); add("test", "টেস্ট"); add("review", "রিভিউ")
        add("manage", "ম্যানেজ"); add("handle", "হ্যান্ডেল"); add("schedule", "শিডিউল শেডিউল")
        add("reschedule", "রিশিডিউল"); add("approve", "অ্যাপ্রুভ এপ্রুভ"); add("submit", "সাবমিট")
        add("search", "সার্চ"); add("type", "টাইপ"); add("set", "সেট"); add("add", "অ্যাড"); add("open", "ওপেন")
        add("close", "ক্লোজ"); add("join", "জয়েন"); add("connect", "কানেক্ট"); add("support", "সাপোর্ট")
        add("present", "প্রেজেন্ট"); add("publish", "পাবলিশ"); add("post", "পোস্ট"); add("export", "এক্সপোর্ট")
        add("import", "ইমপোর্ট ইম্পোর্ট"); add("sync", "সিঙ্ক"); add("track", "ট্র্যাক"); add("plan", "প্ল্যান প্লান")
        add("analysis", "এনালাইসিস অ্যানালাইসিস"); add("analyze", "এনালাইজ অ্যানালাইজ")
        add("optimize", "অপটিমাইজ"); add("customize", "কাস্টমাইজ"); add("animate", "অ্যানিমেট")

        // Adjectives
        add("missing", "মিসিং"); add("easy", "ইজি"); add("hard", "হার্ড"); add("simple", "সিম্পল")
        add("smooth", "স্মুথ"); add("fast", "ফাস্ট"); add("slow", "স্লো"); add("busy", "বিজি"); add("free", "ফ্রি")
        add("ready", "রেডি"); add("perfect", "পারফেক্ট"); add("normal", "নরমাল"); add("special", "স্পেশাল")
        add("complicated", "কমপ্লিকেটেড"); add("changeable", "চেঞ্জেবল চেঞ্জাবল"); add("available", "অ্যাভেইলেবল অ্যাভেলেবল")
        add("optional", "অপশনাল"); add("automatic", "অটোমেটিক"); add("manual", "ম্যানুয়াল"); add("live", "লাইভ")
        add("local", "লোকাল"); add("online", "অনলাইন"); add("offline", "অফলাইন"); add("private", "প্রাইভেট")
        add("public", "পাবলিক"); add("final", "ফাইনাল"); add("short", "শর্ট");
        add("clean", "ক্লিন"); add("nice", "নাইস"); add("good", "গুড"); add("bad", "ব্যাড")
        add("correct", "কারেক্ট"); add("down", "ডাউন"); add("up", "আপ");

        // Nouns: product, design and office work
        add("option", "অপশন"); add("prototype", "প্রোটোটাইপ"); add("shortcut", "শর্টকাট"); add("settings", "সেটিংস")
        add("setting", "সেটিং"); add("user", "ইউজার"); add("button", "বাটন"); add("screen", "স্ক্রিন")
        add("window", "উইন্ডো"); add("menu", "মেনু"); add("icon", "আইকন"); add("logo", "লোগো")
        add("color", "কালার"); add("font", "ফন্ট"); add("text", "টেক্সট"); add("image", "ইমেজ")
        add("video", "ভিডিও"); add("audio", "অডিও"); add("voice", "ভয়েস ভয়েস"); add("mic", "মাইক")
        add("keyboard", "কিবোর্ড কীবোর্ড"); add("mouse", "মাউস"); add("laptop", "ল্যাপটপ"); add("computer", "কম্পিউটার")
        add("phone", "ফোন"); add("mobile", "মোবাইল"); add("internet", "ইন্টারনেট"); add("network", "নেটওয়ার্ক")
        add("password", "পাসওয়ার্ড"); add("account", "অ্যাকাউন্ট একাউন্ট"); add("profile", "প্রোফাইল")
        add("dashboard", "ড্যাশবোর্ড"); add("chart", "চার্ট"); add("report", "রিপোর্ট"); add("invoice", "ইনভয়েস ইনভয়েস")
        add("payment", "পেমেন্ট"); add("price", "প্রাইস"); add("budget", "বাজেট"); add("company", "কোম্পানি")
        add("business", "বিজনেস"); add("marketing", "মার্কেটিং"); add("sales", "সেলস"); add("customer", "কাস্টমার")
        add("product", "প্রোডাক্ট"); add("service", "সার্ভিস"); add("brand", "ব্র্যান্ড"); add("content", "কনটেন্ট কন্টেন্ট")
        add("blog", "ব্লগ"); add("article", "আর্টিকেল"); add("caption", "ক্যাপশন"); add("presentation", "প্রেজেন্টেশন")
        add("slide", "স্লাইড"); add("document", "ডকুমেন্ট"); add("sheet", "শিট"); add("template", "টেমপ্লেট টেম্পলেট")
        add("component", "কম্পোনেন্ট"); add("layout", "লেআউট"); add("section", "সেকশন"); add("header", "হেডার")
        add("footer", "ফুটার"); add("notification", "নোটিফিকেশন"); add("message", "মেসেজ ম্যাসেজ"); add("chat", "চ্যাট")
        add("problem", "প্রবলেম প্রব্লেম"); add("issue", "ইস্যু"); add("bug", "বাগ"); add("error", "এরর")
        add("solution", "সলিউশন"); add("idea", "আইডিয়া"); add("strategy", "স্ট্র্যাটেজি"); add("target", "টার্গেট")
        add("time", "টাইম"); add("date", "ডেট"); add("log", "লগ"); add("logs", "লগস"); add("cache", "ক্যাশ")
        add("loading", "লোডিং"); add("performance", "পারফরম্যান্স পারফরমেন্স পারফর্মেন্স"); add("system", "সিস্টেম")
        add("database", "ডেটাবেস ডাটাবেস"); add("backend", "ব্যাকএন্ড"); add("frontend", "ফ্রন্টএন্ড")
        add("demo", "ডেমো"); add("release", "রিলিজ"); add("browser", "ব্রাউজার"); add("extension", "এক্সটেনশন")
        add("plugin", "প্লাগইন"); add("tool", "টুল"); add("team", "টিম"); add("office", "অফিস"); add("room", "রুম")
        add("line", "লাইন"); add("mode", "মোড"); add("case", "কেস"); add("base", "বেস"); add("note", "নোট")
        add("list", "লিস্ট"); add("table", "টেবিল"); add("delay", "ডিলে"); add("job", "জব")
        add("interview", "ইন্টারভিউ"); add("salary", "স্যালারি"); add("contract", "কন্ট্রাক্ট"); add("proposal", "প্রপোজাল")
        add("website", "ওয়েবসাইট ওয়েবসাইট"); add("landing", "ল্যান্ডিং"); add("page", "পেজ পেইজ")
        add("version", "ভার্সন"); add("feature", "ফিচার"); add("client", "ক্লায়েন্ট ক্লায়েন্ট"); add("meeting", "মিটিং")
        add("deadline", "ডেডলাইন"); add("task", "টাস্ক"); add("feedback", "ফিডব্যাক"); add("integration", "ইন্টিগ্রেশন")
        add("project", "প্রজেক্ট"); add("email", "ইমেইল ইমেল"); add("file", "ফাইল"); add("folder", "ফোল্ডার")
        add("link", "লিংক লিঙ্ক"); add("prompt", "প্রম্পট"); add("model", "মডেল"); add("data", "ডেটা ডাটা")
        add("server", "সার্ভার"); add("code", "কোড"); add("design", "ডিজাইন"); add("designer", "ডিজাইনার")
        add("visual", "ভিজ্যুয়াল ভিজুয়াল"); add("app", "অ্যাপ এপ"); add("apps", "অ্যাপস এপস"); add("developer", "ডেভেলপার")
        add("agency", "এজেন্সি"); add("animation", "অ্যানিমেশন এনিমেশন"); add("story", "স্টোরি"); add("reel", "রিল")

        // Added 2026-12-19 from the user's own dictations and everyday code-switched speech
        add("similar", "সিমিলার"); add("mainly", "মেইনলি মেইনলী"); add("common", "কমন"); add("mistake", "মিস্টেক")
        add("match", "ম্যাচ"); add("plus", "প্লাস"); add("conversation", "কনভারসেশন কনভার্সেশন")
        add("element", "এলিমেন্ট"); add("uploaded", "আপলোডেড"); add("mark", "মার্ক"); add("easily", "ইজিলি")
        add("add", "এড অ্যাড"); add("already", "অলরেডি"); add("instead", "ইনস্টেড"); add("because", "বিকজ")
        add("probably", "প্রোবাবলি প্রবাবলি"); add("definitely", "ডেফিনিটলি"); add("usually", "ইউজুয়ালি")
        add("generally", "জেনারেলি"); add("currently", "কারেন্টলি"); add("directly", "ডিরেক্টলি")
        add("properly", "প্রপারলি"); add("quickly", "কুইকলি"); add("totally", "টোটালি"); add("completely", "কমপ্লিটলি")
        add("complete", "কমপ্লিট"); add("want", "ওয়ান্ট"); add("sure", "শিওর শিউর")
        add("fine", "ফাইন"); add("great", "গ্রেট"); add("awesome", "অসাম"); add("wow", "ওয়াও"); add("hello", "হ্যালো")
        add("everything", "এভরিথিং"); add("something", "সামথিং"); add("anything", "এনিথিং")
        add("suppose", "সাপোজ"); add("confused", "কনফিউজড"); add("confusion", "কনফিউশন"); add("point", "পয়েন্ট পয়েন্ট")
        add("process", "প্রসেস"); add("result", "রেজাল্ট"); add("quality", "কোয়ালিটি কোয়ালিটি"); add("level", "লেভেল")
        add("sense", "সেন্স"); add("detail", "ডিটেইল ডিটেল"); add("details", "ডিটেইলস ডিটেলস"); add("example", "এক্সাম্পল")
        add("random", "র‍্যান্ডম র‌্যান্ডম"); add("status", "স্ট্যাটাস"); add("progress", "প্রোগ্রেস"); add("context", "কনটেক্সট কন্টেক্সট")
        add("session", "সেশন"); add("token", "টোকেন"); add("group", "গ্রুপ"); add("channel", "চ্যানেল")
        add("screenshot", "স্ক্রিনশট"); add("updated", "আপডেটেড"); add("selected", "সিলেক্টেড"); add("connected", "কানেক্টেড")
        add("frame", "ফ্রেম"); add("card", "কার্ড"); add("grid", "গ্রিড"); add("spacing", "স্পেসিং"); add("padding", "প্যাডিং")
        add("style", "স্টাইল"); add("theme", "থিম"); add("dark", "ডার্ক"); add("light", "লাইট")
        add("background", "ব্যাকগ্রাউন্ড"); add("size", "সাইজ"); add("width", "উইডথ"); add("height", "হাইট")
        add("border", "বর্ডার"); add("shadow", "শ্যাডো"); add("gradient", "গ্রেডিয়েন্ট গ্রাডিয়েন্ট"); add("mockup", "মকআপ")
        add("wireframe", "ওয়্যারফ্রেম ওয়ারফ্রেম"); add("variant", "ভ্যারিয়েন্ট ভেরিয়েন্ট")
        add("trigger", "ট্রিগার"); add("hold", "হোল্ড"); add("press", "প্রেস"); add("double", "ডাবল"); add("single", "সিঙ্গেল")
        add("default", "ডিফল্ট"); add("auto", "অটো"); add("custom", "কাস্টম"); add("language", "ল্যাঙ্গুয়েজ")
        add("English", "ইংলিশ"); add("translate", "ট্রান্সলেট"); add("output", "আউটপুট"); add("input", "ইনপুট")
        add("accuracy", "অ্যাকুরেসি একুরেসি"); add("speed", "স্পিড"); add("lightweight", "লাইটওয়েট")
        add("grammar", "গ্রামার"); add("spelling", "স্পেলিং"); add("sentence", "সেন্টেন্স"); add("word", "ওয়ার্ড ওয়ার্ড")
        add("words", "ওয়ার্ডস ওয়ার্ডস"); add("small", "স্মল"); add("big", "বিগ")

        // Added 2026-12-20 from Gemini Live dictations
        add("testing", "টেস্টিং"); add("capture", "ক্যাপচার"); add("badge", "ব্যাজ"); add("latest", "লেটেস্ট")
        add("inform", "ইনফর্ম ইনফরম"); add("super", "সুপার"); add("polishing", "পলিশিং"); add("about", "অ্যাবাউট এবাউট")
        add("issues", "ইস্যুস"); add("unavailable", "আনঅ্যাভেইলেবল আনএভেলেবল"); add("responsive", "রেসপন্সিভ রেস্পন্সিভ")
        add("implement", "ইমপ্লিমেন্ট ইমপ্লেমেন্ট"); add("notice", "নোটিস"); add("purpose", "পারপাস"); add("guideline", "গাইডলাইন")
        add("workflow", "ওয়ার্কফ্লো"); add("flow", "ফ্লো"); add("ongoing", "অনগোয়িং"); add("meaning", "মিনিং")
        add("skill", "স্কিল"); add("program", "প্রোগ্রাম"); add("clear", "ক্লিয়ার"); add("carefully", "কেয়ারফুলি")
        add("ahead", "এহেড অ্যাহেড আহেড"); add("sometimes", "সামটাইমস"); add("sometime", "সামটাইম"); add("because", "কজ")
        return m
    }()

    /// Whole English phrases the engine writes in Bengali (including mishearings), matched first.
    static let phrases: [(String, String)] = [
        ("গো এহেড", "go ahead"), ("গো অ্যাহেড", "go ahead"), ("গো আহেড", "go ahead"), ("গো এডেড", "go ahead"),
        ("ডু ইট", "do it"), ("লেটস গো", "let's go"), ("লেটস ডু ইট", "let's do it"), ("নো প্রবলেম", "no problem"),
        ("গুড জব", "good job"), ("মেক সেন্স", "make sense"), ("মেকস সেন্স", "makes sense"),
    ]

    /// Short English function words that are also Bangla words or sounds (দা = elder brother/machete,
    /// দি, ইন, অন, টু, ইট…). Converted only when a neighbouring word is already English:
    /// "দা বাংলা" stays, "good ফর ক্যাপচার" → "good for capture".
    static let functionWords: [String: String] = {
        var m: [String: String] = [:]
        func add(_ english: String, _ spellings: String) {
            for s in spellings.split(separator: " ") { m[String(s)] = english }
        }
        add("the", "দা দ্য দ্যা"); add("is", "ইজ"); add("for", "ফর"); add("to", "টু"); add("in", "ইন")
        add("on", "অন"); add("of", "অফ"); add("and", "অ্যান্ড এন্ড"); add("was", "ওয়াজ"); add("with", "উইথ")
        add("we", "উই"); add("it", "ইট"); add("my", "মাই"); add("your", "ইওর ইয়োর ইয়োর"); add("can", "ক্যান")
        add("not", "নট"); add("will", "উইল"); add("have", "হ্যাভ"); add("has", "হ্যাজ"); add("what", "হোয়াট হোয়াট")
        add("how", "হাউ"); add("why", "হোয়াই হোয়াই"); add("when", "হোয়েন হোয়েন"); add("all", "অল")
        add("from", "ফ্রম"); add("at", "অ্যাট"); add("now", "নাউ"); add("if", "ইফ"); add("as", "অ্যাজ")
        add("go", "গো"); add("do", "ডু")   // also Bangla (মা গো), so only beside English
        // Left out: আর (Bangla "and"), দি/দে (give), আস (come), ইস, মি, হি, শি, বি, অর, বাই.
        return m
    }()

    /// Folds the spelling variants speech engines use for the same English sound into one key, so
    /// "এভেলেবল", "এভেলেবেল" and "অ্যাভেইলেবল" all find "available". Used only as a fallback
    /// after an exact match fails, and only for words of 3+ letters.
    static func fold(_ word: String) -> String {
        var t = word.precomposedStringWithCanonicalMapping   // য় → য + ় (one form)
        let rules: [(String, String)] = [
            ("\u{200C}", ""), ("\u{200D}", ""),
            ("য\u{09BC}", "য"), ("ড\u{09BC}", "ড"), ("ঢ\u{09BC}", "ঢ"),
            ("অ্যা", "এ"), ("্যা", "ে"), ("্য", ""), ("অ", "ও"),
            ("ঈ", "ই"), ("ী", "ি"), ("ঊ", "উ"), ("ূ", "ু"),
            ("শ", "স"), ("ষ", "স"), ("ণ", "ন"), ("ঙ্", "ং"), ("ঙ", "ং"),
            ("েই", "ে"), ("এই", "এ"), ("োয়", "ো"),
        ]
        for (a, b) in rules { t = t.replacingOccurrences(of: a, with: b) }
        // "-able/-ible" ending: বল / বেল / বাল
        if t.hasSuffix("বেল") || t.hasSuffix("বাল") { t = String(t.dropLast(2)) + "বল" }
        return t
    }

    /// Folded spelling → English, built from both word lists. A folded key that two different
    /// English words share is dropped (ambiguous).
    static func foldedMap(_ map: [String: String]) -> [String: String] {
        var out: [String: String] = [:]
        var clash = Set<String>()
        for (bn, en) in map {
            let k = fold(bn)
            if let old = out[k], old.lowercased() != en.lowercased() { clash.insert(k) }
            out[k] = out[k] ?? en
        }
        for k in clash { out[k] = nil }
        return out
    }
}
